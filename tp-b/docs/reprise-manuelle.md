# Reprise manuelle de `reset.ps1` (échec du second DELETE)

`reset.ps1` supprime d'abord `nereide-app`, puis `nereide-tests`, chacun protégé par l'UID prouvé. Toutes les vérifications ont lieu avant le premier
DELETE, mais un incident serveur peut survenir **entre** les deux suppressions. Le script affiche alors `ETAT PARTIEL`, le namespace restant et son UID
prouvé, et `REPRISE MANUELLE`. Relancer `reset.ps1` est refusé (`REFUS[NS_PARTIAL]`) : un seul namespace du pack subsiste, état volontairement non automatisé.

## Procédure (namespace restant = `<ns>`, UID prouvé = `<UID>` affiché par le script)
1. Contrôler que le namespace est toujours celui que le pack avait prouvé (kubeconfig canonique de l'instance `inf250`, jamais `~/.kube/config`) :
   ```sh
   kubectl --kubeconfig <socle>/.work/instances/inf250/kubeconfig --context inf250 get namespace <ns> -o jsonpath='{.metadata.uid}'
   ```
   Si l'UID **diffère** de `<UID>` : le namespace a été recréé par un tiers. **Ne rien supprimer.**
2. Si l'UID est identique, supprimer avec la même précondition (le serveur refuse avec 409 si l'UID a changé entre-temps) :
   ```sh
   echo '{"apiVersion":"v1","kind":"DeleteOptions","preconditions":{"uid":"<UID>"}}' | \
     kubectl --kubeconfig <socle>/.work/instances/inf250/kubeconfig --context inf250 delete --raw /api/v1/namespaces/<ns> -f -
   ```
   PowerShell : `'{"apiVersion":"v1","kind":"DeleteOptions","preconditions":{"uid":"<UID>"}}' | kubectl --kubeconfig <...> --context inf250 delete --raw /api/v1/namespaces/<ns> -f -`
3. Vérifier : `kubectl --kubeconfig <...> --context inf250 get namespace nereide-app nereide-tests` doit répondre `NotFound` pour les deux ; puis `install.ps1` peut repartir à neuf.

## Objets non attribués (refus `INVENTORY_UNATTRIBUTED`)
Tout objet créé par un étudiant dans `nereide-app`/`nereide-tests` doit porter le label `inf250.cesi/pack: tp-b-hardening` (ou descendre par `ownerReferences`
d'un objet qui le porte), sinon `reset.ps1` refuse sans rien supprimer. Remède : étiqueter l'objet
(`kubectl ... label <type> <nom> inf250.cesi/pack=tp-b-hardening -n <ns>`) **ou** le supprimer soi-même après contrôle de son propriétaire, puis relancer `reset.ps1`.
Les événements sont attribués s'ils concernent un objet attribué du namespace ou un objet qui n'existe plus ; ils disparaissent avec le namespace.
