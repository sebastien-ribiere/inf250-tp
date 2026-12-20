#!/bin/bash
# garde du temoin : usage guard-witness.sh <ns> <configmap> <uid-attendu> <etape>
# exit 0 si le temoin est PRESENT et son UID == attendu ; exit 1 sinon (le banc refuse de poursuivre).
ns=$1; name=$2; want=$3; etape=$4
got=$(bk -n "$ns" get configmap "$name" -o jsonpath='{.metadata.uid}' 2>/dev/null); rc=$?
if [ $rc -ne 0 ] || [ -z "$got" ]; then echo "BANC REFUS[TEMOIN_ABSENT] ($etape, $(date -Is)) : $ns/$name introuvable"; exit 1; fi
if [ "$got" != "$want" ]; then echo "BANC REFUS[TEMOIN_UID_DIFFERENT] ($etape, $(date -Is)) : $ns/$name uid=$got attendu=$want"; exit 1; fi
echo "TEMOIN OK ($etape, $(date -Is)) : $ns/$name present, uid=$got (== attendu)"
