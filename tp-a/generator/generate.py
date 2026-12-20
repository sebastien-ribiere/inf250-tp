#!/usr/bin/env python3
"""Generateur DETERMINISTE des 4 sources du TP A (societe fictive Nereide).

Bibliotheque standard uniquement. Seed fixe : deux executions produisent des
fichiers strictement identiques (octet pour octet).

Usage :
    python3 -I generator/generate.py --out student/data --truth instructor/ground_truth.json

Toutes les adresses IP sont des adresses de documentation (RFC 5737) :
    192.0.2.0/24     zone d'administration (bastion, scanner)
    198.51.100.0/24  reseau interne Nereide (sous-reseaux fictifs)
    203.0.113.0/24   "Internet" (clients, tiers inconnus)
Aucun secret reel : jetons, cles et identifiants sont fictifs.
"""
import argparse
import csv
import json
import os
import random
from datetime import datetime, timedelta, timezone

SEED = 20261209
DAY = datetime(2026, 12, 9, tzinfo=timezone.utc)
WINDOW_START = "2026-12-09T08:00:00Z"
WINDOW_END = "2026-12-09T12:00:00Z"

FIELDS = {
    "auth": ["event_id", "timestamp_utc", "identity", "identity_type", "auth_method",
             "credential_id", "source_ip", "user_agent", "mfa", "result",
             "failure_reason", "token_id"],
    "api_audit": ["event_id", "timestamp_utc", "request_id", "token_id", "identity",
                  "source_ip", "service", "action", "resource", "result",
                  "http_status", "change_ticket"],
    "data_access": ["event_id", "timestamp_utc", "request_id", "token_id", "identity",
                    "client_ip", "resource_type", "resource", "operation",
                    "http_status", "bytes_sent", "bytes_received", "log_note"],
    "network_flows": ["event_id", "timestamp_utc", "duration_s", "src_ip", "dst_ip",
                      "dst_port", "protocol", "action", "bytes_to_dst", "bytes_to_src"],
}
PREFIX = {"auth": "AUT", "api_audit": "API", "data_access": "DAT", "network_flows": "NET"}
FILES = {k: k + ".csv" for k in FIELDS}

# --- actifs fictifs -------------------------------------------------------
IP_BASTION = "192.0.2.10"
IP_SCANNER = "192.0.2.50"
IP_WEB = "198.51.100.10"
IP_BATCH = "198.51.100.70"
IP_REPORT = "198.51.100.90"
IP_STORAGE = "198.51.100.140"
IP_DB = "198.51.100.150"
IP_API = "198.51.100.200"
IP_ATTACKER = "203.0.113.77"

UA_BATCH = "nereide-batch/3.4"
UA_ATTACK = "python-requests/2.31.0"
CRED_BATCH = "ak-fict-batch-01"


def at(h, m=0, s=0):
    return DAY.replace(hour=h, minute=m, second=s)


def fmt(t):
    return t.strftime("%Y-%m-%dT%H:%M:%SZ")


class Collector:
    def __init__(self):
        self.rows = {k: [] for k in FIELDS}
        self.seq = 0
        self.keys = {}  # cle symbolique -> (source, index dans rows)

    def add(self, source, t, key=None, **kw):
        self.seq += 1
        row = {f: "" for f in FIELDS[source]}
        row["timestamp_utc"] = fmt(t)
        row.update({k: str(v) for k, v in kw.items()})
        self.rows[source].append((fmt(t), self.seq, key, row))

    def finalize(self):
        truth = {}
        for source, items in self.rows.items():
            items.sort(key=lambda x: (x[0], x[1]))
            out = []
            for i, (_, _, key, row) in enumerate(items, 1):
                row["event_id"] = "%s-%04d" % (PREFIX[source], i)
                if key:
                    truth.setdefault(key, []).append(row["event_id"])
                out.append(row)
            self.rows[source] = out
        return truth


def build():
    rng = random.Random(SEED)
    c = Collector()

    def tok():
        return "tok-%08x" % rng.getrandbits(32)

    def req():
        return "req-%06x" % rng.getrandbits(24)

    # ---------------- 1. activite legitime : traitement batch (toutes les 30 min)
    for i in range(8):
        base = at(8) + timedelta(minutes=30 * i, seconds=rng.randint(0, 20))
        t1 = tok()
        label = "%02d%02d" % (base.hour, base.minute)
        c.add("auth", base, key="legit_batch_auth", identity="svc-order-batch",
              identity_type="service", auth_method="access_key", credential_id=CRED_BATCH,
              source_ip=IP_BATCH, user_agent=UA_BATCH, mfa="n/a", result="success",
              token_id=t1)
        c.add("network_flows", base + timedelta(seconds=1), duration_s=rng.randint(1, 3),
              src_ip=IP_BATCH, dst_ip=IP_API, dst_port=443, protocol="tcp", action="allow",
              bytes_to_dst=rng.randint(2000, 4000), bytes_to_src=rng.randint(3000, 9000))
        c.add("api_audit", base + timedelta(seconds=2), request_id=req(), token_id=t1,
              identity="svc-order-batch", source_ip=IP_BATCH, service="config",
              action="GetConfig", resource="config/prod/batch/schedule", result="allowed",
              http_status=200)
        sizes = [rng.randint(120000, 900000), rng.randint(120000, 900000)]
        total_in = 0
        for n, (suffix, size) in enumerate(zip("ab", sizes)):
            c.add("data_access", base + timedelta(seconds=4 + n), request_id=req(),
                  token_id=t1, identity="svc-order-batch", client_ip=IP_BATCH,
                  resource_type="object",
                  resource="bkt-orders-synth/incoming/batch-%s-%s.json" % (label, suffix),
                  operation="read", http_status=200, bytes_sent=size, bytes_received=0)
            total_in += size
        c.add("data_access", base + timedelta(seconds=9), request_id=req(), token_id=t1,
              identity="svc-order-batch", client_ip=IP_BATCH, resource_type="object",
              resource="bkt-orders-synth/processed/batch-%s.json" % label,
              operation="write", http_status=200, bytes_sent=0,
              bytes_received=rng.randint(100000, 400000))
        c.add("network_flows", base + timedelta(seconds=4), duration_s=rng.randint(5, 9),
              src_ip=IP_BATCH, dst_ip=IP_STORAGE, dst_port=443, protocol="tcp",
              action="allow", bytes_to_dst=rng.randint(200000, 400000),
              bytes_to_src=int(total_in * 1.02))

    # ---------------- 2. activite legitime : frontal web (clients + base)
    web_tokens = {}
    for h in range(8, 12):
        web_tokens[h] = tok()
        c.add("auth", at(h, 0, rng.randint(1, 9)), identity="svc-web-frontend",
              identity_type="service", auth_method="workload_token",
              credential_id="wl-fict-web-01", source_ip=IP_WEB, user_agent="nereide-web/5.1",
              mfa="n/a", result="success", token_id=web_tokens[h])
        c.add("api_audit", at(h, 0, rng.randint(10, 20)), request_id=req(),
              token_id=web_tokens[h], identity="svc-web-frontend", source_ip=IP_WEB,
              service="config", action="GetConfig",
              resource="config/prod/orders/feature-flags", result="allowed", http_status=200)
    for _ in range(18):
        sec = rng.randint(60, 4 * 3600 - 60)
        t = at(8) + timedelta(seconds=sec)
        c.add("data_access", t, request_id=req(), token_id=web_tokens[t.hour],
              identity="svc-web-frontend", client_ip=IP_WEB, resource_type="db_table",
              resource="db-orders-prod/orders_status", operation="read", http_status=200,
              bytes_sent=rng.randint(2000, 40000), bytes_received=0)
    for _ in range(14):
        t = at(8) + timedelta(seconds=rng.randint(30, 4 * 3600 - 60))
        c.add("network_flows", t, duration_s=rng.randint(1, 40),
              src_ip="203.0.113.%d" % rng.randint(100, 220), dst_ip=IP_WEB, dst_port=443,
              protocol="tcp", action="allow", bytes_to_dst=rng.randint(1500, 9000),
              bytes_to_src=rng.randint(20000, 300000))
    for _ in range(10):
        t = at(8) + timedelta(seconds=rng.randint(30, 4 * 3600 - 60))
        c.add("network_flows", t, duration_s=rng.randint(1, 20), src_ip=IP_WEB,
              dst_ip=IP_DB, dst_port=5432, protocol="tcp", action="allow",
              bytes_to_dst=rng.randint(2000, 8000), bytes_to_src=rng.randint(3000, 45000))

    # ---------------- 3. activite legitime : exploitants (via bastion, MFA)
    # Anomalie benigne n.1 : 3 echecs de mot de passe puis succes MFA (a.martin)
    for t, reason in ((at(8, 10, 12), "bad_password"), (at(8, 10, 41), "bad_password"),
                      (at(8, 11, 20), "bad_password")):
        c.add("auth", t, key="benign_failed_logins", identity="a.martin",
              identity_type="human", auth_method="password_mfa", credential_id="-",
              source_ip=IP_BASTION, user_agent="console-web/12.0", mfa="no",
              result="failure", failure_reason=reason)
    tm = tok()
    c.add("auth", at(8, 12, 3), key="benign_login_ok", identity="a.martin",
          identity_type="human", auth_method="password_mfa", credential_id="-",
          source_ip=IP_BASTION, user_agent="console-web/12.0", mfa="yes",
          result="success", token_id=tm)
    tj = tok()
    c.add("auth", at(8, 41, 30), identity="j.leroy", identity_type="human",
          auth_method="password_mfa", credential_id="-", source_ip=IP_BASTION,
          user_agent="console-web/12.0", mfa="yes", result="success", token_id=tj)
    for t in (at(8, 12, 40), at(8, 20, 5), at(9, 5, 10), at(10, 31, 0)):
        c.add("network_flows", t, duration_s=rng.randint(60, 600), src_ip=IP_BASTION,
              dst_ip=IP_API, dst_port=443, protocol="tcp", action="allow",
              bytes_to_dst=rng.randint(8000, 30000), bytes_to_src=rng.randint(20000, 90000))

    def exp(tok_id, ident, t, service, action, resource, ticket="", key=None):
        c.add("api_audit", t, key=key, request_id=req(), token_id=tok_id, identity=ident,
              source_ip=IP_BASTION, service=service, action=action, resource=resource,
              result="allowed", http_status=200, change_ticket=ticket)

    exp(tm, "a.martin", at(8, 14, 2), "compute", "DescribeInstances", "vm-batch-01")
    exp(tm, "a.martin", at(8, 20, 11), "config", "ListConfigKeys", "config/prod/")
    exp(tm, "a.martin", at(8, 21, 3), "config", "GetConfig",
        "config/prod/orders/db-conn-ref", "CHG-2026-1209-03", key="legit_admin_config_read")
    exp(tm, "a.martin", at(9, 5, 14), "config", "PutConfig",
        "config/prod/orders/feature-flags", "CHG-2026-1209-03", key="legit_admin_config_write")
    exp(tm, "a.martin", at(9, 6, 40), "config", "GetConfig",
        "config/prod/orders/feature-flags", "CHG-2026-1209-03")
    exp(tj, "j.leroy", at(8, 45, 22), "compute", "DescribeInstances", "vm-web-01")
    exp(tj, "j.leroy", at(8, 50, 9), "storage", "ListObjects", "bkt-orders-synth/incoming/")
    exp(tj, "j.leroy", at(10, 31, 12), "storage", "ListBuckets", "*")

    # ---------------- 4. activite legitime : reporting quotidien sur le bucket clients
    tr = tok()
    c.add("auth", at(9, 14, 50), identity="svc-reporting", identity_type="service",
          auth_method="workload_token", credential_id="wl-fict-report-01",
          source_ip=IP_REPORT, user_agent="nereide-report/1.2", mfa="n/a",
          result="success", token_id=tr)
    rep_sizes = [rng.randint(9800000, 10900000), rng.randint(9800000, 10900000)]
    for n, sz in enumerate(rep_sizes):
        c.add("data_access", at(9, 15, 5 + 15 * n), key="legit_reporting_read",
              request_id=req(), token_id=tr, identity="svc-reporting", client_ip=IP_REPORT,
              resource_type="object",
              resource="bkt-customers-synth/export/customers-part-%03d.csv" % (n + 1),
              operation="read", http_status=200, bytes_sent=sz, bytes_received=0)
    c.add("network_flows", at(9, 15, 4), duration_s=34, src_ip=IP_REPORT, dst_ip=IP_STORAGE,
          dst_port=443, protocol="tcp", action="allow", bytes_to_dst=9000,
          bytes_to_src=int(sum(rep_sizes) * 1.02))

    # ---------------- 5. anomalie benigne n.2 : scan de vulnerabilites planifie (mercredi 09:00-09:30)
    scan = [(IP_WEB, 22, "deny"), (IP_WEB, 443, "allow"), (IP_BATCH, 22, "deny"),
            (IP_BATCH, 5432, "deny"), (IP_STORAGE, 443, "allow"), (IP_DB, 5432, "deny"),
            (IP_DB, 22, "deny"), (IP_API, 443, "allow"), (IP_REPORT, 22, "deny"),
            (IP_STORAGE, 22, "deny")]
    for n, (dst, port, act) in enumerate(scan):
        c.add("network_flows", at(9, 0, 20) + timedelta(seconds=45 * n + rng.randint(0, 9)),
              key="benign_scan", duration_s=rng.randint(1, 3), src_ip=IP_SCANNER, dst_ip=dst,
              dst_port=port, protocol="tcp", action=act, bytes_to_dst=rng.randint(60, 400),
              bytes_to_src=0 if act == "deny" else rng.randint(300, 2500))

    # ---------------- 6. INCIDENT : reutilisation hors contexte de la cle du traitement batch
    t_a = tok()  # premier jeton illegitime
    c.add("auth", at(9, 41, 48), key="inc_probe_fail", identity="svc-order-batch-dev",
          identity_type="service", auth_method="access_key", credential_id="ak-fict-batch-dev",
          source_ip=IP_ATTACKER, user_agent=UA_ATTACK, mfa="n/a", result="failure",
          failure_reason="unknown_identity")
    c.add("auth", at(9, 42, 10), key="inc_auth_ok", identity="svc-order-batch",
          identity_type="service", auth_method="access_key", credential_id=CRED_BATCH,
          source_ip=IP_ATTACKER, user_agent=UA_ATTACK, mfa="n/a", result="success",
          token_id=t_a)

    def atk(tok_id, t, service, action, resource, result="allowed", status=200, key=None):
        c.add("api_audit", t, key=key, request_id=req(), token_id=tok_id,
              identity="svc-order-batch", source_ip=IP_ATTACKER, service=service,
              action=action, resource=resource, result=result, http_status=status)

    atk(t_a, at(9, 42, 31), "config", "ListConfigKeys", "config/prod/", key="inc_enum_config")
    atk(t_a, at(9, 43, 5), "config", "GetConfig", "config/prod/orders/db-conn-ref",
        key="inc_cfg_read_out_of_scope")
    atk(t_a, at(9, 43, 22), "config", "GetConfig", "config/prod/payments/api-token-ref",
        key="inc_cfg_read_out_of_scope")
    atk(t_a, at(9, 43, 41), "config", "GetConfig", "config/prod/batch/schedule",
        key="inc_cfg_read_in_scope")
    atk(t_a, at(9, 44, 10), "storage", "ListBuckets", "*", key="inc_enum_storage")
    atk(t_a, at(9, 44, 36), "storage", "ListObjects", "bkt-customers-synth/export/",
        key="inc_enum_storage")
    atk(t_a, at(9, 45, 2), "storage", "ListObjects", "bkt-orders-synth/archive/",
        key="inc_enum_storage")
    atk(t_a, at(9, 46, 15), "iam", "ListIdentities", "*", "denied", 403, key="inc_denied")
    atk(t_a, at(9, 47, 2), "iam", "CreateAccessKey", "identity/svc-order-batch", "denied", 403,
        key="inc_denied")
    atk(t_a, at(9, 47, 40), "iam", "AttachPolicy", "identity/svc-order-batch", "denied", 403,
        key="inc_denied")
    atk(t_a, at(10, 17, 30), "storage", "ListObjects", "bkt-exports-tmp/", key="inc_late_enum")

    # flux plan de controle de l'attaquant
    for t, dur, up, down in ((at(9, 41, 47), 2, 1400, 900), (at(9, 42, 8), 3, 1800, 2500),
                             (at(9, 42, 30), 330, 21000, 64000), (at(10, 17, 20), 25, 3000, 9000),
                             (at(11, 18, 50), 40, 6500, 21000)):
        c.add("network_flows", t, key="inc_flow_api", duration_s=dur, src_ip=IP_ATTACKER,
              dst_ip=IP_API, dst_port=443, protocol="tcp", action="allow",
              bytes_to_dst=up, bytes_to_src=down)

    # donnees : phase 1 (journalisee) 09:50-10:00 - bucket clients, parts 001..010
    sizes1 = [rng.randint(9500000, 10900000) for _ in range(10)]
    t_ev = []
    for n, sz in enumerate(sizes1):
        t = at(9, 50, 10) + timedelta(seconds=58 * n + rng.randint(0, 6))
        t_ev.append(t)
        c.add("data_access", t, key="inc_data_phase1", request_id=req(), token_id=t_a,
              identity="svc-order-batch", client_ip=IP_ATTACKER, resource_type="object",
              resource="bkt-customers-synth/export/customers-part-%03d.csv" % (n + 1),
              operation="read", http_status=200, bytes_sent=sz, bytes_received=0)
    for lo, hi in ((0, 3), (3, 6), (6, 8), (8, 10)):
        c.add("network_flows", t_ev[lo] - timedelta(seconds=1), key="inc_flow_phase1",
              duration_s=int((t_ev[hi - 1] - t_ev[lo]).total_seconds()) + 8,
              src_ip=IP_ATTACKER, dst_ip=IP_STORAGE, dst_port=443, protocol="tcp",
              action="allow", bytes_to_dst=3000 * (hi - lo),
              bytes_to_src=int(sum(sizes1[lo:hi]) * 1.02))

    # phase 2 : trou de journalisation 10:01:00 - 10:09:00 (flux presents, evenements absents)
    c.add("data_access", at(10, 9, 5), key="inc_log_gap", identity="-", client_ip="-",
          resource_type="-", resource="-", operation="LOG_GAP", http_status="",
          bytes_sent=0, bytes_received=0,
          log_note="delivery_gap start=2026-12-09T10:01:00Z end=2026-12-09T10:09:00Z events_not_recorded")
    for t, dur, down in ((at(10, 1, 20), 170, 81400000), (at(10, 4, 10), 190, 92700000),
                         (at(10, 6, 50), 140, 71300000)):
        c.add("network_flows", t, key="inc_flow_gap", duration_s=dur, src_ip=IP_ATTACKER,
              dst_ip=IP_STORAGE, dst_port=443, protocol="tcp", action="allow",
              bytes_to_dst=rng.randint(9000, 14000), bytes_to_src=down)

    # phase 3 (journalisee) : 10:10-10:16 - bucket clients parts 011..014 puis archive commandes
    items3 = [("bkt-customers-synth/export/customers-part-%03d.csv" % n, rng.randint(9500000, 10900000))
              for n in range(11, 15)]
    items3 += [("bkt-orders-synth/archive/2026-q3-part-%02d.json" % n, rng.randint(4200000, 5800000))
               for n in range(1, 5)]
    t_ev3 = []
    for n, (res, sz) in enumerate(items3):
        t = at(10, 10, 15) + timedelta(seconds=43 * n + rng.randint(0, 5))
        t_ev3.append(t)
        c.add("data_access", t, key="inc_data_phase3", request_id=req(), token_id=t_a,
              identity="svc-order-batch", client_ip=IP_ATTACKER, resource_type="object",
              resource=res, operation="read", http_status=200, bytes_sent=sz,
              bytes_received=0)
    for lo, hi in ((0, 4), (4, 8)):
        c.add("network_flows", t_ev3[lo] - timedelta(seconds=1), key="inc_flow_phase3",
              duration_s=int((t_ev3[hi - 1] - t_ev3[lo]).total_seconds()) + 8,
              src_ip=IP_ATTACKER, dst_ip=IP_STORAGE, dst_port=443, protocol="tcp",
              action="allow", bytes_to_dst=3000 * (hi - lo),
              bytes_to_src=int(sum(s for _, s in items3[lo:hi]) * 1.02))

    # retour de l'acteur a 11:18 : nouveau jeton, meme cle, la cle n'a pas ete revoquee
    t_b = tok()
    c.add("auth", at(11, 18, 55), key="inc_auth_return", identity="svc-order-batch",
          identity_type="service", auth_method="access_key", credential_id=CRED_BATCH,
          source_ip=IP_ATTACKER, user_agent=UA_ATTACK, mfa="n/a", result="success",
          token_id=t_b)
    atk(t_b, at(11, 19, 20), "storage", "ListObjects", "bkt-customers-synth/export/",
        key="inc_return_api")
    atk(t_b, at(11, 20, 4), "config", "GetConfig", "config/prod/payments/api-token-ref",
        key="inc_return_api")

    truth = c.finalize()
    meta = {"attacker_ip": IP_ATTACKER, "attacker_tokens": [t_a, t_b], "credential_id": CRED_BATCH}
    return c, truth, meta


def write_csv(path, source, rows):
    with open(path, "w", newline="", encoding="utf-8") as fh:
        w = csv.DictWriter(fh, fieldnames=FIELDS[source], lineterminator="\n")
        w.writeheader()
        for row in rows:
            w.writerow(row)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True, help="repertoire de sortie des 4 CSV")
    ap.add_argument("--truth", help="chemin du fichier de verite terrain (instructor/)")
    args = ap.parse_args()
    c, truth, meta = build()
    os.makedirs(args.out, exist_ok=True)
    for source, rows in c.rows.items():
        write_csv(os.path.join(args.out, FILES[source]), source, rows)
    if args.truth:
        os.makedirs(os.path.dirname(os.path.abspath(args.truth)), exist_ok=True)
        doc = {"seed": SEED, "window": [WINDOW_START, WINDOW_END], "meta": meta,
               "counts": {k: len(v) for k, v in c.rows.items()},
               "key_events": truth}
        with open(args.truth, "w", encoding="utf-8", newline="\n") as fh:
            json.dump(doc, fh, indent=2, sort_keys=True, ensure_ascii=False)
            fh.write("\n")


if __name__ == "__main__":
    main()
