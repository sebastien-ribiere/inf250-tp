#!/bin/bash
# cas de refus reel de reset.ps1 : <libelle>|<ns>|<manifeste YAML>|<code attendu>
cd ~/src/INF250/tp-b-hardening; E=evidence/recette-reelle
SR=~/src/INF250/base/private-cloud-lab; KC=$SR/.work/instances/inf250/kubeconfig; K="kubectl --kubeconfig $KC --context inf250"
TUID=$($K -n tiers-demo get cm tiers-cm -o jsonpath='{.metadata.uid}')
run_case() { local label="$1" ns="$2" yaml="$3" expect="$4" cleanup="$5"
  echo; echo "######## CAS $label : attendu REFUS[$expect] ($(date -Is))"
  echo "$yaml" | $K apply -f - 2>&1 | sed 's/^/  creation tiers: /'
  sleep 2
  echo "-- etat AVANT"; $E/raw/etat.sh $KC | sed 's/^/   /'
  out=$(pwsh -NoProfile ./scripts/reset.ps1 -SocleRoot $SR -Kubeconfig $KC -Instance inf250 -ConfirmInstance inf250 2>&1); rc=$?
  echo "-- sortie reset (rc=$rc) :"; echo "$out" | grep -E "REFUS|ERROR|erreur|suppression|supprime" | cut -c1-400 | sed 's/^/   /'
  echo "$out" | grep -q "REFUS\[$expect\]" && echo "   => RESULTAT: PASS (cause exacte REFUS[$expect])" || echo "   => RESULTAT: FAIL (REFUS[$expect] absent)"
  echo "$out" | grep -qiE "suppression du namespace" && echo "   => ALERTE: une suppression a ete tentee" 
  echo "-- etat APRES"; $E/raw/etat.sh $KC | sed 's/^/   /'
  eval "$cleanup" 2>&1 | sed 's/^/  nettoyage: /'
}
run_case "configmap-sans-etiquette (nereide-tests)" nereide-tests "apiVersion: v1
kind: ConfigMap
metadata: {name: tiers-orphan-cm, namespace: nereide-tests}
data: {k: v}" INVENTORY_UNATTRIBUTED "$K -n nereide-tests delete cm tiers-orphan-cm"
run_case "secret-sans-etiquette (nereide-app)" nereide-app "apiVersion: v1
kind: Secret
metadata: {name: tiers-orphan-secret, namespace: nereide-app}
stringData: {x: factice}" INVENTORY_UNATTRIBUTED "$K -n nereide-app delete secret tiers-orphan-secret"
run_case "serviceaccount-sans-etiquette (nereide-app)" nereide-app "apiVersion: v1
kind: ServiceAccount
metadata: {name: tiers-orphan-sa, namespace: nereide-app}" INVENTORY_UNATTRIBUTED "$K -n nereide-app delete sa tiers-orphan-sa"
run_case "service-sans-etiquette (nereide-tests)" nereide-tests "apiVersion: v1
kind: Service
metadata: {name: tiers-orphan-svc, namespace: nereide-tests}
spec: {ports: [{port: 80}]}" INVENTORY_UNATTRIBUTED "$K -n nereide-tests delete svc tiers-orphan-svc"
run_case "deployment-sans-etiquette (nereide-tests)" nereide-tests "apiVersion: apps/v1
kind: Deployment
metadata: {name: tiers-orphan-dep, namespace: nereide-tests}
spec:
  replicas: 0
  selector: {matchLabels: {a: b}}
  template:
    metadata: {labels: {a: b}}
    spec: {containers: [{name: c, image: 'busybox@sha256:5b0da975d434fb4475a57a353c505122dffbe8b066b7414a3a4391e20bc41028'}]}" INVENTORY_UNATTRIBUTED "$K -n nereide-tests delete deploy tiers-orphan-dep"
run_case "configmap-ownerRef-vers-objet-TIERS-vivant (nereide-tests)" nereide-tests "apiVersion: v1
kind: ConfigMap
metadata:
  name: tiers-orphan-owned-by-third
  namespace: nereide-tests
  ownerReferences: [{apiVersion: v1, kind: ConfigMap, name: tiers-cm, uid: $TUID}]
data: {k: v}" INVENTORY_UNATTRIBUTED "$K -n nereide-tests delete cm tiers-orphan-owned-by-third"
run_case "objet-de-type-INCONNU Widget CR (nereide-app)" nereide-app "apiVersion: tiers.example.com/v1
kind: Widget
metadata: {name: tiers-widget-in-pack, namespace: nereide-app}
spec: {a: 1}" INVENTORY_UNKNOWN_OBJECT "$K -n nereide-app delete widget tiers-widget-in-pack"
run_case "etiquette-autre-pack (nereide-app)" nereide-app "apiVersion: v1
kind: ConfigMap
metadata: {name: tiers-other-pack, namespace: nereide-app, labels: {inf250.cesi/pack: autre-pack}}
data: {k: v}" INVENTORY_FOREIGN_LABEL "$K -n nereide-app delete cm tiers-other-pack"
run_case "gere-par-autre-outil managed-by (nereide-app)" nereide-app "apiVersion: v1
kind: ConfigMap
metadata: {name: tiers-managed, namespace: nereide-app, labels: {app.kubernetes.io/managed-by: helm}}
data: {k: v}" INVENTORY_FOREIGN_MANAGER "$K -n nereide-app delete cm tiers-managed"
echo; echo "######## FIN $(date -Is)"
