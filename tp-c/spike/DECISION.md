# DECISION — PDP du TP C (Phase 1, spike)

> **MISE À JOUR (itération 2, arbitrage du propriétaire) : le PDP retenu est désormais OPA** (Kyverno Authz Server v0.4.0 abandonné : voir `../DECISION-P1.md`). Ce document reste la trace du spike Kyverno (phase 1).

- Date : 2026-12-20 — spike mené de 14:31:22 à ~14:42 (CET), **temps réel ≈ 11 min** sur un budget de 30 min (dont ≈ 2 min d'installation du socle, ≈ 4 min de mise au point, destruction ≈ 17 s ; recette complète exécutée 2 fois).
- Statut : **proposition de l'implémentation, avant contre-revue du Gardien** (pas de GO définitif).

## Verdict : spike CONCLUANT — PDP retenu : **Kyverno Authz Server, mode HTTP**

Les 4 preuves demandées sont obtenues en recette **réelle Linux** (instance jetable `inf250-c`, socle private-cloud-lab `1a89797…`), avec une identité **SIMULÉE** (JWT HS256 de test signé par un secret de test, **pas Keycloak**) :

| # | Preuve | Résultat |
|---|---|---|
| 1 | décision sur identité **et** action (lecteur `GET /orders/1`) | 200 ; anonyme 401 |
| 2 | action non autorisée refusée (lecteur `DELETE`) | 403 + aucune exécution protégée dans les logs backend ; gestionnaire `DELETE` (contrôle positif) 200 |
| 3 | refus par défaut | lecteur `PATCH`, gestionnaire hors chemins, rôle inconnu, aucun rôle → 403 |
| 4 | fail closed, PDP arrêté (`replicas=0`) | `DELETE` gestionnaire et `GET` lecteur → **503**, aucune action protégée exécutée, la commande existe toujours après relance du PDP |

Bonus (faisabilité des critères d'acceptation 5, 6, 8 ; **non acquis** au sens du TP) : jeton expiré / signature altérée / `alg=none` → 401 ; usurpation `x-authz-*` côté client ignorée ; retrait du droit `DELETE` dans la `ValidatingPolicy` effectif en ~4 s **sans redéployer le backend** (même UID de pod avant/après). Détail : `evidence/10-recette-spike.txt` (25 PASS, 0 FAIL).

## Raisons du choix (vs OPA)

- Une seule syntaxe de politique (CEL / `ValidatingPolicy`) déjà familière aux apprenants de Kyverno et du TP B ; politiques = CRD Kubernetes, donc versionnables/GitOps (Argo CD du socle) et **rechargées à chaud** sans toucher au backend.
- Mode HTTP natif : le backend (PEP) appelle le PDP par un simple `POST`, sans Envoy ni mesh. Image unique (~distroless), chart Helm officiel.
- Contrepartie assumée : projet jeune (voir limites). **Repli : OPA** (`openpolicyagent/opa` + Rego, `POST /v1/data/...`, API de décision stable et largement documentée) si la contre-revue juge v0.4.0 trop instable ; non évalué techniquement ici (hors budget, spike concluant → pas d'investigation supplémentaire).

## Versions et images (digests)

| Élément | Version | Digest / source |
|---|---|---|
| Kyverno Authz Server | chart `kyverno-authz-server` v0.4.0 (repo `https://kyverno.github.io/kyverno-authz`), appVersion v0.4.0 | image `ghcr.io/kyverno/kyverno-authz@sha256:6e0f0f57e557357929570f3329557029e659ce82ccab58cb04c4fbb115d9680d` |
| CRD `ValidatingPolicy` | `policies.kyverno.io` (v1, v1beta1, v1alpha1) | **appliquée depuis `main` de kyverno/kyverno, NON épinglée** → à épingler en phase 2 |
| Backend PEP (spike) | Python stdlib, `tp-c/spike/pep/app.py` | `python:3.12-alpine@sha256:3ed2b2d6f92e4b4fce1ae0ea0e6759f05799626387ec288962e947565ab7d3dc` |
| Socle | private-cloud-lab | SHA `1a89797346a9c21337324fa838ecb510d1fa957d`, Kubernetes v1.34.0 (minikube v1.39.0, Calico v3.31.7, Argo CD chart 10.20.4) |
| IdP cible (phase 2, NON intégré) | **Keycloak 26.8.3** (dernière release GitHub au 2026-12-20), mode `start-dev` | `quay.io/keycloak/keycloak:26.8.3@sha256:d4b6ba7b426d96b94d4b47d631d6eaa435c86a4857785491522aec92c51bc222` (digest d'index relevé, image non déployée ; à re-vérifier en phase 2). Realm importé par fichier JSON, 3 utilisateurs (lecteur, gestionnaire, + cas sans rôle). |

Relevé : `evidence/20-versions.txt`, `evidence/21-keycloak-candidat.txt`.

## Mode d'intégration (comment un backend PEP appelle le PDP)

1. Le backend authentifie lui-même (JWT : signature, `alg` imposé, `exp`) → sinon **401**. (Phase 2 : validation JWKS/RS256 émis par Keycloak.)
2. Il construit **lui-même** une requête HTTP brute (`METHOD /path`, `Host`, et en-têtes `x-authz-subject` / `x-authz-roles` issus **uniquement des claims vérifiés** ; tout en-tête d'identité du client est ignoré) et l'envoie en `POST /` au PDP (`http://kyverno-authz-server.kyverno:9081/`) **avec cette requête brute en corps** (mode `nestedRequest: true`, défaut du chart).
3. Réponse du PDP : **200 = allow**, **403 = deny** (corps = motif). Toute autre réponse, erreur réseau, timeout (2 s) → **503, refus (fail closed)**.
4. L'action protégée n'est exécutée qu'après un 200 explicite.

Politique (`policies/orders-policy.yaml`) : une seule `ValidatingPolicy` mode `HTTP`, expression ternaire `règles d'autorisation ? Allowed : Denied`, donc **deny catch-all explicite**.

## Limites et pièges découverts

1. **Défaut = ALLOW côté serveur** : si aucune policy ne matche (`matchConditions`) ou aucune ne rend de résultat, kyverno-authz v0.4.0 répond **200** (`source=default`). Observé (`policies/variant-no-catchall.yaml`, `PATCH /unknown/x` → decision=allow). Le « refus par défaut » doit donc être **écrit dans la policy** (catch-all sans `matchConditions`) et testé ; à protéger en phase 2 par un test de non-régression et, au besoin, par `config.http.outputExpression` (non exploré).
2. Le serveur n'expose que **`POST /`** : le mode non imbriqué (`nestedRequest: false`) est inutilisable pour un PEP (404 sur tout autre chemin, constaté) ; il faut le mode imbriqué ou `inputExpression`.
3. Projet **en phase de développement** (avertissement du README upstream), versions 0.x : API/CRD susceptibles de bouger ; le serveur surveille `v1alpha1` (avertissement de dépréciation, fonctionne). CRD non épinglée.
4. Le PDP ne valide pas les JWT : l'authentification reste au PEP. Python stdlib ne sait pas vérifier RS256 : phase 2 → bibliothèque (PyJWT) ou autre langage ; le spike n'a testé que HS256 simulé.
5. Non testés : timeout PDP « trou noir » (réseau coupé sans refus de connexion — seul l'arrêt du pod / absence d'endpoints l'a été), haute disponibilité (1 réplica), performances, TLS PEP→PDP, journalisation d'audit/événements K8s, `NetworkPolicy` limitant l'accès au PDP (à faire en phase 2 : sinon n'importe quel pod peut interroger le PDP).
6. Certificat du webhook de validation : auto-signé statique jetable (pas de cert-manager). Arrêt de l'instance : pas de persistance.
7. **Preuves SIMULÉES vs RÉELLES** : réel = cluster Linux, PDP, backend, politiques, arrêt du PDP ; simulé = identités (JWT de test, secret factice `spike-test-secret-not-a-real-key`), absence d'IdP. **Windows non qualifié** (aucune exécution Windows).
8. Écart noté : `kubectl` client 1.36 vs cluster 1.34 (avertissement du socle), sans effet.

## Isolation et hygiène

Instance `inf250-c` (profil minikube dédié, kubeconfig canonique privé `<clone>/.work/instances/inf250-c/kubeconfig`, mode 0600), socle cloné proprement depuis `~/src/INF250/base` (non modifié, SHA inchangé, 0 modification). `~/.kube/config` : sha256 `db5c46ff…afadb` et mtime `1797751232` **identiques avant/après** ; profils `chaos-lab`, `opsboard-lab`, `pcl-recette-linux` et conteneurs tiers inchangés. Instance détruite par `lab.ps1 destroy -ConfirmInstance inf250-c` : 0 conteneur/volume/réseau `inf250-c` restant. Preuves : `evidence/00-*`, `30-apres-destruction.txt`, `31-destroy.log`.

## Reproduction

`lab.ps1 install -Instance inf250-c` → CRD ValidatingPolicy → `helm install kyverno-authz-server` (chart v0.4.0, `--set config.type=http`, cert statique) → `kubectl apply` policy + `pep/backend.yaml` (+ secret `jwt-test`, ConfigMap `pep-app` depuis `pep/app.py`) → `scripts/run-spike.sh` (port-forward 18080).
