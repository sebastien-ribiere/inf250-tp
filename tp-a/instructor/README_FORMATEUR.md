# README formateur — TP A « Investigation d'un incident cloud » (Nereide)

INF250 · Sécurité du cloud · CESI Dijon · MICSI 25-27 · 22-23 décembre 2026. Tout est fictif.
**Ce dossier `instructor/` ne doit jamais être distribué.** Seul `student/` (archive ci-dessous) l'est.

## 1. Mode d'emploi

1. **Avant la séance** : lire `CORRIGE.md` (chronologie, constats, ambiguïté, mesures) et `GRILLE_EVALUATION.md`.
2. **Distribution** : remettre l'archive `dist/nereide-tp-a-student.zip` (ou le dossier `student/`) aux binômes. Vérifier son sha256 (§3).
3. **Séance (45–60 min)** : déroulé dans `student/DEROULE.md` (10 min sources, 20 min chronologie, 15 min impact / confinement / preuves,
   10 min restitution). Le formateur joue les exploitants (réponses prévues : `CORRIGE.md` §11) ; ne pas dire ce que contient l'alerte au-delà de l'énoncé.
4. **Restitution** : 3 questions (établi / probable / non établi ; confinement et preuves ; prévention, détection, faux positifs).
   Évaluer avec la grille (20 points).
5. **Après** : relever les points qui ont bloqué (§5) pour amender l'énoncé.

## 2. Arborescence

```
tp-a-incident/
├── student/                 distribution étudiante (aucun corrigé)
│   ├── ENONCE.md  ARCHITECTURE.md  DICTIONNAIRE_CHAMPS.md  FICHE_INVESTIGATION.md  DEROULE.md
│   ├── chronologie_modele.csv
│   └── data/                auth.csv  api_audit.csv  data_access.csv  network_flows.csv
├── instructor/              corrigé formateur (confidentiel)
│   ├── README_FORMATEUR.md  CORRIGE.md  GRILLE_EVALUATION.md  ground_truth.json
├── generator/generate.py    génération déterministe (seed 20261209)
├── tools/                   verify.py · build_student_archive.py · update_readme_hashes.py
└── dist/nereide-tp-a-student.zip
```

## 3. Commandes et sha256 de la distribution

```
python3 -I generator/generate.py --out student/data --truth instructor/ground_truth.json   # régénère les sources
python3 -I tools/build_student_archive.py                                                   # construit dist/ (student/ seul)
python3 -I tools/update_readme_hashes.py                                                    # met à jour le bloc ci-dessous
python3 -I tools/verify.py                                                                  # vérifications (code retour 0 = OK)
```

Archive reproductible : entrées triées, dates et droits fixes, ZIP sans compression (`ZIP_STORED`) : le sha256 est stable
d'une machine à l'autre ; en cas d'écart, comparer d'abord les sha256 par fichier.

<!-- HASHES:BEGIN -->

**Archive etudiante** `dist/nereide-tp-a-student.zip` :

```
338720dcb240756bfd6ca90b1409d3fe60f5bb0f571451f5fdabf286611a03d5  nereide-tp-a-student.zip
```

**Fichiers de student/** (sha256) :

```
5a9ba734a5b33516919c55c454d4c83054b38a0ea4e207e21738a3e0f536c87d  student/ARCHITECTURE.md
c443d964d641e44a10734870b75a17d4a5049b7207d8246510db11fd02240a2a  student/DEROULE.md
c505a93bccae035619483e20150a4a89cd9144f44e60d12ace8ffd273c85b525  student/DICTIONNAIRE_CHAMPS.md
230d00db9cc3818708190a8cdb5119ccb95965ee73f4dcbc2c7f93bfcd9fcf1e  student/ENONCE.md
f1bdf8ffd8c4e24bdb7de73d9fb072aa4a9360f996ebbff70645cb628d932d5c  student/FICHE_INVESTIGATION.md
5e5dbbb77147fe2021bd6bf61d4a9d67ea76ac1923f25c2d38b6fb9852ca186e  student/chronologie_modele.csv
2d38dd0f6c69059512a349934f23e290c41a8dfc47146b257adcf9d691745758  student/data/api_audit.csv
4a6636180b8fc73b989b8a6cffcdaa31b64f152ad10ff53dd933c900eb20e9d2  student/data/auth.csv
ca9f72770fce5b402e0e49d1b9774ffad6574871b05a671b7b90457a8c172d50  student/data/data_access.csv
271ce98984d31c12f133423f713ecff7046edf470ed0599e62b11a3b5886c727  student/data/network_flows.csv
```

<!-- HASHES:END -->

## 4. Prérequis

- Côté étudiants : un tableur (LibreOffice, Excel, Google Sheets…) **ou** Python 3 (module `csv`). Aucun cloud, compte, cluster, SIEM ni outil payant. Aucun accès réseau.
- Côté formateur : Python 3.10 ou plus (testé avec 3.14) pour régénérer, construire et vérifier ; bibliothèque standard uniquement.
- Les CSV s'ouvrent en UTF-8, séparateur virgule : à l'import tableur, choisir ces paramètres (sinon les horodatages restent du texte, ce qui convient pour le tri).

## 5. Limites et points d'attention

- **Cloud fictif et générique** : pas d'équivalence exacte avec l'IAM d'un fournisseur ni avec le RBAC de Kubernetes. Ne pas laisser les étudiants importer ces modèles.
- **Jeu réduit** (186 événements, 4 h) : volontairement lisible. Les volumes de la vraie vie ne sont pas représentés ; pas de bruit massif ni de rotation de journaux.
- **Scénario linéaire** : un acteur, une clé, un incident. Pas de mouvement latéral, pas de modification de configuration réussie par l'acteur.
- **Ambiguïtés voulues** (ne pas les lever) : volume et contenu exacts divulgués, vecteur initial de compromission, usage des secrets référencés.
- **Données** : 100 % synthétiques ; aucune donnée personnelle, aucun secret. Les IP appartiennent aux plages de documentation RFC 5737.
- **Journaux réalistes mais simplifiés** : `user_agent` falsifiable ; les flux n'ont pas d'identité ; pas de journal d'hôte.
- Le corrigé est rédigé en fonction des sorties du générateur : toute modification du générateur (seed, volumes) change les identifiants.
  Relancer `verify.py` : il échoue si un identifiant du corrigé n'existe plus ou si un événement clé n'y figure pas.
- La vérification automatique contrôle la cohérence technique ; elle **ne remplace pas** une relecture pédagogique (§ points à qualifier du compte rendu).
