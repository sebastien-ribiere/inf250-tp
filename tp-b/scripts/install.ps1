#Requires -Version 7.0
<#
.SYNOPSIS  Deploie le pack (starter ou solution) sur l'instance dediee inf250, par kubectl direct (hors Argo CD).
           Tous les refus interviennent AVANT toute mutation ; les namespaces ne sont CREES que par `kubectl create`
           (echec si existant) avec marques de propriete, puis marqueur d'UID ; un retour arriere ne supprime que ce
           que CE lancement a cree, protege par UID.
.EXAMPLE   pwsh ./scripts/install.ps1 -SocleRoot ../base/private-cloud-lab -Kubeconfig ../base/private-cloud-lab/.work/instances/inf250/kubeconfig -Variant starter
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SocleRoot,
    [Parameter(Mandatory)][string]$Kubeconfig,
    [string]$Instance = 'inf250',
    [ValidateSet('starter', 'solution')][string]$Variant = 'starter',
    [int]$RolloutTimeoutSec = 240
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')

$ctx = Initialize-PackTarget -Instance $Instance -Kubeconfig $Kubeconfig -SocleRoot $SocleRoot
$dir = Join-Path $script:PackRoot $Variant
if (-not (Test-Path -LiteralPath $dir -PathType Container)) { Stop-Pack 'MANIFEST_DIR_MISSING' "dossier introuvable : $dir" }
Test-PackManifestKinds -Dir $dir
$nsFile = Join-Path $dir '00-namespaces.yaml'

# --- Phase de verification : aucune mutation avant que tout soit prouve.
$states = Get-PackNamespaceStates -Ctx $ctx
$fresh = (@($states.Values | Where-Object State -eq 'absent').Count -eq 2)
$dry = Invoke-Kube $ctx @('create', '-f', $nsFile, '--dry-run=client', '-o', 'json') 30
if ($dry.ExitCode -ne 0) { Stop-Pack 'MANIFEST_INVALID' "manifeste de namespaces invalide : $($dry.Err.Trim())" }
# kubectl imprime un objet JSON par ressource (flux), pas une List : decoupe stricte, puis preuve des types ET des noms AVANT toute mutation.
try { $nsDocs = @(ConvertFrom-JsonStream -Text $dry.Out) } catch { Stop-Pack 'MANIFEST_INVALID' "sortie kubectl illisible (flux d'objets JSON attendu) : $($_.Exception.Message)" }
if ($nsDocs.Count -ne 2) { Stop-Pack 'MANIFEST_INVALID' "le manifeste de namespaces doit contenir exactement 2 objets (trouve $($nsDocs.Count))." }
foreach ($d in $nsDocs) {
    if ((Get-JProp $d 'kind') -cne 'Namespace' -or (Get-JProp $d 'apiVersion') -cne 'v1') { Stop-Pack 'MANIFEST_INVALID' "objet inattendu dans le manifeste de namespaces : kind='$(Get-JProp $d 'kind')' apiVersion='$(Get-JProp $d 'apiVersion')' (attendu Namespace/v1)." }
    if (-not (Get-JProp $d 'metadata') -or -not (Get-JProp $d.metadata 'name')) { Stop-Pack 'MANIFEST_INVALID' 'objet Namespace sans nom.' }
}
if ((@($nsDocs | ForEach-Object { [string]$_.metadata.name } | Sort-Object) -join ',') -cne (($script:Namespaces | Sort-Object) -join ',')) { Stop-Pack 'MANIFEST_INVALID' "les noms de namespaces doivent etre exactement nereide-app et nereide-tests (trouve : $((@($nsDocs | ForEach-Object { $_.metadata.name })) -join ', '))." }

$sw = [Diagnostics.Stopwatch]::StartNew()
$created = @{}    # nom -> UID, UNIQUEMENT ce que ce lancement a cree exclusivement
function Undo-Created {
    foreach ($n in @($created.Keys)) {
        try { Remove-PackNamespaceByUid -Ctx $ctx -Name $n -Uid $created[$n] -TimeoutSec 120; Write-Step "retour arriere : namespace '$n' (UID $($created[$n])) supprime." }
        catch { Write-Step "retour arriere de '$n' impossible : $($_.Exception.Message)" 'WARN' }
    }
}
try {
    if ($fresh) {
        $installId = [guid]::NewGuid().ToString('D')
        Write-Step "creation exclusive des namespaces (installId $installId)"
        foreach ($doc in $nsDocs) {
            $n = [string]$doc.metadata.name
            if (-not $doc.metadata.PSObject.Properties['annotations']) { $doc.metadata | Add-Member -NotePropertyName annotations -NotePropertyValue ([pscustomobject]@{}) }
            foreach ($kv in @(@($script:AnnInstance, $ctx.Instance), @($script:AnnKubeUid, $ctx.KubeSystemUid), @($script:AnnVariant, $Variant), @($script:AnnInstallId, $installId))) {
                $doc.metadata.annotations | Add-Member -NotePropertyName $kv[0] -NotePropertyValue $kv[1] -Force }
            $r = Invoke-Kube $ctx @('create', '-f', '-', '-o', 'json') 30 -StdIn ($doc | ConvertTo-Json -Depth 8)
            if ($r.ExitCode -ne 0) { Stop-Pack 'NS_CREATE_FAILED' "creation exclusive de '$n' refusee (existe deja ?) : $($r.Err.Trim())" }
            $uid = [string](($r.Out | ConvertFrom-Json).metadata.uid)
            if (-not $uid) { Stop-Pack 'NS_CREATE_FAILED' "UID de '$n' illisible apres creation." }
            $created[$n] = $uid
            $marker = @{ apiVersion = 'v1'; kind = 'ConfigMap'
                metadata = @{ name = $script:MarkerName; namespace = $n; labels = @{ $script:PackLabelKey = $script:PackName } }
                data = @{ installId = $installId; namespace = $n; namespaceUid = $uid; instance = $ctx.Instance; instanceUid = $ctx.InstanceUid; kubeSystemUid = $ctx.KubeSystemUid } }
            $r = Invoke-Kube $ctx @('create', '-f', '-') 30 -StdIn ($marker | ConvertTo-Json -Depth 6)
            if ($r.ExitCode -ne 0) { Stop-Pack 'NS_MARKER_CREATE_FAILED' "marqueur de propriete de '$n' non cree : $($r.Err.Trim())" }
        }
        # Re-verification : la propriete (UID + marqueur) doit maintenant etre prouvee pour les deux.
        foreach ($n in $script:Namespaces) {
            $s = Get-PackNamespaceState -Ctx $ctx -Name $n
            if ($s.State -ne 'owned' -or $s.Uid -cne $created[$n]) { Stop-Pack 'NS_POSTCREATE_CHECK_FAILED' "propriete de '$n' non prouvee apres creation." }
        }
    } else {
        Write-Step "namespaces deja possedes par le pack (UID prouves) : mise a jour de la variante '$Variant'"
        $r = Invoke-Kube $ctx @('apply', '-f', $nsFile) 60
        if ($r.ExitCode -ne 0) { Stop-Pack 'APPLY_FAILED' "apply namespaces : $($r.Err.Trim())" }
        foreach ($n in $script:Namespaces) {
            $r = Invoke-Kube $ctx @('annotate', 'namespace', $n, '--overwrite', "$($script:AnnVariant)=$Variant") 30
            if ($r.ExitCode -ne 0) { Stop-Pack 'APPLY_FAILED' "annotation de variante '$n' : $($r.Err.Trim())" }
        }
    }

    Write-Step "application des manifestes de $Variant/ (hors namespaces)"
    foreach ($f in Get-ChildItem -LiteralPath $dir -Filter '*.yaml' -File | Where-Object Name -ne '00-namespaces.yaml' | Sort-Object Name) {
        $r = Invoke-Kube $ctx @('apply', '-f', $f.FullName) 120
        Write-Host $r.Out.TrimEnd()
        if ($r.ExitCode -ne 0) { Stop-Pack 'APPLY_FAILED' "apply $($f.Name) : $($r.Err.Trim())" }
    }
    foreach ($d in @('backend', 'frontend', 'client-allowed', 'client-denied')) {
        $r = Invoke-Kube $ctx @('-n', $script:AppNs, 'rollout', 'status', "deployment/$d", "--timeout=${RolloutTimeoutSec}s") ($RolloutTimeoutSec + 20)
        Write-Host $r.Out.TrimEnd()
        if ($r.ExitCode -ne 0) { Stop-Pack 'ROLLOUT_FAILED' "deploiement '$d' non pret : $($r.Err.Trim())" }
    }
}
catch {
    if ($created.Count -gt 0) { Write-Step 'echec : retour arriere limite aux namespaces crees par CE lancement (suppression protegee par UID).' 'WARN'; Undo-Created }
    throw
}
$sw.Stop()
Write-Step ("pack '{0}' ({1}) deploye sur '{2}' en {3:N1} s." -f $script:PackName, $Variant, $Instance, $sw.Elapsed.TotalSeconds) 'OK'
