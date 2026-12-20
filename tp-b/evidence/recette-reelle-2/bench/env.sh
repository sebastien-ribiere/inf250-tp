# source ce fichier : active le banc (shim en tete du PATH). Le kubeconfig est celui de l'instance jetable inf250.
export BENCH_REAL_KUBECTL=/usr/local/bin/kubectl
export BENCH_SOCLE=$HOME/src/INF250/base/private-cloud-lab
export BENCH_KUBECONFIG=$BENCH_SOCLE/.work/instances/inf250/kubeconfig
export BENCH_CONTEXT=inf250
export BENCH_DIR=$HOME/src/INF250/tp-b-hardening/evidence/recette-reelle-2/bench
export BENCH_KLOG=$HOME/src/INF250/tp-b-hardening/evidence/recette-reelle-2/raw/kubectl-calls.log
unset KUBECONFIG
export PATH=$BENCH_DIR/shim:$BENCH_DIR:$PATH
export BENCH_IDENTITY_KUBECONFIG=$HOME/src/INF250/tp-b-hardening/.work/backend-identity.kubeconfig
