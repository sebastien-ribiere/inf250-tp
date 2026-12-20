#!/usr/bin/env python3
"""Client de test (execute DANS le cluster, pod 'client') : obtient un access token Keycloak pour un utilisateur METIER
(grant password ; aucun compte administrateur), puis appelle le backend. Sortie : une ligne JSON.
usage : probe.py METHOD PATH [--user U --password P] [--client C] [--tamper payload|signature|alg-none]
                 [--wait SECONDES] [--header 'K: V']... [--token-only] [--timeout S]
                 [--burst SECONDES --interval S]   (sondes denses avec UN jeton ; sortie : comptes par statut + transitions)"""
import argparse, base64, json, sys, time, http.client, urllib.parse, urllib.request
IDP = "http://keycloak.nereide-idp.svc.cluster.local:8080/realms/nereide/protocol/openid-connect/token"
BACKEND = ("backend.nereide-app.svc.cluster.local", 8080)
def b64d(s): return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))
def b64e(b): return base64.urlsafe_b64encode(b).rstrip(b"=").decode()
ap = argparse.ArgumentParser(); ap.add_argument("method"); ap.add_argument("path")
ap.add_argument("--user"); ap.add_argument("--password"); ap.add_argument("--client", default="nereide-web")
ap.add_argument("--tamper"); ap.add_argument("--wait", type=float, default=0); ap.add_argument("--header", action="append", default=[])
ap.add_argument("--token-only", action="store_true"); ap.add_argument("--burst", type=float, default=0); ap.add_argument("--interval", type=float, default=0.02); ap.add_argument("--timeout", type=float, default=15)
a = ap.parse_args(); out = {"method": a.method, "path": a.path, "user": a.user or "(anonyme)"}
tok = None
if a.user:
    try:
        data = urllib.parse.urlencode({"grant_type": "password", "client_id": a.client, "username": a.user, "password": a.password}).encode()
        tok = json.loads(urllib.request.urlopen(urllib.request.Request(IDP, data=data), timeout=10).read())["access_token"]
    except Exception as e:
        print(json.dumps({**out, "status": 0, "error": "token_non_obtenu", "detail": str(e)[:120]})); sys.exit(0)
    h, p, s = tok.split(".")
    if a.tamper == "payload":
        c = json.loads(b64d(p)); c["realm_access"] = {"roles": ["reader", "manager"]}; c["preferred_username"] = "marc.gestionnaire"; p = b64e(json.dumps(c).encode()); tok = f"{h}.{p}.{s}"
    elif a.tamper == "signature": tok = f"{h}.{p}.{b64e(bytes(256))}"
    elif a.tamper == "alg-none":
        hh = b64e(json.dumps({"alg": "none", "typ": "JWT"}).encode()); tok = f"{hh}.{p}."
    if a.token_only: print(tok); sys.exit(0)
    if a.wait: time.sleep(a.wait)
hdrs = {}
for kv in a.header: k, v = kv.split(":", 1); hdrs[k.strip()] = v.strip()
if tok: hdrs["Authorization"] = "Bearer " + tok
if a.burst:
    counts, trans, last, n, t0 = {}, [], None, 0, time.time()
    while time.time() - t0 < a.burst:
        try:
            c = http.client.HTTPConnection(*BACKEND, timeout=a.timeout); c.request(a.method, a.path, headers=hdrs); r = c.getresponse(); r.read(); st = str(r.status); c.close()
        except Exception as e: st = type(e).__name__
        counts[st] = counts.get(st, 0) + 1; n += 1
        if st != last: trans.append([round(time.time() - t0, 2), st]); last = st
        time.sleep(a.interval)
    print(json.dumps({**out, "burst_seconds": a.burst, "n": n, "counts": counts, "transitions": trans[:60]})); sys.exit(0)
t0 = time.time()
try:
    c = http.client.HTTPConnection(*BACKEND, timeout=a.timeout); c.request(a.method, a.path, headers=hdrs); r = c.getresponse(); body = r.read().decode()
    out.update(status=r.status, why=r.getheader("X-Pep-Why", ""), body=body[:300])
except Exception as e: out.update(status=0, error=type(e).__name__)
out["elapsed_ms"] = int((time.time() - t0) * 1000); print(json.dumps(out, ensure_ascii=False))
