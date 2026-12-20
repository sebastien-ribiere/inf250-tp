# Reprise manuelle — reset partiel
`reset.ps1` supprime les 3 namespaces un par un, chacun avec précondition d'UID. Si l'un échoue, `reset.ps1` s'arrête, affiche l'état partiel, puis refusera `NS_PARTIAL` tant qu'il ne reste que certains namespaces.
1. Contrôler l'UID courant : `kubectl --kubeconfig <KC> --context inf250-c get namespace <ns> -o jsonpath='{.metadata.uid}'`.
2. S'il est identique à l'UID affiché par `reset.ps1` (preuve de propriété : étiquette du pack + marqueur `inf250-pack-ownership`), supprimer avec la même précondition :
   `echo '{"apiVersion":"v1","kind":"DeleteOptions","preconditions":{"uid":"<UID>"}}' | kubectl --kubeconfig <KC> --context inf250-c delete --raw /api/v1/namespaces/<ns> -f -`
3. S'il diffère ou si la propriété n'est pas prouvée : **ne rien supprimer** (objet tiers). Jamais de `lab.ps1 destroy` automatique.
