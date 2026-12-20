# Corrigé formateur – INF250 TP B (ne pas distribuer)

Le corrigé complet est le dossier `solution/` ; la différence avec l'énoncé de départ s'obtient par
`diff -ru starter solution`. Cette page donne le raisonnement attendu, la matrice de recette et les pièges.

## Matrice de recette (attendu avant → après)
| Test (`verify.ps1`) | Avant | Après |
|---|---|---|
| B1.1 ConfigMap `nereide-backend-config` lue par la SA `backend` (jeton propre) | ALLOW | ALLOW |
| B1.2/B1.3 lecture / liste des Secrets par l'API | ALLOW | DENY |
| B1.4 autre ConfigMap | ALLOW | DENY |
| B2.1/B2.2 client autorisé / frontend → backend | OK | OK |
| B2.4 client non autorisé → backend | OK | DENY par **timeout** borné (< 15 s) |
| B2.3, B3.6 workload / chemin complet client→frontend→backend | OK | OK |
| B3.1 backend `id -u` | UID 0 | UID ≠ 0 (10001) |
| B3.2–B3.5 non-root, no-escalation, drop ALL, seccomp | NON | OUI |
| B4.2 pod conforme, dry-run serveur | ACCEPT | ACCEPT |
| B4.3 pod non conforme, dry-run serveur | ACCEPT | REJECT (`violates PodSecurity "restricted:v1.34"`) |

## Corrections attendues
- **B1** : `rules` = `configmaps`, `resourceNames: [nereide-backend-config]`, `verbs: [get]`. Point pédagogique : retirer `secrets`
  ne suffit pas, `configmaps` sans `resourceNames` donne encore accès à `nereide-frontend-site` (test B1.4). `list`/`watch`
  ne se restreignent pas par `resourceNames` : on ne les accorde que si le besoin est démontré.
- **B2** : NetworkPolicy `Ingress` sur `tier=backend`, source `tier=frontend`, TCP 8080. Le bonus egress sur le frontend doit
  autoriser DNS (kube-dns, UDP+TCP 53) sinon `B2.2/B2.3/B2.6` échouent : bon exercice de diagnostic.
  Le client autorisé porte volontairement la même étiquette de tier que le frontend (identité réseau, pas identité applicative).
- **B3** : `runAsNonRoot` + `runAsUser: 10001`, `seccompProfile: RuntimeDefault` (pod) ; `allowPrivilegeEscalation: false`,
  `capabilities.drop: [ALL]` (conteneur). `readOnlyRootFilesystem` est un bonus (un `emptyDir` couvre `/www`). L'image
  (busybox `httpd`, port 8080) tolère un UID arbitraire, donc **B3 est réalisable et B4 n'est pas réduit à une démo formateur**.
- **B4** : label `pod-security.kubernetes.io/enforce: restricted` (+ `enforce-version: v1.34`) sur `nereide-tests`. Jamais d'exemption.

## Honnêteté des tests (à dire aux étudiants)
- **Identité métier** : le jeton de la SA `backend` est obtenu par `kubectl create token` (TokenRequest, 10 min) avec le compte
  admin du kubeconfig dédié ; **tous les appels de test B1.1–B1.5 sont ensuite faits avec ce seul jeton, sans impersonation**.
  B1.6/B1.7 refont les appels *depuis le pod backend* avec son jeton monté (communication réelle). Le jeton n'est jamais affiché ni conservé.
- **Limite de la sonde B1.6/B1.7** : `wget` de busybox ne vérifie pas le certificat TLS de l'API ; c'est une sonde de laboratoire.
- **Timeout vs panne** : B2.4 n'est valide que si le backend est prêt, le client autorisé réussit, et que le client non autorisé
  résout le DNS et joint le frontend ; sinon `INVALIDE:controles` (échec du test, pas un « DENY »).
  La sonde est bornée (`timeout 6` + `wget -T 3` dans le pod, 25 s côté hôte).
- **Secret** : jamais lu ni affiché ; les sondes écrivent le corps de réponse dans `/dev/null` ou ne demandent que `-o name`.

## Pièges fréquents
1. `kubectl auth can-i --as=…` (impersonation admin) donne une réponse sur l'API mais ne prouve pas l'identité réelle du pod.
2. NetworkPolicy « default deny » ajoutée sans DNS : le frontend répond (`/`) mais `/cgi-bin/orders` renvoie 502.
3. `runAsNonRoot` sans `runAsUser` : le pod est refusé (« image has non-numeric user / will run as root ») ou démarre en root selon l'image.
4. Labels de tier modifiés par erreur : la politique ne sélectionne plus aucun pod et rien n'est filtré (le test B2.4 le montre).
5. RBAC ≠ IAM cloud : ne pas laisser les étudiants conclure que les deux sont équivalents (pas de deny explicite, pas de conditions).

## Barème indicatif (20 pts)
B0 relevé des défauts 3 · B1 6 · B2 6 · B3 5 · B4 (bonus) +3 · qualité de la fiche de preuves (sorties explicites, aucun Secret affiché) incluse dans chaque bloc.

## Limites connues du pack
Image unique busybox (pas d'application réelle) ; une seule réplique ; une seule exécution Linux qualifiée ; Windows non exécuté ici
(voir `docs/qualification-windows.md`) ; Argo CD, registre, Gateway, PostgreSQL du socle non utilisés ; Calico impose les NetworkPolicy
(un CNI qui les ignore rendrait B2.4 impossible à passer : le test le détecterait comme `OK` au lieu de `DENY-TIMEOUT`).

## Garde-fous et tests sur doubles (version corrigee)
- `tests/doubles/run-doubles.ps1` rejoue, sans cluster, la matrice avant/apres (26/26 + 4/4), le reset simule, 24 refus de ciblage et plus de 60 refus de namespaces/inventaire/suppression avec
  verification de la **cause exacte** (`REFUS[CODE]`), l'absence de mutation, la preservation des tiers, la course UID, le retour arriere borne et la fenetre B2.4.
- **B2.4** : la sonde du client non autorise tourne en arriere-plan ; pendant sa fenetre, des sondes du client autorise s'executent en continu. Il faut au moins une
  reponse autorisee COMPLETE a l'interieur de la fenetre et aucune sonde autorisee en echec qui la chevauche, sinon `INVALIDE:fenetre-*` (le test echoue).
- **A prouver au prochain passage reel (non verifie sur vrai serveur)** : `kubectl delete --raw /api/v1/namespaces/<ns> -f -` avec corps `DeleteOptions` portant
  `preconditions.uid` (comportement documente de l'API, simule seulement par le double) ; noms `cluster`/`user` du kubeconfig minikube ; mode 0600 du kubeconfig.

## Corrections de la 2e contre-revue
- **Flux JSON** : `kubectl create --dry-run=client -o json` sur un manifeste multi-documents imprime un objet JSON par ressource (pas de `List`). `install.ps1` decoupe ce flux
  (`ConvertFrom-JsonStream`), puis prouve avant toute mutation : exactement 2 objets, `kind: Namespace`, `apiVersion: v1`, noms `nereide-app` + `nereide-tests`
  (sinon `MANIFEST_INVALID`). Le double reproduit ce format (verifie que `ConvertFrom-Json` le refuse).
- **Attribution positive** : voir `Get-PackInventory` ; les objets crees par les etudiants doivent porter le label du pack (`docs/reprise-manuelle.md`).
  Choix documente : un evenement est accepte s'il concerne un objet attribue ou un objet qui n'existe plus (sinon les evenements des anciens pods, conserves ~1 h apres un
  `install solution`, bloqueraient tout reset) ; un evenement sans objet concerne identifiable, d'un autre namespace, ou visant un objet tiers vivant est refuse.
- **UID kube-system** : code retour verifie (`TARGET_CLUSTER_UID_UNREADABLE`, avant toute mutation). **Reprise manuelle** : `docs/reprise-manuelle.md`.
- Toujours non verifie sur vrai serveur : format exact des evenements (`involvedObject`/`regarding`), `delete --raw` avec `preconditions.uid`.
