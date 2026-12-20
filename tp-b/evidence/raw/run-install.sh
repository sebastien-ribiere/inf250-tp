#!/bin/bash
cd ~/src/INF250/base/private-cloud-lab
E=~/src/INF250/tp-b-hardening/evidence/raw
s=$(date +%s); echo "DEPS_START $(date -Is)"
pwsh -NoProfile ./lab.ps1 deps -Instance inf250 -PortOffset 4200; echo "DEPS_EXIT $? duree=$(( $(date +%s)-s ))s"
s=$(date +%s); echo "INSTALL_START $(date -Is)"
pwsh -NoProfile ./lab.ps1 install -Instance inf250 -PortOffset 4200; echo "INSTALL_EXIT $? duree=$(( $(date +%s)-s ))s"
echo "END $(date -Is)"
