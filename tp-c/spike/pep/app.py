#!/usr/bin/env python3
"""Backend "commandes" avec PEP integre (SPIKE TP C, SIMULE : JWT HS256 de test, pas Keycloak).
Flux : 1) authentification (JWT signe + exp) -> 401 ; 2) appel PDP (Kyverno Authz Server, HTTP)
avec des en-tetes construits PAR LE PEP (jamais ceux du client) ; 3) 200 du PDP => execution,
403 => 403, toute autre reponse / erreur / timeout => 503 (FAIL CLOSED)."""
import base64, hashlib, hmac, json, os, time, http.client
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse

SECRET = os.environ["JWT_SECRET"].encode()
PDP_HOST, PDP_PORT = os.environ.get("PDP_HOST", "kyverno-authz-server.kyverno"), int(os.environ.get("PDP_PORT", "9081"))
PDP_TIMEOUT = float(os.environ.get("PDP_TIMEOUT", "2"))
ORDERS = {"1": {"id": "1", "item": "epee"}, "2": {"id": "2", "item": "bouclier"}}

def b64d(s): return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))

def verify_jwt(tok):
    try:
        h, p, s = tok.split(".")
        hdr = json.loads(b64d(h))
        if hdr.get("alg") != "HS256": return None          # refuse alg=none & co
        exp_sig = hmac.new(SECRET, f"{h}.{p}".encode(), hashlib.sha256).digest()
        if not hmac.compare_digest(exp_sig, b64d(s)): return None
        claims = json.loads(b64d(p))
        if float(claims.get("exp", 0)) < time.time(): return None
        return claims
    except Exception:
        return None

def ask_pdp(method, path, subject, roles):
    """Retourne 'allow' | 'deny' | 'error'. Tout ce qui n'est pas un 200 explicite n'autorise rien."""
    try:
        # Mode "nestedRequest" du Kyverno Authz Server : POST / avec, en corps, la requete HTTP brute a evaluer.
        raw = (f"{method} {path} HTTP/1.1\r\nHost: orders.backend\r\nx-authz-subject: {subject}\r\n"
               f"x-authz-roles: {','.join(roles)}\r\n\r\n").encode()
        c = http.client.HTTPConnection(PDP_HOST, PDP_PORT, timeout=PDP_TIMEOUT)
        c.request("POST", "/", body=raw, headers={"Content-Type": "application/http"})
        r = c.getresponse(); r.read(); c.close()
        return "allow" if r.status == 200 else ("deny" if r.status == 403 else "error")
    except Exception:
        return "error"

class H(BaseHTTPRequestHandler):
    def log_message(self, f, *a): print("ACCESS", self.address_string(), f % a, flush=True)
    def reply(self, code, obj):
        b = json.dumps(obj).encode(); self.send_response(code)
        self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def handle_any(self):
        path = urlparse(self.path).path
        if path == "/healthz": return self.reply(200, {"ok": True})
        auth = self.headers.get("Authorization", "")
        claims = verify_jwt(auth[7:]) if auth.startswith("Bearer ") else None
        if not claims: return self.reply(401, {"error": "authentification requise ou jeton invalide"})
        # Identite = UNIQUEMENT les claims verifies ; x-authz-* / x-user / x-role envoyes par le client sont ignores.
        subject, roles = str(claims.get("sub", "")), [str(r) for r in claims.get("roles", [])]
        d = ask_pdp(self.command, path, subject, roles)
        print(f"PDP method={self.command} path={path} sub={subject} roles={roles} decision={d}", flush=True)
        if d == "error": return self.reply(503, {"error": "PDP indisponible : refus (fail closed)"})
        if d == "deny":  return self.reply(403, {"error": "action non autorisee"})
        # --- action protegee, atteinte seulement apres un 200 explicite du PDP ---
        parts = path.strip("/").split("/")
        if parts[0] != "orders": return self.reply(404, {"error": "inconnu"})
        if self.command == "GET" and len(parts) == 2:
            o = ORDERS.get(parts[1]); return self.reply(200 if o else 404, o or {"error": "absent"})
        if self.command == "DELETE" and len(parts) == 2:
            existed = ORDERS.pop(parts[1], None) is not None
            print(f"PROTECTED_ACTION_EXECUTED DELETE order={parts[1]} by={subject}", flush=True)
            return self.reply(200 if existed else 404, {"deleted": parts[1]})
        print(f"PROTECTED_ACTION_EXECUTED {self.command} {path} by={subject}", flush=True)
        return self.reply(200, {"done": True})
    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = handle_any

ThreadingHTTPServer(("0.0.0.0", 8080), H).serve_forever()
