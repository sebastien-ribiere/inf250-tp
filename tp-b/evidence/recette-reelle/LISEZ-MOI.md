# Recette reelle integree du TP B (2026-12-20)

Reference : manifeste du pack `efd331a77c942e6d5e9fb7ad242e9598d2b14b1715f77e39d47e446820e6c614` (35 empreintes, `sha256sum -c` : 35/35 OK avant et apres).
Cible : instance jetable `inf250` (K8s 1.34.0, Calico 3.31.7), socle = clone propre au SHA 1a89797 (bundle de `base/`). Aucun profil tiers n'a ete cible volontairement. **Correction (arbitrage proprietaire, voir `../recette-reelle-2/`)** : une commande `kubectl create --dry-run=client` a ete lancee par erreur SANS `--kubeconfig` (capture `raw/10-ERREUR-capture-sans-kubeconfig.txt`) ; elle a donc resolu le contexte global `~/.kube/config` (contexte courant `opsboard-lab`) et tente de joindre ce cluster : echec reseau, aucune mutation constatee. Cette recette n'a pas de garde-fou technique empechant ce cas, et l'integrite de `~/.kube/config` n'y est **pas** demontree retroactivement (sha256 releves avant/apres, pas de mtime). Le banc de la recette suivante rend le kubeconfig prive obligatoire.
Aucune modification de code du pack. Aucun commit, aucun push. Aucun verdict GO.

| Fichier | Contenu |
|---|---|
| 00, 01, 20 | pre-controles, baseline avant, baseline apres (hash `~/.kube/config`, etat `pcl-recette-linux`, socle, INFAL112) |
| raw/02, raw/03, raw/19 | doctor/deps, `lab.ps1 install` (113 s), `lab.ps1 destroy` (19 s) |
| 04 | cible + objets tiers factices (namespace `tiers-demo`, types connus sans etiquette, CRD `Widget` inconnu) |
| 05, raw/10-* | point 1 : flux reel de `kubectl create --dry-run=client -o json` (+ capture ratee sans kubeconfig, voir ecarts) |
| 06-09, 12, 15 | installs + `verify` avant (26/26 + 4/4) et apres (26/26 + 4/4, deux passages) |
| 10, 13 | point 5 : filiation, champs `involvedObject` / `regarding`, inventaire en direct, filiation positive |
| 11a, 11b, 14 | point 6 : refus de reset (cause exacte), incident (reset non voulu), refus de ciblage |
| 16 | digests d'images reellement executes |
| 17, 18 | reset formel avant/apres, precondition UID du serveur |
| raw/*.sh | scripts utilises pour les cas de refus et l'etat (UID + hash) |
Aucune valeur de Secret n'apparait dans ces fichiers (verifie par grep).
