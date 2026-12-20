#!/usr/bin/env python3
"""Tests SIMULES (aucun cluster, aucun Keycloak, aucun OPA reels) : le vrai code app/pep.py est lance contre un FAUX IdP (JWKS, cle RSA
generee par openssl) et un FAUX OPA aux reponses controlees. Ils prouvent la LOGIQUE du PEP (decodage strict, 401/403/503, aucune execution
sans `{"result": true}` explicite, en-tetes clients ignores). Ils ne remplacent PAS la recette reelle sur cluster. Python 3 + openssl requis."""
import base64, hashlib, json, os, subprocess, sys, tempfile, threading, time, http.client
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
HERE = os.path.dirname(os.path.abspath(__file__)); PEP = os.path.join(HERE, "..", "..", "app", "pep.py")
def b64(b): return base64.urlsafe_b64encode(b).rstrip(b"=").decode()
tmp = tempfile.mkdtemp(); key = os.path.join(tmp, "k.pem")
def sh(*a, inp=None): return subprocess.run(a, input=inp, capture_output=True, check=True).stdout
sh("openssl", "genrsa", "-out", key, "2048")
mod = sh("openssl", "rsa", "-in", key, "-noout", "-modulus").decode().strip().split("=")[1]
N = bytes.fromhex(mod); E = (65537).to_bytes(3, "big"); ISS = "http://idp.test/realms/nereide"; AUD = "nereide-api"
def sign(si): return sh("openssl", "dgst", "-sha256", "-sign", key, inp=si)
def token(sub="lea.lecteur", roles=("reader",), exp=None, aud=AUD, iss=ISS, kid="k1", alg="RS256", tamper=None):
    h = b64(json.dumps({"alg": alg, "kid": kid, "typ": "JWT"}).encode())
    c = {"iss": iss, "aud": aud, "exp": exp if exp is not None else time.time() + 300, "preferred_username": sub, "realm_access": {"roles": list(roles)}}
    p = b64(json.dumps(c).encode()); sig = sign(f"{h}.{p}".encode()) if alg == "RS256" else b""
    if tamper == "payload": c["realm_access"] = {"roles": ["manager"]}; p = b64(json.dumps(c).encode())
    return f"{h}.{p}.{b64(sig)}"
class IdP(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        b = json.dumps({"keys": [{"kty": "RSA", "kid": "k1", "use": "sig", "alg": "RS256", "n": b64(N), "e": b64(E)}]}).encode()
        self.send_response(200); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
OPA = {"mode": "true", "seen": []}
class Opa(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0)); OPA["seen"].append(json.loads(self.rfile.read(n))["input"]); m = OPA["mode"]
        if m == "slow": time.sleep(5)
        code, body = 200, {"true": b'{"result": true}', "false": b'{"result": false}', "undefined": b"{}", "empty": b"", "string": b'{"result": "true"}',
                           "extra": b'{"result": true, "decision_id": "x"}', "null": b'{"result": null}', "garbage": b"<html>", "list": b"[true]"}.get(m, b'{"result": true}')
        if m == "500": code, body = 500, b'{"code":"internal_error"}'
        if m == "slow": body = b'{"result": true}'
        self.send_response(code); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
def serve(port, h): s = ThreadingHTTPServer(("127.0.0.1", port), h); threading.Thread(target=s.serve_forever, daemon=True).start(); return s
idp = serve(18901, IdP); opa = serve(18902, Opa)
env = dict(os.environ, OIDC_ISSUER=ISS, OIDC_AUDIENCE=AUD, OIDC_JWKS_URL="http://127.0.0.1:18901/jwks", PDP_HOST="127.0.0.1", PDP_PORT="18902", PDP_TIMEOUT="2", PEP_PORT="18903", PEP_DIAG_PORT="18904")
pep = subprocess.Popen([sys.executable, "-I", PEP], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
def call(m, path, tok=None, hdr=None):
    c = http.client.HTTPConnection("127.0.0.1", 18903, timeout=10); h = dict(hdr or {})
    if tok: h["Authorization"] = "Bearer " + tok
    t = time.time(); c.request(m, path, headers=h); r = c.getresponse(); r.read(); return r.status, int((time.time() - t) * 1000)
def state(): c = http.client.HTTPConnection("127.0.0.1", 18904, timeout=5); c.request("GET", "/"); return json.loads(c.getresponse().read())
for _ in range(50):
    try: call("GET", "/health"); break
    except Exception: time.sleep(0.2)
fails = []; n = 0
def check(name, got, want):
    global n; n += 1; ok = (got == want); print(("PASS" if ok else "FAIL"), name, "| attendu", want, "obtenu", got)
    if not ok: fails.append(name)
try:
    for mode, want in (("true", 200), ("false", 403), ("undefined", 503), ("empty", 503), ("string", 503), ("extra", 503), ("null", 503), ("garbage", 503), ("list", 503), ("500", 503)):
        OPA["mode"] = mode; before = len(state()["orders"]); pa0 = len(state()["protected_actions"]); st, _ = call("DELETE", "/orders/NRD-1001", token("marc.gestionnaire", ("reader", "manager")))
        check(f"OPA repond '{mode}' : DELETE", st, want)
        if want != 200: check(f"OPA '{mode}' : aucune action executee", (len(state()["orders"]), len(state()["protected_actions"])), (before, pa0))
        else: check("OPA 'true' : action executee", len(state()["protected_actions"]), pa0 + 1)
    OPA["mode"] = "slow"; st, ms = call("GET", "/orders", token()); check("OPA lent (>2 s) : 503", st, 503); check("duree reelle du timeout PEP entre 1,8 et 4,5 s", 1800 <= ms <= 4500, True); print("   duree mesuree:", ms, "ms")
    OPA["mode"] = "true"
    for name, tok in (("signature falsifiee (payload modifie)", token(tamper="payload")), ("expire", token(exp=time.time() - 5)), ("mauvaise audience", token(aud="autre")),
                      ("mauvais issuer", token(iss="http://evil/realms/x")), ("kid inconnu", token(kid="zzz")), ("alg none", token(alg="none")), ("jeton illisible", "abc.def.ghi")):
        st, _ = call("GET", "/orders", tok); check(f"jeton {name} => 401", st, 401)
    check("anonyme => 401", call("GET", "/orders")[0], 401)
    OPA["seen"].clear(); st, _ = call("DELETE", "/orders/NRD-1002", token("lea.lecteur", ("reader",)), {"X-Roles": "manager", "X-User": "marc.gestionnaire", "X-Authz-Roles": "manager", "X-Authz-Subject": "marc.gestionnaire"})
    seen = OPA["seen"][-1]; check("en-tetes d'identite client : entree PDP issue du jeton seul", (seen["subject"], seen["roles"]), ("lea.lecteur", ["reader"]))
    OPA["mode"] = "false"; check("en-tetes forges + decision deny => 403", call("DELETE", "/orders/NRD-1002", token("lea.lecteur", ("reader",)), {"X-Roles": "manager"})[0], 403)
    OPA["mode"] = "true"; check("identite non conforme (injection CRLF dans le nom) => 401", call("GET", "/orders", token(sub="a b\r\nx: y"))[0], 401)
    idp.shutdown(); idp.server_close()   # IdP indisponible : cle deja en cache => toujours valide ; jeton kid inconnu => refus
    check("IdP arrete, cle en cache : jeton valide accepte", call("GET", "/orders", token())[0], 200)
    check("IdP arrete, kid inconnu : refus (503 ou 401, jamais 200)", call("GET", "/orders", token(kid="nouveau"))[0] in (401, 503), True)
    opa.shutdown(); opa.server_close()
    check("PDP arrete : 503", call("DELETE", "/orders/NRD-1003", token("marc.gestionnaire", ("reader", "manager")))[0], 503)
finally:
    pep.terminate()
print(f"\n{n - len(fails)}/{n} PASS (SIMULE : doubles, hors cluster)"); sys.exit(1 if fails else 0)
