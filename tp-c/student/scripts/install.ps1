#Requires -Version 7.0
<#
.SYNOPSIS  Deploie la PLATEFORME du TP C (Keycloak, OPA = PDP, backend Nereide = PEP, client de test, NetworkPolicy) sur
           l'instance dediee inf250-c, par kubectl direct. AUCUNE politique d'autorisation n'est chargee : c'est votre travail
           (policies/10-orders.rego puis scripts/apply-policy.ps1). Sans politique, tout acces authentifie est REFUSE (503, aucun effet metier).
           Tous les refus interviennent AVANT toute mutation ; namespaces crees par `kubectl create` (echec si existant) avec marques
           de propriete + marqueur d'UID ; aucun objet a portee cluster hors Namespace ; retour arriere limite a ce que CE lancement a cree.
.EXAMPLE   pwsh ./scripts/install.ps1 -SocleRoot <socle> -Kubeconfig <socle>/.work/instances/inf250-c/kubeconfig
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SocleRoot,
    [Parameter(Mandatory)][string]$Kubeconfig,
    [string]$Instance = 'inf250-c',
    [int]$RolloutTimeoutSec = 300
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')

$ctx = Initialize-PackTarget -Instance $Instance -Kubeconfig $Kubeconfig -SocleRoot $SocleRoot
$dir = Join-Path $script:PackRoot 'platform'
if (-not (Test-Path -LiteralPath $dir -PathType Container)) { Stop-Pack 'MANIFEST_DIR_MISSING' "dossier introuvable : $dir" }
Test-PackManifestKinds -Dir $dir
$nsFile = Join-Path $dir '00-namespaces.yaml'

# --- Phase de verification : aucune mutation avant que tout soit prouve.
$states = Get-PackNamespaceStates -Ctx $ctx
$fresh = (@($states.Values | Where-Object State -eq 'absent').Count -eq $script:Namespaces.Count)
$dry = Invoke-Kube $ctx @('create', '-f', $nsFile, '--dry-run=client', '-o', 'json') 30
if ($dry.ExitCode -ne 0) { Stop-Pack 'MANIFEST_INVALID' "manifeste de namespaces invalide : $($dry.Err.Trim())" }
try { $nsDocs = @(ConvertFrom-JsonStream -Text $dry.Out) } catch { Stop-Pack 'MANIFEST_INVALID' "sortie kubectl illisible : $($_.Exception.Message)" }
foreach ($d in $nsDocs) {
    if ((Get-JProp $d 'kind') -cne 'Namespace' -or (Get-JProp $d 'apiVersion') -cne 'v1') { Stop-Pack 'MANIFEST_INVALID' "objet inattendu dans le manifeste de namespaces : kind='$(Get-JProp $d 'kind')'." }
}
if ((@($nsDocs | ForEach-Object { [string]$_.metadata.name } | Sort-Object) -join ',') -cne (($script:Namespaces | Sort-Object) -join ',')) { Stop-Pack 'MANIFEST_INVALID' "les namespaces doivent etre exactement : $($script:Namespaces -join ', ')." }

$sw = [Diagnostics.Stopwatch]::StartNew()
$createdNs = @{}      # nom -> UID, UNIQUEMENT ce que ce lancement a cree
function Undo-Created {
    foreach ($n in @($createdNs.Keys)) {
        try { Remove-PackNamespaceByUid -Ctx $ctx -Name $n -Uid $createdNs[$n] -TimeoutSec 120; Write-Step "retour arriere : namespace '$n' (UID $($createdNs[$n])) supprime." }
        catch { Write-Step "retour arriere de '$n' impossible : $($_.Exception.Message)" 'WARN' } }
}
function New-FileConfigMap { param([string]$Ns, [string]$Name, [hashtable]$Files)
    $data = @{}; foreach ($k in $Files.Keys) { $data[$k] = (Get-Content -LiteralPath $Files[$k] -Raw -Encoding utf8) }
    $cm = @{ apiVersion = 'v1'; kind = 'ConfigMap'; metadata = @{ name = $Name; namespace = $Ns; labels = @{ $script:PackLabelKey = $script:PackName } }; data = $data }
    $r = Invoke-Kube $ctx @('apply', '-f', '-') 60 -StdIn ($cm | ConvertTo-Json -Depth 6)
    if ($r.ExitCode -ne 0) { Stop-Pack 'APPLY_FAILED' "ConfigMap $Ns/$Name : $($r.Err.Trim())" }
}
try {
    if ($fresh) {
        $installId = [guid]::NewGuid().ToString('D')
        Write-Step "creation exclusive des namespaces (installId $installId)"
        foreach ($doc in $nsDocs) {
            $n = [string]$doc.metadata.name
            if (-not $doc.metadata.PSObject.Properties['annotations']) { $doc.metadata | Add-Member -NotePropertyName annotations -NotePropertyValue ([pscustomobject]@{}) }
            foreach ($kv in @(@($script:AnnInstance, $ctx.Instance), @($script:AnnKubeUid, $ctx.KubeSystemUid), @($script:AnnVariant, 'platform'), @($script:AnnInstallId, $installId))) {
                $doc.metadata.annotations | Add-Member -NotePropertyName $kv[0] -NotePropertyValue $kv[1] -Force }
            $r = Invoke-Kube $ctx @('create', '-f', '-', '-o', 'json') 30 -StdIn ($doc | ConvertTo-Json -Depth 8)
            if ($r.ExitCode -ne 0) { Stop-Pack 'NS_CREATE_FAILED' "creation exclusive de '$n' refusee (existe deja ?) : $($r.Err.Trim())" }
            $uid = [string](($r.Out | ConvertFrom-Json).metadata.uid)
            if (-not $uid) { Stop-Pack 'NS_CREATE_FAILED' "UID de '$n' illisible apres creation." }
            $createdNs[$n] = $uid
            $marker = @{ apiVersion = 'v1'; kind = 'ConfigMap'
                metadata = @{ name = $script:MarkerName; namespace = $n; labels = @{ $script:PackLabelKey = $script:PackName } }
                data = @{ installId = $installId; namespace = $n; namespaceUid = $uid; instance = $ctx.Instance; instanceUid = $ctx.InstanceUid; kubeSystemUid = $ctx.KubeSystemUid } }
            $r = Invoke-Kube $ctx @('create', '-f', '-') 30 -StdIn ($marker | ConvertTo-Json -Depth 6)
            if ($r.ExitCode -ne 0) { Stop-Pack 'NS_MARKER_CREATE_FAILED' "marqueur de propriete de '$n' non cree : $($r.Err.Trim())" }
        }
        foreach ($n in $script:Namespaces) {
            $s = Get-PackNamespaceState -Ctx $ctx -Name $n
            if ($s.State -ne 'owned' -or $s.Uid -cne $createdNs[$n]) { Stop-Pack 'NS_POSTCREATE_CHECK_FAILED' "propriete de '$n' non prouvee apres creation." }
        }
    } else {
        Write-Step 'plateforme deja possedee par le pack (UID prouves) : mise a jour idempotente'
        $r = Invoke-Kube $ctx @('apply', '-f', $nsFile) 60
        if ($r.ExitCode -ne 0) { Stop-Pack 'APPLY_FAILED' "apply namespaces : $($r.Err.Trim())" }
    }
    Write-Step 'ConfigMaps (realm Keycloak, code du PEP, sonde de test) et politique initiale VIDE (aucune regle chargee)'
    if (-not (Get-LivePolicyCm $ctx)) {
        $cm0 = @{ apiVersion = 'v1'; kind = 'ConfigMap'; metadata = @{ name = $script:PolicyCm; namespace = $script:PdpNs; labels = @{ $script:PackLabelKey = $script:PackName } }; data = @{ $script:PolicyKey = $script:EmptyRego } }
        $r0 = Invoke-Kube $ctx @('create', '-f', '-') 30 -StdIn ($cm0 | ConvertTo-Json -Depth 5)
        if ($r0.ExitCode -ne 0) { Stop-Pack 'APPLY_FAILED' "ConfigMap de politique : $($r0.Err.Trim())" }
    }
    New-FileConfigMap $script:IdpNs 'keycloak-realm' @{ 'realm-nereide.json' = (Join-Path $script:PackRoot 'keycloak/realm-nereide.json') }
    New-FileConfigMap $script:AppNs 'pep-app' @{ 'pep.py' = (Join-Path $script:PackRoot 'app/pep.py') }
    New-FileConfigMap $script:AppNs 'client-probe' @{ 'probe.py' = (Join-Path $script:PackRoot 'app/probe.py') }
    Write-Step 'application des manifestes de platform/ (hors namespaces)'
    foreach ($f in Get-ChildItem -LiteralPath $dir -Filter '*.yaml' -File | Where-Object { $_.Name -ne '00-namespaces.yaml' } | Sort-Object Name) {
        $r = Invoke-Kube $ctx @('apply', '-f', $f.FullName) 120
        Write-Host $r.Out.TrimEnd()
        if ($r.ExitCode -ne 0) { Stop-Pack 'APPLY_FAILED' "apply $($f.Name) : $($r.Err.Trim())" }
    }
    foreach ($d in @(@($script:IdpNs, 'keycloak'), @($script:PdpNs, 'pdp'), @($script:AppNs, 'backend'), @($script:AppNs, 'client'))) {
        $r = Invoke-Kube $ctx @('-n', $d[0], 'rollout', 'status', "deployment/$($d[1])", "--timeout=${RolloutTimeoutSec}s") ($RolloutTimeoutSec + 20)
        Write-Host $r.Out.TrimEnd()
        if ($r.ExitCode -ne 0) { Stop-Pack 'ROLLOUT_FAILED' "deploiement '$($d[1])' non pret : $($r.Err.Trim())" }
    }
}
catch {
    if ($createdNs.Count -gt 0) { Write-Step 'echec : retour arriere limite aux objets crees par CE lancement (suppression protegee par UID).' 'WARN'; Undo-Created }
    throw
}
$sw.Stop()
Write-Step ("plateforme '{0}' deployee sur '{1}' en {2:N1} s. AUCUNE politique chargee : tout acces authentifie est refuse (503) tant qu'une politique n'est pas appliquee avec apply-policy.ps1." -f $script:PackName, $Instance, $sw.Elapsed.TotalSeconds) 'OK'
