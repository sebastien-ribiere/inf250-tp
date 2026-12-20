#!/usr/bin/env python3
"""JWT HS256 de TEST (simule). usage: mkjwt.py SECRET SUB ROLES(csv) TTL_SECONDS"""
import base64, hashlib, hmac, json, sys, time
def b(x): return base64.urlsafe_b64encode(x).rstrip(b"=").decode()
secret, sub, roles, ttl = sys.argv[1].encode(), sys.argv[2], [r for r in sys.argv[3].split(",") if r], int(sys.argv[4])
h = b(json.dumps({"alg": "HS256", "typ": "JWT"}).encode())
p = b(json.dumps({"sub": sub, "roles": roles, "iat": int(time.time()), "exp": int(time.time()) + ttl}).encode())
print(f"{h}.{p}.{b(hmac.new(secret, f'{h}.{p}'.encode(), hashlib.sha256).digest())}")
