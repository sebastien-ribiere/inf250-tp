#!/usr/bin/env python3
"""Verification du lot TP A (a lancer avec : python3 -I tools/verify.py).

Controles :
  1. determinisme (deux generations -> memes sha256, identiques aux fichiers livres)
  2. volume total 120-250 evenements
  3. 4 sources presentes, en-tetes conformes au dictionnaire, horodatages UTC dans la fenetre
  4. evenements cles correlables (jeton, IP, flux) et references par ID dans le corrige
  5. aucun corrige dans student/ (fichiers, mots, identifiants cles, IP/jetons de l'acteur)
  6. archive etudiante reproductible, sans instructor/ ni generator/
  7. adresses IP : uniquement plages de documentation (tous fichiers texte du depot)
  8. aucune dependance externe (imports = bibliotheque standard)
  9. sha256 de la distribution presents dans le README formateur
Code de sortie 0 si tout est OK.
"""
import ast
import csv
import hashlib
import ipaddress
import json
import os
import re
import subprocess
import sys
import tempfile
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GEN = os.path.join(ROOT, "generator", "generate.py")
BUILD = os.path.join(ROOT, "tools", "build_student_archive.py")
DATA = os.path.join(ROOT, "student", "data")
TRUTH = os.path.join(ROOT, "instructor", "ground_truth.json")
CORRIGE = os.path.join(ROOT, "instructor", "CORRIGE.md")
README = os.path.join(ROOT, "instructor", "README_FORMATEUR.md")
DICT = os.path.join(ROOT, "student", "DICTIONNAIRE_CHAMPS.md")
SOURCES = ["auth", "api_audit", "data_access", "network_flows"]
ID_RE = re.compile(r"\b(AUT|API|DAT|NET)-(\d{4})\b")
TS_RE = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$")
DOC_NETS = [ipaddress.ip_network(n) for n in ("192.0.2.0/24", "198.51.100.0/24", "203.0.113.0/24")]

results = []


def check(name, ok, detail=""):
    results.append((name, bool(ok), detail))
    print("[%s] %s%s" % ("OK " if ok else "KO ", name, (" - " + detail) if detail else ""))
    return ok


def sha(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        h.update(fh.read())
    return h.hexdigest()


def read(path):
    with open(path, encoding="utf-8") as fh:
        return fh.read()


def text_files(base, skip=(".git", "dist", "__pycache__")):
    for dp, dn, fn in os.walk(base):
        dn[:] = sorted(d for d in dn if d not in skip)
        for f in sorted(fn):
            if f.endswith((".md", ".csv", ".json", ".py", ".txt", ".gitignore")) or f.startswith("."):
                yield os.path.join(dp, f)


LABEL_RE = re.compile(r"corrig|solution|attaquant|attacker|malicious|malveill|incident|benign|b[ée]nin|"
                      r"exfil|compromis|suspect|\bioc\b|ground_truth|instructor|\binc_|\blegit_|\bbenign_|"
                      r"\blabel\b|\banswer\b|r[ée]ponse", re.I)


def data_label_leaks(files, expected_headers):
    """Annotations/etiquettes de reponse dans les CSV de donnees : colonnes en trop,
    lignes mal formees, ou mots d'etiquette dans n'importe quelle cellule."""
    out = []
    for name, path in files.items():
        with open(path, newline="", encoding="utf-8") as fh:
            rows = list(csv.reader(fh))
        if rows[0] != expected_headers[name]:
            out.append("%s : en-tetes inattendus" % name)
        for n, row in enumerate(rows[1:], 2):
            if len(row) != len(rows[0]):
                out.append("%s:%d colonnes inattendues" % (name, n))
            for cell in row:
                if LABEL_RE.search(cell):
                    out.append("%s:%d etiquette '%s'" % (name, n, cell[:40]))
    return out


def generate(outdir):
    truth = os.path.join(outdir, "ground_truth.json")
    subprocess.run([sys.executable, "-I", GEN, "--out", os.path.join(outdir, "data"),
                    "--truth", truth], check=True)
    files = {s: os.path.join(outdir, "data", s + ".csv") for s in SOURCES}
    files["truth"] = truth
    return files


def load(path):
    with open(path, newline="", encoding="utf-8") as fh:
        return list(csv.DictReader(fh))


def main():
    # ---- 1. determinisme
    with tempfile.TemporaryDirectory() as t1, tempfile.TemporaryDirectory() as t2:
        a, b = generate(t1), generate(t2)
        h1 = {k: sha(v) for k, v in a.items()}
        h2 = {k: sha(v) for k, v in b.items()}
        check("determinisme : deux generations identiques", h1 == h2)
        shipped = {s: sha(os.path.join(DATA, s + ".csv")) for s in SOURCES}
        shipped["truth"] = sha(TRUTH)
        check("fichiers livres = generation courante", shipped == h1)
        for k in SOURCES + ["truth"]:
            print("      sha256 %-14s %s" % (k, h1[k]))

    data = {s: load(os.path.join(DATA, s + ".csv")) for s in SOURCES}
    truth = json.loads(read(TRUTH))
    keys = truth["key_events"]
    meta = truth["meta"]

    # ---- 2. volume
    total = sum(len(v) for v in data.values())
    check("volume 120-250 evenements", 120 <= total <= 250,
          "%d (%s)" % (total, ", ".join("%s=%d" % (s, len(data[s])) for s in SOURCES)))

    # ---- 3. sources, en-tetes, horodatages
    dico = read(DICT)
    missing = []
    for s in SOURCES:
        with open(os.path.join(DATA, s + ".csv"), newline="", encoding="utf-8") as fh:
            header = next(csv.reader(fh))
        for f in header:
            if "`%s`" % f not in dico:
                missing.append("%s.%s" % (s, f))
    check("4 sources presentes et champs documentes", all(data[s] for s in SOURCES) and not missing,
          ",".join(missing))
    w0, w1 = truth["window"]
    bad_ts, unsorted_, bad_ids = [], [], []
    seen = set()
    prefix = {"auth": "AUT", "api_audit": "API", "data_access": "DAT", "network_flows": "NET"}
    for s in SOURCES:
        last = ""
        for r in data[s]:
            ts = r["timestamp_utc"]
            if not TS_RE.match(ts) or not (w0 <= ts < w1):
                bad_ts.append(r["event_id"])
            if ts < last:
                unsorted_.append(r["event_id"])
            last = ts
            if not r["event_id"].startswith(prefix[s] + "-") or r["event_id"] in seen:
                bad_ids.append(r["event_id"])
            seen.add(r["event_id"])
    check("horodatages UTC (Z) dans la fenetre, fichiers tries", not bad_ts and not unsorted_,
          "fenetre %s -> %s" % (w0, w1))
    check("identifiants d'evenements uniques et prefixes", not bad_ids)
    by_id = {r["event_id"]: r for s in SOURCES for r in data[s]}

    # ---- 4. correlation et references
    atk_ip, toks = meta["attacker_ip"], meta["attacker_tokens"]
    auth_ok = [r for r in data["auth"] if r["token_id"] in toks and r["result"] == "success"]
    api_atk = [r for r in data["api_audit"] if r["token_id"] in toks]
    dat_atk = [r for r in data["data_access"] if r["token_id"] in toks]
    net_atk = [r for r in data["network_flows"] if r["src_ip"] == atk_ip]
    check("incident correlable : jeton dans auth+api+data, IP dans flux",
          len(auth_ok) == 2 and api_atk and dat_atk and net_atk,
          "auth=%d api=%d data=%d flux=%d" % (len(auth_ok), len(api_atk), len(dat_atk), len(net_atk)))
    check("meme IP source dans auth, api, data pour les jetons de l'acteur",
          all(r["source_ip"] == atk_ip for r in auth_ok + api_atk) and
          all(r["client_ip"] == atk_ip for r in dat_atk))
    legit_ips = {r["source_ip"] for r in data["auth"]
                 if r["identity"] == "svc-order-batch" and r["token_id"] not in toks}
    check("la meme identite a une origine legitime distincte", legit_ips == {"198.51.100.70"},
          str(sorted(legit_ips)))
    check("evenements IAM de l'acteur refuses", all(by_id[i]["result"] == "denied" for i in keys["inc_denied"]))
    gap = by_id[keys["inc_log_gap"][0]]
    g0, g1 = "2026-12-09T10:01:00Z", "2026-12-09T10:09:00Z"
    in_gap_data = [r for r in data["data_access"] if r["client_ip"] == atk_ip and g0 <= r["timestamp_utc"] < g1]
    gap_flow = sum(int(by_id[i]["bytes_to_src"]) for i in keys["inc_flow_gap"])
    logged = sum(int(r["bytes_sent"]) for r in dat_atk)
    flows_total = sum(int(r["bytes_to_src"]) for r in net_atk if r["dst_ip"] == "198.51.100.140")
    check("ambiguite : trou de journalisation, flux sans evenement de donnees",
          gap["operation"] == "LOG_GAP" and not in_gap_data and gap_flow > 100_000_000
          and flows_total > logged,
          "journalise=%d o, flux=%d o, flux dans le trou=%d o" % (logged, flows_total, gap_flow))
    scan_ids = keys["benign_scan"]
    check("anomalies benignes presentes (scan planifie, echecs de connexion)",
          len(scan_ids) >= 5 and all(by_id[i]["src_ip"] == "192.0.2.50" for i in scan_ids)
          and len(keys["benign_failed_logins"]) >= 3)
    check("activite legitime presente (batch recurrent, web, exploitants, reporting)",
          len(keys["legit_batch_auth"]) == 8 and keys["legit_reporting_read"] and keys["legit_admin_config_write"])
    corr = read(CORRIGE)
    all_key_ids = sorted({i for v in keys.values() for i in v})
    not_in_corr = [i for i in all_key_ids if i not in corr]
    check("evenements cles references par ID dans le corrige", not not_in_corr,
          "%d IDs cles ; manquants : %s" % (len(all_key_ids), ",".join(not_in_corr)))
    unknown = sorted({m.group(0) for m in ID_RE.finditer(corr)} - set(by_id))
    check("tout ID cite dans le corrige existe dans les donnees", not unknown, ",".join(unknown))
    grille = read(os.path.join(ROOT, "instructor", "GRILLE_EVALUATION.md"))
    unknown_g = sorted({m.group(0) for m in ID_RE.finditer(grille)} - set(by_id))
    check("IDs cites dans la grille existent", not unknown_g, ",".join(unknown_g))
    low = corr.lower()
    needed = ["autorisé techniquement", "légitime", "exfiltration avérée", "bénign", "confinement",
              "conservation des preuves", "détection", "faux positifs", "non établi"]
    check("corrige : rubriques exigees presentes", all(n in low for n in needed),
          ",".join(n for n in needed if n not in low))

    # ---- 5. pas de corrige dans student/
    st = os.path.join(ROOT, "student")
    allowed = {"ENONCE.md", "ARCHITECTURE.md", "DICTIONNAIRE_CHAMPS.md", "FICHE_INVESTIGATION.md",
               "DEROULE.md", "chronologie_modele.csv"} | {"data/%s.csv" % s for s in SOURCES}
    present = set()
    for dp, dn, fn in os.walk(st):
        for f in fn:
            present.add(os.path.relpath(os.path.join(dp, f), st).replace(os.sep, "/"))
    check("student/ : liste de fichiers autorisee", present == allowed,
          "en trop=%s manquants=%s" % (sorted(present - allowed), sorted(allowed - present)))
    leaks = []
    secrets = set(all_key_ids) | {atk_ip} | set(toks) | {"ground_truth", "instructor"}
    for rel in sorted(present):
        if rel.startswith("data/"):
            continue
        body = read(os.path.join(st, rel))
        for s in secrets:
            if s in body:
                leaks.append("%s contient %s" % (rel, s))
        if re.search(r"corrig|solution attendue|svc-order-batch-dev", body, re.I):
            leaks.append("%s contient un mot de corrige" % rel)
    check("student/ : aucun identifiant cle, IP ou jeton de l'acteur dans les documents", not leaks,
          "; ".join(leaks[:5]))

    heads = {}
    for src in SOURCES:
        with open(os.path.join(DATA, src + ".csv"), newline="", encoding="utf-8") as fh:
            heads[src] = next(csv.reader(fh))
    files = {src: os.path.join(DATA, src + ".csv") for src in SOURCES}
    check("student/data : aucune annotation ni etiquette de reponse dans les CSV",
          not data_label_leaks(files, heads), "; ".join(data_label_leaks(files, heads)[:3]))
    with tempfile.TemporaryDirectory() as td:
        fake = {}
        for src in SOURCES:
            fake[src] = os.path.join(td, src + ".csv")
            with open(os.path.join(DATA, src + ".csv"), encoding="utf-8") as fh:
                body = fh.read()
            with open(fake[src], "w", encoding="utf-8", newline="") as fh:
                fh.write(body)
        with open(fake["auth"], "a", encoding="utf-8", newline="") as fh:
            fh.write("AUT-9999,2026-12-09T09:00:00Z,x,service,access_key,-,192.0.2.1,ua,n/a,success,ATTAQUANT - incident,\n")
        with open(fake["network_flows"], "a", encoding="utf-8", newline="") as fh:
            fh.write("NET-9999,2026-12-09T09:00:00Z,1,192.0.2.1,192.0.2.2,443,tcp,allow,1,1,etiquette\n")
        got = data_label_leaks(fake, heads)
        check("test negatif : etiquette de reponse factice rejetee (cellule et colonne en trop)",
              any("AUT" in g or "auth" in g for g in got) and any("network_flows" in g for g in got),
              "%d anomalies detectees" % len(got))

    # ---- 6. archive
    with tempfile.TemporaryDirectory() as td:
        z1, z2 = os.path.join(td, "a.zip"), os.path.join(td, "b.zip")
        subprocess.run([sys.executable, "-I", BUILD, "--out", z1], check=True, stdout=subprocess.DEVNULL)
        subprocess.run([sys.executable, "-I", BUILD, "--out", z2], check=True, stdout=subprocess.DEVNULL)
        check("archive reproductible (deux builds, meme sha256)", sha(z1) == sha(z2), sha(z1))
        with zipfile.ZipFile(z1) as zf:
            names = zf.namelist()
        bad = [n for n in names if re.search(r"instructor|generator|ground_truth|tools/|CORRIGE", n)]
        check("archive etudiante sans instructor/ ni generator/", not bad and len(names) == len(allowed),
              "%d fichiers" % len(names))
        archive_sha = sha(z1)
    dist = os.path.join(ROOT, "dist", "nereide-tp-a-student.zip")
    check("dist/ : archive livree = build courant",
          os.path.exists(dist) and sha(dist) == archive_sha)

    # ---- 7. IP de documentation uniquement
    offenders = []
    count = 0
    for base in (ROOT,):
        for path in text_files(base):
            for m in re.finditer(r"\b(?:\d{1,3}\.){3}\d{1,3}\b", read(path)):
                count += 1
                try:
                    ip = ipaddress.ip_address(m.group(0))
                except ValueError:
                    offenders.append("%s:%s" % (os.path.relpath(path, ROOT), m.group(0)))
                    continue
                if not any(ip in n for n in DOC_NETS):
                    offenders.append("%s:%s" % (os.path.relpath(path, ROOT), m.group(0)))
    check("adresses IP : plages de documentation uniquement", not offenders and count > 0,
          "%d occurrences ; hors plage=%s" % (count, offenders[:5]))
    risky = []
    for path in text_files(ROOT):
        body = read(path)
        if re.search(r"AKIA[0-9A-Z]{12,}|BEGIN [A-Z ]*PRIVATE KEY|ghp_[A-Za-z0-9]{20,}", body):
            risky.append(os.path.relpath(path, ROOT))
    check("aucun motif de secret reel (cles, jetons)", not risky, ",".join(risky))

    # ---- 8. dependances
    std = set(sys.stdlib_module_names)
    ext = []
    for path in text_files(ROOT):
        if path.endswith(".py"):
            tree = ast.parse(read(path))
            for node in ast.walk(tree):
                mods = []
                if isinstance(node, ast.Import):
                    mods = [a.name.split(".")[0] for a in node.names]
                elif isinstance(node, ast.ImportFrom) and node.level == 0:
                    mods = [node.module.split(".")[0]]
                ext += ["%s:%s" % (os.path.basename(path), m) for m in mods if m not in std]
    manifests = [f for f in ("requirements.txt", "pyproject.toml", "package.json", "Pipfile", "setup.py")
                 if os.path.exists(os.path.join(ROOT, f))]
    check("aucune dependance externe (imports stdlib, pas de manifeste)", not ext and not manifests,
          ",".join(ext + manifests))

    # ---- 9. README : hashes de la distribution
    rd = read(README)
    miss = [n for n, ok in (("archive", archive_sha in rd),) if not ok]
    for rel in sorted(allowed):
        if sha(os.path.join(st, rel)) not in rd:
            miss.append(rel)
    check("README formateur : sha256 de l'archive et de chaque fichier etudiant", not miss, ",".join(miss))
    print("      sha256 archive etudiante %s" % archive_sha)

    bad = [r for r in results if not r[1]]
    print("\nRESULTAT : %d controles, %d OK, %d KO" % (len(results), len(results) - len(bad), len(bad)))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
