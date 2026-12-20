#Requires -Version 7.0
# Bibliotheque commune du pack INF250 TP C - Zero Trust (PowerShell 7, Windows + Linux). Derivee de la bibliotheque du TP B (copie : tp-b/ n'est pas modifie).
# Principes : aucune configuration globale touchee, ~/.kube/config jamais utilise, chaque appel kubectl est borne dans le temps,
# tout refus porte un CODE de cause precis ("REFUS[CODE]: ...") et intervient AVANT toute mutation.
Set-StrictMode -Version 3.0

$script:PackRoot         = Split-Path -Parent $PSScriptRoot
$script:PackName         = 'tp-c-zerotrust'
$script:ExpectedInstance = 'inf250-c'
$script:PackLabelKey     = 'inf250.cesi/pack'
$script:AnnInstance      = 'inf250.cesi/instance'
$script:AnnKubeUid       = 'inf250.cesi/kube-system-uid'
$script:AnnVariant       = 'inf250.cesi/variant'
$script:AnnInstallId     = 'inf250.cesi/install-id'
$script:MarkerName       = 'inf250-pack-ownership'
$script:Namespaces       = @('nereide-idp', 'nereide-pdp', 'nereide-app')
$script:AppNs            = 'nereide-app'
$script:PdpNs            = 'nereide-pdp'
$script:IdpNs            = 'nereide-idp'
$script:PolicyName       = 'nereide-orders'
# Instances/profils d'autres travaux : jamais ciblables par ce pack (message de refus dedie).
$script:DeniedInstances  = @('chaos-lab', 'opsboard-lab', 'pcl-recette-linux', 'pcl')
$script:AllowedKinds     = @('Namespace', 'ConfigMap', 'Secret', 'ServiceAccount', 'Role', 'RoleBinding', 'Deployment', 'Service', 'NetworkPolicy')
# Ressources namespacees tolerees dans l'inventaire d'un namespace du pack (tout autre type present => refus).
$script:InventoryKnown   = @('configmaps', 'secrets', 'serviceaccounts', 'services', 'endpoints', 'pods', 'events',
    'replicasets.apps', 'deployments.apps', 'roles.rbac.authorization.k8s.io', 'rolebindings.rbac.authorization.k8s.io',
    'networkpolicies.networking.k8s.io', 'endpointslices.discovery.k8s.io', 'events.events.k8s.io')

function Write-Step { param([string]$Message, [string]$Level = 'INFO')
    Write-Host ('{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss.fffzzz'), $Level, $Message)
}
function Stop-Pack { param([Parameter(Mandatory)][string]$Code, [Parameter(Mandatory)][string]$Message)
    Write-Step "REFUS[$Code]: $Message" 'REFUS'; throw "REFUS[$Code]: $Message"
}

function Start-NativeAsync {
    <# Demarre un processus sans attendre. Voir Wait-NativeAsync. #>
    param([Parameter(Mandatory)][string]$File, [string[]]$Arguments = @(), [hashtable]$Environment = @{}, [string]$StdIn)
    $psi = [System.Diagnostics.ProcessStartInfo]::new($File)
    foreach ($a in $Arguments) { $psi.ArgumentList.Add($a) }
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = ($PSBoundParameters.ContainsKey('StdIn'))
    $psi.UseShellExecute = $false
    foreach ($k in $Environment.Keys) { $psi.Environment[$k] = [string]$Environment[$k] }
    $started = [DateTime]::UtcNow
    $p = [System.Diagnostics.Process]::Start($psi)
    $h = [pscustomobject]@{ Process = $p; OutT = $p.StandardOutput.ReadToEndAsync(); ErrT = $p.StandardError.ReadToEndAsync(); Started = $started; Ended = $null; Result = $null }
    if ($psi.RedirectStandardInput) { $p.StandardInput.Write($StdIn); $p.StandardInput.Close() }
    $h
}
function Test-NativeDone { param($Handle) $Handle.Process.HasExited }
function Wait-NativeAsync {
    param([Parameter(Mandatory)]$Handle, [int]$TimeoutSec = 30)
    if ($Handle.Result) { return $Handle.Result }
    $p = $Handle.Process; $timedOut = $false
    $remaining = [math]::Max(0, [int](($Handle.Started.AddSeconds($TimeoutSec) - [DateTime]::UtcNow).TotalMilliseconds))
    if (-not $p.WaitForExit($remaining)) { $timedOut = $true; try { $p.Kill($true) } catch { }; [void]$p.WaitForExit(3000) } else { $p.WaitForExit() }
    [void]$Handle.OutT.Wait(3000); [void]$Handle.ErrT.Wait(3000)
    # Fin REELLE du processus (et non l'instant ou l'on constate qu'il est fini) : indispensable aux fenetres de temps de B2.4.
    $Handle.Ended = if ($timedOut) { [DateTime]::UtcNow } else { $p.ExitTime.ToUniversalTime() }
    $Handle.Result = [pscustomobject]@{
        ExitCode = $(if ($timedOut) { -1 } else { $p.ExitCode })
        Out = $(if ($Handle.OutT.IsCompleted) { $Handle.OutT.Result } else { '' })
        Err = $(if ($Handle.ErrT.IsCompleted) { $Handle.ErrT.Result } else { '' })
        TimedOut = $timedOut; Seconds = [math]::Round(($Handle.Ended - $Handle.Started).TotalSeconds, 1)
        StartedUtc = $Handle.Started; EndedUtc = $Handle.Ended }
    $Handle.Result
}
function Invoke-Native {
    param([Parameter(Mandatory)][string]$File, [string[]]$Arguments = @(), [int]$TimeoutSec = 30, [hashtable]$Environment = @{}, [string]$StdIn)
    if ($PSBoundParameters.ContainsKey('StdIn')) { $h = Start-NativeAsync -File $File -Arguments $Arguments -Environment $Environment -StdIn $StdIn }
    else { $h = Start-NativeAsync -File $File -Arguments $Arguments -Environment $Environment }
    Wait-NativeAsync -Handle $h -TimeoutSec $TimeoutSec
}

function Get-JProp { param($Obj, [string]$Name) if ($null -ne $Obj -and $Obj.PSObject.Properties[$Name]) { $Obj.PSObject.Properties[$Name].Value } else { $null } }
function ConvertFrom-JsonStream {
    <# kubectl imprime UN objet JSON PAR ressource (flux d'objets concatenes), pas une List : ConvertFrom-Json refuse ce flux.
       Decoupe stricte par profondeur d'accolades (chaines et echappements respectes) ; tout caractere hors objet => erreur. #>
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $objs = @(); $depth = 0; $inStr = $false; $esc = $false; $start = -1
    for ($i = 0; $i -lt $Text.Length; $i++) {
        $c = $Text[$i]
        if ($inStr) { if ($esc) { $esc = $false } elseif ($c -eq '\') { $esc = $true } elseif ($c -eq '"') { $inStr = $false }; continue }
        if ($c -eq '"') { if ($depth -eq 0) { throw 'flux JSON : chaine hors objet' }; $inStr = $true }
        elseif ($c -eq '{') { if ($depth -eq 0) { $start = $i }; $depth++ }
        elseif ($c -eq '}') { $depth--; if ($depth -lt 0) { throw 'flux JSON : accolade fermante inattendue' }
            if ($depth -eq 0) { $objs += ($Text.Substring($start, $i - $start + 1) | ConvertFrom-Json) } }
        elseif ($depth -eq 0 -and $c -notmatch '\s') { throw "flux JSON : caractere inattendu '$c' hors objet" }
    }
    if ($depth -ne 0 -or $inStr) { throw 'flux JSON tronque' }
    $objs
}
function Get-KubeArgs { param($Ctx, [string[]]$Arguments) @('--kubeconfig', $Ctx.Kubeconfig, '--context', $Ctx.Instance) + $Arguments }
function Invoke-Kube {
    <# kubectl avec le kubeconfig DEDIE canonique et le contexte de l'instance, toujours explicites (jamais ~/.kube/config). #>
    param([Parameter(Mandatory)]$Ctx, [Parameter(Mandatory)][string[]]$Arguments, [int]$TimeoutSec = 30, [string]$StdIn)
    $all = Get-KubeArgs $Ctx $Arguments
    $envs = @{ KUBECONFIG = $Ctx.Kubeconfig }
    if ($PSBoundParameters.ContainsKey('StdIn')) { Invoke-Native -File 'kubectl' -Arguments $all -TimeoutSec $TimeoutSec -Environment $envs -StdIn $StdIn }
    else { Invoke-Native -File 'kubectl' -Arguments $all -TimeoutSec $TimeoutSec -Environment $envs }
}
function Start-KubeAsync { param([Parameter(Mandatory)]$Ctx, [Parameter(Mandatory)][string[]]$Arguments)
    Start-NativeAsync -File 'kubectl' -Arguments (Get-KubeArgs $Ctx $Arguments) -Environment @{ KUBECONFIG = $Ctx.Kubeconfig } }

function Test-PathEqual { param([string]$A, [string]$B)
    $cmp = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    [string]::Equals($A, $B, $cmp) }
function Test-AnyLink {
    # vrai si le fichier ou un de ses dossiers parents jusqu'a la racine du socle est un lien symbolique / point de repartition
    param([string]$Path, [string]$StopAt)
    $cur = $Path
    while ($cur -and -not (Test-PathEqual $cur (Split-Path -Parent $StopAt))) {
        $it = Get-Item -LiteralPath $cur -Force -ErrorAction SilentlyContinue
        if ($it -and $it.LinkTarget) { return $true }
        $parent = Split-Path -Parent $cur
        if ($parent -eq $cur) { break }
        $cur = $parent
    }
    $false
}

function Initialize-PackTarget {
    <# Preuve positive et EXACTE de la cible avant toute mutation :
       - instance = inf250 ; kubeconfig = <socle>/.work/instances/inf250/kubeconfig (chemin canonique exact, sans lien, prive) ;
       - enregistrement local du socle (instance.json, 'owned') ; kubeconfig a un seul contexte/cluster/utilisateur ;
       - noeud node/inf250 ; marqueur du socle dans le cluster ; UID kube-system = UID enregistre par le socle. #>
    param([Parameter(Mandatory)][string]$Instance, [Parameter(Mandatory)][string]$Kubeconfig, [Parameter(Mandatory)][string]$SocleRoot)
    if ($script:DeniedInstances -contains $Instance) { Stop-Pack 'TARGET_INSTANCE_PROTECTED' "l'instance '$Instance' est protegee (hors perimetre du pack)." }
    if ($Instance -cne $script:ExpectedInstance) { Stop-Pack 'TARGET_INSTANCE_NOT_ALLOWED' "seule l'instance '$($script:ExpectedInstance)' est ciblable (recu : '$Instance')." }
    if (-not (Test-Path -LiteralPath $SocleRoot -PathType Container)) { Stop-Pack 'TARGET_SOCLE_INVALID' "racine du socle introuvable : $SocleRoot" }
    $root = [IO.Path]::GetFullPath((Resolve-Path -LiteralPath $SocleRoot).ProviderPath)
    foreach ($f in 'lab.ps1', 'lab.config.json') { if (-not (Test-Path -LiteralPath (Join-Path $root $f) -PathType Leaf)) { Stop-Pack 'TARGET_SOCLE_INVALID' "'$root' n'est pas une racine du socle private-cloud-lab ($f absent)." } }
    $canonical = [IO.Path]::GetFullPath((Join-Path (Join-Path (Join-Path (Join-Path $root '.work') 'instances') $Instance) 'kubeconfig'))
    $given = [IO.Path]::GetFullPath($Kubeconfig)
    $globalCfg = [IO.Path]::GetFullPath((Join-Path (Join-Path ([Environment]::GetFolderPath('UserProfile')) '.kube') 'config'))
    if (Test-PathEqual $given $globalCfg) { Stop-Pack 'TARGET_GLOBAL_KUBECONFIG' 'le kubeconfig global ~/.kube/config est interdit.' }
    if (-not (Test-PathEqual $given $canonical)) { Stop-Pack 'TARGET_KUBECONFIG_NONCANONICAL' "kubeconfig attendu EXACTEMENT : $canonical (recu : $given)." }
    if (-not (Test-Path -LiteralPath $canonical -PathType Leaf)) { Stop-Pack 'TARGET_KUBECONFIG_MISSING' "kubeconfig canonique absent : $canonical" }
    if (Test-AnyLink -Path $canonical -StopAt $root) { Stop-Pack 'TARGET_KUBECONFIG_SYMLINK' 'le kubeconfig (ou un dossier parent sous le socle) est un lien : refus.' }
    if (-not $IsWindows) {
        $mode = [int][IO.File]::GetUnixFileMode($canonical)
        if (($mode -band 0x3F) -ne 0) { Stop-Pack 'TARGET_KUBECONFIG_NOT_PRIVATE' ("le kubeconfig doit etre prive (aucun droit groupe/autres) ; mode octal {0}." -f [Convert]::ToString($mode, 8)) }
    }
    $metaPath = Join-Path (Split-Path -Parent $canonical) 'instance.json'
    if (-not (Test-Path -LiteralPath $metaPath -PathType Leaf)) { Stop-Pack 'TARGET_INSTANCE_RECORD_MISSING' "enregistrement d'instance du socle absent : $metaPath" }
    try { $meta = Get-Content -LiteralPath $metaPath -Raw -Encoding utf8 | ConvertFrom-Json } catch { Stop-Pack 'TARGET_INSTANCE_RECORD_INVALID' "instance.json illisible : $($_.Exception.Message)" }
    $own = if ($meta.PSObject.Properties['ownership']) { $meta.ownership } else { $null }
    $ok = $meta.PSObject.Properties['managedBy'] -and $meta.managedBy -ceq 'private-cloud-lab' -and
          $meta.PSObject.Properties['instanceName'] -and $meta.instanceName -ceq $Instance -and
          $meta.PSObject.Properties['instanceUid'] -and [string]$meta.instanceUid -and
          $own -and $own.PSObject.Properties['state'] -and $own.state -ceq 'owned' -and
          $own.PSObject.Properties['kubeSystemUid'] -and [string]$own.kubeSystemUid
    if (-not $ok) { Stop-Pack 'TARGET_INSTANCE_RECORD_INVALID' "instance.json ne prouve pas une instance '$Instance' possedee par le socle." }

    $ctx = [pscustomobject]@{ Kubeconfig = $canonical; Instance = $Instance; SocleRoot = $root; KubeSystemUid = ''; InstanceUid = [string]$meta.instanceUid }
    $r = Invoke-Kube $ctx @('config', 'view', '--raw', '-o', 'json') 20
    if ($r.ExitCode -ne 0) { Stop-Pack 'TARGET_KUBECONFIG_UNREADABLE' "lecture du kubeconfig impossible : $($r.Err.Trim())" }
    $cfg = $r.Out | ConvertFrom-Json
    $nC = @($cfg.contexts).Count; $nK = @($cfg.clusters).Count; $nU = @($cfg.users).Count
    if ($nC -ne 1 -or $nK -ne 1 -or $nU -ne 1) { Stop-Pack 'TARGET_KUBECONFIG_AMBIGUOUS' "le kubeconfig doit avoir exactement 1 contexte, 1 cluster, 1 utilisateur (trouve $nC/$nK/$nU)." }
    $c0 = @($cfg.contexts)[0]
    if ($c0.name -cne $Instance -or $cfg.'current-context' -cne $Instance) { Stop-Pack 'TARGET_CONTEXT_MISMATCH' "contexte '$($c0.name)' / courant '$($cfg.'current-context')' differents de '$Instance'." }
    if ($c0.context.cluster -cne @($cfg.clusters)[0].name -or $c0.context.user -cne @($cfg.users)[0].name) { Stop-Pack 'TARGET_KUBECONFIG_AMBIGUOUS' 'le contexte ne reference pas le cluster/utilisateur unique du kubeconfig.' }
    $r = Invoke-Kube $ctx @('get', 'nodes', '-o', 'name') 30
    if ($r.ExitCode -ne 0) { Stop-Pack 'TARGET_API_UNREACHABLE' "API injoignable pour '$Instance' : $($r.Err.Trim())" }
    $nodes = @($r.Out -split "`r?`n" | Where-Object { $_ })
    if ($nodes.Count -ne 1 -or $nodes[0] -cne "node/$Instance") { Stop-Pack 'TARGET_NODE_MISMATCH' "noeud(s) '$($nodes -join ',')' differents de 'node/$Instance' : cluster non prouve." }
    $r = Invoke-Kube $ctx @('-n', 'kube-system', 'get', 'configmap', 'pcl-instance-ownership', '-o', 'json') 20
    if ($r.ExitCode -ne 0) { Stop-Pack 'TARGET_MARKER_MISSING' 'marqueur de propriete du socle (kube-system/pcl-instance-ownership) absent ou illisible.' }
    $mk = ($r.Out | ConvertFrom-Json).data
    if ($mk.instanceName -cne $Instance -or [string]$mk.instanceUid -cne [string]$meta.instanceUid) { Stop-Pack 'TARGET_MARKER_MISMATCH' "le marqueur du cluster ne correspond pas a l'instance '$Instance' enregistree localement (UID d'instance different)." }
    $r = Invoke-Kube $ctx @('get', 'namespace', 'kube-system', '-o', 'jsonpath={.metadata.uid}') 20
    if ($r.ExitCode -ne 0 -or $r.TimedOut) { Stop-Pack 'TARGET_CLUSTER_UID_UNREADABLE' "lecture de l'UID kube-system en echec (code $($r.ExitCode)) : $($r.Err.Trim()) ; aucune mutation." }
    $ctx.KubeSystemUid = $r.Out.Trim()
    if (-not $ctx.KubeSystemUid -or $ctx.KubeSystemUid -cne [string]$own.kubeSystemUid) { Stop-Pack 'TARGET_CLUSTER_UID_MISMATCH' "UID kube-system du cluster ('$($ctx.KubeSystemUid)') different de celui enregistre par le socle : cluster recree ou etranger." }
    Write-Step "cible prouvee : instance '$Instance', kubeconfig canonique prive $canonical, noeud node/$Instance, marqueur + UID kube-system conformes a instance.json." 'OK'
    $ctx
}

function Get-PackNamespaceState {
    <# State : absent | owned | foreign | uncertain. Code = cause precise du refus. owned = marques pack/instance/UID cluster/installId
       + ConfigMap marqueur dont namespaceUid == UID reel du namespace (preuve de creation par le pack et d'identite). #>
    param([Parameter(Mandatory)]$Ctx, [Parameter(Mandatory)][string]$Name)
    $mk = { param($s, $c, $u, $i, $v, $t) [pscustomobject]@{ State = $s; Code = $c; Uid = $u; InstallId = $i; Variant = $v; Terminating = $t } }
    $r = Invoke-Kube $Ctx @('get', 'namespace', $Name, '--ignore-not-found', '-o', 'json') 30
    if ($r.ExitCode -ne 0) { return (& $mk 'uncertain' 'NS_READ_FAILED' '' '' '' $false) }
    if (-not $r.Out.Trim()) { return (& $mk 'absent' '' '' '' '' $false) }
    $ns = $r.Out | ConvertFrom-Json
    $uid = [string]$ns.metadata.uid
    $term = [bool]$ns.metadata.PSObject.Properties['deletionTimestamp']
    $labels = if ($ns.metadata.PSObject.Properties['labels']) { $ns.metadata.labels } else { $null }
    $ann = if ($ns.metadata.PSObject.Properties['annotations']) { $ns.metadata.annotations } else { $null }
    $g = { param($o, $k) if ($o -and $o.PSObject.Properties[$k]) { [string]$o.PSObject.Properties[$k].Value } else { '' } }
    $lab = & $g $labels $script:PackLabelKey; $ai = & $g $ann $script:AnnInstance; $au = & $g $ann $script:AnnKubeUid
    $av = & $g $ann $script:AnnVariant; $aid = & $g $ann $script:AnnInstallId
    if (-not $lab -and -not $ai -and -not $au -and -not $aid) { return (& $mk 'foreign' 'NS_FOREIGN' $uid '' '' $term) }
    if ($lab -cne $script:PackName -or $ai -cne $Ctx.Instance -or $au -cne $Ctx.KubeSystemUid -or -not $aid -or -not $av) {
        return (& $mk 'foreign' 'NS_ANNOTATION_MISMATCH' $uid '' '' $term) }
    $m = Invoke-Kube $Ctx @('-n', $Name, 'get', 'configmap', $script:MarkerName, '--ignore-not-found', '-o', 'json') 30
    if ($m.ExitCode -ne 0) { return (& $mk 'uncertain' 'NS_READ_FAILED' $uid $aid $av $term) }
    if (-not $m.Out.Trim()) { return (& $mk 'foreign' 'NS_MARKER_MISSING' $uid $aid $av $term) }
    $d = ($m.Out | ConvertFrom-Json).data
    if ([string]$d.namespaceUid -cne $uid) { return (& $mk 'foreign' 'NS_MARKER_UID_MISMATCH' $uid $aid $av $term) }
    if ([string]$d.installId -cne $aid -or [string]$d.instanceUid -cne $Ctx.InstanceUid -or [string]$d.kubeSystemUid -cne $Ctx.KubeSystemUid) { return (& $mk 'foreign' 'NS_MARKER_MISMATCH' $uid $aid $av $term) }
    & $mk 'owned' '' $uid $aid $av $term
}

function Get-PackNamespaceStates {
    <# Etat des namespaces + refus coherent AVANT toute mutation : tout etat ni absent ni owned est refuse. #>
    param([Parameter(Mandatory)]$Ctx)
    $states = [ordered]@{}
    foreach ($n in $script:Namespaces) { $states[$n] = Get-PackNamespaceState -Ctx $Ctx -Name $n }
    foreach ($n in $script:Namespaces) {
        $s = $states[$n]
        if ($s.State -in 'foreign', 'uncertain') { Stop-Pack $s.Code "namespace '$n' (UID '$($s.Uid)') : propriete par le pack non prouvee ; aucune mutation." }
        if ($s.Terminating) { Stop-Pack 'NS_TERMINATING' "namespace '$n' en cours de suppression ; aucune mutation." }
    }
    $own = @($states.Values | Where-Object State -eq 'owned')
    if ($own.Count -gt 0 -and $own.Count -lt $script:Namespaces.Count) { Stop-Pack 'NS_PARTIAL' "seuls $($own.Count) des $($script:Namespaces.Count) namespaces du pack existent : etat incoherent ; aucune mutation." }
    if ($own.Count -gt 1 -and @($own | ForEach-Object InstallId | Sort-Object -Unique).Count -ne 1) { Stop-Pack 'NS_INSTALL_ID_MISMATCH' 'les namespaces ont des identifiants d''installation differents ; aucune mutation.' }
    $states
}

function Assert-PackNamespacesOwned {
    param([Parameter(Mandatory)]$Ctx)
    $st = Get-PackNamespaceStates -Ctx $Ctx
    foreach ($n in $script:Namespaces) { if ($st[$n].State -ne 'owned') { Stop-Pack 'NS_NOT_INSTALLED' "namespace '$n' absent : lancer install.ps1 d'abord." } }
    $st
}

function Remove-PackNamespaceByUid {
    <# Suppression PROTEGEE PAR UID : DELETE avec preconditions.uid (le serveur refuse 409 si l'objet a ete recree). #>
    param([Parameter(Mandatory)]$Ctx, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Uid, [int]$TimeoutSec = 180)
    if (-not $Uid) { Stop-Pack 'DELETE_NO_UID' "suppression de '$Name' sans UID connu : refus." }
    $body = (@{ apiVersion = 'v1'; kind = 'DeleteOptions'; preconditions = @{ uid = $Uid } } | ConvertTo-Json -Compress)
    $r = Invoke-Kube $Ctx @('delete', '--raw', "/api/v1/namespaces/$Name", '-f', '-') 60 -StdIn $body
    if ($r.ExitCode -ne 0) {
        if ($r.Err -match '(?i)precondition|conflict|UID') { Stop-Pack 'DELETE_PRECONDITION_FAILED' "namespace '$Name' : l'UID a change (objet recree ?) ; rien supprime : $($r.Err.Trim())" }
        Stop-Pack 'DELETE_FAILED' "suppression de '$Name' : $($r.Err.Trim())"
    }
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSec)
    while ([DateTime]::UtcNow -lt $deadline) {
        $g = Invoke-Kube $Ctx @('get', 'namespace', $Name, '--ignore-not-found', '-o', 'jsonpath={.metadata.uid}') 30
        if ($g.ExitCode -eq 0 -and $g.Out.Trim() -cne $Uid) { return }   # absent, ou autre objet (jamais le notre)
        Start-Sleep -Milliseconds 500
    }
    Stop-Pack 'DELETE_TIMEOUT' "namespace '$Name' toujours present apres ${TimeoutSec}s."
}

function Get-PackInventory {
    <# Inventaire COMPLET + attribution POSITIVE de chaque objet. Un objet est attribue au pack si et seulement si :
       - etiquette inf250.cesi/pack = tp-c-zerotrust (dont le marqueur de propriete), ou
       - filiation par UID : une ownerReference pointe vers un objet deja attribue (Deployment -> ReplicaSet -> Pod, Service -> EndpointSlice), ou
       - objet systeme cree par Kubernetes dans tout namespace : ConfigMap kube-root-ca.crt, ServiceAccount default, ou
       - evenement (ephemere, supprime avec le namespace) dont l'objet concerne (UID, meme namespace) est attribue OU n'existe plus.
       Tout objet connu ou inconnu qui reste non attribue, toute lecture en echec, tout type inconnu non vide => refus (aucune mutation). #>
    param([Parameter(Mandatory)]$Ctx, [Parameter(Mandatory)][string]$Namespace)
    $ar = Invoke-Kube $Ctx @('api-resources', '--namespaced=true', '--verbs=list', '-o', 'name') 60
    $kinds = @($ar.Out -split "`r?`n" | Where-Object { $_ })
    if ($ar.ExitCode -ne 0 -or $kinds.Count -eq 0) { Stop-Pack 'INVENTORY_FAILED' "decouverte des types de ressources impossible pour '$Namespace' : $($ar.Err.Trim())" }
    foreach ($need in 'configmaps', 'pods', 'deployments.apps') { if ($kinds -notcontains $need) { Stop-Pack 'INVENTORY_FAILED' "decouverte incomplete des types (manque $need)." } }
    $all = @()
    foreach ($k in $kinds) {
        $g = Invoke-Kube $Ctx @('-n', $Namespace, 'get', $k, '-o', 'json') 60
        if ($g.ExitCode -ne 0) { Stop-Pack 'INVENTORY_FAILED' "lecture de '$k' dans '$Namespace' en echec : $($g.Err.Trim())" }
        try { $items = @((Get-JProp ($g.Out | ConvertFrom-Json) 'items')) | Where-Object { $_ } } catch { Stop-Pack 'INVENTORY_FAILED' "reponse illisible pour '$k' dans '$Namespace'." }
        foreach ($it in @($items)) {
            $md = $it.metadata; $nm = [string]$md.name
            if ($script:InventoryKnown -notcontains $k) { Stop-Pack 'INVENTORY_UNKNOWN_OBJECT' "objet de type non prevu dans '$Namespace' : $k/$nm ; aucune mutation." }
            $lbl = Get-JProp $md 'labels'
            $packLbl = if ($lbl) { Get-JProp $lbl $script:PackLabelKey } else { $null }
            if ($null -ne $packLbl -and [string]$packLbl -cne $script:PackName) { Stop-Pack 'INVENTORY_FOREIGN_LABEL' "objet $k/$nm dans '$Namespace' etiquete pour un autre pack ; aucune mutation." }
            if ($lbl -and (Get-JProp $lbl 'app.kubernetes.io/managed-by')) { Stop-Pack 'INVENTORY_FOREIGN_MANAGER' "objet $k/$nm dans '$Namespace' gere par un autre outil ; aucune mutation." }
            $owners = @(@(Get-JProp $md 'ownerReferences') | Where-Object { $_ } | ForEach-Object { [string]$_.uid })
            $inv = Get-JProp $it 'involvedObject'; if (-not $inv) { $inv = Get-JProp $it 'regarding' }
            $all += [pscustomobject]@{ Res = $k; Name = $nm; Uid = [string](Get-JProp $md 'uid'); Packed = ([string]$packLbl -ceq $script:PackName); Owners = $owners
                IsEvent = ($k -in 'events', 'events.events.k8s.io'); InvUid = $(if ($inv) { [string](Get-JProp $inv 'uid') } else { '' }); InvNs = $(if ($inv) { [string](Get-JProp $inv 'namespace') } else { '' }); Why = '' }
        }
    }
    $live = @{}; foreach ($o in $all) { if ($o.Uid) { $live[$o.Uid] = $o } }
    foreach ($o in $all) {
        if ($o.Packed) { $o.Why = 'etiquette' }
        elseif ($o.Res -eq 'configmaps' -and $o.Name -ceq 'kube-root-ca.crt') { $o.Why = 'systeme' }
        elseif ($o.Res -eq 'serviceaccounts' -and $o.Name -ceq 'default') { $o.Why = 'systeme' }
    }
    do {  # filiation par UID, point fixe
        $changed = $false
        foreach ($o in ($all | Where-Object { -not $_.Why -and -not $_.IsEvent })) {
            foreach ($ow in $o.Owners) { if ($live.ContainsKey($ow) -and $live[$ow].Why) { $o.Why = 'filiation'; $changed = $true; break } }
        }
    } while ($changed)
    foreach ($o in ($all | Where-Object { -not $_.Why -and $_.IsEvent })) {
        if ($o.InvUid -and $o.InvNs -ceq $Namespace -and (-not $live.ContainsKey($o.InvUid) -or $live[$o.InvUid].Why)) { $o.Why = 'evenement' }
    }
    $un = @($all | Where-Object { -not $_.Why })
    if ($un.Count -gt 0) { Stop-Pack 'INVENTORY_UNATTRIBUTED' "objet(s) non attribue(s) au pack dans '$Namespace' (ni etiquette, ni filiation UID verifiee, ni objet systeme) : $(($un | ForEach-Object { "$($_.Res)/$($_.Name)" }) -join ', ') ; aucune mutation." }
    @($all | ForEach-Object { "$($_.Res)/$($_.Name) [$($_.Why)]" })
}

function Test-PackManifestKinds {
    <# Refuse tout manifeste dont un 'kind' sort de la liste blanche, ou qui vise un namespace hors pack.
       Aucune ressource a portee cluster en dehors de Namespace : le pack n'en cree aucune. #>
    param([Parameter(Mandatory)][string]$Dir)
    foreach ($f in Get-ChildItem -LiteralPath $Dir -Filter '*.yaml' -File) {
        foreach ($m in (Select-String -LiteralPath $f.FullName -Pattern '^kind:\s*(\S+)')) {
            $k = $m.Matches[0].Groups[1].Value
            if ($script:AllowedKinds -notcontains $k) { Stop-Pack 'MANIFEST_KIND_NOT_ALLOWED' "$($f.Name) contient un kind non autorise : $k" }
        }
        foreach ($m in (Select-String -LiteralPath $f.FullName -Pattern 'namespace:\s*([A-Za-z0-9-]+)')) {
            $n = $m.Matches[0].Groups[1].Value
            if ($script:Namespaces -notcontains $n) { Stop-Pack 'MANIFEST_NAMESPACE_NOT_ALLOWED' "$($f.Name) vise un namespace hors pack : $n" }
        }
    }
}

# ======================================================================================================
# TP C : politique Rego (ConfigMap lue par OPA), sondes. Tout est borne dans le temps ; toute lecture en echec est BLOQUANTE.
# ======================================================================================================
$script:PolicyCm  = 'opa-policy'
$script:PolicyKey = 'policy.rego'
$script:EmptyRego = "package nereide.empty`n"   # politique VIDE : aucun package nereide.authz => allow indefini => le PEP refuse (503)

function Get-LivePolicyCm { param($Ctx)
    <# ConfigMap de politique du pack (JSON). Lecture en echec / etiquette absente => refus. #>
    $r = Invoke-Kube $Ctx @('-n', $script:PdpNs, 'get', 'configmap', $script:PolicyCm, '--ignore-not-found', '-o', 'json') 30
    if ($r.ExitCode -ne 0) { Stop-Pack 'POLICY_READ_FAILED' "lecture de la ConfigMap de politique impossible : $($r.Err.Trim())" }
    if (-not $r.Out.Trim()) { return $null }
    $o = $r.Out | ConvertFrom-Json
    $lbl = Get-JProp $o.metadata 'labels'
    if (-not $lbl -or (Get-JProp $lbl $script:PackLabelKey) -cne $script:PackName) { Stop-Pack 'POLICY_FOREIGN' "la ConfigMap '$($script:PolicyCm)' existe sans l'etiquette du pack : refus d'y toucher." }
    $o
}
function Get-LivePolicyText { param($Ctx)
    $o = Get-LivePolicyCm $Ctx
    if (-not $o) { return $null }
    $d = Get-JProp $o 'data'; $t = if ($d) { Get-JProp $d $script:PolicyKey } else { $null }
    if ($null -eq $t) { '' } else { [string]$t }
}
function Test-RegoText { param([string]$Text)
    <# Validation STRICTE avant tout envoi : un package attendu, aucun appel reseau/ environnement depuis la politique, taille bornee. #>
    if ($Text.Length -gt 20000) { Stop-Pack 'POLICY_INVALID' 'politique trop volumineuse (> 20000 caracteres).' }
    if ($Text -notmatch '(?m)^\s*package\s+nereide\.authz\s*$') { Stop-Pack 'POLICY_INVALID' "la politique doit declarer exactement 'package nereide.authz'." }
    foreach ($bad in 'http.send', 'opa.runtime', 'net.lookup_ip_addr', 'trace(', 'import data.') {
        if ($Text.Contains($bad)) { Stop-Pack 'POLICY_INVALID' "construction interdite dans une politique du pack : '$bad'." }
    }
}
function Set-LivePolicy { param($Ctx, [Parameter(Mandatory)][AllowEmptyString()][string]$Text, [int]$RolloutTimeoutSec = 90)
    <# Pousse le Rego dans la ConfigMap puis redemarre UNIQUEMENT le PDP (le backend n'est jamais touche). Si le PDP ne redevient pas
       pret (Rego invalide), la ConfigMap precedente est restauree et le refus est explicite ; pendant ce temps le PEP refuse (503). #>
    if ($Text.Trim()) { Test-RegoText $Text }
    $prev = Get-LivePolicyText $Ctx
    $cm = @{ apiVersion = 'v1'; kind = 'ConfigMap'; metadata = @{ name = $script:PolicyCm; namespace = $script:PdpNs; labels = @{ $script:PackLabelKey = $script:PackName } }
             data = @{ $script:PolicyKey = $(if ($Text.Trim()) { $Text } else { $script:EmptyRego }) } }
    $r = Invoke-Kube $Ctx @('apply', '-f', '-') 60 -StdIn ($cm | ConvertTo-Json -Depth 6)
    if ($r.ExitCode -ne 0) { Stop-Pack 'POLICY_APPLY_FAILED' "ConfigMap de politique refusee : $($r.Err.Trim())" }
    # La ConfigMap monte est mise a jour par le kubelet avec delai : on redemarre le PDP (rollout) pour une application deterministe.
    $stamp = [DateTime]::UtcNow.ToString('o')
    $r = Invoke-Kube $Ctx @('-n', $script:PdpNs, 'patch', 'deployment', 'pdp', '--type', 'merge', '-p', (@{ spec = @{ template = @{ metadata = @{ annotations = @{ 'inf250.cesi/policy-applied' = $stamp } } } } } | ConvertTo-Json -Depth 6 -Compress)) 30
    if ($r.ExitCode -ne 0) { Stop-Pack 'POLICY_APPLY_FAILED' "declenchement du rollout du PDP : $($r.Err.Trim())" }
    $w = Invoke-Kube $Ctx @('-n', $script:PdpNs, 'rollout', 'status', 'deployment/pdp', "--timeout=${RolloutTimeoutSec}s") ($RolloutTimeoutSec + 20)
    if ($w.ExitCode -ne 0) {
        Write-Step "le PDP n'a pas accepte la politique (rollout echoue) : restauration de la politique precedente" 'WARN'
        $back = @{ apiVersion = 'v1'; kind = 'ConfigMap'; metadata = $cm.metadata; data = @{ $script:PolicyKey = $(if ($prev) { $prev } else { $script:EmptyRego }) } }
        [void](Invoke-Kube $Ctx @('apply', '-f', '-') 60 -StdIn ($back | ConvertTo-Json -Depth 6))
        [void](Invoke-Kube $Ctx @('-n', $script:PdpNs, 'rollout', 'restart', 'deployment/pdp') 30)
        [void](Invoke-Kube $Ctx @('-n', $script:PdpNs, 'rollout', 'status', 'deployment/pdp', "--timeout=${RolloutTimeoutSec}s") ($RolloutTimeoutSec + 20))
        Stop-Pack 'POLICY_REJECTED_BY_PDP' "le PDP (OPA) a refuse la politique (Rego invalide ?) : $($w.Err.Trim()) $($w.Out.Trim()) ; politique precedente restauree."
    }
}

# ---------- sondes dans le cluster (pod 'client', pod 'backend' suivi par UID)
function Get-AppPod { param($Ctx, [string]$Name)
    $r = Invoke-Kube $Ctx @('-n', $script:AppNs, 'get', 'pods', '-l', "app.kubernetes.io/name=$Name", '-o', 'json') 30
    if ($r.ExitCode -ne 0) { Stop-Pack 'POD_READ_FAILED' "lecture des pods '$Name' impossible : $($r.Err.Trim())" }
    $items = @(($r.Out | ConvertFrom-Json).items | Where-Object {
        -not $_.metadata.PSObject.Properties['deletionTimestamp'] -and $_.status.phase -eq 'Running' -and
        @($_.status.conditions | Where-Object { $_.type -eq 'Ready' -and $_.status -eq 'True' }).Count -eq 1 })
    if ($items.Count -ne 1) { Stop-Pack 'POD_NOT_UNIQUE_READY' "attendu exactement 1 pod '$Name' pret (trouve $($items.Count))." }
    [pscustomobject]@{ Name = [string]$items[0].metadata.name; Uid = [string]$items[0].metadata.uid }
}
function Invoke-Probe {
    <# Appelle le backend DEPUIS le pod client avec un jeton metier. Retourne un objet {status, why, elapsed_ms, body, hostSeconds}.
       Echec de l'exec ou sortie illisible => status = -1 (jamais interprete comme un refus attendu). #>
    param($Ctx, [Parameter(Mandatory)]$Client, [Parameter(Mandatory)][string]$Method, [Parameter(Mandatory)][string]$Path,
          [string]$User, [string]$Password, [string]$OidcClient = 'nereide-web', [string]$Tamper, [double]$Wait = 0, [string[]]$Header = @(), [int]$TimeoutSec = 60)
    $a = @('-n', $script:AppNs, 'exec', $Client.Name, '--', 'python', '-I', '/probe/probe.py', $Method, $Path)
    if ($User) { $a += @('--user', $User, '--password', $Password, '--client', $OidcClient) }
    if ($Tamper) { $a += @('--tamper', $Tamper) }
    if ($Wait -gt 0) { $a += @('--wait', "$Wait") }
    foreach ($h in $Header) { $a += @('--header', $h) }
    $r = Invoke-Kube $Ctx $a $TimeoutSec
    $bad = [pscustomobject]@{ status = -1; why = 'EXEC_FAILED'; elapsed_ms = -1; body = ''; hostSeconds = $r.Seconds }
    if ($r.ExitCode -ne 0 -or $r.TimedOut) { $bad.body = $r.Err.Trim(); return $bad }
    try { $o = ($r.Out.Trim() -split "`r?`n")[-1] | ConvertFrom-Json } catch { $bad.why = 'OUTPUT_UNREADABLE'; return $bad }
    $o | Add-Member -NotePropertyName hostSeconds -NotePropertyValue $r.Seconds -Force
    foreach ($k in 'why', 'body', 'elapsed_ms') { if (-not $o.PSObject.Properties[$k]) { $o | Add-Member -NotePropertyName $k -NotePropertyValue '' } }
    $o
}
function Get-BackendState { param($Ctx, [Parameter(Mandatory)]$Backend)
    <# Etat du backend (commandes + actions protegees executees), lu sur le diagnostic local du POD PRECIS (suivi par UID).
       Lecture en echec => refus bloquant (pas de resultat par defaut). #>
    $cur = Get-AppPod $Ctx 'backend'
    if ($cur.Uid -cne $Backend.Uid) { Stop-Pack 'BACKEND_POD_CHANGED' "le pod backend a change pendant l'essai (UID $($Backend.Uid) -> $($cur.Uid)) : resultat invalide." }
    $r = Invoke-Kube $Ctx @('-n', $script:AppNs, 'exec', $Backend.Name, '--', 'python', '-I', '-c',
        'import urllib.request;print(urllib.request.urlopen("http://127.0.0.1:8081/",timeout=5).read().decode())') 30
    if ($r.ExitCode -ne 0) { Stop-Pack 'BACKEND_STATE_UNREADABLE' "etat du backend illisible : $($r.Err.Trim())" }
    try { $r.Out | ConvertFrom-Json } catch { Stop-Pack 'BACKEND_STATE_UNREADABLE' 'etat du backend : JSON illisible.' }
}
function Reset-BackendData { param($Ctx, [Parameter(Mandatory)]$Backend)
    $r = Invoke-Kube $Ctx @('-n', $script:AppNs, 'exec', $Backend.Name, '--', 'python', '-I', '-c',
        'import urllib.request;print(urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:8081/reset",method="POST"),timeout=5).read().decode())') 30
    if ($r.ExitCode -ne 0 -or $r.Out.Trim() -cne 'ok') { Stop-Pack 'BACKEND_RESET_FAILED' "remise a zero des donnees fictives impossible : $($r.Err.Trim())" }
}
function Get-BackendLogs { param($Ctx, [Parameter(Mandatory)]$Backend)
    <# Journaux du POD PRECIS suivi par UID. Une erreur de lecture est BLOQUANTE (jamais traitee comme 'rien a signaler'). #>
    $r = Invoke-Kube $Ctx @('-n', $script:AppNs, 'logs', $Backend.Name, '--tail=2000') 60
    if ($r.ExitCode -ne 0) { Stop-Pack 'LOG_READ_FAILED' "lecture des journaux du backend impossible : $($r.Err.Trim())" }
    $r.Out
}

function Get-PdpPod { param($Ctx, [switch]$AllowNone)
    <# Le pod PDP (UID suivi). Retourne $null seulement avec -AllowNone si aucun pod ; sinon refus si != 1. Ready = condition Ready. #>
    $r = Invoke-Kube $Ctx @('-n', $script:PdpNs, 'get', 'pods', '-l', 'app.kubernetes.io/name=pdp', '-o', 'json') 30
    if ($r.ExitCode -ne 0) { Stop-Pack 'POD_READ_FAILED' "lecture des pods PDP impossible : $($r.Err.Trim())" }
    $items = @(($r.Out | ConvertFrom-Json).items | Where-Object { -not $_.metadata.PSObject.Properties['deletionTimestamp'] })
    if ($items.Count -eq 0 -and $AllowNone) { return $null }
    if ($items.Count -ne 1) { Stop-Pack 'PDP_POD_NOT_UNIQUE' "attendu exactement 1 pod PDP (trouve $($items.Count))." }
    $ready = @($items[0].status.conditions | Where-Object { $_.type -eq 'Ready' -and $_.status -eq 'True' }).Count -eq 1
    [pscustomobject]@{ Name = [string]$items[0].metadata.name; Uid = [string]$items[0].metadata.uid; Ready = $ready }
}
function Wait-PdpReady { param($Ctx, [string]$NotUid = '', [int]$TimeoutSec = 90)
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSec)
    while ([DateTime]::UtcNow -lt $deadline) {
        $p = Get-PdpPod -Ctx $Ctx -AllowNone
        if ($p -and $p.Ready -and $p.Uid -cne $NotUid) { return $p }
        Start-Sleep -Milliseconds 500
    }
    Stop-Pack 'PDP_NOT_READY' "PDP non pret apres ${TimeoutSec}s."
}
function Start-Burst {
    <# Sondes DENSES (~20 ms) depuis le pod client avec UN jeton metier : retourne un handle asynchrone (Wait-NativeAsync). #>
    param($Ctx, $Client, [string]$Method, [string]$Path, [string]$User, [string]$Password, [int]$Seconds = 20)
    Start-KubeAsync $Ctx @('-n', $script:AppNs, 'exec', $Client.Name, '--', 'python', '-I', '/probe/probe.py', $Method, $Path,
        '--user', $User, '--password', $Password, '--burst', "$Seconds", '--interval', '0.02', '--timeout', '5')
}
function Read-Burst { param($Handle, [int]$TimeoutSec = 60)
    $r = Wait-NativeAsync -Handle $Handle -TimeoutSec $TimeoutSec
    if ($r.TimedOut -or $r.ExitCode -ne 0) { Stop-Pack 'BURST_FAILED' "sondage dense en echec (code $($r.ExitCode)) : $($r.Err.Trim())" }
    try { ($r.Out.Trim() -split "`r?`n")[-1] | ConvertFrom-Json } catch { Stop-Pack 'BURST_FAILED' 'sortie du sondage dense illisible.' }
}
