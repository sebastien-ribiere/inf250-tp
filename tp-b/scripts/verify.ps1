#Requires -Version 7.0
<#
.SYNOPSIS
  Tests positifs ET negatifs du pack, tous bornes dans le temps. Chaque ligne : etat attendu vs observe.
  -Expect after  (defaut) : etat DURCI attendu (vue etudiant : FAIL = controle encore absent).
  -Expect before          : etat de DEPART (starter) attendu (qualification formateur).
  Identite metier : l'identite de la ServiceAccount 'backend' est portee par SON propre jeton (TokenRequest), sans
  impersonation ; le compte admin du kubeconfig dedie ne sert qu'a creer ce jeton et a observer. Les memes appels sont
  aussi refaits DEPUIS le pod backend avec son jeton monte (communication reelle). La valeur du Secret n'est jamais lue ni affichee.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SocleRoot,
    [Parameter(Mandatory)][string]$Kubeconfig,
    [string]$Instance = 'inf250',
    [ValidateSet('before', 'after')][string]$Expect = 'after',
    [ValidateSet('All', 'B0', 'B1', 'B2', 'B3', 'B4')][string[]]$Stage = @('All'),
    [string]$Report,
    [int]$RolloutTimeoutSec = 120
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')

$ctx = Initialize-PackTarget -Instance $Instance -Kubeconfig $Kubeconfig -SocleRoot $SocleRoot
$nsStates = Assert-PackNamespacesOwned -Ctx $ctx
$deployedVariant = $nsStates[$script:AppNs].Variant
Write-Step "variante deployee : $deployedVariant ; attendu : $Expect"
$want = { param($s) ($Stage -contains 'All') -or ($Stage -contains $s) }

$script:Results = [System.Collections.Generic.List[object]]::new()
function Add-Check {
    param([string]$Id, [string]$Stage, [string]$Title, [string]$Before, [string]$After, [string]$Observed, [string]$Detail = '', [bool]$Matrix = $true)
    $exp = if ($Expect -eq 'before') { $Before } else { $After }
    $pass = ($Observed -ceq $exp)
    $row = [pscustomobject]@{ id = $Id; stage = $Stage; title = $Title; expectedBefore = $Before; expectedAfter = $After
        expected = $exp; observed = $Observed; pass = $pass; detail = $Detail; at = (Get-Date -Format 'o') }
    $script:Results.Add($row)
    $tag = if ($pass) { 'PASS' } else { 'FAIL' }
    Write-Host ('{0} {1,-4} {2,-5} {3} | attendu={4} observe={5}{6}' -f (Get-Date -Format 'HH:mm:ss'), $tag, $Id, $Title, $exp, $Observed, $(if ($Detail) { "  ($Detail)" } else { '' }))
}

# ---------- helpers d'observation
function Get-Prop { param($Obj, [string]$Name) if ($null -ne $Obj -and $Obj.PSObject.Properties[$Name]) { $Obj.$Name } else { $null } }
function Get-AccessObs { param($R)
    if ($R.ExitCode -eq 0) { return 'ALLOW' }
    if ($R.Err -match '(?i)forbidden|\b403\b') { return 'DENY' }
    if ($R.TimedOut) { return 'ERROR:delai-depasse' }
    $m = ($R.Err.Trim() -replace '\s+', ' '); if ($m.Length -gt 100) { $m = $m.Substring(0, 100) }
    "ERROR:$m"
}
function Get-RunningPod { param([string]$Name)
    $r = Invoke-Kube $ctx @('-n', $script:AppNs, 'get', 'pods', '-l', "app.kubernetes.io/name=$Name", '-o', 'json') 30
    if ($r.ExitCode -ne 0) { return $null }
    $items = @(($r.Out | ConvertFrom-Json).items | Where-Object {
        -not $_.metadata.PSObject.Properties['deletionTimestamp'] -and $_.status.phase -eq 'Running' -and
        @($_.status.conditions | Where-Object { $_.type -eq 'Ready' -and $_.status -eq 'True' }).Count -eq 1 })
    if ($items.Count -eq 0) { return $null }
    $items[0]
}
function Get-ProbeArgs { param([string]$PodName, [string]$Url, [int]$InPodTimeout = 6, [int]$WgetTimeout = 3)
    @('-n', $script:AppNs, 'exec', $PodName, '--', 'timeout', "$InPodTimeout", 'wget', '-T', "$WgetTimeout", '-q', '-O', '-', $Url) }
function ConvertTo-ProbeResult { param($R)
    $cls = if ($R.TimedOut) { 'HOSTTIMEOUT' }
    elseif ($R.ExitCode -eq 0) { 'OK' }
    elseif ($R.ExitCode -in 143, 124 -or $R.Err -match '(?i)timed out') { 'TIMEOUT' }
    elseif ($R.Err -match '(?i)refused') { 'REFUSED' }
    elseif ($R.Err -match '(?i)bad address|resolve') { 'DNSFAIL' }
    elseif ($R.Err -match '(?i)HTTP/1\.\d (\d+)') { "HTTP$($Matches[1])" }
    else { 'ERROR' }
    [pscustomobject]@{ Class = $cls; Body = $R.Out; Seconds = $R.Seconds; Rc = $R.ExitCode; StartedUtc = $R.StartedUtc; EndedUtc = $R.EndedUtc }
}
function Invoke-Probe { # wget borne, execute DANS un pod ; classe le resultat reseau
    param([string]$From, [string]$Url, [int]$InPodTimeout = 6, [int]$WgetTimeout = 3)
    $pod = Get-RunningPod -Name $From
    if (-not $pod) { return [pscustomobject]@{ Class = 'NOPOD'; Body = ''; Seconds = 0; Rc = -1; StartedUtc = [DateTime]::UtcNow; EndedUtc = [DateTime]::UtcNow } }
    ConvertTo-ProbeResult (Invoke-Kube $ctx (Get-ProbeArgs $pod.metadata.name $Url $InPodTimeout $WgetTimeout) ($InPodTimeout + 20))
}
$BackendUrl  = "http://backend.$($script:AppNs).svc.cluster.local:8080/health"
$FrontendUrl = "http://frontend.$($script:AppNs).svc.cluster.local:8080/"
$OrdersViaFrontend = "http://frontend.$($script:AppNs).svc.cluster.local:8080/cgi-bin/orders"

# ---------- identite backend : jeton propre de la ServiceAccount (pas d'impersonation)
$workDir = Join-Path $script:PackRoot '.work'
$bkConfig = $null
function New-BackendKubeconfig {
    $t = Invoke-Kube $ctx @('-n', $script:AppNs, 'create', 'token', 'backend', '--duration=600s') 30
    if ($t.ExitCode -ne 0 -or -not $t.Out.Trim()) { return $null }
    $srv = (Invoke-Kube $ctx @('config', 'view', '--minify', '--raw', '-o', 'jsonpath={.clusters[0].cluster.server}') 20).Out.Trim()
    $caData = (Invoke-Kube $ctx @('config', 'view', '--minify', '--raw', '-o', 'jsonpath={.clusters[0].cluster.certificate-authority-data}') 20).Out.Trim()
    $caFile = (Invoke-Kube $ctx @('config', 'view', '--minify', '--raw', '-o', 'jsonpath={.clusters[0].cluster.certificate-authority}') 20).Out.Trim()
    [void](New-Item -ItemType Directory -Force -Path $workDir)
    if ($caData) { $caFile = Join-Path $workDir 'ca.crt'; [IO.File]::WriteAllBytes($caFile, [Convert]::FromBase64String($caData)) }
    if (-not $srv -or -not $caFile) { return $null }
    $path = Join-Path $workDir 'backend-identity.kubeconfig'
    $yaml = @"
apiVersion: v1
kind: Config
clusters:
- name: c
  cluster: {server: '$srv', certificate-authority: '$caFile'}
users:
- name: backend
  user: {token: "$($t.Out.Trim())"}
contexts:
- name: backend
  context: {cluster: c, user: backend, namespace: $($script:AppNs)}
current-context: backend
"@
    [IO.File]::WriteAllText($path, $yaml)
    if (-not $IsWindows) { [IO.File]::SetUnixFileMode($path, [IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite) }
    $path
}
function Invoke-AsBackend { param([string[]]$Arguments)
    Invoke-Native -File 'kubectl' -Arguments (@('--kubeconfig', $bkConfig) + $Arguments) -TimeoutSec 30 -Environment @{ KUBECONFIG = $bkConfig }
}
function Invoke-InBackendPodApi { param([string]$ApiPath)
    $pod = Get-RunningPod -Name 'backend'
    if (-not $pod) { return [pscustomobject]@{ ExitCode = 1; Err = 'aucun pod backend pret'; TimedOut = $false } }
    $sh = 'timeout 10 wget -q -O /dev/null -T 5 --header "Authorization: Bearer $(cat /var/run/secrets/kubernetes.io/serviceaccount/token)" "https://kubernetes.default.svc' + $ApiPath + '"'
    Invoke-Kube $ctx @('-n', $script:AppNs, 'exec', $pod.metadata.name, '--', 'sh', '-c', $sh) 30
}

try {
    # =========================================================== B0
    if (& $want 'B0') {
        Write-Step '--- B0 : instance, deploiement de depart, controles de base'
        Add-Check 'B0.1' 'B0' 'instance + kubeconfig dedie prouves (pas de contexte global)' 'VERIFIED' 'VERIFIED' 'VERIFIED' "instance=$Instance"
        $ready = $true; $why = ''
        foreach ($d in @('backend', 'frontend', 'client-allowed', 'client-denied')) {
            $r = Invoke-Kube $ctx @('-n', $script:AppNs, 'rollout', 'status', "deployment/$d", "--timeout=${RolloutTimeoutSec}s") ($RolloutTimeoutSec + 20)
            if ($r.ExitCode -ne 0) { $ready = $false; $why += " $d" }
        }
        Add-Check 'B0.2' 'B0' 'workloads prets (frontend, backend, 2 clients)' 'READY' 'READY' $(if ($ready) { 'READY' } else { 'NOT-READY' }) $why.Trim()
        $p = Invoke-Probe -From 'client-denied' -Url $FrontendUrl
        Add-Check 'B0.3' 'B0' 'le frontend repond (depuis un client quelconque)' 'OK' 'OK' $(if ($p.Class -eq 'OK' -and $p.Body -match 'Nereide') { 'OK' } else { "ECHEC:$($p.Class)" }) "$($p.Seconds)s"
        $svc = Invoke-Kube $ctx @('get', 'services', '-A', '-l', "$($script:PackLabelKey)=$($script:PackName)", '-o', 'json') 30
        $nonClusterIp = @(($svc.Out | ConvertFrom-Json).items | Where-Object { $_.spec.type -ne 'ClusterIP' })
        Add-Check 'B0.4' 'B0' 'aucun Service expose (tous ClusterIP)' 'AUCUN-EXPOSE' 'AUCUN-EXPOSE' $(if ($svc.ExitCode -eq 0 -and $nonClusterIp.Count -eq 0) { 'AUCUN-EXPOSE' } else { 'EXPOSE-OU-ERREUR' })
        $bad = @()
        foreach ($n in $script:Namespaces) {
            $pj = Invoke-Kube $ctx @('-n', $n, 'get', 'pods', '-o', 'json') 30
            foreach ($pd in @(($pj.Out | ConvertFrom-Json).items)) {
                $s = $pd.spec
                $hp = [bool](@(Get-Prop $s 'volumes') | Where-Object { $_ -and (Get-Prop $_ 'hostPath') })
                $hn = [bool](Get-Prop $s 'hostNetwork') -or [bool](Get-Prop $s 'hostPID') -or [bool](Get-Prop $s 'hostIPC')
                $pv = [bool](@($s.containers) | Where-Object { [bool](Get-Prop (Get-Prop $_ 'securityContext') 'privileged') })
                $hport = [bool](@($s.containers) | Where-Object { @(Get-Prop $_ 'ports') | Where-Object { $_ -and (Get-Prop $_ 'hostPort') } })
                if ($hp -or $hn -or $pv -or $hport) { $bad += $pd.metadata.name }
            }
        }
        Add-Check 'B0.5' 'B0' 'aucun pod avec acces hote (hostPath, hostNetwork/PID, privileged, hostPort)' 'AUCUN' 'AUCUN' $(if ($bad.Count -eq 0) { 'AUCUN' } else { 'PRESENT' }) ($bad -join ',')
        $ref = Get-PackImageDigestRef
        $imgs = @(); foreach ($n in $script:Namespaces) { $dj = Invoke-Kube $ctx @('-n', $n, 'get', 'deployments', '-o', 'json') 30; foreach ($d in @(($dj.Out | ConvertFrom-Json).items)) { foreach ($c in $d.spec.template.spec.containers) { $imgs += $c.image } } }
        $okImg = ($imgs.Count -gt 0) -and (@($imgs | Where-Object { $_ -cne $ref }).Count -eq 0)
        Add-Check 'B0.6' 'B0' 'images epinglees par digest (identique a pack.json)' 'EPINGLE' 'EPINGLE' $(if ($okImg) { 'EPINGLE' } else { 'NON-EPINGLE' }) $ref
    }

    # =========================================================== B1
    if (& $want 'B1') {
        Write-Step '--- B1 : moindre privilege (identite = ServiceAccount backend, jeton propre)'
        $saPods = Get-RunningPod -Name 'backend'
        $saName = if ($saPods) { [string]$saPods.spec.serviceAccountName } else { 'AUCUN-POD' }
        Add-Check 'B1.0' 'B1' 'pod backend execute avec la ServiceAccount dediee' 'backend' 'backend' $saName
        $bkConfig = New-BackendKubeconfig
        if (-not $bkConfig) {
            Add-Check 'B1.1' 'B1' 'jeton de la ServiceAccount backend obtenu' 'OK' 'OK' 'ERREUR'
        } else {
            $a = Get-AccessObs (Invoke-AsBackend @('get', 'configmap', 'nereide-backend-config', '-n', $script:AppNs, '-o', 'name'))
            Add-Check 'B1.1' 'B1' 'lecture de la ConfigMap utile par l''API (droit requis)' 'ALLOW' 'ALLOW' $a
            $a = Get-AccessObs (Invoke-AsBackend @('get', 'secret', 'nereide-fake-credentials', '-n', $script:AppNs, '-o', 'name'))
            Add-Check 'B1.2' 'B1' 'lecture d''un Secret par l''API (get)' 'ALLOW' 'DENY' $a
            $a = Get-AccessObs (Invoke-AsBackend @('get', 'secrets', '-n', $script:AppNs, '-o', 'name'))
            Add-Check 'B1.3' 'B1' 'liste des Secrets par l''API (list)' 'ALLOW' 'DENY' $a
            $a = Get-AccessObs (Invoke-AsBackend @('get', 'configmap', 'nereide-frontend-site', '-n', $script:AppNs, '-o', 'name'))
            Add-Check 'B1.4' 'B1' 'lecture d''une AUTRE ConfigMap (non necessaire)' 'ALLOW' 'DENY' $a
            $a = Get-AccessObs (Invoke-AsBackend @('patch', 'configmap', 'nereide-backend-config', '-n', $script:AppNs, '--type=merge', '-p', '{}', '--dry-run=server'))
            Add-Check 'B1.5' 'B1' 'ecriture sur la ConfigMap (patch, dry-run serveur)' 'DENY' 'DENY' $a
        }
        $api = '/api/v1/namespaces/' + $script:AppNs
        $r = Invoke-InBackendPodApi "$api/configmaps/nereide-backend-config"
        Add-Check 'B1.6' 'B1' 'depuis le pod backend (jeton monte) : ConfigMap utile' 'ALLOW' 'ALLOW' (Get-AccessObs $r) 'TLS non verifie par busybox wget : sonde de lab'
        $r = Invoke-InBackendPodApi "$api/secrets/nereide-fake-credentials"
        Add-Check 'B1.7' 'B1' 'depuis le pod backend (jeton monte) : Secret (corps jete)' 'ALLOW' 'DENY' (Get-AccessObs $r)
    }

    # =========================================================== B2
    if (& $want 'B2') {
        Write-Step '--- B2 : segmentation reseau (sondes bornees ; un echec doit etre un TIMEOUT, pas une appli en panne)'
        $bk = Invoke-Kube $ctx @('-n', $script:AppNs, 'get', 'deployment', 'backend', '-o', 'jsonpath={.status.readyReplicas}') 20
        $backendReady = ($bk.Out.Trim() -match '^[1-9]')
        $pa = Invoke-Probe -From 'client-allowed' -Url $BackendUrl
        $okA = ($pa.Class -eq 'OK' -and $pa.Body -match 'nereide-backend')
        Add-Check 'B2.1' 'B2' 'client AUTORISE -> backend :8080' 'OK' 'OK' $(if ($okA) { 'OK' } else { "ECHEC:$($pa.Class)" }) "$($pa.Seconds)s"
        $pf = Invoke-Probe -From 'frontend' -Url $BackendUrl
        Add-Check 'B2.2' 'B2' 'frontend -> backend :8080 (pod frontend reel)' 'OK' 'OK' $(if ($pf.Class -eq 'OK' -and $pf.Body -match 'nereide-backend') { 'OK' } else { "ECHEC:$($pf.Class)" }) "$($pf.Seconds)s"
        $po = Invoke-Probe -From 'client-denied' -Url $OrdersViaFrontend
        Add-Check 'B2.3' 'B2' 'client non autorise -> frontend -> backend (chemin applicatif complet)' 'OK' 'OK' $(if ($po.Class -eq 'OK' -and $po.Body -match 'NRD-1001') { 'OK' } else { "ECHEC:$($po.Class)" }) "$($po.Seconds)s"
        # Controles du test negatif : backend pret, client autorise OK, client non autorise sait resoudre le DNS et joindre le frontend.
        $dns = Get-RunningPod -Name 'client-denied'
        $dnsOk = $false
        if ($dns) { $dr = Invoke-Kube $ctx @('-n', $script:AppNs, 'exec', $dns.metadata.name, '--', 'nslookup', "backend.$($script:AppNs).svc.cluster.local") 25; $dnsOk = ($dr.ExitCode -eq 0 -and $dr.Out -match 'Address') }
        $pfe = Invoke-Probe -From 'client-denied' -Url $FrontendUrl
        $controls = $backendReady -and $okA -and $dnsOk -and ($pfe.Class -eq 'OK')
        # Sonde du client NON autorise en ARRIERE-PLAN ; PENDANT sa fenetre, le client AUTORISE doit repondre en continu.
        $podD = Get-RunningPod -Name 'client-denied'; $podA = Get-RunningPod -Name 'client-allowed'
        if (-not $podD -or -not $podA) {
            $pd = [pscustomobject]@{ Class = 'NOPOD'; Seconds = 0; StartedUtc = [DateTime]::UtcNow; EndedUtc = [DateTime]::UtcNow }; $win = @()
        } else {
            $hD = Start-KubeAsync $ctx (Get-ProbeArgs $podD.metadata.name $BackendUrl)
            $win = @()
            do { $win += ConvertTo-ProbeResult (Invoke-Kube $ctx (Get-ProbeArgs $podA.metadata.name $BackendUrl) 26) }
            while (-not (Test-NativeDone $hD) -and $win.Count -lt 40)
            $pd = ConvertTo-ProbeResult (Wait-NativeAsync $hD 26)
        }
        $overlap = @($win | Where-Object { $_.StartedUtc -lt $pd.EndedUtc -and $_.EndedUtc -gt $pd.StartedUtc })
        $inside  = @($overlap | Where-Object { $_.StartedUtc -ge $pd.StartedUtc -and $_.EndedUtc -le $pd.EndedUtc -and $_.Class -eq 'OK' -and $_.Body -match 'nereide-backend' })
        $overlapBad = @($overlap | Where-Object { $_.Class -ne 'OK' })
        $windowOk = ($inside.Count -ge 1 -and $overlapBad.Count -eq 0)
        $obs = if ($pd.Class -eq 'OK') { 'OK' }
               elseif (-not $controls) { 'INVALIDE:controles' }
               elseif ($pd.Class -ne 'TIMEOUT') { "AUTRE:$($pd.Class)" }
               elseif ($overlapBad.Count -gt 0) { 'INVALIDE:fenetre-autorise-ko' }
               elseif ($inside.Count -lt 1) { 'INVALIDE:fenetre-sans-reponse-autorisee' }
               else { 'DENY-TIMEOUT' }
        Add-Check 'B2.4' 'B2' 'client NON autorise -> backend :8080 (autorise OK pendant la fenetre)' 'OK' 'DENY-TIMEOUT' $obs ("{0}s ; fenetre: autorise-ok-dedans={1} autorise-ko-chevauchant={2} ; controles: backend-pret={3} client-autorise={4} dns-ok={5} frontend-joignable={6}" -f $pd.Seconds, $inside.Count, $overlapBad.Count, $backendReady, $okA, $dnsOk, ($pfe.Class -eq 'OK'))
        Add-Check 'B2.5' 'B2' 'borne : l''echec arrive avant 15 s (pas de blocage)' 'OK' 'OK' $(if ($pd.Seconds -lt 15) { 'OK' } else { 'TROP-LONG' }) "$($pd.Seconds)s"
        $fr = Get-RunningPod -Name 'frontend'
        $dr = if ($fr) { Invoke-Kube $ctx @('-n', $script:AppNs, 'exec', $fr.metadata.name, '--', 'nslookup', "backend.$($script:AppNs).svc.cluster.local") 25 } else { $null }
        Add-Check 'B2.6' 'B2' 'DNS depuis le frontend' 'OK' 'OK' $(if ($dr -and $dr.ExitCode -eq 0 -and $dr.Out -match 'Address') { 'OK' } else { 'ECHEC' })
    }

    # =========================================================== B3
    if (& $want 'B3') {
        Write-Step '--- B3 : SecurityContext (frontend + backend)'
        $pods = @(); foreach ($nm in @('backend', 'frontend')) { $pp = Get-RunningPod -Name $nm; if ($pp) { $pods += $pp } }
        $uid = 'AUCUN-POD'
        $bp = Get-RunningPod -Name 'backend'
        if ($bp) { $ur = Invoke-Kube $ctx @('-n', $script:AppNs, 'exec', $bp.metadata.name, '--', 'id', '-u') 25; $u = $ur.Out.Trim(); $uid = if ($u -eq '0') { 'UID0' } elseif ($u -match '^\d+$') { 'UID-NON-NUL' } else { 'ERREUR' } }
        Add-Check 'B3.1' 'B3' 'backend : UID effectif (id -u)' 'UID0' 'UID-NON-NUL' $uid $(if ($bp) { "uid=$u" } else { '' })
        function Test-All { param([scriptblock]$Pred) if ($pods.Count -ne 2) { return 'NON' } foreach ($p in $pods) { foreach ($c in $p.spec.containers) { if (-not (& $Pred $p $c)) { return 'NON' } } } 'OUI' }
        function Get-Sc { param($Obj) if ($Obj.PSObject.Properties['securityContext'] -and $Obj.securityContext) { $Obj.securityContext } else { [pscustomobject]@{} } }
        $nonRoot = Test-All { param($p, $c) $ps = Get-Sc $p.spec; $cs = Get-Sc $c
            $rnr = (Get-Prop $cs 'runAsNonRoot'); if ($null -eq $rnr) { $rnr = (Get-Prop $ps 'runAsNonRoot') }
            $uidc = (Get-Prop $cs 'runAsUser'); if ($null -eq $uidc) { $uidc = (Get-Prop $ps 'runAsUser') }
            ($rnr -eq $true) -and ($null -eq $uidc -or $uidc -ne 0) }
        Add-Check 'B3.2' 'B3' 'runAsNonRoot=true et runAsUser non nul' 'NON' 'OUI' $nonRoot
        $noPriv = Test-All { param($p, $c) (Get-Prop (Get-Sc $c) 'allowPrivilegeEscalation') -eq $false }
        Add-Check 'B3.3' 'B3' 'allowPrivilegeEscalation=false' 'NON' 'OUI' $noPriv
        $caps = Test-All { param($p, $c) $cp = Get-Prop (Get-Sc $c) 'capabilities'; $cp -and (@(Get-Prop $cp 'drop') -contains 'ALL') }
        Add-Check 'B3.4' 'B3' 'capabilities : drop ALL' 'NON' 'OUI' $caps
        $sec = Test-All { param($p, $c) $s = Get-Prop (Get-Sc $c) 'seccompProfile'; if (-not $s) { $s = Get-Prop (Get-Sc $p.spec) 'seccompProfile' }; $s -and $s.type -eq 'RuntimeDefault' }
        Add-Check 'B3.5' 'B3' 'seccompProfile=RuntimeDefault' 'NON' 'OUI' $sec
        $okW = $true
        foreach ($d in @('backend', 'frontend')) {
            $dj = Invoke-Kube $ctx @('-n', $script:AppNs, 'get', 'deployment', $d, '-o', 'json') 30
            $o = $dj.Out | ConvertFrom-Json
            if (-not ($o.status.PSObject.Properties['readyReplicas'] -and $o.status.readyReplicas -ge 1)) { $okW = $false }
        }
        $rest = 0; foreach ($p in $pods) { foreach ($cs in @($p.status.containerStatuses)) { $rest += [int]$cs.restartCount } }
        $po = Invoke-Probe -From 'client-denied' -Url $OrdersViaFrontend
        $wl = if ($okW -and $rest -le 2 -and $po.Class -eq 'OK' -and $po.Body -match 'NRD-1001') { 'OK' } else { "KO(ready=$okW restarts=$rest http=$($po.Class))" }
        Add-Check 'B3.6' 'B3' 'workload fonctionnel (pret, sans CrashLoop, donnees servies de bout en bout)' 'OK' 'OK' $wl
    }

    # =========================================================== B4 (extension)
    if (& $want 'B4') {
        Write-Step '--- B4 (extension) : Pod Security Admission restricted, dry-run SERVEUR uniquement'
        $lab = Invoke-Kube $ctx @('get', 'namespace', $script:TestsNs, '-o', 'jsonpath={.metadata.labels.pod-security\.kubernetes\.io/enforce}') 20
        Add-Check 'B4.1' 'B4' 'namespace de tests : label PSA enforce=restricted' 'ABSENT' 'restricted' $(if ($lab.Out.Trim()) { $lab.Out.Trim() } else { 'ABSENT' }) '' $false
        $fx = Join-Path $script:PackRoot 'fixtures/b4'
        $ok = Invoke-Kube $ctx @('apply', '--dry-run=server', '-f', (Join-Path $fx 'pod-conforme.yaml')) 40
        Add-Check 'B4.2' 'B4' 'pod CONFORME (dry-run serveur)' 'ACCEPT' 'ACCEPT' $(if ($ok.ExitCode -eq 0) { 'ACCEPT' } else { 'ERREUR:' + ($ok.Err.Trim() -replace '\s+', ' ').Substring(0, [math]::Min(90, $ok.Err.Trim().Length)) }) '' $false
        $ko = Invoke-Kube $ctx @('apply', '--dry-run=server', '-f', (Join-Path $fx 'pod-non-conforme.yaml')) 40
        $obsKo = if ($ko.ExitCode -eq 0) { 'ACCEPT' } elseif ($ko.Err -match 'violates PodSecurity') { 'REJECT' } else { 'ERREUR:' + ($ko.Err.Trim() -replace '\s+', ' ').Substring(0, [math]::Min(90, $ko.Err.Trim().Length)) }
        Add-Check 'B4.3' 'B4' 'pod NON conforme (dry-run serveur)' 'ACCEPT' 'REJECT' $obsKo '' $false
        $pl = Invoke-Kube $ctx @('-n', $script:TestsNs, 'get', 'pods', '-o', 'name') 20
        Add-Check 'B4.4' 'B4' 'aucun pod de fixture reellement deploye' 'AUCUN' 'AUCUN' $(if ($pl.ExitCode -eq 0 -and -not $pl.Out.Trim()) { 'AUCUN' } else { 'PRESENT' }) '' $false
    }
}
finally {
    if ($bkConfig -and (Test-Path -LiteralPath $bkConfig)) { Remove-Item -LiteralPath $bkConfig -Force }
    $ca = Join-Path $workDir 'ca.crt'; if (Test-Path -LiteralPath $ca) { Remove-Item -LiteralPath $ca -Force }
}

# ---------- synthese
$all = @($script:Results)
$mvp = @($all | Where-Object { $_.stage -in 'B0', 'B1', 'B2', 'B3' })
$ext = @($all | Where-Object { $_.stage -eq 'B4' })
$fail = @($all | Where-Object { -not $_.pass })
Write-Step ("SYNTHESE ({0}) : MVP B0-B3 {1}/{2} PASS ; extension B4 {3}/{4} PASS ; echecs : {5}" -f $Expect,
    @($mvp | Where-Object pass).Count, $mvp.Count, @($ext | Where-Object pass).Count, $ext.Count, $(if ($fail.Count) { ($fail.id -join ', ') } else { 'aucun' })) $(if ($fail.Count) { 'FAIL' } else { 'OK' })
if ($Expect -eq 'after' -and $fail.Count) { Write-Step 'Les echecs ci-dessus sont les controles encore ABSENTS a corriger.' 'INFO' }
if ($Report) {
    $dir = Split-Path -Parent ([IO.Path]::GetFullPath($Report)); if ($dir) { [void](New-Item -ItemType Directory -Force -Path $dir) }
    [pscustomobject]@{ pack = $script:PackName; instance = $Instance; expect = $Expect; deployedVariant = $deployedVariant
        generatedAt = (Get-Date -Format 'o'); results = $all } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $Report -Encoding utf8
    Write-Step "rapport JSON : $Report"
}
if ($fail.Count) { exit 1 } else { exit 0 }
