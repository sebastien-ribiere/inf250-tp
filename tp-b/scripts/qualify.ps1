#Requires -Version 7.0
<#
.SYNOPSIS  Enchaine la qualification : starter -> verify(before) -> solution -> verify(after) -> reset, avec traces horodatees.
           Ne detruit JAMAIS l'instance. Ecrit dans -EvidenceDir (par defaut <pack>/evidence, jamais le repertoire temporaire).
.EXAMPLE   pwsh ./scripts/qualify.ps1 -SocleRoot <socle> -Kubeconfig <socle>\.work\instances\inf250\kubeconfig -Instance inf250
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SocleRoot,
    [Parameter(Mandatory)][string]$Kubeconfig,
    [string]$Instance = 'inf250',
    [string]$EvidenceDir = (Join-Path (Split-Path -Parent $PSScriptRoot) 'evidence'),
    [string]$Tag = (Get-Date -Format 'yyyyMMdd-HHmmss')
)
$ErrorActionPreference = 'Stop'
$ed = Join-Path $EvidenceDir "qualif-$Tag"; [void](New-Item -ItemType Directory -Force -Path $ed)
$common = @{ SocleRoot = $SocleRoot; Kubeconfig = $Kubeconfig; Instance = $Instance }
$steps = @(
    @{ n = '01-install-starter';   run = { & (Join-Path $PSScriptRoot 'install.ps1') @common -Variant starter } },
    @{ n = '02-verify-before';     run = { & (Join-Path $PSScriptRoot 'verify.ps1') @common -Expect before -Stage All -Report (Join-Path $ed '02-verify-before.json') } },
    @{ n = '03-install-solution';  run = { & (Join-Path $PSScriptRoot 'install.ps1') @common -Variant solution } },
    @{ n = '04-verify-after';      run = { & (Join-Path $PSScriptRoot 'verify.ps1') @common -Expect after -Stage All -Report (Join-Path $ed '04-verify-after.json') } },
    @{ n = '05-reset';             run = { & (Join-Path $PSScriptRoot 'reset.ps1') @common -ConfirmInstance $Instance } }
)
$global:LASTEXITCODE = 0; $failed = @()
foreach ($s in $steps) {
    $t0 = Get-Date
    "=== $($s.n) debut $(Get-Date -Format o)" | Tee-Object -FilePath (Join-Path $ed "$($s.n).txt") | Write-Host
    try { & $s.run *>&1 | Tee-Object -FilePath (Join-Path $ed "$($s.n).txt") -Append | Write-Host; $rc = $LASTEXITCODE } catch { $_ | Out-String | Tee-Object -FilePath (Join-Path $ed "$($s.n).txt") -Append | Write-Host; $rc = 99 }
    $dur = [math]::Round(((Get-Date) - $t0).TotalSeconds, 1)
    "=== $($s.n) fin rc=$rc duree=${dur}s $(Get-Date -Format o)" | Tee-Object -FilePath (Join-Path $ed "$($s.n).txt") -Append | Write-Host
    if ($rc -ne 0) { $failed += $s.n; if ($s.n -ne '04-verify-after' -and $s.n -ne '02-verify-before') { break } }
}
"QUALIFICATION: " + $(if ($failed.Count) { "ECHECS: $($failed -join ', ')" } else { 'TOUTES ETAPES OK' }) | Tee-Object -FilePath (Join-Path $ed 'RESULT.txt') | Write-Host
if ($failed.Count) { exit 1 }
