#Requires -Version 7.0
<#
.SYNOPSIS  PREUVE REPRODUCTIBLE (P1) : le contrat de reponse de Kyverno Authz Server v0.4.0 (mode HTTP) permet-il de distinguer
           une autorisation EXPLICITE (une politique rend Allowed) d'une ABSENCE DE DECISION ?
           Interroge le PDP directement, depuis le pod backend (seul autorise par NetworkPolicy), avec une requete DELETE brute
           (mode nestedRequest), dans 5 etats de politique, et compare octet pour octet (statut + en-tetes hors Date + corps).
           Puis mesure la FENETRE DE DEMARRAGE : politique deny-all chargee, redemarrage du pod PDP, sondage a ~20 ms.
           Ne modifie que des objets du pack (politique 'nereide-orders', suivie par UID) ; restaure l'etat initial.
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$SocleRoot, [Parameter(Mandatory)][string]$Kubeconfig, [string]$Instance = 'inf250-c', [Parameter(Mandatory)][string]$OutDir,
      [int]$StartupPollSec = 40)
$ErrorActionPreference = 'Stop'
. (Join-Path (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'student/scripts') 'lib.ps1')
$ctx = Initialize-PackTarget -Instance $Instance -Kubeconfig $Kubeconfig -SocleRoot $SocleRoot
[void](Assert-PackNamespacesOwned -Ctx $ctx)
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$backend = Get-AppPod $ctx 'backend'
$report = [System.Collections.Generic.List[object]]::new()

$pyOne = @'
import hashlib, http.client, json, sys
raw = ("DELETE /orders/NRD-1002 HTTP/1.1\r\nHost: nereide-backend\r\nx-authz-subject: lea.lecteur\r\nx-authz-roles: reader\r\n\r\n").encode()
c = http.client.HTTPConnection("pdp.nereide-pdp.svc.cluster.local", 9081, timeout=5)
c.request("POST", "/", body=raw, headers={"Content-Type": "application/http"}); r = c.getresponse(); b = r.read()
h = sorted((k.lower(), v) for k, v in r.getheaders() if k.lower() != "date")
print(json.dumps({"status": r.status, "headers": h, "body_hex": b.hex(), "body_text": b.decode("utf-8", "replace"),
                  "digest": hashlib.sha256(json.dumps([r.status, h, b.hex()]).encode()).hexdigest()}))
'@
function Invoke-PdpOnce { param([string]$Label)
    $r = Invoke-Kube $ctx @('-n', $script:AppNs, 'exec', $backend.Name, '--', 'python', '-I', '-c', $pyOne) 60
    if ($r.ExitCode -ne 0) { Stop-Pack 'PROOF_QUERY_FAILED' "[$Label] interrogation du PDP en echec : $($r.Err.Trim())" }
    $o = ($r.Out.Trim() -split "`r?`n")[-1] | ConvertFrom-Json
    $o | Add-Member -NotePropertyName case -NotePropertyValue $Label -Force
    $report.Add($o); Write-Step ("[{0}] statut={1} corps='{2}' empreinte={3}" -f $Label, $o.status, $o.body_text, $o.digest.Substring(0, 16))
    $o
}
function New-Pol { param([string]$Expr, [string]$Match)
    $spec = [ordered]@{ evaluation = @{ mode = 'HTTP' }; validations = @(@{ expression = $Expr }) }
    if ($Match) { $spec.matchConditions = @(@{ name = 'm'; expression = $Match }) }
    [pscustomobject]@{ apiVersion = 'policies.kyverno.io/v1'; kind = 'ValidatingPolicy'; metadata = [pscustomobject]@{ name = $script:PolicyName }; spec = ($spec | ConvertTo-Json -Depth 8 | ConvertFrom-Json) }
}
function Wait-PolicyEffect { Start-Sleep -Seconds 5 }

$initial = Get-LivePolicy $ctx
Write-Step "etat initial : politique $(if ($initial) { 'presente (sauvegardee)' } else { 'absente' })"
try {
    if ($initial) { [void](Remove-ClusterObjectByUid -Ctx $ctx -Kind 'validatingpolicy' -Name $script:PolicyName -Uid ([string]$initial.metadata.uid)); Wait-PolicyEffect }
    $a = Invoke-PdpOnce 'A_aucune_politique'
    [void](Set-LivePolicy $ctx (New-Pol 'http.Allowed().Response()')); Wait-PolicyEffect
    $b = Invoke-PdpOnce 'B_allow_explicite_Allowed()'
    [void](Set-LivePolicy $ctx (New-Pol 'http.Denied("not allowed").Response()' 'false')); Wait-PolicyEffect
    $d = Invoke-PdpOnce 'D_politique_sans_correspondance'
    [void](Set-LivePolicy $ctx (New-Pol 'http.Denied("not allowed").Response()')); Wait-PolicyEffect
    $c = Invoke-PdpOnce 'C_deny_explicite'
    [void](Set-LivePolicy $ctx (New-Pol 'object.attributes.Header("x-absent")[0] == "a" ? http.Allowed().Response() : http.Denied("x").Response()')); Wait-PolicyEffect
    $e = Invoke-PdpOnce 'E_erreur_CEL_a_l_execution'

    $same = @{ 'A==B' = ($a.digest -ceq $b.digest); 'A==D' = ($a.digest -ceq $d.digest); 'B==D' = ($b.digest -ceq $d.digest) }
    $verdict = [ordered]@{
        absence_de_decision_identique_a_allow_explicite = ($same['A==B'] -and $same['A==D'])
        comparaisons = $same
        deny_distinguable = ($c.status -eq 403 -and $a.status -eq 200)
        erreur_distinguable = ($e.status -notin 200, 403)
    }
    Write-Step ("VERDICT contrat : absence de decision == allow explicite ? {0}  (A==B {1}, A==D {2})" -f $verdict.absence_de_decision_identique_a_allow_explicite, $same['A==B'], $same['A==D']) 'OK'

    # ---- fenetre de demarrage : politique deny-all chargee ; redemarrage du pod PDP ; sondage ~20 ms via le Service (ce que voit le PEP)
    [void](Set-LivePolicy $ctx (New-Pol 'http.Denied("not allowed").Response()')); Wait-PolicyEffect
    $poll = @"
import http.client, json, time
raw = ("DELETE /orders/NRD-1002 HTTP/1.1\r\nHost: nereide-backend\r\nx-authz-subject: lea.lecteur\r\nx-authz-roles: reader\r\n\r\n").encode()
end = time.time() + $StartupPollSec
while time.time() < end:
    t = time.time()
    try:
        c = http.client.HTTPConnection("pdp.nereide-pdp.svc.cluster.local", 9081, timeout=0.5)
        c.request("POST", "/", body=raw); r = c.getresponse(); r.read(); s = str(r.status)
    except Exception as e: s = type(e).__name__
    print(json.dumps({"t": round(t, 3), "s": s}), flush=True); time.sleep(0.02)
"@
    $h = Start-KubeAsync $ctx @('-n', $script:AppNs, 'exec', $backend.Name, '--', 'python', '-I', '-c', $poll)
    Start-Sleep -Seconds 4
    $pdpPod = Invoke-Kube $ctx @('-n', $script:PdpNs, 'get', 'pods', '-l', 'app.kubernetes.io/name=pdp', '-o', 'jsonpath={.items[0].metadata.name}') 30
    if ($pdpPod.ExitCode -ne 0 -or -not $pdpPod.Out.Trim()) { Stop-Pack 'PROOF_STARTUP_FAILED' 'pod PDP introuvable.' }
    $tDel = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() / 1000.0
    [void](Invoke-Kube $ctx @('-n', $script:PdpNs, 'delete', 'pod', $pdpPod.Out.Trim(), '--wait=false') 30)
    $res = Wait-NativeAsync -Handle $h -TimeoutSec ($StartupPollSec + 30)
    if ($res.TimedOut -or $res.ExitCode -ne 0) { Stop-Pack 'PROOF_STARTUP_FAILED' "sondage de demarrage en echec : $($res.Err.Trim())" }
    $rows = @($res.Out -split "`r?`n" | Where-Object { $_ } | ForEach-Object { $_ | ConvertFrom-Json })
    $after = @($rows | Where-Object { $_.t -ge $tDel })
    $counts = $after | Group-Object s | ForEach-Object { "$($_.Name)=$($_.Count)" }
    $first200 = $after | Where-Object { $_.s -eq '200' } | Select-Object -First 1
    Write-Step "demarrage : $($rows.Count) sondes ; apres suppression du pod PDP : $($counts -join ', ') ; sondes 200 (autorisation) alors que deny-all est charge : $(@($after | Where-Object { $_.s -eq '200' }).Count)"
    $rows | ConvertTo-Json -Compress | Set-Content -LiteralPath (Join-Path $OutDir 'p1-startup-poll.json') -Encoding utf8
    $startup = [ordered]@{ probes = $rows.Count; afterPodDeletion = ($counts -join ', '); okWhileDenyAllLoaded = @($after | Where-Object { $_.s -eq '200' }).Count; firstOkAt = $(if ($first200) { $first200.t } else { $null }); podDeletedAt = $tDel }
    [pscustomobject]@{ generatedAt = (Get-Date -Format 'o'); pdp = 'kyverno-authz v0.4.0 (HTTP, nestedRequest)'; cases = $report; verdict = $verdict; startup = $startup } |
        ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $OutDir 'p1-contract-proof.json') -Encoding utf8
}
finally {
    # restauration de l'etat initial (suppression/pose protegees par UID)
    $now = Get-LivePolicy $ctx
    if ($now) { [void](Remove-ClusterObjectByUid -Ctx $ctx -Kind 'validatingpolicy' -Name $script:PolicyName -Uid ([string]$now.metadata.uid)) }
    if ($initial) { [void](Set-LivePolicy $ctx $initial); Write-Step 'politique initiale restauree.' }
    else { Write-Step 'etat initial restaure : aucune politique.' }
}
