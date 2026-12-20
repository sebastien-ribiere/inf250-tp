#!/usr/bin/env python3
"""Met a jour le bloc de sha256 du README formateur (entre les marqueurs HASHES).

Usage : python3 -I tools/update_readme_hashes.py   (apres generation et build de l'archive)
"""
import hashlib
import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
README = os.path.join(ROOT, "instructor", "README_FORMATEUR.md")
ZIP = os.path.join(ROOT, "dist", "nereide-tp-a-student.zip")
BEGIN, END = "<!-- HASHES:BEGIN -->", "<!-- HASHES:END -->"


def sha(path):
    with open(path, "rb") as fh:
        return hashlib.sha256(fh.read()).hexdigest()


def main():
    st = os.path.join(ROOT, "student")
    rels = []
    for dp, dn, fn in os.walk(st):
        dn.sort()
        for f in sorted(fn):
            rels.append(os.path.relpath(os.path.join(dp, f), st).replace(os.sep, "/"))
    rels.sort()
    lines = [BEGIN, "",
             "**Archive etudiante** `dist/nereide-tp-a-student.zip` :", "",
             "```", "%s  nereide-tp-a-student.zip" % sha(ZIP), "```", "",
             "**Fichiers de student/** (sha256) :", "", "```"]
    lines += ["%s  student/%s" % (sha(os.path.join(st, r)), r) for r in rels]
    lines += ["```", "", END]
    block = "\n".join(lines)
    with open(README, encoding="utf-8") as fh:
        body = fh.read()
    new = re.sub(re.escape(BEGIN) + r".*?" + re.escape(END), lambda m: block, body, flags=re.S)
    with open(README, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(new)
    print("README mis a jour")


if __name__ == "__main__":
    main()
