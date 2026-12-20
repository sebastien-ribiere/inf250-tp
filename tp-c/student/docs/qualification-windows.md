# Qualification Windows — NON FAITE (à exécuter par le formateur avant tout usage sous Windows)
Prérequis : PowerShell 7, Docker Desktop, minikube, kubectl, helm, git ; socle `private-cloud-lab` au commit `1a89797346a9c21337324fa838ecb510d1fa957d` cloné proprement (bundle du TP B, `tp-b/base/`).
```powershell
cd <socle> ; pwsh ./lab.ps1 doctor  -Instance inf250-c -PortOffset 400
pwsh ./lab.ps1 install -Instance inf250-c -PortOffset 400
$S = (Get-Location).Path ; $KC = Join-Path $S '.work/instances/inf250-c/kubeconfig'
cd <tp-c>/student
pwsh ./scripts/install.ps1      -SocleRoot $S -Kubeconfig $KC
pwsh ./scripts/verify.ps1       -SocleRoot $S -Kubeconfig $KC -Expect before -Report .\verify-before.json
# formateur : charger le corrige (instructor/solution/10-orders.rego) puis
pwsh ./scripts/apply-policy.ps1 -SocleRoot $S -Kubeconfig $KC -File <tp-c>/instructor/solution/10-orders.rego
pwsh ./scripts/verify.ps1       -SocleRoot $S -Kubeconfig $KC -Expect after  -Report .\verify-after.json
pwsh ./scripts/reset.ps1        -SocleRoot $S -Kubeconfig $KC -ConfirmInstance inf250-c
pwsh <socle>/lab.ps1 destroy -Instance inf250-c -PortOffset 400 -ConfirmInstance inf250-c
```
Points à vérifier : droits du kubeconfig (le test `TARGET_KUBECONFIG_NOT_PRIVATE` n'existe que sous Linux : contrôle manuel des ACL), fins de ligne des fichiers montés (LF), temporisations (`C7t` : 1,8–4,5 s), UTF-8 sans BOM. Tant que ces commandes n'ont pas été exécutées avec preuves, **Windows reste non qualifié**.
