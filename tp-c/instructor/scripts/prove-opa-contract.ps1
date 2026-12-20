#Requires -Version 7.0
<#
.SYNOPSIS  PREUVE (P1, repli OPA) : le contrat de reponse d'OPA distingue-t-il une autorisation EXPLICITE d'une ABSENCE de decision ?
           Interroge OPA directement (depuis le pod backend, seul autorise par NetworkPolicy) dans 4 etats de politique et compare les reponses brutes.
           Attendu : politique absente => `{}` (aucun champ result) ; default false => `{"result":false}` ; corrige + droit => `{"result":true}`.
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$SocleRoot, [Parameter(Mandatory)][string]$Kubeconfig, [string]$Instance = 'inf250-c', [Parameter(Mandatory)][string]$Report)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path (Join-Path (Join-Path $root 'student') 'scripts') 'lib.ps1')
$sol = Join-Path (Join-Path $root 'instructor') 'solution'
$ctx = Initialize-PackTarget -Instance $Instance -Kubeconfig $Kubeconfig -SocleRoot $SocleRoot
[void](Assert-PackNamespacesOwned -Ctx $ctx)
$backend = Get-AppPod $ctx 'backend'
$py = @'
import http.client, json, sys
inp = {"method": sys.argv[1], "path": sys.argv[2], "subject": "x", "roles": sys.argv[3].split(",") if sys.argv[3] else []}
c = http.client.HTTPConnection("pdp.nereide-pdp.svc.cluster.local", 8181, timeout=5)
c.request("POST", "/v1/data/nereide/authz/allow", body=json.dumps({"input": inp}), headers={"Content-Type": "application/json"})
r = c.getresponse(); b = r.read().decode(); print(json.dumps({"status": r.status, "body": b.strip()}))
'@
$rows = [System.Collections.Generic.List[object]]::new()
function Q { param($Label, $M, $P, $Roles)
    $r = Invoke-Kube $ctx @('-n', $script:AppNs, 'exec', $backend.Name, '--', 'python', '-I', '-c', $py, $M, $P, $Roles) 60
    if ($r.ExitCode -ne 0) { Stop-Pack 'PROOF_QUERY_FAILED' "[$Label] interrogation d'OPA en echec : $($r.Err.Trim())" }
    $o = ($r.Out.Trim() -split "`r?`n")[-1] | ConvertFrom-Json; $o | Add-Member -NotePropertyName case -NotePropertyValue $Label -Force; $rows.Add($o)
    Write-Step ("[{0}] statut={1} corps={2}" -f $Label, $o.status, $o.body); $o }
$orig = Get-LivePolicyText $ctx
try {
    Set-LivePolicy -Ctx $ctx -Text ''
    $a = Q 'A_politique_absente' 'DELETE' '/orders/NRD-1001' 'reader'
    Set-LivePolicy -Ctx $ctx -Text "package nereide.authz`n`nimport rego.v1`n`ndefault allow := false`n"
    $b = Q 'B_default_false_sans_regle' 'DELETE' '/orders/NRD-1001' 'reader'
    Set-LivePolicy -Ctx $ctx -Text (Get-Content -LiteralPath (Join-Path $sol '10-orders.rego') -Raw -Encoding utf8)
    $c = Q 'C_corrige_lecteur_DELETE' 'DELETE' '/orders/NRD-1001' 'reader'
    $d = Q 'D_corrige_gestionnaire_DELETE' 'DELETE' '/orders/NRD-1001' 'reader,manager'
    $distinct = (@($a.body, $b.body, $d.body) | Sort-Object -Unique).Count -eq 3
    $v = [ordered]@{ absence_de_decision = $a.body; deny_explicite = $b.body; allow_explicite = $d.body; trois_reponses_distinctes = $distinct
        absence_n_est_pas_allow = ($a.body -cne $d.body); pep_n_accepte_que = '{"result": true} exact' }
    Write-Step "VERDICT : absence de decision ($($a.body)) != allow explicite ($($d.body)) : $($a.body -cne $d.body) ; 3 reponses distinctes : $distinct" 'OK'
    [pscustomobject]@{ generatedAt = (Get-Date -Format 'o'); pdp = 'OPA 1.23.3-static'; cases = $rows; verdict = $v } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $Report -Encoding utf8
    if (-not $distinct -or ($a.body -ceq $d.body)) { exit 1 }
}
finally { if ((Get-LivePolicyText $ctx) -cne $orig) { Set-LivePolicy -Ctx $ctx -Text $(if ($orig -ceq $script:EmptyRego) { '' } else { $orig }) } }
