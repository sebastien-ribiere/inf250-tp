# INF250 – TP C : Zero Trust & Policy as Code (pack indépendant)

Scénario *Nereide* (suite des TP A et B, packs **non modifiés**) : une identité autorisée à communiquer avec un service n'a pas forcément le droit d'y effectuer toutes les opérations (**autorisation fine, PDP/PEP**).

| Rôle | Composant | Image (épinglée par digest) |
|---|---|---|
| IdP | Keycloak 26.8.3, mode dev, realm importé, aucun admin | `quay.io/keycloak/keycloak@sha256:d4b6ba7b…c222` |
| PEP | backend Nereide (Python stdlib, adapté du TP B) | `python:3.12-alpine@sha256:3ed2b2d6…7d3dc` |
| PDP | **OPA 1.23.3** (serveur HTTP, Rego) | `openpolicyagent/opa:1.23.3-static@sha256:897ef5d4…23a2` |
| Socle | private-cloud-lab `1a89797346a9c21337324fa838ecb510d1fa957d` (instance `inf250-c`, Linux uniquement) | |

Kyverno Authz Server v0.4.0 a été **abandonné** (contrat de réponse indistinguable allow explicite / absence de décision) : `DECISION-P1.md`, `spike/DECISION.md`.

```
student/     kit étudiant : platform/ (manifestes), app/ (PEP, sonde), keycloak/, policies/10-orders.rego (STARTER à compléter),
             fixtures/, scripts/ (install, apply-policy, verify, reset, test-refusals, lib), docs/ (énoncé 60-90 min, fiche de preuves, Windows, reprise)
instructor/  corrigé SÉPARÉ : solution/ (Rego), docs/corrige-formateur.md, scripts/ (recette, revoke-delete, test-leak), p1-kyverno-archive/
evidence/    preuves horodatées + SHA256SUMS (RÉELLES : Linux ; SIMULÉES : doubles hors cluster)
spike/       phase 1 (Kyverno, jetable)         ITERATIONS.md  journal Golden Thread 3/7
```
Statut : Linux qualifié par recette réelle (voir `ITERATIONS.md`, `evidence/`). **Windows non qualifié** (commandes : `student/docs/qualification-windows.md`). Pas de GO définitif sans contre-revue du Gardien.
