# Corrigé formateur — INF250 TP C (ne pas distribuer)

Corrigé : `instructor/solution/10-orders.rego` (complet) et `10-orders-sans-delete.rego` (critère 6 avec la vraie règle retirée). Le dossier `student/` ne contient aucun corrigé (`instructor/scripts/test-leak.ps1`).

## Raisonnement attendu
- **E3 en premier.** Sans règle `allow` applicable, OPA répond `{}` (résultat *indéfini*, pas de clé `result`) ; le PEP, qui n'accepte QUE `{"result": true}` ou `{"result": false}`, répond **503** (`why=pdp-error-no-result`) : ce n'est pas un refus de politique mais une absence de décision. `default allow := false` rend le refus **explicite** (403). Point pédagogique central (voir `DECISION-P1.md` : Kyverno v0.4.0 convertit l'absence de décision en *allow*, d'où l'abandon).
- **E1** : deux règles `is_read` (liste `/orders`, élément `/orders/<id>`) puis `allow` si un des rôles ∈ {reader, manager}. Piège : `startswith(path, "/orders/")` n'accepte pas la collection seule ; et `DELETE /orders` (collection) doit rester refusé (test D.4).
- **E2** : `DELETE` + préfixe `/orders/` + `"manager" in input.roles`. Plusieurs règles `allow` s'additionnent (OU).
- **Qui bloque quoi** : 401 (jeton absent/invalide/expiré/mauvaise audience/signature) et l'ignorance des en-têtes d'identité sont l'œuvre du **PEP**, pas de la politique (C5, C8 passent même avec une politique vide). 403 = politique. 503 = PDP indisponible ou sans décision explicite, **aucun effet métier**.

## Matrice de recette (attendu avant = politique du starter, après = corrigé)
| Test | Avant | Après |
|---|---|---|
| S0.1 PDP prêt sans politique (readiness) | PDP_READY | PDP_READY |
| S0.2–S0.8 sans politique / redémarrages PDP (3+3 rafales denses) | 0×200, aucune action | idem |
| C1 anonyme | 401 | 401 |
| C2 lecteur/gestionnaire GET | 503 | 200 |
| C3 lecteur DELETE | 503 (commande intacte) | 403 (commande intacte) |
| C4 gestionnaire DELETE | 503 | 200 + commande supprimée |
| C5 expiré / falsifié / alg=none / mauvaise audience | 401 | 401 |
| D refus par défaut (sans rôle, PATCH, chemin inconnu, DELETE collection) | 503 | 403 |
| C6 retrait de droit sans redéploiement (même pod/UID, même génération) | NON_DEMONTRABLE | RETRAIT_EFFECTIF |
| C7 PDP arrêté / injoignable (timeout mesuré ≈ 2,0 s) | 503 | 503 |
| C8 en-têtes d'identité forgés | 503 (lecteur) / 401 | 403 / 401 |
| N segmentation (client→PDP bloqué, backend→PDP, client→Keycloak) | = | = |

## Honnêteté des tests (à dire aux étudiants)
- **Identité métier** : jetons Keycloak obtenus par des **utilisateurs métier** (grant *password* du client public de test) ; **aucun compte administrateur Keycloak n'existe**. Le compte du kubeconfig dédié ne sert qu'à lancer les sondes dans le cluster (`kubectl exec` dans le pod `client`) et à observer l'état.
- **Ressource suivie** : le pod backend est identifié par son UID au début et toute lecture (état, journaux) revérifie cet UID (`BACKEND_POD_CHANGED` sinon). **Toute erreur de lecture est bloquante** (`LOG_READ_FAILED`, `BACKEND_STATE_UNREADABLE`) : elle n'est jamais interprétée comme « rien d'anormal ».
- **État métier** : lu sur un diagnostic local du pod (127.0.0.1:8081, joignable seulement par `kubectl exec`), pas déduit des seuls codes HTTP.
- **Timeout** : PDP rendu injoignable par une NetworkPolicy *egress* temporaire (paquets abandonnés, pas de refus de connexion) ; durée réelle mesurée côté client (C7t, bornes 1,8–4,5 s pour un timeout PEP de 2 s) ; la NetworkPolicy est supprimée par UID.
- **Limites** : PDP unique (pas de HA), pas de TLS PEP→PDP (protégé seulement par NetworkPolicy), pas d'authentification PEP→OPA, Keycloak en mode dev (H2 jetable), validation RS256 écrite en stdlib à but pédagogique, Rego chargé par ConfigMap + redémarrage du PDP (le backend n'est jamais touché ; un Rego invalide laisse l'ancienne politique et le PEP refuse pendant l'échec), image OPA `static`. Windows non qualifié. Kyverno Authz v0.4.0 n'est plus utilisé (voir `DECISION-P1.md`).
