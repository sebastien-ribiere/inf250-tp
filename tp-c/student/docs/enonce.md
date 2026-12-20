# INF250 – TP C : Zero Trust — « avoir le droit de parler » ne veut pas dire « avoir le droit de tout faire »

*Durée : 60 à 90 minutes. Scénario fictif : **Nereide**, société de logistique. Données et comptes 100 % fictifs. Plateforme : Linux (Windows non qualifié).*

## Contexte
Dans les TP A et B, vous avez isolé et durci un workload. Ici, le service « suivi de commandes » est **déjà authentifié** (Keycloak) :
une identité reconnue peut donc *communiquer* avec le backend. Mais **être authentifié n'est pas être autorisé à tout faire**.
Un **lecteur** peut consulter les commandes ; seul un **gestionnaire** peut en supprimer.

Architecture fournie (vous n'avez **rien** à développer côté intégration) :

```
 client ──(jeton Keycloak)──▶ backend Nereide = PEP ──(identité + action)──▶ OPA = PDP ──▶ {"result": true | false}
                               │ valide signature, issuer, audience, expiration
                               │ ne lit JAMAIS les en-têtes d'identité du client (X-User, X-Roles…)
                               └ n'exécute l'action que sur {"result": true} EXPLICITE
```
- **PEP** (*Policy Enforcement Point*) = le backend : il **applique** la décision.
- **PDP** (*Policy Decision Point*) = OPA : il **décide**, d'après **votre politique Rego**.
- Contrat de sémantique : **401** non authentifié · **403** refus de politique (`{"result": false}`) · **503** PDP indisponible ou **sans décision explicite** (aucun effet métier).

## Comptes de test (fictifs)
| Utilisateur | Mot de passe | Rôles |
|---|---|---|
| `lea.lecteur` | `lea-tp-only` | reader |
| `marc.gestionnaire` | `marc-tp-only` | reader, manager |
| `sam.sansrole` | `sam-tp-only` | (aucun) |

## Mise en route (≈ 10 min, formateur : instance déjà créée)
```powershell
$S  = '<chemin du clone du socle>'
$KC = "$S/.work/instances/inf250-c/kubeconfig"        # DOIT être exactement ce chemin
pwsh ./scripts/install.ps1 -SocleRoot $S -Kubeconfig $KC         # plateforme, SANS aucune politique
pwsh ./scripts/verify.ps1  -SocleRoot $S -Kubeconfig $KC -Stage S0,C1   # observez : sans politique, tout est refusé (503)
```

## Votre travail : `policies/10-orders.rego` (package `nereide.authz`, règle `allow`)
Exigences : **E1** lecteur *ou* gestionnaire peut LIRE (`GET /orders`, `GET /orders/<id>`) · **E2** seul le gestionnaire peut SUPPRIMER (`DELETE /orders/<id>`) · **E3** tout le reste est refusé.
Chargez votre politique (le PDP seul redémarre, **le backend n'est jamais redéployé**) :
```powershell
pwsh ./scripts/apply-policy.ps1 -SocleRoot $S -Kubeconfig $KC
pwsh ./scripts/verify.ps1       -SocleRoot $S -Kubeconfig $KC          # FAIL = exigence pas encore satisfaite
```

### Étapes
1. **(10 min) Comprendre l'état de départ.** Lancez `verify.ps1 -Stage S0,C1,D`. Pourquoi un utilisateur *authentifié* reçoit-il **503** et non 403 ? Que renvoie OPA quand aucune règle `allow` ne s'applique ? (`X-Pep-Why` dans la sortie vous guide.)
2. **(15 min) E3 d'abord.** Faites en sorte que le PDP réponde **toujours explicitement**. Relancez `-Stage D` : les refus deviennent des **403**.
3. **(20 min) E1 puis E2.** Écrivez les règles `allow`. Testez avec `-Stage C2,C3,C4`.
4. **(10 min) Menaces.** `-Stage C5,C8` : jetons expirés/falsifiés, en-têtes d'identité forgés par le client. Ces tests passent-ils grâce à votre politique, ou grâce au PEP ? Justifiez.
5. **(10 min) Changer un droit à chaud.** Retirez le droit `DELETE` du gestionnaire dans votre fichier, `apply-policy.ps1`, constatez le **403** sans redéploiement du backend ; puis rétablissez-le. (`-Stage C6` automatise cette preuve avec une politique « tout retiré ».)
6. **(10 min) Panne.** `-Stage C7` : arrêt du PDP, puis PDP injoignable (paquets abandonnés). Notez la **durée réelle** du timeout mesurée et le code obtenu. Pourquoi 503 et jamais 200 ?
7. **(10 min) Preuves.** Complétez `docs/fiche-preuves-etudiant.md`.

## Indices progressifs (ne les ouvrez qu'au besoin)
<details><summary>Indice 1 — E3</summary>En Rego, une règle dont aucun corps n'est vrai est **indéfinie** : le PDP répond `{}` (pas de `result`). Il existe une construction pour donner une valeur par défaut à une règle.</details>
<details><summary>Indice 2 — E3</summary>Cherchez la forme `default <règle> := <valeur>` dans la documentation Rego (policy language, « Default Keyword »). La valeur doit être celle qui **refuse**.</details>
<details><summary>Indice 3 — E1</summary>Une règle `allow if { … }` est vraie quand toutes les conditions de son corps sont vraies. Variables d'entrée : `input.method`, `input.path`, `input.roles`. Fonctions utiles : `startswith(chaine, prefixe)`. Pour « l'un des rôles » : la construction d'itération `some <variable> in <collection>`, puis un test sur la variable.</details>
<details><summary>Indice 4 — E1/E2</summary>Plusieurs règles `allow` portant le même nom s'**additionnent** (OU logique). Dans une règle, les lignes s'additionnent en ET. Distinguez la **liste** (`/orders`) d'une **commande** (`/orders/<id>`).</details>
<details><summary>Indice 5 — E2</summary>Pour tester la présence d'un rôle précis : l'opérateur `in` (« "x" in input.roles »). N'autorisez pas la suppression sur la collection `/orders`, seulement sur `/orders/<id>`.</details>
<details><summary>Indice 6 — Rego invalide</summary>`apply-policy.ps1` restaure l'ancienne politique si OPA refuse votre fichier ; pendant ce temps, le PEP refuse tout (503) : c'est voulu.</details>

## Pour aller plus loin (hors temps)
Pourquoi ne pas faire confiance à un en-tête `X-Roles` posé par le client ? Que se passerait-il si le PEP interprétait « pas de réponse » comme « autorisé » ? Quelles limites a un PDP unique (disponibilité, TLS PEP→PDP, journal de décision) ?

*Windows : non qualifié. Voir `docs/qualification-windows.md` (commandes fournies, à exécuter par le formateur avant tout usage).*
