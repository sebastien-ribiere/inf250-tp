# INF250 – TP B : durcir un workload Kubernetes local (pack indépendant)

Pack pédagogique (CESI Dijon, MICSI 25-27, cours *Sécurité du cloud*), **autonome (aucune dépendance à un autre projet)**. Scénario fictif *Nereide* :
on reproduit en local des catégories de défauts (droits excessifs, segmentation insuffisante) et on corrige les contrôles.

## Base
Socle `private-cloud-lab` au commit `1a89797346a9c21337324fa838ecb510d1fa957d` (release candidate qualifiée Linux, **non validée par le propriétaire**),
cloné proprement depuis le bundle **fourni dans `base/`** (`rc-linux-01-j1.bundle`, sha256 `4af212e64dda3bc7b12dbd83a5964acedffa2d3b959c3377e786eebd6e107d96` ; voir `base/LISEZ-MOI.md` pour la vérification). Kubernetes 1.34.0, Calico 3.31.7, profil minimal
4 vCPU / 4096 Mo / 20 Go. Argo CD, registre, Gateway, PostgreSQL du socle ne sont **pas** utilisés. Le pack ne modifie jamais le socle.

```powershell
# instance dediee (depuis le clone du socle) :
pwsh ./lab.ps1 install -Instance inf250 -PortOffset 4200
# kubeconfig prive canonique : <socle>/.work/instances/inf250/kubeconfig   (le kubeconfig global n'est jamais utilise)
```

## Arborescence
```
pack.json                      identite du pack : base, image (digest), namespaces, label de propriete
starter/                       manifestes de depart (defauts volontaires)
solution/                      manifestes corriges (formateur)
fixtures/b4/                   pods de test PSA (dry-run serveur uniquement)
base/                          bundle verifiable du socle (sha256) + procedure de verification
scripts/lib.ps1                bibliotheque : preuve de la cible (chemin canonique, UID), propriete, inventaire, suppression par UID
scripts/install.ps1            deploie starter|solution (kubectl direct, hors Argo CD)
scripts/verify.ps1             tests positifs/negatifs bornes ; -Expect before|after ; -Stage B0..B4 ; -Report json
scripts/reset.ps1              supprime les 2 namespaces du pack apres preuve de propriete (aucun destroy)
scripts/qualify.ps1            enchaine starter -> verify -> solution -> verify -> reset avec traces horodatees
scripts/test-refusals.ps1      refus de ciblage avec cause exacte (lecture seule, ne cree/supprime rien)
tests/doubles/                 faux kubectl (python3) + run-doubles.ps1 : tests SANS cluster (matrice, reset simule, refus, UID, course)
docs/enonce.md                 enonce etudiant (indices progressifs)
docs/fiche-preuves-etudiant.md fiche de preuves etudiant
docs/corrige-formateur.md      corrige formateur (ne pas distribuer)
docs/qualification-windows.md  commandes de qualification Windows
docs/reprise-manuelle.md       reprise manuelle si le 2e DELETE de reset echoue ; remede aux objets non attribues
docs/qualification-linux.md    resultats de la qualification Linux (formateur)
evidence/                      preuves horodatees de la qualification Linux
```

## Usage
```powershell
$S  = '<chemin du clone du socle>'
$KC = "$S/.work/instances/inf250/kubeconfig"     # DOIT etre exactement ce chemin (canonique, sans lien, prive)
pwsh ./scripts/install.ps1 -SocleRoot $S -Kubeconfig $KC -Variant starter
pwsh ./scripts/verify.ps1  -SocleRoot $S -Kubeconfig $KC -Expect before     # etat de depart attendu (formateur)
pwsh ./scripts/verify.ps1  -SocleRoot $S -Kubeconfig $KC -Expect after      # vue etudiant : FAIL = controle encore absent
pwsh ./scripts/install.ps1 -SocleRoot $S -Kubeconfig $KC -Variant solution
pwsh ./scripts/reset.ps1   -SocleRoot $S -Kubeconfig $KC -ConfirmInstance inf250
pwsh ./tests/doubles/run-doubles.ps1                                        # tests sur doubles (aucun cluster ; python3 requis)
```
Garde-fous (tous AVANT toute mutation, avec un code de cause `REFUS[CODE]`) :
- **Cible** : instance `inf250` uniquement ; kubeconfig = exactement `<socle>/.work/instances/inf250/kubeconfig` (ni global, ni copie, ni lien, ni lisible
  par d'autres) ; `instance.json` du socle `owned` ; un seul contexte/cluster/utilisateur ; nœud `inf250` ; marqueur du socle dont l'UID d'instance
  correspond ; **UID `kube-system` = UID enregistre par le socle** (cluster recree ou etranger refuse ; lecture en echec => `TARGET_CLUSTER_UID_UNREADABLE`).
- **Propriete** : un namespace n'est « a nous » que s'il porte l'etiquette du pack, les annotations (instance, UID cluster, variante, installId) ET une
  ConfigMap marqueur dont `namespaceUid` = UID reel du namespace. Creation par `kubectl create` (echec si existant), jamais « par nom ».
- **Suppression (`reset`)** : inventaire COMPLET de chaque namespace avec **attribution positive par objet** (etiquette du pack, filiation par UID
  `ownerReferences`, objet systeme `kube-root-ca.crt`/`default`, evenement d'un objet attribue ou disparu) ; lecture en echec, type inconnu, objet d'un autre pack,
  objet gere par un autre outil ou objet NON attribue => refus (`INVENTORY_*`), puis suppression protegee par **precondition serveur sur l'UID** (`DELETE` avec `preconditions.uid`). Le retour
  arriere de `install` ne supprime que ce que CE lancement a cree, par UID. Jamais de destroy.
- Aucune configuration globale modifiee ; liste blanche de `kind` ; tous les appels bornes dans le temps.

## Architecture
Deux namespaces étiquetés `inf250.cesi/pack=tp-b-hardening`. `nereide-app` : `frontend` (page + CGI qui appelle le backend), `backend`
(HTTP interne, données fictives, ServiceAccount dédiée `backend`), `client-allowed` / `client-denied` (outils de test déjà durcis),
ConfigMap `nereide-backend-config` (utile) et `nereide-frontend-site`, Secret factice `nereide-fake-credentials`. `nereide-tests` :
cible B4 (PSA). Tous les Services sont ClusterIP ; aucun pod avec accès hôte ; pas de base persistante.

## Image
`busybox@sha256:5b0da975d434fb4475a57a353c505122dffbe8b066b7414a3a4391e20bc41028` (docker.io/library/busybox 1.37.0 glibc, index multi-architecture ;
manifeste amd64 `sha256:aa0fa572…39e8a`, 2,2 Mo). Qualifiée sur amd64 uniquement.
