#!/usr/bin/env python3
"""Nereide - backend de suivi de commandes = PEP (Policy Enforcement Point). TP C, Zero Trust.
Adapte du backend du TP B (memes commandes NRD-xxxx), copie dans tp-c : le pack du TP B n'est pas modifie.
Bibliotheque standard uniquement (verification RS256 incluse, a but pedagogique : en production, une bibliotheque JOSE auditee).

Ordre de decision (chaque etape est un refus tant qu'elle n'est pas prouvee) :
  1. authentification : access token Keycloak (RS256, signature via JWKS, iss, aud, exp, nbf)            -> sinon 401
  2. decision du PDP (OPA) pour (identite, action) :
       {"result": true}  EXPLICITE            -> autorise
       {"result": false} EXPLICITE            -> 403 (refus de politique)
       tout autre cas (reseau, delai, statut, corps vide/inattendu, resultat ABSENT = politique non chargee) -> 503, aucun effet metier
  3. l'action protegee n'est executee qu'apres un `true` explicite.
Les en-tetes d'identite fournis par le client (X-User, X-Roles, X-Authz-*...) ne sont JAMAIS lus : l'identite vient des seuls claims verifies.
"""
import base64, hashlib, hmac, json, os, re, threading, time, http.client
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse
from urllib.request import urlopen

ISSUER = os.environ["OIDC_ISSUER"]
AUDIENCE = os.environ["OIDC_AUDIENCE"]
JWKS_URL = os.environ["OIDC_JWKS_URL"]
PDP_HOST, PDP_PORT = os.environ["PDP_HOST"], int(os.environ.get("PDP_PORT", "8181"))
PDP_TIMEOUT = float(os.environ.get("PDP_TIMEOUT", "2"))
SAFE = re.compile(r"^[A-Za-z0-9_.@:-]{1,64}$")
SEED = [{"id": f"NRD-{n}", "statut": s} for n, s in
        ((1001, "en transit"), (1002, "livre"), (1003, "en transit"), (1004, "en preparation"), (1005, "livre"), (1006, "en transit"), (1007, "livre"), (1008, "en preparation"))]
LOCK = threading.Lock()
STATE = {"orders": [dict(o) for o in SEED], "protected_actions": [], "decisions": []}

def log(msg): print(time.strftime("%Y-%m-%dT%H:%M:%S%z"), msg, flush=True)
def b64d(s): return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))

# ---------------- authentification (JWKS + RS256 en stdlib)
_JWKS = {"keys": {}, "at": 0.0}
SHA256_PREFIX = bytes.fromhex("3031300d060960864801650304020105000420")

def load_jwks(force=False):
    if not force and _JWKS["keys"] and time.time() - _JWKS["at"] < 300: return True
    if time.time() - _JWKS["at"] < 5: return bool(_JWKS["keys"])      # pas plus d'un rechargement / 5 s
    _JWKS["at"] = time.time()
    try:
        with urlopen(JWKS_URL, timeout=3) as r: doc = json.loads(r.read())
        _JWKS["keys"] = {k["kid"]: (int.from_bytes(b64d(k["n"]), "big"), int.from_bytes(b64d(k["e"]), "big"))
                         for k in doc["keys"] if k.get("kty") == "RSA" and k.get("use", "sig") == "sig" and k.get("alg", "RS256") == "RS256"}
        return bool(_JWKS["keys"])
    except Exception as e:
        log(f"JWKS_UNAVAILABLE {type(e).__name__}"); return bool(_JWKS["keys"])

def rs256_ok(signing_input, sig, n, e):
    k = (n.bit_length() + 7) // 8
    if len(sig) != k: return False
    em = pow(int.from_bytes(sig, "big"), e, n).to_bytes(k, "big")
    digest = hashlib.sha256(signing_input).digest()
    expected = b"\x00\x01" + b"\xff" * (k - len(SHA256_PREFIX) - len(digest) - 3) + b"\x00" + SHA256_PREFIX + digest
    return hmac.compare_digest(em, expected)

def authenticate(token):
    """-> (claims|None, reason). reason 'idp' = verification impossible (IdP/JWKS indisponible) => 503 cote appelant."""
    try:
        h, p, s = token.split(".")
        hdr = json.loads(b64d(h))
        if hdr.get("alg") != "RS256" or not hdr.get("kid"): return None, "alg"          # refuse none/HS256/...
        if hdr["kid"] not in _JWKS["keys"] and not load_jwks(force=True) : return None, "idp"
        if not _JWKS["keys"]: load_jwks(force=True)
        if hdr["kid"] not in _JWKS["keys"]: return (None, "idp") if not _JWKS["keys"] else (None, "kid")
        n, e = _JWKS["keys"][hdr["kid"]]
        if not rs256_ok(f"{h}.{p}".encode(), b64d(s), n, e): return None, "signature"
        c = json.loads(b64d(p)); now = time.time()
        if c.get("iss") != ISSUER: return None, "iss"
        aud = c.get("aud"); aud = [aud] if isinstance(aud, str) else (aud or [])
        if AUDIENCE not in aud: return None, "aud"
        if float(c.get("exp", 0)) <= now: return None, "exp"
        if "nbf" in c and float(c["nbf"]) > now + 5: return None, "nbf"
        return c, ""
    except Exception:
        return None, "malformed"

# ---------------- PDP (OPA, API Data) : seul `{"result": true}` EXPLICITE autorise
OPA_PATH = os.environ.get("OPA_PATH", "/v1/data/nereide/authz/allow")

def ask_pdp(method, path, subject, roles):
    """-> ('allow'|'deny'|'error', detail, ms).
       allow  : HTTP 200 ET corps JSON exactement {"result": true}
       deny   : HTTP 200 ET corps JSON exactement {"result": false}          (refus de politique -> 403)
       error  : tout le reste -> 503 : reseau, delai, statut != 200, corps vide/illisible/inattendu, resultat ABSENT (politique non chargee / undefined),
                resultat non booleen. Aucun de ces cas n'autorise jamais."""
    t0 = time.time(); ms = lambda: int((time.time() - t0) * 1000)
    try:
        body = json.dumps({"input": {"method": method, "path": path, "subject": subject, "roles": roles}}).encode()
        c = http.client.HTTPConnection(PDP_HOST, PDP_PORT, timeout=PDP_TIMEOUT)
        c.request("POST", OPA_PATH, body=body, headers={"Content-Type": "application/json"})
        r = c.getresponse(); raw = r.read(); c.close()
        if r.status != 200: return "error", f"http{r.status}", ms()
        doc = json.loads(raw)
        if not isinstance(doc, dict) or set(doc.keys()) != {"result"}: return "error", "no-result", ms()      # `{}` = undefined
        if doc["result"] is True: return "allow", "result-true", ms()
        if doc["result"] is False: return "deny", "result-false", ms()
        return "error", "result-not-bool", ms()
    except Exception as e:
        return "error", type(e).__name__, ms()

# ---------------- API
class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"
    def log_message(self, f, *a): pass
    def reply(self, code, obj, extra=None):
        b = json.dumps(obj, ensure_ascii=False).encode()
        self.send_response(code); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(b)))
        for k, v in (extra or {}).items(): self.send_header(k, v)
        self.end_headers(); self.wfile.write(b)
    def handle_any(self):
        path = urlparse(self.path).path; method = self.command
        if path == "/health": return self.reply(200, {"service": "nereide-backend", "status": "ok"})
        ignored = [k for k in self.headers.keys() if k.lower().startswith(("x-user", "x-role", "x-authz", "x-forwarded-user", "x-identity"))]
        auth = self.headers.get("Authorization", "")
        if not auth.startswith("Bearer "): return self._deny(401, "authentification requise", method, path, "-", ignored, "no-token")
        claims, why = authenticate(auth[7:].strip())
        if why == "idp": return self._deny(503, "verification du jeton impossible (IdP indisponible) : refus", method, path, "-", ignored, "idp-down")
        if not claims: return self._deny(401, "jeton invalide", method, path, "-", ignored, why)
        subject = str(claims.get("preferred_username") or claims.get("sub") or "")
        roles = [str(r) for r in (claims.get("realm_access") or {}).get("roles", [])]
        if not SAFE.match(subject) or not all(SAFE.match(r) for r in roles): return self._deny(401, "identite non conforme", method, path, "-", ignored, "claims")
        d, detail, ms = ask_pdp(method, path, subject, roles)
        if d == "error": return self._deny(503, "PDP indisponible ou sans decision explicite : refus, aucun effet metier (fail closed)", method, path, subject, ignored, f"pdp-error-{detail}", pdp_ms=ms)
        if d == "deny":  return self._deny(403, "action non autorisee par la politique", method, path, subject, ignored, "pdp-deny", pdp_ms=ms)
        return self.execute(method, path, subject, ignored, ms)
    def _deny(self, code, msg, method, path, subject, ignored, why, pdp_ms=-1):
        with LOCK: STATE["decisions"].append({"method": method, "path": path, "sub": subject, "code": code, "why": why})
        log(f"DECISION {code} {method} {path} sub={subject} why={why} pdp_ms={pdp_ms} ignored_client_identity_headers={ignored}")
        self.reply(code, {"error": msg}, {"X-Pep-Why": why})
    def execute(self, method, path, subject, ignored, ms):
        parts = path.strip("/").split("/")
        with LOCK:
            if parts[0] == "orders" and method == "GET" and len(parts) == 1: res = (200, {"orders": STATE["orders"]})
            elif parts[0] == "orders" and method == "GET" and len(parts) == 2:
                o = next((o for o in STATE["orders"] if o["id"] == parts[1]), None); res = (200, o) if o else (404, {"error": "absente"})
            elif parts[0] == "orders" and method == "DELETE" and len(parts) == 2:
                before = len(STATE["orders"]); STATE["orders"] = [o for o in STATE["orders"] if o["id"] != parts[1]]
                if len(STATE["orders"]) < before:
                    STATE["protected_actions"].append({"method": method, "path": path, "sub": subject, "at": time.time()})
                    log(f"PROTECTED_ACTION_EXECUTED DELETE {path} by={subject}"); res = (200, {"supprimee": parts[1]})
                else: res = (404, {"error": "absente"})
            else: res = (404, {"error": "route inconnue"})
            STATE["decisions"].append({"method": method, "path": path, "sub": subject, "code": res[0], "why": "pdp-allow"})
        log(f"DECISION {res[0]} {method} {path} sub={subject} why=pdp-allow pdp_ms={ms} ignored_client_identity_headers={ignored}")
        self.reply(*res)
    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = handle_any

# ---------------- diagnostic : 127.0.0.1 uniquement (lisible par `kubectl exec`, jamais depuis le reseau)
class D(BaseHTTPRequestHandler):
    def log_message(self, f, *a): pass
    def do_GET(self):
        with LOCK: b = json.dumps({"orders": [o["id"] for o in STATE["orders"]], "protected_actions": STATE["protected_actions"],
                                   "decisions": len(STATE["decisions"]), "boot": BOOT}).encode()
        self.send_response(200); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_POST(self):
        if self.path == "/reset":
            with LOCK: STATE["orders"] = [dict(o) for o in SEED]; STATE["protected_actions"] = []; STATE["decisions"] = []
            self.send_response(200); self.send_header("Content-Length", "2"); self.end_headers(); self.wfile.write(b"ok")
        else: self.send_response(404); self.send_header("Content-Length", "0"); self.end_headers()

BOOT = time.time()
if __name__ == "__main__":
    load_jwks(force=True)
    threading.Thread(target=ThreadingHTTPServer(("127.0.0.1", int(os.environ.get("PEP_DIAG_PORT", "8081"))), D).serve_forever, daemon=True).start()
    log("PEP demarre")
    ThreadingHTTPServer(("0.0.0.0", int(os.environ.get("PEP_PORT", "8080"))), H).serve_forever()
