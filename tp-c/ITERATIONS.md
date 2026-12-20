# TP C — Journal Golden Thread 3/7

Règles : une itération = cycle réalisation/correction + contre-revue du Gardien. Arrêt à partir de la **3e** itération si aucun progrès concret sur les 3 dernières ; **plafond absolu : 7** ; compteur **jamais réinitialisé**. Aucun GO définitif sans contre-revue.

## Critères d'acceptation du TP C

| # | Critère | Statut au démarrage | Statut après itération 1 |
|---|---|---|---|
| 1 | Anonyme → 401 | non acquis | non acquis (faisabilité vue au spike, simulé) |
| 2 | Lecteur `GET` commande → 200 | non acquis | non acquis (faisabilité vue, simulé) |
| 3 | Lecteur `DELETE` → 403 | non acquis | non acquis (faisabilité vue, simulé) |
| 4 | Gestionnaire `DELETE` → succès | non acquis | non acquis (faisabilité vue, simulé) |
| 5 | Jeton expiré/falsifié → 401 | non acquis | non acquis (faisabilité vue, JWT de test) |
| 6 | Retrait de droit dans la politique = refus effectif sans redéploiement du backend | non acquis | non acquis (faisabilité vue, ~4 s) |
| 7 | PDP indisponible → aucune action protégée | non acquis | non acquis (faisabilité vue, 503) |
| 8 | Aucun contournement par en-têtes d'identité client | non acquis | non acquis (faisabilité vue) |

« Non acquis » : aucun livrable TP C (énoncé, starter, solution, tests, qualification) n'existe encore ; le spike est un prototype jetable, avec identité simulée, et n'est pas la recette du TP. Aucun critère n'est ni gagné ni perdu à ce stade.

## Phase 1 — Itération 1 (réalisation : spike technique)

- **Compteur** : 1/7 (réalisation faite ; contre-revue du Gardien : consignée ci-dessous).
- **Date / durée** : 2026-12-20, ≈ 11 min sur budget 30 min (14:31:22 → ~14:42).
- **Changements effectifs** : création de `tp-c/` (spike/ : `DECISION.md`, `pep/app.py`, `pep/backend.yaml`, `policies/*.yaml`, `scripts/{mkjwt.py,run-spike.sh}`, `evidence/`), `ITERATIONS.md`. `tp-a/`, `tp-b/`, INFAL112, socle : non modifiés.
- **PDP retenu** : Kyverno Authz Server (HTTP) v0.4.0 ; repli OPA documenté.
- **Preuves nouvelles** : `spike/evidence/` (recette 25 PASS/0 FAIL, logs backend et PDP, versions/digests, avant/après tiers, destruction), `SHA256SUMS`. Réelles (Linux) : cluster, PDP, backend, politiques. Simulées : identités (JWT de test). Windows non qualifié.
- **Écarts ouverts** (à soumettre au Gardien) :
  - E1 défaut ALLOW du PDP sans policy qui matche → catch-all + test obligatoires (phase 2) ;
  - E2 CRD `ValidatingPolicy` non épinglée, projet 0.x ;
  - E3 JWT HS256 simulé : Keycloak/RS256/JWKS non testé ;
  - E4 timeout « trou noir », HA, `NetworkPolicy` vers le PDP, TLS PEP→PDP non testés ;
  - E5 recette non rejouée une seconde fois à froid (2 exécutions sur la même instance, la 1re avec journalisation partielle).
- **Écarts résolus** : en cours de spike — mode non imbriqué inutilisable (corrigé : mode `nestedRequest`) ; journaux backend lus sur un pod terminant (corrigé : sélecteur de labels + attente d'un seul pod).
- **Critères gagnés / perdus** : aucun / aucun.
- **Condition d'arrêt** : non applicable (itération 1).

### Contre-revue du Gardien — itération 1 (consignée en début d'itération 2)

- **GAGNÉ** : faisabilité du parcours Linux avec identité simulée ; décisions allow/deny (identité + action) ; blocage à l'arrêt du PDP.
- **PERDU** : aucun critère précédemment acquis (aucun n'était acquis).
- **REPORTÉ** : les 8 critères de bout en bout avec Keycloak ; versions et digests épinglés ; refus au démarrage ou sans politique ; timeout réseau ; NetworkPolicy ; portée HA.
- **Écarts ouverts** :
  - **P1** — le résultat vide de Kyverno Authz Server v0.4.0 devient `Ok` : vérifier le refus effectif même si la politique est absente ou pas encore chargée.
  - **P2** — les erreurs de lecture des journaux doivent être bloquantes ; suivre la **même** ressource durant l'essai ; mesurer la durée réelle du timeout.
- **Compteur** : 2/7 (jamais réinitialisé).

## Phase 2 — Itération 2 (réalisation) — repli OPA arbitré par le propriétaire, recette Linux réelle complète

- **Compteur** : 2/7 (jamais réinitialisé ; l'itération 3 n'est pas consommée). Contre-revue du Gardien : **à venir**. **Aucun GO définitif** n'est prononcé ici.
- **Chronologie** : (a) Kyverno Authz v0.4.0 testé en premier (précisions du propriétaire) -> **P1 bloquant** : allow explicite et absence de décision sont indiscernables octet pour octet (`DECISION-P1.md`, `evidence/p1/`) ; voie arrêtée, escalade. (b) Arbitrage du propriétaire : **OUI repli OPA**, Kyverno abandonné comme PDP, preuve conservée comme justification. (c) Plateforme adaptée à OPA, kit complet, recette Linux réelle.
- **Changements effectifs** :
  - PDP = **OPA 1.23.3-static par digest**, mode serveur HTTP, `default allow := false` dans la solution ; Rego chargé depuis la ConfigMap `opa-policy` (montage `subPath` d'un seul fichier : le montage de répertoire fait charger le fichier plusieurs fois via `..data` -> CrashLoop, constaté).
  - PEP (`app/pep.py`) : n'accepte que `{"result": true}` exact ; `{"result": false}` -> **403** ; tout le reste (statut != 200, `{}` = indéfini, clés en plus, non booléen, timeout 2 s, erreur réseau) -> **503** sans effet métier.
  - Réutilisés : Keycloak 26.8.3, RS256, NetworkPolicy (PDP:8181 joignable depuis le seul backend), scripts install/apply-policy/reset (UID, ambiguïté refusée, aucune destruction automatique). Plus aucun objet cluster hors Namespaces.
  - Livrables : `student/` (énoncé 60–90 min, 6 indices progressifs, intégration fournie, politique Rego **à compléter** `policies/10-orders.rego`, fiche de preuves, qualification Windows), `instructor/` séparé (solution, corrigé, `recette.ps1`, `revoke-delete.ps1`, `prove-opa-contract.ps1`, `test-leak.ps1`), `verify.ps1` (54 contrôles), doubles simulés `tests/doubles/test_pep.py` (36/36).
- **Écart P1 : RÉSOLU (avec OPA)** : trois réponses distinctes prouvées en réel (`evidence/recette-2/p1-opa-contract-proof.json`) : sans politique `{}`, défaut `{"result":false}`, allow `{"result":true}`. Refus **effectif au démarrage** : étape S0 de `verify.ps1`, 3 redémarrages du pod PDP sans politique (367/406/394 sondes denses, **0 x 200**, tous 503, UID du pod différent à chaque run) puis 3 avec politique chargée (reader DELETE : 372–378 x 403, 9–10 x 503, **0 x 200**) ; aucune action protégée exécutée. La readiness seule n'est pas la garantie : le PDP est Ready alors que la politique est absente et la réponse reste 503.
- **Écart P2 : RÉSOLU** : lectures de journaux/état bloquantes en cas d'erreur, même ressource suivie de bout en bout (UID du pod), **durée réelle du timeout mesurée** : 2018–2023 ms (6 mesures C7t, NetworkPolicy « trou noir » temporaire retirée par UID), `why=pdp-error-TimeoutError` -> 503.
- **Preuves** (RÉELLES, Linux, instance `inf250-c`) : `evidence/recette-2/` (recette complète, `allOk=True`, `~/.kube/config` inchangé) : verify AVANT (starter vide) 54/54, verify APRÈS (corrigé) 54/54, retrait d'un droit R.1–R.7 (même pod UID `a47ac729`, génération 1->1, PDP rechargé en ~2 s), reset par UID. Destruction : `evidence/it2b/31-destroy.log`, `30-apres.txt`. SIMULÉES : doubles `test_pep.py` uniquement. **Windows : NON qualifié** (commandes fournies, `student/docs/qualification-windows.md`).
- **Critères d'acceptation après itération 2** (recette Linux réelle) :

| # | Critère | Statut |
|---|---|---|
| 1 | Anonyme -> 401 | ACQUIS (Linux réel) |
| 2 | Lecteur GET -> 200 | ACQUIS (APRÈS ; AVANT starter = 503, attendu) |
| 3 | Lecteur DELETE -> 403 | ACQUIS |
| 4 | Gestionnaire DELETE -> succès | ACQUIS |
| 5 | Jeton expiré/falsifié -> 401 | ACQUIS (expiré, payload, signature, alg=none, mauvaise audience) |
| 6 | Retrait d'un droit sans redéploiement du backend | ACQUIS (même pod/UID, 200 -> 403) |
| 7 | PDP indisponible -> 503 sans effet métier | ACQUIS (scale 0 et timeout réseau, état avant/après identique) |
| 8 | Aucun contournement par en-têtes d'identité client | ACQUIS (en-têtes ignorés et journalisés) |

- **Critères gagnés / perdus** : 1 à 8 gagnés en recette Linux réelle (aucun n'était qualifié avant) ; aucun perdu. Réserve d'honnêteté : C5 et C8 tiennent grâce au **PEP**, pas à la politique.
- **Limites / écarts ouverts (non masqués)** : PDP unique (pas de HA) ; pas de TLS/auth PEP->OPA (isolation par NetworkPolicy seulement) ; Keycloak en mode dev (H2) ; vérification RS256 écrite en stdlib (à faire relire) ; Windows non qualifié ; preuve de fenêtre de démarrage = 6 runs denses par verify, **non exhaustive** ; `recette-1` interrompue par un bug de script (parenthèse) conservée comme trace (`ARRET-recette-1.txt`), recette-2 refaite à neuf depuis un reset ; premières exécutions de développement conservées (`it2b/dev/`, dont un échec `Count`).
- **Condition d'arrêt** : non applicable (progrès concret : 8 critères passés d'« non acquis » à « acquis en réel »).

### Contre-revue du Gardien — itération 2

- **Verdict** : GO Linux pédagogique (périmètre : corrigé avec Keycloak et OPA, recette Linux réelle). Aucun blocage. Ce n'est pas un GO définitif du Forgeron sur son propre travail.
- **GAGNÉ** : C1 à C8 étayés sur le corrigé (45 empreintes conformes ; verify 54/54 starter et 54/54 corrigé selon leurs attentes distinctes ; retrait de droit à UID de pod stable ; arrêt du PDP et timeout ~2,02 s sans suppression ; aucun corrigé dans `student/` ; RS256 nominal concordant avec OpenSSL sur fixture locale).
- **PERDU** : aucun.
- **REPORTÉ (backlog, non bloquant)** : correction documentaire des décomptes S0 ; preuve de l'image OPA réellement exécutée ; rotation JWKS ; Windows natif ; HA ; TLS PEP->OPA.
- **Précision** : C5 et C8 qualifient la chaîne testée, PEP compris.
- **Compteur** : 2/7. Pas d'itération 3 nécessaire sauf décision du propriétaire.

