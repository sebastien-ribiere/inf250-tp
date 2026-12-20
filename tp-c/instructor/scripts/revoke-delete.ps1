#Requires -Version 7.0
<#
.SYNOPSIS  Critere 6 avec la VRAIE regle retiree : charge le corrige SANS la regle DELETE, constate gestionnaire DELETE = 403 (meme pod backend,
           meme generation), lecteur GET toujours 200 ; restaure le corrige complet (gestionnaire DELETE de nouveau 200).
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$SocleRoot, [Parameter(Mandatory)][string]$Kubeconfig, [string]$Instance = 'inf250-c', [string]$Report)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path (Join-Path (Join-Path $root 'student') 'scripts') 'lib.ps1')
$sol = Join-Path (Join-Path $root 'instructor') 'solution'
$ctx = Initialize-PackTarget -Instance $Instance -Kubeconfig $Kubeconfig -SocleRoot $SocleRoot
[void](Assert-PackNamespacesOwned -Ctx $ctx)
$client = Get-AppPod $ctx 'client'; $backend = Get-AppPod $ctx 'backend'
$gen0 = (Invoke-Kube $ctx @('-n', $script:AppNs, 'get', 'deployment', 'backend', '-o', 'jsonpath={.metadata.generation}') 30).Out.Trim()
function P { param($M, $Path, $U, $Pw) $o = Invoke-Probe -Ctx $ctx -Client $client -Method $M -Path $Path -User $U -Password $Pw; if ($o.status -le 0) { Stop-Pack 'PROBE_FAILED' "sonde en echec : $($o.why) $($o.body)" }; $o }
$res = [System.Collections.Generic.List[object]]::new()
function Rec { param($Id, $Title, $Exp, $Obs, $Detail = '') $ok = ($Exp -ceq $Obs); $res.Add([pscustomobject]@{ id = $Id; title = $Title; expected = $Exp; observed = $Obs; pass = $ok; detail = $Detail; at = (Get-Date -Format 'o') })
    Write-Host ('{0} {1} {2} | attendu={3} observe={4} {5}' -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $Id, $Title, $Exp, $Obs, $Detail) }
Reset-BackendData $ctx $backend
$orig = Get-LivePolicyText $ctx
try {
    Set-LivePolicy -Ctx $ctx -Text (Get-Content -LiteralPath (Join-Path $sol '10-orders.rego') -Raw -Encoding utf8)
    $o = P DELETE '/orders/NRD-1004' 'marc.gestionnaire' 'marc-tp-only'; Rec 'R.1' 'avant retrait : gestionnaire DELETE NRD-1004' '200' "$($o.status)"
    $t0 = Get-Date
    Set-LivePolicy -Ctx $ctx -Text (Get-Content -LiteralPath (Join-Path $sol '10-orders-sans-delete.rego') -Raw -Encoding utf8)
    $sec = [math]::Round(((Get-Date) - $t0).TotalSeconds, 1)
    $o = P DELETE '/orders/NRD-1005' 'marc.gestionnaire' 'marc-tp-only'; Rec 'R.2' 'apres retrait de la regle DELETE : gestionnaire DELETE NRD-1005' '403' "$($o.status)" "why=$($o.why) ; PDP recharge en ${sec}s"
    $o = P GET '/orders/NRD-1005' 'marc.gestionnaire' 'marc-tp-only'; Rec 'R.3' 'lecture inchangee (gestionnaire GET)' '200' "$($o.status)"
    $o = P GET '/orders' 'lea.lecteur' 'lea-tp-only'; Rec 'R.4' 'lecteur GET inchange' '200' "$($o.status)"
    $now = Get-AppPod $ctx 'backend'; $gen1 = (Invoke-Kube $ctx @('-n', $script:AppNs, 'get', 'deployment', 'backend', '-o', 'jsonpath={.metadata.generation}') 30).Out.Trim()
    Rec 'R.5' 'meme pod backend (UID) et meme generation : aucun redeploiement' "$($backend.Uid)/$gen0" "$($now.Uid)/$gen1"
    Rec 'R.6' 'la commande NRD-1005 existe toujours' 'True' "$((Get-BackendState $ctx $backend).orders -contains 'NRD-1005')"
    Set-LivePolicy -Ctx $ctx -Text (Get-Content -LiteralPath (Join-Path $sol '10-orders.rego') -Raw -Encoding utf8)
    $o = P DELETE '/orders/NRD-1005' 'marc.gestionnaire' 'marc-tp-only'; Rec 'R.7' 'droit retabli : gestionnaire DELETE NRD-1005' '200' "$($o.status)"
}
finally { if ((Get-LivePolicyText $ctx) -cne $orig) { Set-LivePolicy -Ctx $ctx -Text $(if ($orig -ceq $script:EmptyRego) { '' } else { $orig }) } }
if ($Report) { $res | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $Report -Encoding utf8 }
if (@($res | Where-Object { -not $_.pass }).Count -gt 0) { exit 1 }
