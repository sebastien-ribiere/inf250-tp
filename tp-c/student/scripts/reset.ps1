#Requires -Version 7.0
<#
.SYNOPSIS  Supprime UNIQUEMENT les 3 namespaces du pack (le pack ne cree aucun objet a portee cluster). Toutes les verifications (cible,
           propriete + UID, inventaire complet avec attribution positive par objet) precedent toute suppression ; chaque suppression est
           protegee par UID (precondition serveur) ; AMBIGUITE => REFUS. Jamais de destroy de l'instance.
.EXAMPLE   pwsh ./scripts/reset.ps1 -SocleRoot <socle> -Kubeconfig <socle>/.work/instances/inf250-c/kubeconfig -ConfirmInstance inf250-c
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SocleRoot,
    [Parameter(Mandatory)][string]$Kubeconfig,
    [string]$Instance = 'inf250-c',
    [Parameter(Mandatory)][string]$ConfirmInstance,
    [int]$TimeoutSec = 180
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')
if ($ConfirmInstance -cne $Instance) { Stop-Pack 'CONFIRM_MISMATCH' "-ConfirmInstance ('$ConfirmInstance') doit etre identique a -Instance ('$Instance')." }
$ctx = Initialize-PackTarget -Instance $Instance -Kubeconfig $Kubeconfig -SocleRoot $SocleRoot
# ---- Phase 1 : TOUTES les verifications, sans aucune mutation.
$states = Get-PackNamespaceStates -Ctx $ctx
$todo = @($script:Namespaces | Where-Object { $states[$_].State -eq 'owned' })
if ($todo.Count -eq 0) { Write-Step 'aucun namespace du pack present : rien a faire.' 'OK'; return }
$inventory = @{}
foreach ($n in $todo) { $inventory[$n] = @(Get-PackInventory -Ctx $ctx -Namespace $n) }
foreach ($n in $todo) {
    Write-Step "inventaire complet de '$n' (UID $($states[$n].Uid)) avant suppression : $($inventory[$n].Count) objet(s)"
    $inventory[$n] | ForEach-Object { Write-Host "    $_" }
}
# ---- Phase 2 : suppression protegee par UID, reverification de l'UID juste avant chaque suppression.
$deleted = @(); $current = ''
try {
    foreach ($n in $todo) {
        $current = $n
        $again = Get-PackNamespaceState -Ctx $ctx -Name $n
        if ($again.State -ne 'owned' -or $again.Uid -cne $states[$n].Uid) { Stop-Pack 'NS_CHANGED_BEFORE_DELETE' "namespace '$n' modifie depuis la verification (UID/propriete) ; suppression refusee." }
        Write-Step "suppression du namespace '$n' (UID $($states[$n].Uid), precondition serveur)"
        Remove-PackNamespaceByUid -Ctx $ctx -Name $n -Uid $states[$n].Uid -TimeoutSec $TimeoutSec
        $deleted += $n
    }
}
catch {
    if ($deleted.Count -gt 0) {
        $left = @($todo | Where-Object { $_ -notin $deleted })
        Write-Step "ETAT PARTIEL : supprime = [$($deleted -join ', ')] ; NON supprime = [$($left -join ', ')] (echec sur '$current'). Reprise : docs/reprise-manuelle.md (controler l'UID avant toute suppression manuelle ; reset.ps1 refusera NS_PARTIAL)." 'WARN'
    }
    throw
}
Write-Step "reset termine : namespaces du pack supprimes (par UID) ; instance '$Instance' conservee (aucun destroy)." 'OK'
