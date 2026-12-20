# INF250 – TP B : durcir un workload Kubernetes local

*Cours « Sécurité du cloud » – CESI Dijon, MICSI 25-27.* Durée indicative : 2 h (B1–B3), +30 min (B4, extension).

## Scénario (fictif)
**Nereide** est une société de logistique fictive. Son application de suivi de commandes tourne dans l'instance Kubernetes
locale `inf250` : un **frontend**, un **backend HTTP interne** et des données fictives (aucune base persistante). Un audit
a relevé des **catégories de défauts** : droits excessifs et segmentation insuffisante. Vous reproduisez ces défauts en
local, puis vous corrigez les contrôles.

> **Précaution de vocabulaire.** RBAC Kubernetes n'est *pas* l'équivalent exact d'IAM d'un fournisseur cloud : il est
> purement additif (pas de règle « deny »), sans conditions ni fédération d'identités, et s'applique à l'API Kubernetes.
> Il illustre le **principe** du moindre privilège, pas le fonctionnement d'IAM.

Tout est fictif : le Secret `nereide-fake-credentials` ne protège rien. **Ne jamais afficher sa valeur** (c'est l'objet de l'exercice).

## Règles du TP
- Cible unique : l'instance **inf250**, via son **kubeconfig dédié** (`…/instances/inf250/kubeconfig`). Jamais `~/.kube/config`, jamais un autre cluster.
- Vous ne modifiez que le dossier `student/` (copie de `starter/`) ; `solution/` est réservé au formateur.
- Aucun service exposé publiquement, aucun accès hôte (hostPath, socket du moteur, privileged), aucune exemption « bricolée ».

## Mise en route (B0)
```powershell
$S  = '<chemin>/private-cloud-lab'                    # clone du socle (voir base/LISEZ-MOI.md)
$KC = "$S/.work/instances/inf250/kubeconfig"           # chemin EXACT et prive, sinon les scripts refusent
Copy-Item -Recurse starter student
pwsh ./scripts/install.ps1 -SocleRoot $S -Kubeconfig $KC -Variant starter      # déploie les manifestes de depart (dossier starter/)
pwsh ./scripts/verify.ps1  -SocleRoot $S -Kubeconfig $KC -Expect after         # FAIL = controle encore absent
```
Pour appliquer **vos** manifestes : `kubectl --kubeconfig $KC --context inf250 apply -f student/` (toujours avec le kubeconfig dédié).
`reset.ps1 -SocleRoot $S -Kubeconfig $KC -ConfirmInstance inf250` supprime uniquement les deux namespaces du pack (`nereide-app`, `nereide-tests`).

**À faire en B0 :** vérifier que le frontend répond, relever les contrôles absents (liste des `FAIL` de `verify.ps1`), et
expliquer pourquoi chaque ligne est un défaut.

## B1 – Moindre privilège (RBAC)
La ServiceAccount `backend` lit aujourd'hui la ConfigMap `nereide-backend-config` **et** les Secrets. Réduisez
`Role`/`RoleBinding` à la **seule ConfigMap nécessaire**. Prouvez : le droit requis fonctionne, les actions interdites échouent,
**sous l'identité du backend** (jeton propre de la ServiceAccount, pas votre compte admin).

<details><summary>Indice 1</summary>
Un Role énumère des <code>apiGroups</code>, <code>resources</code> et <code>verbs</code>. Quels verbes le backend utilise-t-il vraiment ? <code>list</code> et <code>watch</code> sont-ils nécessaires pour lire <em>une</em> ConfigMap connue ?
</details>
<details><summary>Indice 2</summary>
Un Role peut restreindre une règle à des objets nommés (<code>resourceNames</code>). Les Secrets doivent disparaître de la règle.
</details>
<details><summary>Indice 3</summary>
<code>resourceNames</code> n'a d'effet que sur les verbes qui désignent un objet par son nom (<code>get</code>, <code>update</code>, <code>delete</code>…). Un <code>list</code> sans sélecteur de nom ne peut pas être restreint ainsi.
</details>

## B2 – Segmentation réseau (NetworkPolicy)
Aujourd'hui tout pod du namespace peut joindre le backend. Autorisez **uniquement frontend → backend**, sur le **port
nécessaire**. Sans casser le DNS ni le frontend. Preuve attendue : connexion positive du client autorisé **et** échec
réseau **borné** (timeout) du client non autorisé — pas une application indisponible.

<details><summary>Indice 1</summary>
Une NetworkPolicy ne s'applique qu'aux pods qu'elle sélectionne (<code>podSelector</code>). Sans politique : tout est ouvert. Avec une politique <code>Ingress</code> : seul ce qu'elle liste est accepté. Votre CNI (Calico) applique ces politiques.
</details>
<details><summary>Indice 2</summary>
Regardez les labels des pods (<code>kubectl get pods --show-labels</code>), notamment la clé <code>nereide.inf250.cesi/tier</code>. Pour la source, <code>from</code> accepte <code>podSelector</code>, <code>namespaceSelector</code>, <code>ipBlock</code>.
</details>
<details><summary>Indice 3 (bonus egress)</summary>
Si vous restreignez aussi la <em>sortie</em> du frontend, pensez à ce dont il a besoin pour <em>résoudre</em> le nom du backend (service DNS du cluster, UDP <strong>et</strong> TCP 53) : sans cela, le frontend « répond » mais ne peut plus joindre le backend.
</details>

## B3 – SecurityContext
Le backend (et le frontend) tournent en root avec les privilèges par défaut. Imposez : **non-root**,
**`allowPrivilegeEscalation: false`**, **capabilities retirées**, **seccomp `RuntimeDefault`** — et le service doit rester fonctionnel.

<details><summary>Indice 1</summary>
Certains champs existent au niveau du <em>pod</em>, d'autres du <em>conteneur</em> (<code>kubectl explain pod.spec.securityContext</code> / <code>…containers.securityContext</code>).
</details>
<details><summary>Indice 2</summary>
« Non-root » = <code>runAsNonRoot</code> <em>et</em> un UID explicite non nul. Les capabilities se retirent par <code>drop</code>.
</details>
<details><summary>Indice 3</summary>
Si le pod démarre mais ne sert plus : que peut écrire/écouter un UID quelconque ? (port &gt; 1024, répertoire d'écriture). Lisez les événements et les logs.
</details>

## B4 (extension) – Pod Security Admission
Appliquez le profil **restricted** au namespace `nereide-tests`. Un pod conforme doit être **accepté**, un manifeste non
conforme **rejeté** en **dry-run serveur** (`kubectl apply --dry-run=server`) — jamais déployé. Fixtures : `fixtures/b4/`.

<details><summary>Indice 1</summary>
PSA se pilote par des <strong>labels de namespace</strong> (<code>pod-security.kubernetes.io/&lt;mode&gt;</code>) : modes <em>enforce</em>, <em>audit</em>, <em>warn</em>. Vous pouvez d'abord tester en <em>warn</em>.
</details>
<details><summary>Indice 2</summary>
Pas d'exemption : si votre pod conforme est refusé, corrigez le pod, pas le namespace.
</details>

## Remarque sur le reset
Tout objet que vous créez dans `nereide-app`/`nereide-tests` doit porter le label `inf250.cesi/pack: tp-b-hardening` (ajoutez-le à vos manifestes, par exemple à votre
NetworkPolicy), sinon `reset.ps1` refuse de supprimer le namespace (`INVENTORY_UNATTRIBUTED`). Voir `docs/reprise-manuelle.md`.

## Rendu
Remplissez `docs/fiche-preuves-etudiant.md` (commandes + sorties, sans valeur de Secret).
