# Statut de qualification INF250

Perimetre qualifie FIGE : **Linux uniquement**. Date de consolidation : 2026-12-20. Aucune iteration, aucun nouveau developpement depuis les sources.

## TP A (incident)
- Archive etudiante sha256 `338720dcb240756bfd6ca90b1409d3fe60f5bb0f571451f5fdabf286611a03d5`.
- `python3 -I tp-a/tools/verify.py` : 28/28 OK.
- Verdict du Gardien : **GO diffusion**.

## TP B (hardening)
- Pack `efd331a77c942e6d5e9fb7ad242e9598d2b14b1715f77e39d47e446820e6c614` (35 empreintes, `tp-b/evidence/SHA256SUMS-pack.txt`).
- 26/26 MVP + 4/4 B4, avant/apres.
- Recette reelle sur instance jetable (2 recettes : `tp-b/evidence/recette-reelle/`, `tp-b/evidence/recette-reelle-2/`).
- Verdict du Gardien : **GO avec reserve**, sur le perimetre Linux.

## TP C (Zero Trust & Policy as Code)
- PDP = OPA 1.23.3-static (par digest) ; Kyverno Authz v0.4.0 ecarte (P1 prouve : `tp-c/DECISION-P1.md`). IdP Keycloak 26.8.3.
- Recette reelle Linux (instance jetable `inf250-c`, detruite) : verify 54/54 starter et 54/54 corrige (attentes distinctes), criteres C1 a C8 acquis sur le corrige. Preuves : `tp-c/evidence/recette-2/`, `tp-c/evidence/SHA256SUMS` (45 empreintes).
- Boucle close a **2/7** par arbitrage du proprietaire ; aucune 3e iteration. Detail : `tp-c/ITERATIONS.md`.
- Verdict du Gardien : **GO Linux pedagogique** (2/7). C5 et C8 qualifient la chaine testee, PEP compris.
- Reserves / hors perimetre valide : Windows natif, HA (PDP unique), TLS PEP->OPA, rotation JWKS, Keycloak en mode dev, RS256 en stdlib (bibliotheque maintenue et minimum RSA 2048 a evaluer), decomptes S0 a reconcilier, digest de l'image OPA reellement executee a consigner, fenetre de demarrage non exhaustive.
- Distribution etudiante : `tp-c/instructor/` a exclure.

## Limites explicites
1. **P2 A accepte comme limite de couverture de recette.** Dans le cas inter-namespace, le garbage collector avait deja supprime l'enfant (NotFound) avant le reset ; la preservation du parent est prouvee, mais le REFUS sur cet enfant n'est PAS demontre. Ce cas ne doit pas etre presente comme valide. Voir `tp-b/evidence/recette-reelle-2/15-p2a-cas-inter-namespace-reel.txt` (et `LIMITE-P2A.md`).
2. **Windows natif non qualifie** : commandes de qualification dans `tp-b/docs/qualification-windows.md`.
3. **Distribution etudiante a organiser** (`tp-a/instructor/` et `tp-b/solution/` a exclure).
4. **Fixture reduite / socle au SHA 1a89797** : release candidate ; la validation proprietaire LINUX-01 est distincte et non acquise ici.
5. **Integrite de `~/.kube/config`** demontree uniquement pour la 2e recette (sha db5c46ff, mtime inchange), pas retroactivement pour la 1re (une capture avait tente le contexte global, sans mutation constatee).
