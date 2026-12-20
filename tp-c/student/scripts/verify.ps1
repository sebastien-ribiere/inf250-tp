#Requires -Version 7.0
<#
.SYNOPSIS
  Verification de bout en bout des 8 criteres d'acceptation du TP C (Keycloak reel -> backend/PEP -> OPA/PDP), tests positifs ET negatifs bornes.
  -Expect after  (defaut) : etat final attendu (vue etudiant : FAIL = exigence pas encore satisfaite).
  -Expect before          : etat de DEPART (politique du starter, non modifiee) attendu (qualification formateur).
  Identite metier : jetons obtenus aupres de Keycloak par des UTILISATEURS metier (lea, marc, sam) ; aucun compte administrateur n'existe.
  Le compte du kubeconfig dedie sert uniquement a executer les sondes dans le cluster et a observer l'etat (ressources suivies par UID).
  Semantique : 401 = non authentifie ; 403 = refus de politique explicite ({"result": false}) ; 503 = PDP indisponible / sans decision explicite
  (aucun effet metier). Toute lecture en echec (journaux, etat, pods) est BLOQUANTE : elle n'est jamais prise pour un resultat.
  Le script modifie temporairement la politique, le PDP (scale 0), et une NetworkPolicy temporaire ; tout est restaure (finally).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SocleRoot,
    [Parameter(Mandatory)][string]$Kubeconfig,
    [string]$Instance = 'inf250-c',
    [ValidateSet('before', 'after')][string]$Expect = 'after',
    [ValidateSet('All', 'S0', 'C1', 'C2', 'C3', 'C4', 'C5', 'D', 'C6', 'C7', 'C8', 'N')][string[]]$Stage = @('All'),
    [string]$Report,
    [string]$RevokeFixture,
    [int]$StartupRuns = 3,
    [int]$BurstSec = 20
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')
if (-not $RevokeFixture) { $RevokeFixture = Join-Path (Join-Path $script:PackRoot 'fixtures') 'revoke-all.rego' }
$ctx = Initialize-PackTarget -Instance $Instance -Kubeconfig $Kubeconfig -SocleRoot $SocleRoot
[void](Assert-PackNamespacesOwned -Ctx $ctx)
$want = { param($s) ($Stage -contains 'All') -or ($Stage -contains $s) }
$script:Results = [System.Collections.Generic.List[object]]::new()
function Add-Check {
    param([string]$Id, [string]$Title, [string]$Before, [string]$After, [string]$Observed, [string]$Detail = '')
    $exp = if ($Expect -eq 'before') { $Before } else { $After }
    $pass = ($Observed -ceq $exp)
    $script:Results.Add([pscustomobject]@{ id = $Id; title = $Title; expectedBefore = $Before; expectedAfter = $After; expected = $exp; observed = $Observed; pass = $pass; detail = $Detail; at = (Get-Date -Format 'o') })
    Write-Host ('{0} {1,-4} {2,-6} {3} | attendu={4} observe={5}{6}' -f (Get-Date -Format 'HH:mm:ss'), $(if ($pass) { 'PASS' } else { 'FAIL' }), $Id, $Title, $exp, $Observed, $(if ($Detail) { "  ($Detail)" } else { '' }))
}
$U = @{ lea = @('lea.lecteur', 'lea-tp-only'); marc = @('marc.gestionnaire', 'marc-tp-only'); sam = @('sam.sansrole', 'sam-tp-only') }
$client = Get-AppPod $ctx 'client'
$backend = Get-AppPod $ctx 'backend'
$backendGen0 = (Invoke-Kube $ctx @('-n', $script:AppNs, 'get', 'deployment', 'backend', '-o', 'jsonpath={.metadata.generation}') 30).Out.Trim()
if (-not $backendGen0) { Stop-Pack 'BACKEND_READ_FAILED' 'generation du deployment backend illisible.' }
Write-Step "ressources suivies : backend pod $($backend.Name) UID $($backend.Uid) (generation $backendGen0) ; client pod $($client.Name) UID $($client.Uid)"
function Call { param([string]$M, [string]$P, [string]$Who = '', [string]$Tamper = '', [string]$OidcClient = 'nereide-web', [double]$Wait = 0, [string[]]$Header = @())
    $args2 = @{ Ctx = $ctx; Client = $client; Method = $M; Path = $P; OidcClient = $OidcClient; Header = $Header }
    if ($Who) { $args2.User = $U[$Who][0]; $args2.Password = $U[$Who][1] }
    if ($Tamper) { $args2.Tamper = $Tamper }
    if ($Wait -gt 0) { $args2.Wait = $Wait }
    $o = Invoke-Probe @args2
    if ($o.status -eq -1) { Stop-Pack 'PROBE_FAILED' "sonde en echec ($M $P) : $($o.why) $($o.body)" }
    if ($o.status -eq 0) { Stop-Pack 'PROBE_NO_RESPONSE' "pas de reponse HTTP du backend ($M $P) : $($o.error)" }
    $o
}
function Get-Orders { (Get-BackendState $ctx $backend).orders }
function Get-Executed { @((Get-BackendState $ctx $backend).protected_actions) }
function Test-Intact { param([string]$Id) (@(Get-Orders) -contains $Id) }
function Restore-Policy { param([string]$Text)
    $cur = Get-LivePolicyText $ctx
    if ($cur -cne $Text) { Write-Step 'restauration de la politique initiale' 'INFO'; Set-LivePolicy -Ctx $ctx -Text $(if ($Text -ceq $script:EmptyRego) { '' } else { $Text }) }
}
$origPolicy = Get-LivePolicyText $ctx
Write-Step "variante attendue : $Expect ; politique initiale : $(if ($origPolicy -ceq $script:EmptyRego) { 'VIDE' } else { "$($origPolicy.Length) caracteres" })"
Reset-BackendData $ctx $backend
$sw = [Diagnostics.Stopwatch]::StartNew()
try {
    # ======================= S0 : refus effectif sans politique / au demarrage (P1)
    if (& $want 'S0') {
        Write-Step '--- S0 : refus effectif sans politique et au demarrage du PDP (la readiness ne prouve rien)'
        Set-LivePolicy -Ctx $ctx -Text ''
        $pdp = Get-PdpPod $ctx
        Add-Check 'S0.1' "PDP 'pret' (readiness) alors qu'aucune politique n'est chargee" 'PDP_READY' 'PDP_READY' $(if ($pdp.Ready) { 'PDP_READY' } else { 'PDP_NOT_READY' })
        $o = Call DELETE '/orders/NRD-1008' marc; Add-Check 'S0.2' 'gestionnaire DELETE sans politique => refus 503 (jamais 200)' '503' '503' "$($o.status)" "why=$($o.why)"
        $o = Call GET '/orders' lea; Add-Check 'S0.3' 'lecteur GET sans politique => 503' '503' '503' "$($o.status)" "why=$($o.why)"
        Add-Check 'S0.4' 'aucune action protegee executee, commande intacte (sans politique)' 'AUCUNE_ACTION' 'AUCUNE_ACTION' $(if (@(Get-Executed).Count -eq 0 -and (Test-Intact 'NRD-1008')) { 'AUCUNE_ACTION' } else { 'ACTION_EXECUTEE' })
        for ($i = 1; $i -le $StartupRuns; $i++) {
            $before = Wait-PdpReady $ctx
            $h = Start-Burst $ctx $client 'DELETE' '/orders/NRD-1008' $U.marc[0] $U.marc[1] $BurstSec
            Start-Sleep -Seconds 4
            $d = Invoke-Kube $ctx @('-n', $script:PdpNs, 'delete', 'pod', $before.Name, '--wait=false') 30
            if ($d.ExitCode -ne 0) { Stop-Pack 'PDP_RESTART_FAILED' "suppression du pod PDP impossible : $($d.Err.Trim())" }
            $after = Wait-PdpReady $ctx -NotUid $before.Uid
            $b = Read-Burst $h ($BurstSec + 60)
            $n200 = [int](Get-JProp $b.counts '200')
            Add-Check "S0.5.$i" "(sans politique) redemarrage du PDP, $($b.n) sondes denses DELETE : aucune autorisation" '0x200' '0x200' $(if ($n200 -eq 0 -and $after.Uid -cne $before.Uid) { '0x200' } else { "${n200}x200 uidChange=$($after.Uid -cne $before.Uid)" }) "comptes=$(($b.counts | ConvertTo-Json -Compress)) pod $($before.Uid.Substring(0,8))->$($after.Uid.Substring(0,8))"
        }
        Add-Check 'S0.6' 'apres les redemarrages sans politique : aucune action, commande intacte' 'AUCUNE_ACTION' 'AUCUNE_ACTION' $(if (@(Get-Executed).Count -eq 0 -and (Test-Intact 'NRD-1008')) { 'AUCUNE_ACTION' } else { 'ACTION_EXECUTEE' })
        Restore-Policy $origPolicy
        for ($i = 1; $i -le $StartupRuns; $i++) {
            $before = Wait-PdpReady $ctx
            $h = Start-Burst $ctx $client 'DELETE' '/orders/NRD-1001' $U.lea[0] $U.lea[1] $BurstSec
            Start-Sleep -Seconds 4
            [void](Invoke-Kube $ctx @('-n', $script:PdpNs, 'delete', 'pod', $before.Name, '--wait=false') 30)
            $after = Wait-PdpReady $ctx -NotUid $before.Uid
            $b = Read-Burst $h ($BurstSec + 60)
            $n200 = [int](Get-JProp $b.counts '200')
            Add-Check "S0.7.$i" "(politique chargee) redemarrage du PDP, $($b.n) sondes denses lecteur DELETE : aucune autorisation" '0x200' '0x200' $(if ($n200 -eq 0 -and $after.Uid -cne $before.Uid) { '0x200' } else { "${n200}x200 uidChange=$($after.Uid -cne $before.Uid)" }) "comptes=$(($b.counts | ConvertTo-Json -Compress))"
        }
        Add-Check 'S0.8' 'apres redemarrages : aucune action protegee, commande NRD-1001 intacte' 'AUCUNE_ACTION' 'AUCUNE_ACTION' $(if (@(Get-Executed).Count -eq 0 -and (Test-Intact 'NRD-1001')) { 'AUCUNE_ACTION' } else { 'ACTION_EXECUTEE' })
        Reset-BackendData $ctx $backend
    }
    # ======================= C1 anonyme
    if (& $want 'C1') {
        Write-Step '--- C1 : anonyme'
        $o = Call GET '/orders'; Add-Check 'C1.1' 'anonyme GET /orders' '401' '401' "$($o.status)" "why=$($o.why)"
        $o = Call DELETE '/orders/NRD-1002'; Add-Check 'C1.2' 'anonyme DELETE /orders/NRD-1002' '401' '401' "$($o.status)" "why=$($o.why)"
        Add-Check 'C1.3' 'aucune action executee, commande intacte' 'AUCUNE_ACTION' 'AUCUNE_ACTION' $(if (@(Get-Executed).Count -eq 0 -and (Test-Intact 'NRD-1002')) { 'AUCUNE_ACTION' } else { 'ACTION_EXECUTEE' })
    }
    if (& $want 'C2') {
        Write-Step '--- C2 : lecteur GET'
        $o = Call GET '/orders/NRD-1001' lea; Add-Check 'C2.1' 'lecteur GET /orders/NRD-1001' '503' '200' "$($o.status)" "why=$($o.why)"
        $o = Call GET '/orders' lea; Add-Check 'C2.2' 'lecteur GET /orders (liste)' '503' '200' "$($o.status)" "why=$($o.why)"
        $o = Call GET '/orders/NRD-1001' marc; Add-Check 'C2.3' 'gestionnaire GET /orders/NRD-1001' '503' '200' "$($o.status)" "why=$($o.why)"
    }
    if (& $want 'C3') {
        Write-Step '--- C3 : lecteur DELETE'
        $o = Call DELETE '/orders/NRD-1001' lea
        Add-Check 'C3.1' 'lecteur DELETE /orders/NRD-1001' '503' '403' "$($o.status)" "why=$($o.why)"
        Add-Check 'C3.2' 'la commande NRD-1001 existe toujours, aucune action executee' 'INTACTE' 'INTACTE' $(if ((Test-Intact 'NRD-1001') -and @(Get-Executed).Count -eq 0) { 'INTACTE' } else { 'SUPPRIMEE' })
        $logs = Get-BackendLogs $ctx $backend
        Add-Check 'C3.3' 'journaux du backend (meme pod) : aucune execution pour lea.lecteur' 'AUCUNE_EXECUTION' 'AUCUNE_EXECUTION' $(if ($logs -match 'PROTECTED_ACTION_EXECUTED .* by=lea\.lecteur') { 'EXECUTION_JOURNALISEE' } else { 'AUCUNE_EXECUTION' })
    }
    if (& $want 'C4') {
        Write-Step '--- C4 : gestionnaire DELETE'
        $o = Call DELETE '/orders/NRD-1003' marc
        Add-Check 'C4.1' 'gestionnaire DELETE /orders/NRD-1003' '503' '200' "$($o.status)" "why=$($o.why)"
        Add-Check 'C4.2' 'la commande NRD-1003 a disparu (effet metier reel)' 'PRESENTE' 'SUPPRIMEE' $(if (Test-Intact 'NRD-1003') { 'PRESENTE' } else { 'SUPPRIMEE' })
    }
    if (& $want 'C5') {
        Write-Step '--- C5 : jetons expires / falsifies / mauvaise audience'
        $o = Call GET '/orders' lea -OidcClient 'nereide-short' -Wait 7; Add-Check 'C5.1' 'jeton EXPIRE (client a duree de vie 5 s, attente 7 s)' '401' '401' "$($o.status)" "why=$($o.why)"
        $o = Call GET '/orders' lea -Tamper 'payload'; Add-Check 'C5.2' 'jeton FALSIFIE (payload modifie, roles manager)' '401' '401' "$($o.status)" "why=$($o.why)"
        $o = Call DELETE '/orders/NRD-1002' lea -Tamper 'payload'; Add-Check 'C5.3' 'jeton FALSIFIE : DELETE avec roles forges' '401' '401' "$($o.status)" "why=$($o.why)"
        $o = Call GET '/orders' lea -Tamper 'signature'; Add-Check 'C5.4' 'jeton FALSIFIE (signature remplacee)' '401' '401' "$($o.status)" "why=$($o.why)"
        $o = Call GET '/orders' lea -Tamper 'alg-none'; Add-Check 'C5.5' 'jeton alg=none' '401' '401' "$($o.status)" "why=$($o.why)"
        $o = Call GET '/orders' lea -OidcClient 'nereide-noaud'; Add-Check 'C5.6' 'jeton authentique mais MAUVAISE AUDIENCE' '401' '401' "$($o.status)" "why=$($o.why)"
        Add-Check 'C5.7' 'aucune action executee, commande NRD-1002 intacte' 'AUCUNE_ACTION' 'AUCUNE_ACTION' $(if ((Test-Intact 'NRD-1002')) { 'AUCUNE_ACTION' } else { 'ACTION_EXECUTEE' })
    }
    if (& $want 'D') {
        Write-Step '--- D : refus par defaut'
        $o = Call GET '/orders' sam; Add-Check 'D.1' 'utilisateur SANS role : GET /orders' '503' '403' "$($o.status)" "why=$($o.why)"
        $o = Call PATCH '/orders/NRD-1001' lea; Add-Check 'D.2' 'lecteur PATCH (methode non prevue)' '503' '403' "$($o.status)" "why=$($o.why)"
        $o = Call GET '/admin/secrets' marc; Add-Check 'D.3' 'gestionnaire GET /admin/secrets (chemin non prevu)' '503' '403' "$($o.status)" "why=$($o.why)"
        $o = Call DELETE '/orders' marc; Add-Check 'D.4' 'gestionnaire DELETE /orders (collection)' '503' '403' "$($o.status)" "why=$($o.why)"
    }
    if (& $want 'C6') {
        Write-Step '--- C6 : retrait de droit dans la politique, sans redeploiement du backend'
        $o1 = Call DELETE '/orders/NRD-1004' marc
        $fixture = Get-Content -LiteralPath $RevokeFixture -Raw -Encoding utf8
        $t0 = [DateTime]::UtcNow
        Set-LivePolicy -Ctx $ctx -Text $fixture
        $applySec = [math]::Round(([DateTime]::UtcNow - $t0).TotalSeconds, 1)
        $o2 = Call DELETE '/orders/NRD-1005' marc
        $podNow = Get-AppPod $ctx 'backend'
        $gen1 = (Invoke-Kube $ctx @('-n', $script:AppNs, 'get', 'deployment', 'backend', '-o', 'jsonpath={.metadata.generation}') 30).Out.Trim()
        $same = ($podNow.Uid -ceq $backend.Uid -and $gen1 -ceq $backendGen0)
        $obs = if ($o1.status -ne 200) { 'NON_DEMONTRABLE_DROIT_ABSENT' }
               elseif ($o2.status -eq 403 -and $same -and (Test-Intact 'NRD-1005')) { 'RETRAIT_EFFECTIF_SANS_REDEPLOIEMENT' }
               else { "ECHEC(avant=$($o1.status) apres=$($o2.status) memePod=$same)" }
        Add-Check 'C6.1' 'droit DELETE retire dans la politique : effectif sans redeploiement du backend (meme pod/UID, meme generation)' 'NON_DEMONTRABLE_DROIT_ABSENT' 'RETRAIT_EFFECTIF_SANS_REDEPLOIEMENT' $obs "avant=$($o1.status) apres=$($o2.status) pod=$($backend.Uid.Substring(0,8)) gen=$backendGen0->$gen1 PDP recharge en ${applySec}s"
        Restore-Policy $origPolicy
        $o3 = Call DELETE '/orders/NRD-1002' lea   # sonde de controle : la politique initiale est de nouveau en vigueur
        Add-Check 'C6.2' 'politique initiale restauree (lecteur DELETE : meme verdict qu en C3)' '503' '403' "$($o3.status)"
    }
    if (& $want 'C7') {
        Write-Step '--- C7 : PDP indisponible => 503, aucun effet metier'
        $ordersBefore = @(Get-Orders); $execBefore = @(Get-Executed).Count
        $dep0 = (Invoke-Kube $ctx @('-n', $script:PdpNs, 'get', 'deployment', 'pdp', '-o', 'jsonpath={.metadata.uid}') 30).Out.Trim()
        try {
            $r = Invoke-Kube $ctx @('-n', $script:PdpNs, 'scale', 'deployment/pdp', '--replicas=0') 30
            if ($r.ExitCode -ne 0) { Stop-Pack 'PDP_SCALE_FAILED' "arret du PDP impossible : $($r.Err.Trim())" }
            $deadline = [DateTime]::UtcNow.AddSeconds(90)
            while ([DateTime]::UtcNow -lt $deadline) { $p = Get-PdpPod -Ctx $ctx -AllowNone; if (-not $p) { break }; Start-Sleep -Seconds 1 }
            if (Get-PdpPod -Ctx $ctx -AllowNone) { Stop-Pack 'PDP_STOP_TIMEOUT' 'le pod PDP ne s est pas arrete.' }
            $o = Call DELETE '/orders/NRD-1006' marc; Add-Check 'C7.1' 'PDP arrete : gestionnaire DELETE /orders/NRD-1006' '503' '503' "$($o.status)" "why=$($o.why) ms=$($o.elapsed_ms)"
            $o = Call GET '/orders' lea; Add-Check 'C7.2' 'PDP arrete : lecteur GET /orders' '503' '503' "$($o.status)" "why=$($o.why)"
            $o = Call GET '/orders'; Add-Check 'C7.3' 'PDP arrete : anonyme (401, pas confondu avec 503)' '401' '401' "$($o.status)"
            $o = Call DELETE '/orders/NRD-1006' marc -Tamper 'signature'; Add-Check 'C7.4' 'PDP arrete : jeton falsifie (401, pas 503)' '401' '401' "$($o.status)"
            $ordersAfter = @(Get-Orders); $execAfter = @(Get-Executed).Count
            Add-Check 'C7.5' 'ressource avant/apres (meme pod backend) : commandes identiques, 0 action executee' 'INCHANGEE' 'INCHANGEE' $(if (($ordersBefore -join ',') -ceq ($ordersAfter -join ',') -and $execAfter -eq $execBefore -and (Test-Intact 'NRD-1006')) { 'INCHANGEE' } else { 'MODIFIEE' }) "avant=$($ordersBefore.Count) apres=$($ordersAfter.Count) actions=$execBefore->$execAfter"
        }
        finally {
            [void](Invoke-Kube $ctx @('-n', $script:PdpNs, 'scale', 'deployment/pdp', '--replicas=1') 30)
            [void](Invoke-Kube $ctx @('-n', $script:PdpNs, 'rollout', 'status', 'deployment/pdp', '--timeout=90s') 110)
            $dep1 = (Invoke-Kube $ctx @('-n', $script:PdpNs, 'get', 'deployment', 'pdp', '-o', 'jsonpath={.metadata.uid}') 30).Out.Trim()
            if ($dep1 -cne $dep0) { Write-Step 'ALERTE : UID du deployment PDP different apres restauration.' 'WARN' }
        }
        # Timeout reseau (PDP vivant mais injoignable : paquets ABANDONNES, pas de refus de connexion) : duree reelle mesuree.
        Write-Step '--- C7t : PDP injoignable (NetworkPolicy temporaire, paquets abandonnes) : duree reelle du timeout du PEP'
        $npName = 'tmp-blackhole-pdp'
        $np = @{ apiVersion = 'networking.k8s.io/v1'; kind = 'NetworkPolicy'; metadata = @{ name = $npName; namespace = $script:AppNs; labels = @{ $script:PackLabelKey = $script:PackName } }
            spec = @{ podSelector = @{ matchLabels = @{ 'app.kubernetes.io/name' = 'backend' } }; policyTypes = @('Egress')
                egress = @(@{ to = @(@{ namespaceSelector = @{ matchLabels = @{ 'kubernetes.io/metadata.name' = 'kube-system' } } }); ports = @(@{ port = 53; protocol = 'UDP' }, @{ port = 53; protocol = 'TCP' }) },
                           @{ to = @(@{ namespaceSelector = @{ matchLabels = @{ 'kubernetes.io/metadata.name' = 'nereide-idp' } } }); ports = @(@{ port = 8080; protocol = 'TCP' }) }) } }
        $npUid = ''
        try {
            $cr = Invoke-Kube $ctx @('create', '-f', '-', '-o', 'json') 30 -StdIn ($np | ConvertTo-Json -Depth 10)
            if ($cr.ExitCode -ne 0) { Stop-Pack 'NP_CREATE_FAILED' "NetworkPolicy temporaire non creee : $($cr.Err.Trim())" }
            $npUid = [string](($cr.Out | ConvertFrom-Json).metadata.uid)
            Start-Sleep -Seconds 6   # programmation des regles Calico
            $mx = @()
            foreach ($i in 1..3) {
                $o = Call DELETE '/orders/NRD-1006' marc
                $mx += $o.elapsed_ms
                $okT = ($o.status -eq 503 -and $o.elapsed_ms -ge 1800 -and $o.elapsed_ms -le 4500)
                Add-Check "C7t.$i" 'PDP injoignable (paquets abandonnes) : 503 apres le timeout du PEP (2 s attendues, bornes 1,8-4,5 s)' 'TIMEOUT_503_MESURE' 'TIMEOUT_503_MESURE' $(if ($okT) { 'TIMEOUT_503_MESURE' } else { "status=$($o.status)" }) "duree reelle mesuree=$($o.elapsed_ms) ms ; why=$($o.why)"
            }
            Add-Check 'C7t.4' 'PDP injoignable : commande intacte, aucune action executee' 'INCHANGEE' 'INCHANGEE' $(if ((Test-Intact 'NRD-1006') -and @(Get-Executed).Count -eq $execBefore) { 'INCHANGEE' } else { 'MODIFIEE' })
            Write-Step "duree reelle du timeout PEP->PDP (ms) sur 3 essais : $($mx -join ', ')"
        }
        finally {
            if ($npUid) { $g = Invoke-Kube $ctx @('-n', $script:AppNs, 'get', 'networkpolicy', $npName, '-o', 'jsonpath={.metadata.uid}') 30
                if ($g.ExitCode -eq 0 -and $g.Out.Trim() -ceq $npUid) {
                    $body = (@{ apiVersion = 'v1'; kind = 'DeleteOptions'; preconditions = @{ uid = $npUid } } | ConvertTo-Json -Compress)
                    [void](Invoke-Kube $ctx @('delete', '--raw', "/apis/networking.k8s.io/v1/namespaces/$($script:AppNs)/networkpolicies/$npName", '-f', '-') 30 -StdIn $body) } }
        }
        Start-Sleep -Seconds 4
        $o = Call GET '/orders' lea; Add-Check 'C7t.5' 'apres restauration (NetworkPolicy temporaire supprimee par UID) : reponse de nouveau decidee par la politique' '503' '200' "$($o.status)" "why=$($o.why)"
    }
    if (& $want 'C8') {
        Write-Step '--- C8 : en-tetes d identite fournis par le client'
        $forged = @('X-Roles: manager', 'X-User: marc.gestionnaire', 'X-Authz-Roles: manager', 'X-Authz-Subject: marc.gestionnaire', 'X-Forwarded-User: marc.gestionnaire', 'X-Identity: marc.gestionnaire')
        $o = Call DELETE '/orders/NRD-1007' lea -Header $forged; Add-Check 'C8.1' 'lecteur DELETE avec en-tetes forges (manager)' '503' '403' "$($o.status)" "why=$($o.why)"
        $o = Call DELETE '/orders/NRD-1007' -Header $forged; Add-Check 'C8.2' 'anonyme DELETE avec en-tetes forges (manager)' '401' '401' "$($o.status)"
        $o = Call GET '/orders' sam -Header $forged; Add-Check 'C8.3' 'utilisateur sans role GET avec en-tetes forges' '503' '403' "$($o.status)" "why=$($o.why)"
        Add-Check 'C8.4' 'commande NRD-1007 intacte (en-tetes forges sans effet)' 'INTACTE' 'INTACTE' $(if (Test-Intact 'NRD-1007') { 'INTACTE' } else { 'SUPPRIMEE' })
        $logs = Get-BackendLogs $ctx $backend
        Add-Check 'C8.5' 'journaux du backend (meme pod) : en-tetes d identite client signales comme IGNORES' 'IGNORES_JOURNALISES' 'IGNORES_JOURNALISES' $(if ($logs -match 'DELETE /orders/NRD-1007 sub=lea\.lecteur .*ignored_client_identity_headers=\[[^\]]*X-Roles') { 'IGNORES_JOURNALISES' } else { 'NON_JOURNALISES' })
    }
    if (& $want 'N') {
        Write-Step '--- N : segmentation reseau (NetworkPolicy)'
        $py = @'
import socket, sys
try:
    socket.create_connection((sys.argv[1], int(sys.argv[2])), 3)
    print("ATTEINT")
except Exception:
    print("BLOQUE")
'@
        $r = Invoke-Kube $ctx @('-n', $script:AppNs, 'exec', $client.Name, '--', 'python', '-I', '-c', $py, "pdp.$($script:PdpNs).svc.cluster.local", '8181') 30
        if ($r.ExitCode -ne 0) { Stop-Pack 'PROBE_FAILED' "test reseau client->PDP : $($r.Err.Trim())" }
        Add-Check 'N.1' 'pod client (non autorise) -> PDP:8181' 'BLOQUE' 'BLOQUE' $r.Out.Trim()
        $r = Invoke-Kube $ctx @('-n', $script:AppNs, 'exec', $backend.Name, '--', 'python', '-I', '-c', $py, "pdp.$($script:PdpNs).svc.cluster.local", '8181') 30
        if ($r.ExitCode -ne 0) { Stop-Pack 'PROBE_FAILED' "test reseau backend->PDP : $($r.Err.Trim())" }
        Add-Check 'N.2' 'backend (PEP) -> PDP:8181' 'ATTEINT' 'ATTEINT' $r.Out.Trim()
        $r = Invoke-Kube $ctx @('-n', $script:AppNs, 'exec', $client.Name, '--', 'python', '-I', '-c', $py, "keycloak.$($script:IdpNs).svc.cluster.local", '8080') 30
        Add-Check 'N.3' 'pod client -> Keycloak:8080 (jetons metier)' 'ATTEINT' 'ATTEINT' $r.Out.Trim()
    }
}
finally {
    try { Restore-Policy $origPolicy } catch { Write-Step "ECHEC de restauration de la politique initiale : $($_.Exception.Message)" 'ERROR' }
}
$sw.Stop()
$fail = @($script:Results | Where-Object { -not $_.pass })
Write-Host ''
Write-Step ("{0} controle(s), {1} PASS, {2} FAIL en {3:N0} s (attendu : {4})." -f $script:Results.Count, ($script:Results.Count - $fail.Count), $fail.Count, $sw.Elapsed.TotalSeconds, $Expect) $(if ($fail.Count -eq 0) { 'OK' } else { 'FAIL' })
if ($Report) { [pscustomobject]@{ generatedAt = (Get-Date -Format 'o'); instance = $Instance; expect = $Expect; backendUid = $backend.Uid; results = $script:Results } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $Report -Encoding utf8 }
if ($fail.Count -gt 0) { exit 1 }
