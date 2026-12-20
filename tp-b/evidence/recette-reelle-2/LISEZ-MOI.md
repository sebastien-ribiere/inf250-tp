# Recette reelle 2 du TP B : P2 A et P2 B (2026-12-20)

Perimetre (arbitrage proprietaire) : P2 A (temoin inter-namespace) et P2 B (kubeconfig prive obligatoire dans le banc). Code du pack etudiant INCHANGE
(hash de `starter solution scripts docs README.md pack.json` identique avant/apres : `01-baseline-avant.txt` / `17-baseline-apres.txt`).
Manifeste du pack `efd331a77c942e6d5e9fb7ad242e9598d2b14b1715f77e39d47e446820e6c614` : 35/35 OK avant et apres. Aucun commit, aucun push, aucun verdict GO.

## P2 B : kubeconfig prive obligatoire
- `bench/shim/kubectl` est place en tete du PATH (`bench/env.sh`) pour TOUT ce qui tourne dans le banc, y compris les scripts du pack (`install/verify/reset`) qui l'appellent.
  Il echoue (rc 97/98/99/100) sans `--kubeconfig` explicite, avec un kubeconfig different du kubeconfig prive canonique de `inf250`, ou sans `--context inf250` ;
  `KUBECONFIG` de l'environnement est neutralise. Exception : le kubeconfig d'identite metier (jeton du ServiceAccount `backend`) que `verify.ps1` genere
  a un chemin exact, accepte seulement si son `server:` est identique a celui du kubeconfig canonique. `bench/bk` est le wrapper de toutes les commandes manuelles.
- Auto-test (`02-autotest-shim.txt`) : sans kubeconfig, avec `KUBECONFIG` global exporte, avec `--kubeconfig ~/.kube/config`, sans `--context` : 4 refus, vrai `kubectl` jamais appele.
- Journal du passage final (`raw/kubectl-calls-run3-final.log`) : 579 appels executes, 0 refus ; 569 avec le kubeconfig canonique + `--context inf250`, 10 avec le kubeconfig
  d'identite metier. Aucun appel sur le contexte global. (Limite : le shim ne couvre que `kubectl` ; `docker`/`minikube profile list` des instantanes de baseline lisent `~/.kube/config` en lecture seule, et `lab.ps1` du socle pose son propre `KUBECONFIG` et n'est pas derriere le shim.)
- Le banc a d'abord ete trop strict puis mal parse le YAML d'identite : deux passages invalides conserves (`run1-INVALIDE-*`, `run2-INVALIDE-*`, journaux `raw/kubectl-calls-run1/2.log`). C'etaient des defauts du banc, pas du pack.

## P2 A : temoin inter-namespace
- Temoin : `tiers-demo/tiers-cm`, UID enregistre a la creation (`raw/temoin.uid`). `bench/guard-witness.sh` verifie PRESENCE et UID ; `bench/reset-avec-temoin.sh` l'execute
  immediatement avant `reset.ps1` et refuse de le lancer sinon.
- Refus du banc prouves (`14-p2a-refus-du-banc.txt`) : UID attendu errone -> `TEMOIN_UID_DIFFERENT`, reset non lance ; temoin absent -> `TEMOIN_ABSENT` (nom et namespace) ; pack inchange.
- Cas reel (`15-p2a-cas-inter-namespace-reel.txt`) : ConfigMap enfant sans etiquette dans `nereide-tests`, `ownerReference` vers le temoin (autre namespace). Garde OK juste avant, `reset.ps1` execute
  (suppression des 2 namespaces par UID, precondition serveur), garde OK apres (meme UID `d4cfe2fe-…`), `tiers-demo` identique (UID, 9 objets, hash). **Constat** : l'enfant avait deja ete supprime par le
  garbage collector (une ownerReference inter-namespace est invalide) avant le reset ; l'inventaire etait donc propre et le reset a abouti, il n'y a pas eu de refus d'inventaire dans ce cas.

## Autres elements
Matrice `11-verify-before` 26/26 + 4/4, `13-verify-after` 26/26 + 4/4 (B2.4 DENY-TIMEOUT avec reponses autorisees dans la fenetre, UID 0 -> 10001, B4 ACCEPT/REJECT) ; `~/.kube/config` : sha256 `db5c46ff…afadb`, mtime 2026-12-20 08:20:32.672665971 +0100 AVANT et APRES (identiques, cette recette uniquement) ;
`pcl-recette-linux` documente avant/apres ; `inf250` detruite (`raw/16-destroy.txt`) ; sha256 de tous les fichiers : `SHA256SUMS-recette2.txt`.
