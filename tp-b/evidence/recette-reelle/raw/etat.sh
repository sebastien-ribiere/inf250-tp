#!/bin/bash
# usage: etat.sh <kubeconfig> ; UID des namespaces + hash des UID d'objets (hors evenements) par namespace ; aucune valeur de secret lue
KC=$1; K="kubectl --kubeconfig $KC --context inf250"
R=configmaps,secrets,serviceaccounts,services,deployments,replicasets,pods,networkpolicies,roles,rolebindings
for ns in nereide-app nereide-tests tiers-demo; do
  uid=$($K get ns $ns -o jsonpath='{.metadata.uid}' 2>/dev/null || echo ABSENT)
  h=$($K -n $ns get $R -o jsonpath='{range .items[*]}{.kind}/{.metadata.name}={.metadata.uid}{"\n"}{end}' 2>/dev/null | sort | sha256sum | cut -c1-16)
  n=$($K -n $ns get $R -o name 2>/dev/null | wc -l)
  echo "$ns uid=$uid objets=$n hashUID=$h"
done
$K get crd widgets.tiers.example.com -o name 2>/dev/null || echo "crd widgets: ABSENT"
