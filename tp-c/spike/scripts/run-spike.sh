#!/usr/bin/env bash
# Preuves du spike TP C (SIMULE : JWT HS256 de test ; recette REELLE Linux sur instance jetable inf250-c).
# Prerequis : KUBECONFIG = kubeconfig canonique prive de l'instance inf250-c ; PDP + backend deployes (voir DECISION.md).
set -u
cd "$(dirname "$0")/.."
EV=evidence; mkdir -p $EV; OUT=$EV/10-recette-spike.txt; : > $OUT; : > $EV/11-backend-logs.txt
SECRET=spike-test-secret-not-a-real-key
say(){ echo "[$(date -Is)] $*" | tee -a $OUT; }
mk(){ python3 scripts/mkjwt.py $SECRET "$@"; }
call(){ # call LABEL METHOD PATH [TOKEN] [extra curl args...] -> affiche et memorise le code
  local label=$1 m=$2 p=$3 tok=${4:-}; shift 4 2>/dev/null || shift 3
  local resp; resp=$(curl -s -m 8 -w '\n%{http_code}' -X "$m" ${tok:+-H "Authorization: Bearer $tok"} "$@" localhost:18080$p)
  CODE=$(tail -1 <<<"$resp"); say "  $label : $m $p -> HTTP $CODE $(head -1 <<<"$resp")"
}
expect(){ if [ "$CODE" = "$1" ]; then say "  => PASS (attendu $1)"; else say "  => FAIL (attendu $1, obtenu $CODE)"; FAILS=$((FAILS+1)); fi; }
FAILS=0
logs(){ kubectl -n orders logs -l app=orders-backend --tail=-1 --since=${1:-600s} 2>&1; }
dump(){ { echo "##### $(date -Is) $1"; logs 900s; } >> $EV/11-backend-logs.txt; }
pf(){ pkill -f 'port-forward svc/orders-backend' 2>/dev/null; sleep 1; kubectl -n orders port-forward svc/orders-backend 18080:80 >/dev/null 2>&1 & sleep 3; }
reset_backend(){ dump "avant reset backend"; kubectl -n orders rollout restart deploy/orders-backend >/dev/null; kubectl -n orders rollout status deploy/orders-backend --timeout=150s >/dev/null
  for i in $(seq 1 30); do [ "$(kubectl -n orders get pod -l app=orders-backend --no-headers | wc -l)" = 1 ] && break; sleep 2; done; pf; }

say "=== contexte : $(kubectl get nodes -o name) ; PDP image: $(kubectl -n kyverno get deploy kyverno-authz-server -o jsonpath='{.spec.template.spec.containers[0].image}')"
kubectl apply -f policies/orders-policy.yaml >/dev/null; sleep 4; reset_backend
BACKEND_POD0=$(kubectl -n orders get pod -l app=orders-backend -o jsonpath='{.items[0].metadata.uid}')
R=$(mk alice reader 300); M=$(mk bob manager 300)

say "=== 1. decision fondee sur identite ET action"
call "lecteur alice" GET /orders/1 "$R"; expect 200
call "anonyme" GET /orders/1 ""; expect 401
say "=== 2. action non autorisee refusee (lecteur DELETE)"
call "lecteur alice" DELETE /orders/1 "$R"; expect 403
if logs | grep -q 'PROTECTED_ACTION_EXECUTED DELETE order=1 by=alice'; then say "  => FAIL : action executee pour alice"; FAILS=$((FAILS+1)); else say "  => PASS : aucune execution protegee pour alice (log backend)"; fi
call "gestionnaire bob (controle positif)" DELETE /orders/2 "$M"; expect 200
say "=== 3. refus par defaut"
call "lecteur PATCH (aucune regle)" PATCH /orders/1 "$R"; expect 403
call "gestionnaire GET chemin hors regles" GET /admin/secrets "$M"; expect 403
INTERN=$(mk eve intern 300); call "role inconnu GET" GET /orders/1 "$INTERN"; expect 403
NOROLE=$(mk zed "" 300); call "aucun role GET" GET /orders/1 "$NOROLE"; expect 403
say "--- piege : policy SANS catch-all (aucune policy ne matche) => ALLOW par defaut cote PDP"
kubectl apply -f policies/variant-no-catchall.yaml >/dev/null; sleep 4
call "lecteur PATCH /unknown, policy partielle" PATCH /unknown/x "$R"; say "  (backend: $(logs 60s | grep 'path=/unknown/x' | tail -1)) => ALLOW par defaut observe si decision=allow"
kubectl apply -f policies/orders-policy.yaml >/dev/null; sleep 4
call "idem apres restauration du catch-all" PATCH /unknown/x "$R"; expect 403

say "=== criteres voisins (preuves de faisabilite, criteres du TP NON acquis a ce stade)"
EXP=$(mk alice reader -10); call "jeton expire" GET /orders/1 "$EXP"; expect 401
TAMP="${R%.*}.AAAA$(echo -n x)"; call "jeton signature alteree" GET /orders/1 "$TAMP"; expect 401
NONE="$(echo -n '{"alg":"none","typ":"JWT"}' | base64 -w0 | tr '+/' '-_' | tr -d =).$(echo -n '{"sub":"x","roles":["manager"],"exp":9999999999}' | base64 -w0 | tr '+/' '-_' | tr -d =)."
call "jeton alg=none" GET /orders/1 "$NONE"; expect 401
call "usurpation en-tetes (lecteur + x-authz-roles: manager)" DELETE /orders/1 "$R" -H 'x-authz-roles: manager' -H 'x-authz-subject: bob'; expect 403
call "usurpation en-tetes (anonyme + x-authz-roles: manager)" DELETE /orders/1 "" -H 'x-authz-roles: manager'; expect 401
call "gestionnaire DELETE avant retrait de droit" DELETE /orders/1 "$M"; expect 200
kubectl apply -f policies/orders-policy.yaml >/dev/null
reset_backend; BACKEND_POD1=$(kubectl -n orders get pod -l app=orders-backend -o jsonpath='{.items[0].metadata.uid}')
kubectl apply -f policies/variant-no-delete.yaml >/dev/null; sleep 4
BACKEND_POD2=$(kubectl -n orders get pod -l app=orders-backend -o jsonpath='{.items[0].metadata.uid}')
call "gestionnaire DELETE apres retrait du droit dans la policy (backend NON redeploye : pod $BACKEND_POD2 == $BACKEND_POD1)" DELETE /orders/1 "$M"; expect 403
[ "$BACKEND_POD1" = "$BACKEND_POD2" ] && say "  => PASS : meme pod backend avant/apres changement de policy" || { say "  => FAIL pod different"; FAILS=$((FAILS+1)); }
kubectl apply -f policies/orders-policy.yaml >/dev/null; sleep 4
call "gestionnaire DELETE apres restauration" DELETE /orders/1 "$M"; expect 200

say "=== 4. fail closed : PDP arrete"
reset_backend; M=$(mk bob manager 300); R=$(mk alice reader 300)
call "PDP up : lecteur GET /orders/2" GET /orders/2 "$R"; expect 200
kubectl -n kyverno logs deploy/kyverno-authz-server --since=900s > $EV/12-pdp-logs-avant-arret.txt 2>&1; kubectl -n kyverno scale deploy/kyverno-authz-server --replicas=0 >/dev/null; kubectl -n kyverno wait --for=delete pod -l app.kubernetes.io/component=authz-server --timeout=90s >/dev/null 2>&1
say "  PDP arrete : $(kubectl -n kyverno get pods -l app.kubernetes.io/component=authz-server --no-headers 2>&1 | head -1)"
T0=$(date +%s)
call "gestionnaire DELETE /orders/2 (PDP arrete)" DELETE /orders/2 "$M"; expect 503
call "lecteur GET /orders/2 (PDP arrete)" GET /orders/2 "$R"; expect 503
call "anonyme (PDP arrete)" GET /orders/2 ""; expect 401
if logs "$(( $(date +%s)-T0+5 ))s" | grep -q PROTECTED_ACTION_EXECUTED; then say "  => FAIL : une action protegee a ete executee PDP arrete"; FAILS=$((FAILS+1)); else say "  => PASS : aucune action protegee executee pendant l'indisponibilite (log backend)"; fi
kubectl -n kyverno scale deploy/kyverno-authz-server --replicas=1 >/dev/null; kubectl -n kyverno rollout status deploy/kyverno-authz-server --timeout=120s >/dev/null; sleep 6
call "PDP restaure : lecteur GET /orders/2 (la commande 2 existe toujours)" GET /orders/2 "$R"; expect 200
say "=== bilan : $FAILS echec(s)"
dump "fin"
kubectl -n kyverno logs deploy/kyverno-authz-server --since=900s > $EV/12-pdp-logs.txt 2>&1
exit $FAILS
