# Qualification Linux — TP C (itération 2/7, repli OPA)

Statut : **recette Linux RÉELLE réussie, pas de GO définitif** (contre-revue du Gardien à venir). Windows : NON qualifié.

- Hôte : Linux 6.8, socle private-cloud-lab SHA `1a89797346a9c21337324fa838ecb510d1fa957d`, minikube 1.39.0, Kubernetes v1.34.0, Calico 3.31.7 (NetworkPolicy appliquée), instance jetable `inf250-c`, PortOffset 400, kubeconfig privé.
- Images (digests) : Keycloak `26.8.3@sha256:d4b6ba7b…c222`, OPA `1.23.3-static@sha256:897ef5d4…3a2`, Python `3.12-alpine@sha256:3ed2b2d6…dc`.
- Recette : `evidence/recette-2/` (`recette-summary.json` : `allOk=True`, `kubeconfigGlobalUnchanged=True`).

| Étape | Résultat | Durée (s) |
|---|---|---|
| doubles (SIMULÉ) 36/36 | OK | 3,2 |
| test de fuite | OK | 0,4 |
| test refus ciblage | OK | 0,3 |
| install | OK | 64,8 |
| verify AVANT (starter) | 54/54 | 373 |
| verify APRÈS (corrigé) | 54/54 | 388 |
| preuve contrat OPA (P1) | 3 réponses distinctes | 17,1 |
| retrait du droit DELETE | R.1–R.7 OK | 29,7 |
| reset par UID | OK | 73 |

Points clés : S0 (démarrage sans politique, 3 runs : 0 x 200) ; C6 même pod UID et génération, PDP rechargé en ~2 s ; C7t timeout mesuré 2018–2023 ms.
Limites : voir `ITERATIONS.md` (PDP unique, pas de TLS PEP->OPA, Keycloak dev, RS256 stdlib, fenêtre de démarrage non exhaustive).
Destruction : `evidence/it2b/31-destroy.log` et `30-apres.txt` (0 conteneur/volume/réseau `inf250-c`, profils tiers intacts, `~/.kube/config` identique, base et socle inchangés).
