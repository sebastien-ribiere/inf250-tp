#Requires -Version 7.0
<#
.SYNOPSIS
  Tests du pack sur DOUBLES UNIQUEMENT : un faux `kubectl` (tests/doubles/kubectl, python3) place en tete du PATH et un faux
  "socle" cree sous .work/doubles. AUCUN cluster reel, AUCUN profil minikube, AUCUN ~/.kube/config n'est touche.
  Prouve : matrice avant/apres (26/26 + 4/4), reset simule, refus AVANT mutation avec CAUSE exacte, preservation des
  namespaces/objets tiers, suppression protegee par UID (course), retour arriere limite a ce que le pack a cree, fenetre B2.4.
#>
[CmdletBinding()]
param([string]$WorkDir, [string]$Log)
$ErrorActionPreference = 'Stop'
$pack = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $WorkDir) { $WorkDir = Join-Path (Join-Path $pack '.work') 'doubles' }
$fakeDir = $PSScriptRoot
$sep = [IO.Path]::PathSeparator
$env:PATH = "$fakeDir$sep$($env:PATH)"
$resolved = (Get-Command kubectl).Source
if ((Split-Path -Parent $resolved) -ne $fakeDir) { throw "garde-fou : kubectl resolu vers '$resolved', le double n'est pas en tete du PATH ; arret." }
if (-not (Get-Command python3 -ErrorAction SilentlyContinue)) { throw 'python3 requis pour le double kubectl.' }
Remove-Item -Recurse -Force -LiteralPath $WorkDir -ErrorAction SilentlyContinue
[void](New-Item -ItemType Directory -Force -Path $WorkDir)
$script:pass = 0; $script:fail = 0; $script:lines = [System.Collections.Generic.List[string]]::new()
function Say { param([string]$m) $l = '{0} {1}' -f (Get-Date -Format 'HH:mm:ss'), $m; Write-Host $l; $script:lines.Add($l) }
function Check { param([bool]$Cond, [string]$Name, [string]$Detail = '')
    if ($Cond) { $script:pass++; Say "PASS $Name" } else { $script:fail++; Say "FAIL $Name $Detail" } }

# ------------------------------------------------------------------ monde simule
function New-World { param([string]$Name)
    $root = Join-Path $WorkDir "$Name/socle"; $inst = Join-Path $root '.work/instances/inf250'
    [void](New-Item -ItemType Directory -Force -Path $inst)
    Set-Content -LiteralPath (Join-Path $root 'lab.ps1') -Value '# double'; Set-Content -LiteralPath (Join-Path $root 'lab.config.json') -Value '{}'
    $kc = Join-Path $inst 'kubeconfig'; Set-Content -LiteralPath $kc -Value 'apiVersion: v1'
    [IO.File]::SetUnixFileMode($kc, [IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite)
    $kUid = [guid]::NewGuid().ToString(); $iUid = [guid]::NewGuid().ToString()
    @{ schemaVersion = 2; managedBy = 'private-cloud-lab'; instanceName = 'inf250'; instanceUid = $iUid
       ownership = @{ state = 'owned'; kubeSystemUid = $kUid; containerId = 'abc' } } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $inst 'instance.json')
    $state = Join-Path $WorkDir "$Name/state.json"
    $tp = [guid]::NewGuid().ToString()
    $s = @{ kubeUid = $kUid; instanceUid = $iUid; nodes = @('inf250'); variant = $null; flags = @{}; calls = @()
        namespaces = @{ 'other-team' = @{ uid = $tp; labels = @{ team = 'x' }; annotations = @{} } }
        objects = @{ 'other-team' = @(@{ res = 'configmaps'; name = 'tiers-config'; labels = @{} }, @{ res = 'deployments.apps'; name = 'tiers-api'; labels = @{} }) } }
    [IO.File]::WriteAllText($state, ($s | ConvertTo-Json -Depth 20))
    [pscustomobject]@{ Name = $Name; Root = $root; Kc = $kc; Inst = $inst; State = $state; KubeUid = $kUid; InstanceUid = $iUid }
}
function Get-St { param($W) Get-Content -LiteralPath $W.State -Raw | ConvertFrom-Json -AsHashtable -Depth 30 }
function Set-St { param($W, $S) [IO.File]::WriteAllText($W.State, ($S | ConvertTo-Json -Depth 30)) }
function Edit-St { param($W, [scriptblock]$F) $s = Get-St $W; & $F $s; Set-St $W $s }
function Invoke-Pack { param($W, [string]$Script, [string[]]$More = @(), [string]$Kc, [switch]$NoCommon)
    $env:FAKE_STATE = $W.State
    $args1 = @('-NoProfile', '-File', (Join-Path $pack "scripts/$Script.ps1"), '-SocleRoot', $W.Root, '-Kubeconfig', $(if ($Kc) { $Kc } else { $W.Kc })) + $More
    $o = & pwsh @args1 2>&1 | Out-String
    [pscustomobject]@{ Code = $LASTEXITCODE; Out = $o }
}
function Get-Muts { param($W, [int]$From) @((Get-St $W).calls | Select-Object -Skip $From | Where-Object { $_.mutating }) }
function Get-DelCount { param($S) @($S.deleted_uids | Where-Object { $_ }).Count }
function Get-CallCount { param($W) @((Get-St $W).calls).Count }
function Get-TpSnapshot { param($W) $s = Get-St $W
    $ns = @{}; foreach ($k in $s.namespaces.Keys) { if ($k -notin 'nereide-app', 'nereide-tests') { $ns[$k] = $s.namespaces[$k] } }
    $ob = @{}; foreach ($k in $s.objects.Keys) { if ($k -notin 'nereide-app', 'nereide-tests') { $ob[$k] = $s.objects[$k] } }
    ($ns | ConvertTo-Json -Depth 20 -Compress) + ($ob | ConvertTo-Json -Depth 20 -Compress) }
function Install-Owned { param($W, [string]$V = 'starter') $r = Invoke-Pack $W 'install' @('-Variant', $V); if ($r.Code -ne 0) { throw "pre-installation du double en echec : $($r.Out)" } }

# Un refus valide : code de sortie != 0, cause EXACTE, zero mutation, tiers + etat pack inchanges.
function Assert-Refusal { param($W, $Res, [string]$Code, [string]$Name, [int]$CallsBefore, [string]$TpBefore, [string]$PackBefore, [string]$MsgPattern = '')
    $causeOk = $Res.Out -match [regex]::Escape("REFUS[$Code]")
    $others = [regex]::Matches($Res.Out, 'REFUS\[([A-Z_]+)\]') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
    Check ($Res.Code -ne 0 -and $causeOk -and (@($others | Where-Object { $_ -ne $Code }).Count -eq 0)) "$Name -> cause exacte [$Code]" "(code=$($Res.Code) causes=$($others -join ',') sortie=$($Res.Out.Trim().Split("`n")[-1]))"
    if ($MsgPattern) { Check ($Res.Out -match $MsgPattern) "$Name -> message precis ($MsgPattern)" }
    $m = @(Get-Muts $W $CallsBefore)
    Check ($m.Count -eq 0) "$Name -> AUCUNE mutation (appels mutants : $($m.Count))"
    Check ((Get-TpSnapshot $W) -ceq $TpBefore) "$Name -> namespaces et objets tiers preserves"
    if ($PackBefore) { Check (((Get-PackSnapshot $W)) -ceq $PackBefore) "$Name -> namespaces du pack inchanges (UID, marques, objets)" }
}
function Get-PackSnapshot { param($W) $s = Get-St $W
    $ns = @{}; foreach ($k in 'nereide-app', 'nereide-tests') { if ($s.namespaces.ContainsKey($k)) { $ns[$k] = $s.namespaces[$k] } }
    $ob = @{}; foreach ($k in 'nereide-app', 'nereide-tests') { if ($s.objects.ContainsKey($k)) { $ob[$k] = $s.objects[$k] } }
    ($ns | ConvertTo-Json -Depth 20 -Compress) + ($ob | ConvertTo-Json -Depth 20 -Compress) + [string]$s.variant }

# ================================================================== T1 : matrice avant/apres + reset simule
Say '=== T1 matrice : install starter -> verify before -> install solution -> verify after -> reset simule'
$w = New-World 't1'; $tp0 = Get-TpSnapshot $w
$r = Invoke-Pack $w 'install' @('-Variant', 'starter'); Check ($r.Code -eq 0) 'T1 install starter' $r.Out
$r = Invoke-Pack $w 'verify' @('-Expect', 'before', '-Report', (Join-Path $WorkDir 't1/verify-before.json'))
Check ($r.Code -eq 0 -and $r.Out -match 'MVP B0-B3 26/26 PASS ; extension B4 4/4 PASS') 'T1 verify BEFORE : 26/26 (B0-B3) + 4/4 (B4)' ($r.Out -split "`n" | Select-String 'FAIL|SYNTHESE' | Out-String)
$r = Invoke-Pack $w 'install' @('-Variant', 'solution'); Check ($r.Code -eq 0) 'T1 install solution (sur namespaces deja possedes)' $r.Out
$creates = @((Get-St $w).calls | Where-Object { $_.argv -contains 'create' -and $_.argv -contains '-f' -and $_.argv -contains '-' -and $_.mutating }).Count
Check ($creates -eq 4) "T1 creations exclusives limitees a la 1re installation (2 namespaces + 2 marqueurs = 4 ; observe $creates)"
$r = Invoke-Pack $w 'verify' @('-Expect', 'after', '-Report', (Join-Path $WorkDir 't1/verify-after.json'))
Check ($r.Code -eq 0 -and $r.Out -match 'MVP B0-B3 26/26 PASS ; extension B4 4/4 PASS') 'T1 verify AFTER : 26/26 (B0-B3) + 4/4 (B4)' ($r.Out -split "`n" | Select-String 'FAIL|SYNTHESE' | Out-String)
Check ($r.Out -match 'B2\.4 .*DENY-TIMEOUT.*autorise-ok-dedans=[1-9]') 'T1 B2.4 : reponse autorisee prouvee DANS la fenetre du refus'
Check ($r.Out -notmatch 'FAKE-NOT-A-REAL') 'T1 aucune valeur de Secret dans la sortie'
$uids = @{}; $st = Get-St $w; foreach ($n in 'nereide-app', 'nereide-tests') { $uids[$n] = $st.namespaces[$n].uid }
$r = Invoke-Pack $w 'reset' @('-ConfirmInstance', 'inf250'); Check ($r.Code -eq 0) 'T1 reset simule' $r.Out
$st = Get-St $w
Check (-not $st.namespaces.ContainsKey('nereide-app') -and -not $st.namespaces.ContainsKey('nereide-tests')) 'T1 reset : les 2 namespaces du pack ont disparu'
Check ((Get-TpSnapshot $w) -ceq $tp0) 'T1 reset : namespaces/objets tiers strictement preserves'
$dels = @($st.calls | Where-Object { $_.argv -contains 'delete' })
Check ($dels.Count -eq 2 -and @($dels | Where-Object { $_.argv -notcontains '--raw' }).Count -eq 0) 'T1 reset : 2 suppressions, toutes par API brute avec precondition (jamais "delete namespace <nom>")'
Check ((@($st.deleted_uids) | Sort-Object) -join ',' -ceq (($uids.Values | Sort-Object) -join ',')) 'T1 reset : les UID de precondition sont exactement ceux crees par l''installation'
$bad = @($st.calls | Where-Object { -not $_.kubeconfig.EndsWith('backend-identity.kubeconfig') -and ($_.kubeconfig -cne $w.Kc -or $_.context -cne 'inf250') })
Check ($bad.Count -eq 0 -and -not $st.default_kubeconfig_used) "T1 tous les appels utilisent le kubeconfig canonique + contexte inf250 (hors jeton SA) ; kubeconfig global jamais utilise ($($bad.Count) ecart)"
$r = Invoke-Pack $w 'reset' @('-ConfirmInstance', 'inf250'); Check ($r.Code -eq 0 -and $r.Out -match 'rien a faire') 'T1 reset idempotent quand les namespaces sont absents'

# ================================================================== T2 : refus de CIBLAGE (avant toute mutation)
Say '=== T2 refus de ciblage : cause exacte + zero mutation'
function Test-Target { param([string]$Case, [string]$Code, [scriptblock]$Arrange, [string]$Script = 'reset', [string[]]$More = @('-ConfirmInstance', 'inf250'), [scriptblock]$Kc)
    $w = New-World ("t2-$Case"); & $Arrange $w
    $c0 = Get-CallCount $w; $tp = Get-TpSnapshot $w
    $r = if ($Kc) { Invoke-Pack $w $Script $More -Kc (& $Kc $w) } else { Invoke-Pack $w $Script $More }
    Assert-Refusal $w $r $Code "T2 $Case" $c0 $tp '' }
Test-Target 'kubeconfig-global' 'TARGET_GLOBAL_KUBECONFIG' { } -Kc { param($w) Join-Path ([Environment]::GetFolderPath('UserProfile')) '.kube/config' }
Test-Target 'noncanonique' 'TARGET_KUBECONFIG_NONCANONICAL' { param($w) Copy-Item $w.Kc (Join-Path $w.Root 'copie.kubeconfig') } -Kc { param($w) Join-Path $w.Root 'copie.kubeconfig' }
Test-Target 'noncanonique-chemin-relatif-detourne' 'TARGET_KUBECONFIG_NONCANONICAL' { } -Kc { param($w) Join-Path $w.Root '.work/instances/inf250/../inf250x/kubeconfig' }
Test-Target 'lien-symbolique' 'TARGET_KUBECONFIG_SYMLINK' { param($w) $real = Join-Path $w.Root 'reel'; Move-Item $w.Kc $real; New-Item -ItemType SymbolicLink -Path $w.Kc -Target $real | Out-Null }
Test-Target 'non-prive' 'TARGET_KUBECONFIG_NOT_PRIVATE' { param($w) [IO.File]::SetUnixFileMode($w.Kc, [IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite -bor [IO.UnixFileMode]::GroupRead) }
Test-Target 'kubeconfig-absent' 'TARGET_KUBECONFIG_MISSING' { param($w) Remove-Item $w.Kc }
Test-Target 'instance-json-absent' 'TARGET_INSTANCE_RECORD_MISSING' { param($w) Remove-Item (Join-Path $w.Inst 'instance.json') }
Test-Target 'instance-pas-owned' 'TARGET_INSTANCE_RECORD_INVALID' { param($w) $p = Join-Path $w.Inst 'instance.json'; $j = Get-Content $p -Raw | ConvertFrom-Json; $j.ownership.state = 'creating'; $j | ConvertTo-Json -Depth 5 | Set-Content $p }
Test-Target 'instance-json-autre-nom' 'TARGET_INSTANCE_RECORD_INVALID' { param($w) $p = Join-Path $w.Inst 'instance.json'; $j = Get-Content $p -Raw | ConvertFrom-Json; $j.instanceName = 'chaos-lab'; $j | ConvertTo-Json -Depth 5 | Set-Content $p }
Test-Target 'socle-invalide' 'TARGET_SOCLE_INVALID' { param($w) Remove-Item (Join-Path $w.Root 'lab.ps1') }
Test-Target 'instance-protegee' 'TARGET_INSTANCE_PROTECTED' { } -More @('-ConfirmInstance', 'chaos-lab', '-Instance', 'chaos-lab')
Test-Target 'instance-protegee-pcl-recette-linux' 'TARGET_INSTANCE_PROTECTED' { } -More @('-ConfirmInstance', 'pcl-recette-linux', '-Instance', 'pcl-recette-linux')
Test-Target 'instance-autre' 'TARGET_INSTANCE_NOT_ALLOWED' { } -More @('-ConfirmInstance', 'lab2', '-Instance', 'lab2')
Test-Target 'confirmation-divergente' 'CONFIRM_MISMATCH' { } -More @('-ConfirmInstance', 'autre')
Test-Target 'deux-contextes' 'TARGET_KUBECONFIG_AMBIGUOUS' { param($w) Edit-St $w { param($s) $s.flags.kubeconfig_second_context = $true } }
Test-Target 'contexte-courant-autre' 'TARGET_CONTEXT_MISMATCH' { param($w) Edit-St $w { param($s) $s.flags.current_context = 'chaos-lab' } }
Test-Target 'api-injoignable' 'TARGET_API_UNREACHABLE' { param($w) Edit-St $w { param($s) $s.flags.api_down = $true } }
Test-Target 'noeud-different' 'TARGET_NODE_MISMATCH' { param($w) Edit-St $w { param($s) $s.nodes = @('pcl-recette-linux') } }
Test-Target 'marqueur-socle-absent' 'TARGET_MARKER_MISSING' { param($w) Edit-St $w { param($s) $s.flags['kube-system-marker-missing'] = $true } }
Test-Target 'marqueur-autre-uid-instance' 'TARGET_MARKER_MISMATCH' { param($w) Edit-St $w { param($s) $s.marker_instance_uid = [guid]::NewGuid().ToString() } }
Test-Target 'cluster-recree-uid-kube-system' 'TARGET_CLUSTER_UID_MISMATCH' { param($w) Edit-St $w { param($s) $s.kubeUid = [guid]::NewGuid().ToString() } }
Test-Target 'install-aussi-refuse' 'TARGET_CLUSTER_UID_MISMATCH' { param($w) Edit-St $w { param($s) $s.kubeUid = [guid]::NewGuid().ToString() } } -Script 'install' -More @('-Variant', 'starter')

# ================================================================== T3 : refus lies aux NAMESPACES (propriete/UID/inventaire)
Say '=== T3 namespaces : refus AVANT mutation, cause exacte, tiers et namespaces du pack preserves'
function Test-NsCase { param([string]$Case, [string]$Code, [scriptblock]$Arrange, [string]$Script = 'reset', [switch]$Installed, [string[]]$More, [string]$Msg = '')
    $w = New-World ("t3-$Case"); if ($Installed) { Install-Owned $w }
    & $Arrange $w
    if (-not $More) { $More = if ($Script -eq 'reset') { @('-ConfirmInstance', 'inf250', '-TimeoutSec', '5') } else { @('-Variant', 'solution') } }
    $c0 = Get-CallCount $w; $tp = Get-TpSnapshot $w; $pk = Get-PackSnapshot $w
    $r = Invoke-Pack $w $Script $More
    Assert-Refusal $w $r $Code "T3 $Script/$Case" $c0 $tp $pk $Msg }
$foreignNs = { param($w) Edit-St $w { param($s) $s.namespaces['nereide-tests'] = @{ uid = [guid]::NewGuid().ToString(); labels = @{ team = 'tiers' }; annotations = @{} }
    $s.objects['nereide-tests'] = @(@{ res = 'deployments.apps'; name = 'depl-tiers'; labels = @{} }) } }
Test-NsCase 'tests-etranger-install' 'NS_FOREIGN' $foreignNs -Script 'install'
Test-NsCase 'tests-etranger-reset' 'NS_FOREIGN' $foreignNs
Test-NsCase 'app-possede-tests-etranger' 'NS_FOREIGN' { param($w) Edit-St $w { param($s) $s.namespaces['nereide-tests'].labels = @{ team = 'tiers' }; $s.namespaces['nereide-tests'].annotations = @{} } } -Installed
Test-NsCase 'app-possede-tests-etranger-install' 'NS_FOREIGN' { param($w) Edit-St $w { param($s) $s.namespaces['nereide-tests'].labels = @{ team = 'tiers' }; $s.namespaces['nereide-tests'].annotations = @{} } } -Installed -Script 'install'
Test-NsCase 'marqueur-absent' 'NS_MARKER_MISSING' { param($w) Edit-St $w { param($s) $s.objects['nereide-app'] = @($s.objects['nereide-app'] | Where-Object { $_.name -ne 'inf250-pack-ownership' }) } } -Installed
Test-NsCase 'namespace-recree-meme-annotations' 'NS_MARKER_UID_MISMATCH' { param($w) Edit-St $w { param($s) $s.namespaces['nereide-tests'].uid = [guid]::NewGuid().ToString() } } -Installed
Test-NsCase 'namespace-recree-install' 'NS_MARKER_UID_MISMATCH' { param($w) Edit-St $w { param($s) $s.namespaces['nereide-tests'].uid = [guid]::NewGuid().ToString() } } -Installed -Script 'install'
Test-NsCase 'annotation-autre-cluster' 'NS_ANNOTATION_MISMATCH' { param($w) Edit-St $w { param($s) $s.namespaces['nereide-app'].annotations['inf250.cesi/kube-system-uid'] = 'autre-cluster' } } -Installed
Test-NsCase 'marqueur-autre-installation' 'NS_MARKER_MISMATCH' { param($w) Edit-St $w { param($s) ($s.objects['nereide-app'] | Where-Object name -eq 'inf250-pack-ownership').data.installId = 'autre' } } -Installed
Test-NsCase 'install-id-divergents' 'NS_INSTALL_ID_MISMATCH' { param($w) Edit-St $w { param($s)
    $s.namespaces['nereide-tests'].annotations['inf250.cesi/install-id'] = 'autre-id'
    ($s.objects['nereide-tests'] | Where-Object name -eq 'inf250-pack-ownership').data.installId = 'autre-id' } } -Installed
Test-NsCase 'en-cours-de-suppression' 'NS_TERMINATING' { param($w) Edit-St $w { param($s) $s.namespaces['nereide-app'].deleting = $true } } -Installed
Test-NsCase 'un-seul-namespace-reset' 'NS_PARTIAL' { param($w) Edit-St $w { param($s) $s.namespaces.Remove('nereide-tests'); $s.objects.Remove('nereide-tests') } } -Installed
Test-NsCase 'un-seul-namespace-install' 'NS_PARTIAL' { param($w) Edit-St $w { param($s) $s.namespaces.Remove('nereide-tests'); $s.objects.Remove('nereide-tests') } } -Installed -Script 'install'
Test-NsCase 'lecture-namespace-en-echec' 'NS_READ_FAILED' { param($w) Edit-St $w { param($s) $s.flags.fail_get_namespace = 'nereide-tests' } } -Installed
Test-NsCase 'lecture-marqueur-en-echec' 'NS_READ_FAILED' { param($w) Edit-St $w { param($s) $s.flags.fail_get_marker = 'nereide-app' } } -Installed
Test-NsCase 'inventaire-decouverte-en-echec' 'INVENTORY_FAILED' { param($w) Edit-St $w { param($s) $s.flags.fail_api_resources = $true } } -Installed
Test-NsCase 'inventaire-lecture-type-en-echec' 'INVENTORY_FAILED' { param($w) Edit-St $w { param($s) $s.flags.fail_get_kind = @('secrets') } } -Installed
Test-NsCase 'objet-inconnu-pvc' 'INVENTORY_UNKNOWN_OBJECT' { param($w) Edit-St $w { param($s) $s.objects['nereide-tests'] = @($s.objects['nereide-tests']) + @(@{ res = 'persistentvolumeclaims'; name = 'donnees-tiers'; labels = @{} }) } } -Installed
Test-NsCase 'objet-autre-pack' 'INVENTORY_FOREIGN_LABEL' { param($w) Edit-St $w { param($s) $s.objects['nereide-app'] = @($s.objects['nereide-app']) + @(@{ res = 'configmaps'; name = 'cm-autre'; labels = @{ 'inf250.cesi/pack' = 'autre-tp' } }) } } -Installed
Test-NsCase 'objet-gere-par-autre-outil' 'INVENTORY_FOREIGN_MANAGER' { param($w) Edit-St $w { param($s) $s.objects['nereide-tests'] = @($s.objects['nereide-tests']) + @(@{ res = 'configmaps'; name = 'cm-helm'; labels = @{ 'app.kubernetes.io/managed-by' = 'Helm' } }) } } -Installed

# --- course : le namespace est recree par un tiers ENTRE la verification et la suppression => la precondition UID refuse.
Say '=== T3b course UID : suppression protegee par precondition serveur'
$w = New-World 't3-course-app'; Install-Owned $w; Edit-St $w { param($s) $s.flags.race_recreate = @('nereide-app') }
$c0 = Get-CallCount $w; $tp = Get-TpSnapshot $w; $pk0 = Get-St $w
$r = Invoke-Pack $w 'reset' @('-ConfirmInstance', 'inf250', '-TimeoutSec', '5'); $s = Get-St $w
Check ($r.Code -ne 0 -and $r.Out -match [regex]::Escape('REFUS[DELETE_PRECONDITION_FAILED]')) 'T3b course sur nereide-app -> cause exacte [DELETE_PRECONDITION_FAILED]' $r.Out
Check ($s.namespaces.ContainsKey('nereide-app') -and $s.namespaces['nereide-app'].uid -cne $pk0.namespaces['nereide-app'].uid) 'T3b le namespace recree par le tiers (nouvel UID) est PRESERVE'
Check ($s.namespaces.ContainsKey('nereide-tests') -and ((Get-DelCount $s) -eq 0)) 'T3b aucune suppression effectuee (le 2e namespace est preserve car le 1er a echoue)'
Check ((Get-TpSnapshot $w) -ceq $tp) 'T3b tiers preserves'
$w = New-World 't3-course-tests'; Install-Owned $w; Edit-St $w { param($s) $s.flags.race_recreate = @('nereide-tests') }
$r = Invoke-Pack $w 'reset' @('-ConfirmInstance', 'inf250', '-TimeoutSec', '5'); $s = Get-St $w
Check ($r.Code -ne 0 -and $r.Out -match [regex]::Escape('REFUS[DELETE_PRECONDITION_FAILED]')) 'T3b course sur nereide-tests -> cause exacte [DELETE_PRECONDITION_FAILED]'
Check ($s.namespaces.ContainsKey('nereide-tests') -and -not $s.namespaces.ContainsKey('nereide-app') -and ((Get-DelCount $s) -eq 1)) 'T3b nereide-tests (recree par un tiers) PRESERVE ; seul nereide-app, prouve et inventorie, a ete supprime par son UID'
$w = New-World 't3-suppression-en-echec'; Install-Owned $w; Edit-St $w { param($s) $s.flags.fail_delete = 'nereide-app' }
$c0 = Get-CallCount $w; $tp = Get-TpSnapshot $w; $pk = Get-PackSnapshot $w
$r = Invoke-Pack $w 'reset' @('-ConfirmInstance', 'inf250', '-TimeoutSec', '5'); $s = Get-St $w; $m = @(Get-Muts $w $c0)
Check ($r.Code -ne 0 -and $r.Out -match [regex]::Escape('REFUS[DELETE_FAILED]')) 'T3 suppression en echec cote serveur -> cause exacte [DELETE_FAILED]'
Check ($m.Count -eq 1 -and $m[0].argv -contains '--raw' -and (Get-DelCount $s) -eq 0 -and (Get-PackSnapshot $w) -ceq $pk -and (Get-TpSnapshot $w) -ceq $tp) 'T3 une seule tentative (precondition UID), rien supprime, namespaces du pack et tiers inchanges'
$w = New-World 't3-bloque'; Install-Owned $w; Edit-St $w { param($s) $s.flags.stuck_terminating = 'nereide-app' }
$r = Invoke-Pack $w 'reset' @('-ConfirmInstance', 'inf250', '-TimeoutSec', '3')
Check ($r.Code -ne 0 -and $r.Out -match [regex]::Escape('REFUS[DELETE_TIMEOUT]')) 'T3b namespace bloque en Terminating -> cause exacte [DELETE_TIMEOUT] (pas de faux succes)'

# ================================================================== T4 : echecs d'installation et retour arriere borne
Say '=== T4 install : creation exclusive et retour arriere limite a ce que CE lancement a cree (par UID)'
$w = New-World 't4-marqueur'; Edit-St $w { param($s) $s.flags.fail_marker_create = 'nereide-tests' }; $tp = Get-TpSnapshot $w
$r = Invoke-Pack $w 'install' @('-Variant', 'starter'); $s = Get-St $w
Check ($r.Code -ne 0 -and $r.Out -match [regex]::Escape('REFUS[NS_MARKER_CREATE_FAILED]')) 'T4 echec de pose du marqueur -> cause exacte [NS_MARKER_CREATE_FAILED]' $r.Out
Check (-not $s.namespaces.ContainsKey('nereide-app') -and -not $s.namespaces.ContainsKey('nereide-tests') -and (Get-DelCount $s) -eq 2) 'T4 retour arriere : les 2 namespaces crees par ce lancement supprimes par UID (2 preconditions)'
Check ((Get-TpSnapshot $w) -ceq $tp) 'T4 tiers preserves'
$w = New-World 't4-apply'; Edit-St $w { param($s) $s.flags.fail_apply_on = '30-backend.yaml' }; $tp = Get-TpSnapshot $w
$r = Invoke-Pack $w 'install' @('-Variant', 'starter'); $s = Get-St $w
Check ($r.Code -ne 0 -and $r.Out -match [regex]::Escape('REFUS[APPLY_FAILED]') -and -not $s.namespaces.ContainsKey('nereide-app') -and (Get-DelCount $s) -eq 2) 'T4 echec apply -> [APPLY_FAILED] + retour arriere par UID de ce qui a ete cree'
Check ((Get-TpSnapshot $w) -ceq $tp) 'T4 tiers preserves'
# Une installation qui echoue sur des namespaces DEJA possedes ne supprime rien (rien n'a ete cree par ce lancement).
$w = New-World 't4-reinstall'; Install-Owned $w; Edit-St $w { param($s) $s.flags.fail_apply_on = '31-frontend.yaml' }; $pk = Get-PackSnapshot $w
$r = Invoke-Pack $w 'install' @('-Variant', 'solution'); $s = Get-St $w
Check ($r.Code -ne 0 -and $r.Out -match [regex]::Escape('REFUS[APPLY_FAILED]') -and $s.namespaces.ContainsKey('nereide-app') -and $s.namespaces.ContainsKey('nereide-tests') -and (Get-DelCount $s) -eq 0) 'T4 reinstallation en echec -> aucun namespace supprime (rien cree par ce lancement)'

# ================================================================== T5 : B2.4 doit etre invalide sans reponse autorisee PENDANT la fenetre
Say '=== T5 B2.4 : reponse autorisee exigee pendant la fenetre du refus'
$w = New-World 't5'; Install-Owned $w 'solution'
$r = Invoke-Pack $w 'verify' @('-Expect', 'after', '-Stage', 'B2')
Check ($r.Code -eq 0 -and $r.Out -match 'B2\.4 .*observe=DENY-TIMEOUT') 'T5 cas nominal : B2.4 = DENY-TIMEOUT avec reponses autorisees dans la fenetre' ($r.Out -split "`n" | Select-String 'B2.4' | Out-String)
Edit-St $w { param($s) $s.flags.flap_allowed_during_denied = $true }
$r = Invoke-Pack $w 'verify' @('-Expect', 'after', '-Stage', 'B2')
Check ($r.Code -ne 0 -and $r.Out -match 'FAIL B2\.4 .*observe=INVALIDE:fenetre-autorise-ko') 'T5 le client autorise echoue PENDANT la fenetre (alors qu''il repondait avant) -> B2.4 INVALIDE:fenetre-autorise-ko' ($r.Out -split "`n" | Select-String 'B2.4|B2.1' | Out-String)
Check ($r.Out -match 'PASS B2\.1 ') 'T5 (controle) la sonde autorisee AVANT la fenetre passait : l''ancien test aurait conclu a tort'
Edit-St $w { param($s) $s.flags.flap_allowed_during_denied = $false; $s.flags.denied_timeout_s = 0.05; $s.flags.allowed_probe_s = 2.5 }
$r = Invoke-Pack $w 'verify' @('-Expect', 'after', '-Stage', 'B2')
Check ($r.Code -ne 0 -and $r.Out -match 'FAIL B2\.4 .*observe=INVALIDE:fenetre-sans-reponse-autorisee') 'T5 fenetre trop courte, aucune reponse autorisee complete dedans -> INVALIDE:fenetre-sans-reponse-autorisee'
Edit-St $w { param($s) $s.flags.denied_timeout_s = 3.2; $s.flags.allowed_probe_s = 0.35; $s.flags.backend_down = $true }
$r = Invoke-Pack $w 'verify' @('-Expect', 'after', '-Stage', 'B2')
Check ($r.Code -ne 0 -and $r.Out -match 'FAIL B2\.4 .*observe=INVALIDE:controles') 'T5 backend non pret -> INVALIDE:controles'

# ================================================================== T7 : (1) flux JSON de create --dry-run, (2) attribution positive des objets, (3) UID kube-system, reprise manuelle
Say '=== T7.1 flux JSON : le double reproduit le format reel (un objet par ressource) ; types et noms prouves avant mutation'
. (Join-Path $pack 'scripts/lib.ps1')
$w = New-World 't7-flux'; $env:FAKE_STATE = $w.State
$raw = & kubectl --kubeconfig $w.Kc --context inf250 create -f (Join-Path $pack 'starter/00-namespaces.yaml') --dry-run=client -o json | Out-String
$rejected = $false; try { [void]($raw | ConvertFrom-Json -ErrorAction Stop) } catch { $rejected = $true }
Check ($rejected -and ($raw -notmatch '"kind":\s*"List"') -and ([regex]::Matches($raw, '"kind": "Namespace"').Count -eq 2)) 'T7.1 le double imprime 2 objets JSON concatenes sans List (ConvertFrom-Json les refuse, comme avec le vrai kubectl)'
$objs = @(ConvertFrom-JsonStream -Text $raw)
Check ($objs.Count -eq 2 -and (@($objs.kind | Select-Object -Unique) -join ',') -ceq 'Namespace' -and (@($objs.metadata.name | Sort-Object) -join ',') -ceq 'nereide-app,nereide-tests') 'T7.1 ConvertFrom-JsonStream : 2 objets, types Namespace, noms nereide-app + nereide-tests'
$jsOk = $true; foreach ($bad in @('{"a":1} x', '{"a":', '}', '"x" {"a":1}')) { try { [void](ConvertFrom-JsonStream -Text $bad); $jsOk = $false } catch { } }
Check $jsOk 'T7.1 flux invalide (texte parasite, tronque, accolade orpheline, chaine hors objet) -> erreur'
Check ((@(ConvertFrom-JsonStream -Text '{"a":"}{ \" }"} {"b":2}')).Count -eq 2) 'T7.1 accolades et guillemets echappes DANS une chaine ne coupent pas le flux'
foreach ($c in @(
    @{ n = 'objet-etranger'; flag = 'dry_run_extra_kind'; msg = 'exactement 2 objets' },
    @{ n = 'nom-inattendu'; flag = 'dry_run_bad_name'; msg = 'noms de namespaces doivent etre exactement' },
    @{ n = 'sortie-tronquee'; flag = 'dry_run_garbage'; msg = 'sortie kubectl illisible' },
    @{ n = 'enveloppe-list'; flag = 'dry_run_list'; msg = 'exactement 2 objets|attendu Namespace/v1' })) {
    $w = New-World ("t7-flux-$($c.n)"); Edit-St $w ({ param($s) $s.flags[$c.flag] = $true }.GetNewClosure())
    $c0 = Get-CallCount $w; $tp = Get-TpSnapshot $w; $pk = Get-PackSnapshot $w
    $r = Invoke-Pack $w 'install' @('-Variant', 'starter')
    Assert-Refusal $w $r 'MANIFEST_INVALID' "T7.1 install/$($c.n)" $c0 $tp $pk $c.msg
}

Say '=== T7.2 attribution POSITIVE : tout objet (connu ou inconnu) non attribue => refus sans mutation'
$known = @('configmaps', 'secrets', 'serviceaccounts', 'services', 'endpoints', 'pods', 'events', 'replicasets.apps', 'deployments.apps',
    'roles.rbac.authorization.k8s.io', 'rolebindings.rbac.authorization.k8s.io', 'networkpolicies.networking.k8s.io', 'endpointslices.discovery.k8s.io', 'events.events.k8s.io')
foreach ($res in $known) {
    foreach ($nsn in @('nereide-tests', 'nereide-app')) {
        if ($nsn -eq 'nereide-app' -and $res -notin 'secrets', 'pods', 'services') { continue }   # 2 namespaces testes sur 3 types
        $seed = { param($w) Edit-St $w ({ param($s) $s.objects[$nsn] = @($s.objects[$nsn]) + @(@{ res = $res; name = "tiers-$($res.Split('.')[0])"; uid = [guid]::NewGuid().ToString(); labels = @{} }) }.GetNewClosure()) }.GetNewClosure()
        Test-NsCase "tiers-sans-label-$res-$nsn" 'INVENTORY_UNATTRIBUTED' $seed -Installed -Msg ([regex]::Escape("$res/tiers-$($res.Split('.')[0])"))
    }
}
foreach ($res in @('persistentvolumeclaims', 'resourcequotas', 'limitranges', 'statefulsets.apps', 'ingresses.networking.k8s.io')) {
    $seed = { param($w) Edit-St $w ({ param($s) $s.objects['nereide-tests'] = @($s.objects['nereide-tests']) + @(@{ res = $res; name = 'inconnu-tiers'; uid = [guid]::NewGuid().ToString(); labels = @{ 'inf250.cesi/pack' = 'tp-b-hardening' } }) }.GetNewClosure()) }.GetNewClosure()
    Test-NsCase "type-inconnu-$res" 'INVENTORY_UNKNOWN_OBJECT' $seed -Installed -Msg ([regex]::Escape("$res/inconnu-tiers"))
}
$lbl0 = @{}
Test-NsCase 'secret-nomme-comme-objet-systeme' 'INVENTORY_UNATTRIBUTED' { param($w) Edit-St $w { param($s) $s.objects['nereide-tests'] = @($s.objects['nereide-tests']) + @(@{ res = 'secrets'; name = 'kube-root-ca.crt'; uid = [guid]::NewGuid().ToString(); labels = @{} }) } } -Installed -Msg 'secrets/kube-root-ca.crt'
$rsUid = [guid]::NewGuid().ToString(); $tpRs = [guid]::NewGuid().ToString()
Test-NsCase 'pod-fils-dun-replicaset-tiers' 'INVENTORY_UNATTRIBUTED' { param($w) Edit-St $w { param($s) $s.objects['nereide-tests'] = @($s.objects['nereide-tests']) + @(
    @{ res = 'replicasets.apps'; name = 'rs-tiers'; uid = $tpRs; labels = @{} }, @{ res = 'pods'; name = 'pod-du-rs-tiers'; uid = [guid]::NewGuid().ToString(); labels = @{}; owners = @($tpRs) }) } } -Installed -Msg 'pods/pod-du-rs-tiers'
Test-NsCase 'pod-proprietaire-introuvable' 'INVENTORY_UNATTRIBUTED' { param($w) Edit-St $w { param($s) $s.objects['nereide-tests'] = @($s.objects['nereide-tests']) + @(@{ res = 'pods'; name = 'pod-orphelin'; uid = [guid]::NewGuid().ToString(); labels = @{}; owners = @([guid]::NewGuid().ToString()) }) } } -Installed -Msg 'pods/pod-orphelin'
Test-NsCase 'evenement-sans-objet-concerne' 'INVENTORY_UNATTRIBUTED' { param($w) Edit-St $w { param($s) $s.objects['nereide-tests'] = @($s.objects['nereide-tests']) + @(@{ res = 'events'; name = 'evt-anonyme'; uid = [guid]::NewGuid().ToString(); labels = @{} }) } } -Installed -Msg 'events/evt-anonyme'
Test-NsCase 'evenement-dun-autre-namespace' 'INVENTORY_UNATTRIBUTED' { param($w) Edit-St $w { param($s) $s.objects['nereide-tests'] = @($s.objects['nereide-tests']) + @(@{ res = 'events'; name = 'evt-ailleurs'; uid = [guid]::NewGuid().ToString(); labels = @{}; involved = @{ uid = [guid]::NewGuid().ToString(); namespace = 'other-team' } }) } } -Installed -Msg 'events/evt-ailleurs'
$tpSvc = [guid]::NewGuid().ToString()
Test-NsCase 'evenement-dun-objet-tiers-vivant' 'INVENTORY_UNATTRIBUTED' { param($w) Edit-St $w { param($s) $s.objects['nereide-tests'] = @($s.objects['nereide-tests']) + @(
    @{ res = 'services'; name = 'svc-tiers'; uid = $tpSvc; labels = @{} }, @{ res = 'events'; name = 'evt-svc'; uid = [guid]::NewGuid().ToString(); labels = @{}; involved = @{ uid = $tpSvc; namespace = 'nereide-tests' } }) } } -Installed -Msg 'events/evt-svc'
# -- cas POSITIFS : preuve positive (etiquette, filiation UID a 2 niveaux, objet systeme, evenement d'un objet disparu) => reset autorise
$dep = [guid]::NewGuid().ToString(); $rs = [guid]::NewGuid().ToString()
$w = New-World 't7-positif'; Install-Owned $w
Edit-St $w { param($s) $s.objects['nereide-app'] = @($s.objects['nereide-app']) + @(
    @{ res = 'replicasets.apps'; name = 'rs-sans-label'; uid = $rs; labels = @{}; owners = @($dep) },
    @{ res = 'deployments.apps'; name = 'dep-etiquete'; uid = $dep; labels = @{ 'inf250.cesi/pack' = 'tp-b-hardening' } },
    @{ res = 'pods'; name = 'pod-sans-label'; uid = [guid]::NewGuid().ToString(); labels = @{}; owners = @($rs) },
    @{ res = 'networkpolicies.networking.k8s.io'; name = 'np-etudiant'; uid = [guid]::NewGuid().ToString(); labels = @{ 'inf250.cesi/pack' = 'tp-b-hardening' } },
    @{ res = 'events'; name = 'evt-objet-disparu'; uid = [guid]::NewGuid().ToString(); labels = @{}; involved = @{ uid = [guid]::NewGuid().ToString(); namespace = 'nereide-app' } },
    @{ res = 'events.events.k8s.io'; name = 'evt-regarding'; uid = [guid]::NewGuid().ToString(); labels = @{}; involved = @{ uid = $rs; namespace = 'nereide-app' } }) }
$tp0 = Get-TpSnapshot $w
$r = Invoke-Pack $w 'reset' @('-ConfirmInstance', 'inf250')
Check ($r.Code -eq 0 -and $r.Out -match 'rs-sans-label \[filiation\]|replicasets.apps/rs-sans-label \[filiation\]' -and $r.Out -match 'pods/pod-sans-label \[filiation\]' -and $r.Out -match 'networkpolicies.networking.k8s.io/np-etudiant \[etiquette\]' -and $r.Out -match 'kube-root-ca.crt \[systeme\]' -and $r.Out -match 'evt-objet-disparu \[evenement\]') 'T7.2 positifs : etiquette, filiation UID (Deployment->ReplicaSet->Pod), objet systeme, evenements -> attribues et journalises avec leur raison ; reset accepte' $r.Out
Check ((Get-TpSnapshot $w) -ceq $tp0 -and -not (Get-St $w).namespaces.ContainsKey('nereide-app')) 'T7.2 positifs : namespaces du pack supprimes, tiers preserves'

Say '=== T7.3 UID kube-system illisible ; echec du 2e DELETE et reprise manuelle'
Test-Target 'uid-kube-system-illisible-reset' 'TARGET_CLUSTER_UID_UNREADABLE' { param($w) Edit-St $w { param($s) $s.flags.fail_get_kubeuid = $true } }
Test-Target 'uid-kube-system-illisible-install' 'TARGET_CLUSTER_UID_UNREADABLE' { param($w) Edit-St $w { param($s) $s.flags.fail_get_kubeuid = $true } } -Script 'install' -More @('-Variant', 'starter')
$w = New-World 't7-reprise'; Install-Owned $w; Edit-St $w { param($s) $s.flags.fail_delete = 'nereide-tests' }
$uidTests = (Get-St $w).namespaces['nereide-tests'].uid; $tp = Get-TpSnapshot $w
$r = Invoke-Pack $w 'reset' @('-ConfirmInstance', 'inf250', '-TimeoutSec', '5'); $s = Get-St $w
Check ($r.Code -ne 0 -and $r.Out -match [regex]::Escape('REFUS[DELETE_FAILED]') -and -not $s.namespaces.ContainsKey('nereide-app') -and $s.namespaces.ContainsKey('nereide-tests')) 'T7.3 echec du 2e DELETE : cause [DELETE_FAILED], 1er namespace supprime, 2e preserve'
Check ($r.Out -match 'ETAT PARTIEL : supprime = \[nereide-app\] ; NON supprime = \[nereide-tests\]' -and $r.Out -match 'REPRISE MANUELLE pour ''nereide-tests'' \(UID prouve ' + [regex]::Escape($uidTests) + '\)' -and $r.Out -match 'docs/reprise-manuelle.md') 'T7.3 le script imprime l''etat partiel, l''UID prouve et la commande de reprise manuelle'
Check ((Get-TpSnapshot $w) -ceq $tp) 'T7.3 tiers preserves'
$r2 = Invoke-Pack $w 'reset' @('-ConfirmInstance', 'inf250', '-TimeoutSec', '5')
Check ($r2.Code -ne 0 -and $r2.Out -match [regex]::Escape('REFUS[NS_PARTIAL]')) 'T7.3 relancer reset sur l''etat partiel : refus [NS_PARTIAL] (reprise manuelle requise, documentee)'
Edit-St $w { param($s) $s.flags.fail_delete = $null }
$body = '{"apiVersion":"v1","kind":"DeleteOptions","preconditions":{"uid":"' + $uidTests + '"}}'
$bad = '{"apiVersion":"v1","kind":"DeleteOptions","preconditions":{"uid":"00000000-0000-0000-0000-000000000000"}}'
$env:FAKE_STATE = $w.State
$o1 = $bad | & kubectl --kubeconfig $w.Kc --context inf250 delete --raw /api/v1/namespaces/nereide-tests -f - 2>&1 | Out-String
Check ($o1 -match 'Precondition failed' -and (Get-St $w).namespaces.ContainsKey('nereide-tests')) 'T7.3 reprise manuelle avec un MAUVAIS UID : refusee par le serveur, namespace preserve'
$o2 = $body | & kubectl --kubeconfig $w.Kc --context inf250 delete --raw /api/v1/namespaces/nereide-tests -f - 2>&1 | Out-String
Check ($o2 -match 'deleted' -and -not (Get-St $w).namespaces.ContainsKey('nereide-tests')) 'T7.3 commande de reprise manuelle documentee (UID prouve) : supprime le namespace restant'
Check ((Test-Path (Join-Path $pack 'docs/reprise-manuelle.md')) -and ((Get-Content (Join-Path $pack 'docs/reprise-manuelle.md') -Raw) -match 'preconditions')) 'T7.3 docs/reprise-manuelle.md present et decrit la precondition UID'

# ================================================================== T6 : test-refusals.ps1 (lecture seule) execute sur le double
Say '=== T6 scripts/test-refusals.ps1 sur double : lecture seule, causes exactes'
$w = New-World 't6'; $c0 = Get-CallCount $w; $env:FAKE_STATE = $w.State
$o = & pwsh -NoProfile -File (Join-Path $pack 'scripts/test-refusals.ps1') -SocleRoot $w.Root -Kubeconfig $w.Kc 2>&1 | Out-String; $code = $LASTEXITCODE
Check ($code -eq 0 -and $o -match 'refus de ciblage : 8 PASS / 0 FAIL') 'T6 test-refusals.ps1 : 8/8 refus avec cause exacte' $o
Check (@(Get-Muts $w $c0).Count -eq 0) 'T6 test-refusals.ps1 ne mute rien (aucune creation de namespace d''essai)'

# ================================================================== synthese
Say "SYNTHESE DOUBLES : $($script:pass) PASS / $($script:fail) FAIL"
if ($Log) { [void](New-Item -ItemType Directory -Force -Path (Split-Path -Parent ([IO.Path]::GetFullPath($Log)))); $script:lines | Set-Content -LiteralPath $Log -Encoding utf8 }
if ($script:fail) { exit 1 }
