#Requires -Version 7.0
<#
.SYNOPSIS  Refus de CIBLAGE verifies avec leur CAUSE exacte. 100 % lecture seule : ce script ne cree, ne modifie et ne supprime
           RIEN (aucun namespace d'essai). Les refus lies aux namespaces (tiers, UID, inventaire, course) sont prouves sur
           doubles par tests/doubles/run-doubles.ps1.
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$SocleRoot, [Parameter(Mandatory)][string]$Kubeconfig, [string]$Instance = 'inf250')
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')
$script:ok = 0; $script:ko = 0
function Expect-Refusal { param([string]$Name, [string]$Code, [scriptblock]$Run)
    $msg = ''; try { & $Run *>&1 | Out-Null } catch { $msg = $_.ToString() }
    if ($msg -match [regex]::Escape("REFUS[$Code]")) { $script:ok++; Write-Step "PASS refus [$Code] : $Name" 'PASS' }
    else { $script:ko++; Write-Step "FAIL cause attendue [$Code] absente : $Name (message='$msg')" 'FAIL' }
}
$globalCfg = Join-Path (Join-Path ([Environment]::GetFolderPath('UserProfile')) '.kube') 'config'
$rst = Join-Path $PSScriptRoot 'reset.ps1'
Expect-Refusal 'kubeconfig GLOBAL' 'TARGET_GLOBAL_KUBECONFIG' { & $rst -SocleRoot $SocleRoot -Kubeconfig $globalCfg -Instance $Instance -ConfirmInstance $Instance }
foreach ($p in $script:DeniedInstances) { Expect-Refusal "instance protegee '$p'" 'TARGET_INSTANCE_PROTECTED' { & $rst -SocleRoot $SocleRoot -Kubeconfig $Kubeconfig -Instance $p -ConfirmInstance $p } }
Expect-Refusal "instance inconnue 'autre'" 'TARGET_INSTANCE_NOT_ALLOWED' { & $rst -SocleRoot $SocleRoot -Kubeconfig $Kubeconfig -Instance 'autre' -ConfirmInstance 'autre' }
Expect-Refusal 'confirmation divergente' 'CONFIRM_MISMATCH' { & $rst -SocleRoot $SocleRoot -Kubeconfig $Kubeconfig -Instance $Instance -ConfirmInstance 'autre' }
Expect-Refusal 'kubeconfig non canonique (autre chemin)' 'TARGET_KUBECONFIG_NONCANONICAL' { & $rst -SocleRoot $SocleRoot -Kubeconfig (Join-Path $SocleRoot 'lab.config.json') -Instance $Instance -ConfirmInstance $Instance }
Write-Step "refus de ciblage : $($script:ok) PASS / $($script:ko) FAIL" $(if ($script:ko) { 'FAIL' } else { 'OK' })
if ($script:ko) { exit 1 }
