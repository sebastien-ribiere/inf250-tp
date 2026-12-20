#!/bin/bash
# UID des namespaces + hash des UID d'objets (hors evenements) ; aucune valeur de secret lue ; passe par le wrapper bk
R=configmaps,secrets,serviceaccounts,services,deployments,replicasets,pods,networkpolicies,roles,rolebindings
for ns in nereide-app nereide-tests tiers-demo; do
  uid=$(bk get ns $ns -o jsonpath='{.metadata.uid}' 2>/dev/null || echo ABSENT)
  h=$(bk -n $ns get $R -o jsonpath='{range .items[*]}{.kind}/{.metadata.name}={.metadata.uid}{"\n"}{end}' 2>/dev/null | sort | sha256sum | cut -c1-16)
  n=$(bk -n $ns get $R -o name 2>/dev/null | wc -l)
  echo "$ns uid=$uid objets=$n hashUID=$h"
done
bk get crd widgets.tiers.example.com -o name 2>/dev/null || echo "crd widgets: ABSENT"
