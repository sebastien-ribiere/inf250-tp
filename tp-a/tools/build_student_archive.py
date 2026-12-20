#!/usr/bin/env python3
"""Construit l'archive etudiante (student/ uniquement, sans instructor/ ni generator/).

Archive reproductible : ordre trie, horodatages et droits fixes, compression
ZIP_STORED (pas de dependance a la version de zlib) -> meme sha256 a chaque build.

Usage : python3 -I tools/build_student_archive.py [--out dist/nereide-tp-a-student.zip]
"""
import argparse
import hashlib
import os
import sys
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FIXED_DATE = (2026, 12, 20, 0, 0, 0)
TOP = "nereide-tp-a"


def build(out_path):
    student = os.path.join(ROOT, "student")
    files = []
    for dirpath, dirnames, filenames in os.walk(student):
        dirnames.sort()
        for name in sorted(filenames):
            full = os.path.join(dirpath, name)
            files.append((os.path.relpath(full, student).replace(os.sep, "/"), full))
    files.sort()
    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    with zipfile.ZipFile(out_path, "w", zipfile.ZIP_STORED) as zf:
        for rel, full in files:
            info = zipfile.ZipInfo("%s/%s" % (TOP, rel), FIXED_DATE)
            info.compress_type = zipfile.ZIP_STORED
            info.external_attr = 0o644 << 16
            info.create_system = 3
            with open(full, "rb") as fh:
                zf.writestr(info, fh.read())
    return [rel for rel, _ in files]


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.join(ROOT, "dist", "nereide-tp-a-student.zip"))
    a = ap.parse_args()
    names = build(a.out)
    print("archive :", a.out)
    print("fichiers:", len(names))
    print("sha256  :", sha256(a.out))
    sys.exit(0)
