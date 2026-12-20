#Requires -Version 7.0
<#
.SYNOPSIS  Charge votre politique Rego (package nereide.authz) dans le PDP (OPA) : validation stricte, ConfigMap 'opa-policy' du pack,
           puis redemarrage du SEUL PDP (le backend n'est JAMAIS redeploye). Si OPA refuse le Rego (syntaxe), l'ancienne politique est restauree.
           -Remove vide la politique : le PDP ne rend alors plus aucune decision et le PEP refuse tout (503, aucun effet metier).
.EXAMPLE   pwsh ./scripts/apply-policy.ps1 -SocleRoot <socle> -Kubeconfig <socle>/.work/instances/inf250-c/kubeconfig
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SocleRoot,
    [Parameter(Mandatory)][string]$Kubeconfig,
    [string]$Instance = 'inf250-c',
    [string]$File,
    [switch]$Remove
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')
$ctx = Initialize-PackTarget -Instance $Instance -Kubeconfig $Kubeconfig -SocleRoot $SocleRoot
[void](Assert-PackNamespacesOwned -Ctx $ctx)
if ($Remove) {
    Set-LivePolicy -Ctx $ctx -Text ''
    Write-Step 'politique videe : le PDP ne rend plus de decision ; le PEP refuse tout acces authentifie (503).' 'OK'; return
}
if (-not $File) { $File = Join-Path (Join-Path $script:PackRoot 'policies') '10-orders.rego' }
if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { Stop-Pack 'POLICY_FILE_MISSING' "fichier de politique introuvable : $File" }
$text = Get-Content -LiteralPath $File -Raw -Encoding utf8
if (-not $text.Trim()) { Stop-Pack 'POLICY_INVALID' 'fichier de politique vide (utiliser -Remove pour vider explicitement).' }
$sw = [Diagnostics.Stopwatch]::StartNew()
Set-LivePolicy -Ctx $ctx -Text $text
Write-Step ("politique appliquee en {0:N1} s (PDP redemarre ; backend non redeploye)." -f $sw.Elapsed.TotalSeconds) 'OK'
