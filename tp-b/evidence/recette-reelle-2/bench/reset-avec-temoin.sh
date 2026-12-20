#!/bin/bash
# reset du pack avec garde du temoin inter-namespace : usage reset-avec-temoin.sh <uid-temoin-attendu> [--dry]
# --dry : n'appelle PAS reset.ps1 (sert a prouver le refus du banc).
want=$1; mode=$2
cd ~/src/INF250/tp-b-hardening
guard-witness.sh tiers-demo tiers-cm "$want" "immediatement-avant-reset" || { echo "RESET NON LANCE (refus du banc)"; exit 3; }
[ "$mode" = "--dry" ] && { echo "(--dry : reset.ps1 non appele)"; exit 0; }
pwsh -NoProfile ./scripts/reset.ps1 -SocleRoot "$BENCH_SOCLE" -Kubeconfig "$BENCH_KUBECONFIG" -Instance inf250 -ConfirmInstance inf250 2>&1 | grep -vE "^    (events|endpoints)"
exit ${PIPESTATUS[0]}
