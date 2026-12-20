#Requires -Version 7.0
<#
.SYNOPSIS  RECETTE REELLE (formateur) du TP C sur l'instance dediee inf250-c : doubles -> install -> verify AVANT (starter) -> verify APRES (corrige)
           -> retrait cible du droit DELETE (corrige sans DELETE) -> test de fuite -> refus de ciblage -> reset par UID.
           Mesure sha256+mtime de ~/.kube/config avant/apres (lecture seule). Chaque etape ecrit une trace horodatee dans -OutDir.
           NE DETRUIT JAMAIS l'instance (lab.ps1 destroy : manuel, hors de ce script).
.EXAMPLE   pwsh ./instructor/scripts/recette.ps1 -SocleRoot $S -Kubeconfig $KC -OutDir ./evidence/recette-1
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$SocleRoot, [Parameter(Mandatory)][string]$Kubeconfig, [Parameter(Mandatory)][string]$OutDir, [string]$Instance = 'inf250-c')
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$stu = Join-Path $root 'student'; $sc = Join-Path $stu 'scripts'; $sol = Join-Path (Join-Path $root 'instructor') 'solution'
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$gcfg = Join-Path (Join-Path ([Environment]::GetFolderPath('UserProfile')) '.kube') 'config'
function Get-Snap { if (Test-Path -LiteralPath $gcfg) { $f = Get-Item -LiteralPath $gcfg; "sha256=$((Get-FileHash -LiteralPath $gcfg -Algorithm SHA256).Hash.ToLowerInvariant()) mtime=$($f.LastWriteTimeUtc.ToString('o')) size=$($f.Length)" } else { 'absent' } }
$snapBefore = Get-Snap; "$(Get-Date -Format 'o') AVANT $snapBefore" | Set-Content -LiteralPath (Join-Path $OutDir '00-kubeconfig-global.txt')
$summary = [System.Collections.Generic.List[object]]::new()
function Step { param([string]$Name, [string]$File, [string[]]$Arguments, [int[]]$OkCodes = @(0))
    $log = Join-Path $OutDir ("{0:D2}-{1}.txt" -f ($summary.Count + 1), $Name)
    $t0 = Get-Date; Write-Host "$(Get-Date -Format 'o') >>> $Name"
    $out = & $File @Arguments 2>&1 | ForEach-Object { "$_" }
    $rc = $LASTEXITCODE; if ($null -eq $rc) { $rc = 0 }
    $out | Set-Content -LiteralPath $log -Encoding utf8
    $ok = $OkCodes -contains $rc
    $summary.Add([pscustomobject]@{ step = $Name; exit = $rc; ok = $ok; seconds = [math]::Round(((Get-Date) - $t0).TotalSeconds, 1); log = (Split-Path -Leaf $log); at = $t0.ToString('o') })
    Write-Host "$(Get-Date -Format 'o') <<< $Name exit=$rc ok=$ok"
    $ok
}
$common = @('-SocleRoot', $SocleRoot, '-Kubeconfig', $Kubeconfig)
$all = $true
$all = (Step 'doubles-pep-SIMULE' 'python3' @('-I', (Join-Path (Join-Path (Join-Path $stu 'tests') 'doubles') 'test_pep.py'))) -and $all
$all = (Step 'test-fuite' 'pwsh' @('-NoProfile', '-File', (Join-Path (Join-Path $PSScriptRoot '.') 'test-leak.ps1'))) -and $all
$all = (Step 'test-refus-ciblage' 'pwsh' (@('-NoProfile', '-File', (Join-Path $sc 'test-refusals.ps1')) + $common)) -and $all
$all = (Step 'install-plateforme' 'pwsh' (@('-NoProfile', '-File', (Join-Path $sc 'install.ps1')) + $common)) -and $all
# --- ETAT DE DEPART : politique du starter (aucune regle) ; verify -Expect before
$all = (Step 'apply-starter' 'pwsh' (@('-NoProfile', '-File', (Join-Path $sc 'apply-policy.ps1')) + $common + @('-File', (Join-Path (Join-Path $stu 'policies') '10-orders.rego')))) -and $all
$all = (Step 'verify-AVANT-starter' 'pwsh' (@('-NoProfile', '-File', (Join-Path $sc 'verify.ps1')) + $common + @('-Expect', 'before', '-Report', (Join-Path $OutDir 'verify-avant.json')))) -and $all
# --- ETAT FINAL : corrige
$all = (Step 'apply-corrige' 'pwsh' (@('-NoProfile', '-File', (Join-Path $sc 'apply-policy.ps1')) + $common + @('-File', (Join-Path $sol '10-orders.rego')))) -and $all
$all = (Step 'verify-APRES-corrige' 'pwsh' (@('-NoProfile', '-File', (Join-Path $sc 'verify.ps1')) + $common + @('-Expect', 'after', '-Report', (Join-Path $OutDir 'verify-apres.json')))) -and $all
$all = (Step 'preuve-contrat-OPA-P1' 'pwsh' (@('-NoProfile', '-File', (Join-Path $PSScriptRoot 'prove-opa-contract.ps1')) + $common + @('-Report', (Join-Path $OutDir 'p1-opa-contract-proof.json')))) -and $all
# --- retrait CIBLE du droit DELETE (corrige sans DELETE) : critere 6 avec la vraie regle retiree
$all = (Step 'retrait-droit-DELETE-cible' 'pwsh' (@('-NoProfile', '-File', (Join-Path $PSScriptRoot 'revoke-delete.ps1')) + $common + @('-Report', (Join-Path $OutDir 'retrait-delete.json')))) -and $all
$all = (Step 'reset-par-UID' 'pwsh' (@('-NoProfile', '-File', (Join-Path $sc 'reset.ps1')) + $common + @('-ConfirmInstance', $Instance))) -and $all
$snapAfter = Get-Snap; "$(Get-Date -Format 'o') APRES $snapAfter" | Add-Content -LiteralPath (Join-Path $OutDir '00-kubeconfig-global.txt')
$same = ($snapBefore -ceq $snapAfter); "inchange=$same" | Add-Content -LiteralPath (Join-Path $OutDir '00-kubeconfig-global.txt')
[pscustomobject]@{ generatedAt = (Get-Date -Format 'o'); instance = $Instance; allOk = ($all -and $same); kubeconfigGlobalUnchanged = $same; steps = $summary } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $OutDir 'recette-summary.json') -Encoding utf8
Write-Host "$(Get-Date -Format 'o') RECETTE : allOk=$($all -and $same) ; ~/.kube/config inchange=$same ; instance conservee (destroy manuel)."
if (-not ($all -and $same)) { exit 1 }
