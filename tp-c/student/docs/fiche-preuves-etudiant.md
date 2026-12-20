# Fiche de preuves — TP C (à rendre)
Nom : ……………………  Date : ……………………  Instance : inf250-c  (Linux)

| # | Critère | Commande / étape | Résultat observé (code HTTP, `X-Pep-Why`) | Preuve (extrait horodaté) |
|---|---|---|---|---|
| 1 | Anonyme → 401 | `verify -Stage C1` | | |
| 2 | Lecteur GET commande → 200 | `-Stage C2` | | |
| 3 | Lecteur DELETE → 403 (commande intacte) | `-Stage C3` | | |
| 4 | Gestionnaire DELETE → succès (commande supprimée) | `-Stage C4` | | |
| 5 | Jeton expiré / falsifié / mauvaise audience → 401 | `-Stage C5` | | |
| 6 | Retrait d'un droit = refus effectif, **sans redéploiement du backend** (même pod/UID) | `-Stage C6` | | |
| 7 | PDP indisponible → **503**, aucune action protégée | `-Stage C7` | | |
| 8 | En-têtes d'identité du client ignorés | `-Stage C8` | | |
| – | Refus sans politique / au redémarrage du PDP | `-Stage S0` | | |

Questions (3 lignes max chacune) :
1. Quelle différence entre 401, 403 et 503 ? Citez un test de chaque.
2. Que répond OPA sans règle `allow` applicable, et comment le PEP le traite-t-il ?
3. Durée réelle du timeout mesurée (C7t) : ……… ms. Pourquoi est-ce un compromis disponibilité/sécurité ?
4. Quel contrôle empêche l'usurpation par `X-Roles` : la politique ou le PEP ?
5. Une limite de cette architecture (ex. PDP unique, pas de TLS PEP→PDP) et une mitigation.
