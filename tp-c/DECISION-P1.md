# TP C — Itération 2 : BLOCAGE P1 (Kyverno Authz Server v0.4.0) — arbitrage du propriétaire demandé

Date : 2026-12-20. Statut : **voie Kyverno ARRÊTÉE** conformément à la consigne du propriétaire (« si le contrat de réponse ne permet pas de distinguer de façon fiable une autorisation explicite d'une absence de décision, ne bricole pas : arrête cette voie, consigne la preuve reproductible, remonte le blocage pour arbitrage du repli OPA »). OPA **non implémenté** (décision du propriétaire).

## Constat
Le PEP doit n'accepter qu'une décision *allow* positive et identifiable. Avec Kyverno Authz Server v0.4.0 (mode HTTP), ce n'est pas possible :

1. **Source** (`pkg/cel/libs/authz/http/types.go`, tag v0.4.0) : `type CheckResponseOk struct{}` — la réponse « allow » est une structure **vide** ; `http.Allowed()` ne peut porter ni marqueur, ni identifiant de politique, ni en-tête.
2. **Source** (`pkg/authz/http/authorizer.go`) : quand le moteur ne rend aucun résultat (`result == nil`), le serveur fabrique lui-même `CheckResponse{Ok: &CheckResponseOk{}}` (métrique `source=default`) puis applique la **même** expression de sortie (`config.http.outputExpression`, qui ne reçoit que `object` = la réponse) : impossible de les distinguer côté sortie.
3. **Preuve expérimentale** (`instructor/scripts/prove-p1-contract.ps1`, instance `inf250-c`, requête `DELETE` brute en mode `nestedRequest`, comparaison octet pour octet statut + en-têtes hors `Date` + corps) :

| Cas | Statut | Corps | Empreinte |
|---|---|---|---|
| A — **aucune politique** | 200 | vide | `ab0b74adec1ed1d1…` |
| B — politique `http.Allowed().Response()` (allow **explicite**) | 200 | vide | `ab0b74adec1ed1d1…` (**identique à A**) |
| D — politique dont `matchConditions` ne correspond pas | 200 | vide | `ab0b74adec1ed1d1…` (**identique à A**) |
| C — `http.Denied("not allowed")` | 403 | `not allowed` | `9b784df7…` |
| E — erreur CEL à l'exécution | 500 | `index out of bounds: 0` | `c8378b26…` |

→ **Une absence de décision (politique absente, non encore chargée, ou ne correspondant pas) est indiscernable, octet pour octet, d'une autorisation explicite.** Seuls *deny* (403) et *erreur* (500) sont identifiables. `evidence/p1/p1-contract-proof.json`.

## Ce qui a été essayé puis REJETÉ (« ne pas bricoler »)
- **Deny catch-all dans la politique** (spike, iteration 1) : nécessaire mais **insuffisant** — il ne couvre pas « politique absente / pas encore chargée / règle deny par défaut indisponible », où le serveur répond Ok.
- **Canari côté PEP** (requête refusée par construction, attendre un 403 avant chaque décision, `student/app/pep.py`) : il *infère* qu'une politique est chargée mais n'identifie pas l'autorisation elle-même ; **non atomique** (la politique peut disparaître/changer entre le canari et la décision : TOCTOU) ; double l'appel PDP. Ce n'est pas une autorisation explicite : **non retenu comme garantie**. Il reste dans le code uniquement comme trace de l'essai ; effet observé sans politique : 503 `pdp-sans-politique-effective` (`evidence/p1/p1-keycloak-authn-sans-pdp.txt`), aucune action exécutée.
- **Readiness probe** : insuffisante par principe (elle ne dit rien de l'état des politiques). Essai de démarrage : politique deny-all chargée, pod PDP supprimé, 1 040 sondes à ~20 ms via le Service pendant ~40 s → `403 = 1000`, `ConnectionRefused = 13`, `Timeout = 8`, **aucune réponse 200** (`evidence/p1/p1-startup-poll.json`). **Une seule exécution** : la fenêtre « serveur à l'écoute avant chargement des politiques » n'a pas été observée mais n'est **pas exclue** (le journal du PDP montre « HTTP Server starting » avant « Starting workers »). Le cas « politique absente au démarrage » est, lui, **prouvé permissif** (cas A).

## Conséquence
Avec ce contrat, le refus par défaut **ne peut pas être garanti par le PDP** ; il reposerait sur des heuristiques du PEP. Les critères 2 à 4, 6 à 8 (qui supposent une autorisation explicite et un refus effectif sans politique) ne peuvent pas être qualifiés proprement avec Kyverno v0.4.0.

## Demande d'arbitrage
Repli candidat **OPA** (Rego `default allow := false`, réponse `{"result": true}` explicite ; sans règle ou sans bundle chargé, la clé est **absente/indéfinie** et le PEP refuse faute de `true` explicite) — à confirmer par le propriétaire avant tout travail. Alternative : accepter Kyverno avec un risque résiduel documenté (déconseillé). Tout le reste de l'architecture (Keycloak, PEP, NetworkPolicy, scripts d'ownership, tests) est indépendant du PDP et réutilisable.

## Addendum — résolution (arbitrage du propriétaire : repli OPA)
Le propriétaire a autorisé le repli OPA ; Kyverno Authz v0.4.0 est abandonné comme PDP, ce document et `evidence/p1/` restent la justification. Avec OPA le contrat est discriminant, prouvé en réel : sans politique `{}` (indéfini) ; `default allow := false` -> `{"result":false}` ; allow -> `{"result":true}` (`evidence/recette-2/p1-opa-contract-proof.json`). Le PEP n'accepte que `{"result": true}`. Refus effectif au démarrage prouvé par sondes denses pendant 6 redémarrages du PDP (0 x 200) : `evidence/recette-2/verify-avant.json` et `verify-apres.json`, étapes S0.5 / S0.7. Réserve : 6 runs ne sont pas une preuve exhaustive de toutes les fenêtres de démarrage.
