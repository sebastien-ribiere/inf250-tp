#Requires -Version 7.0
<#
.SYNOPSIS  TEST DE FUITE : aucun element du corrige ne doit se trouver cote etudiant (student/). Echoue si :
           - un fichier de instructor/solution/ (ou son empreinte sha256, ou une de ses lignes de regle non triviale) apparait sous student/ ;
           - student/ contient un chemin ou un mot-cle de corrige (solution, corrige, instructor) hors liste d'exceptions documentees ;
           - student/policies/10-orders.rego contient une regle `allow if` ou `default allow` (le starter ne doit pas etre deja resolu).
#>
[CmdletBinding()] param([string]$Root = (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)))
$ErrorActionPreference = 'Stop'
$stu = Join-Path $Root 'student'; $sol = Join-Path (Join-Path $Root 'instructor') 'solution'
$ko = 0; function Fail($m) { $script:ko++; Write-Host "FAIL $m" } ; function Pass($m) { Write-Host "PASS $m" }
$solHashes = @{}; foreach ($f in Get-ChildItem -LiteralPath $sol -File -Recurse) { $solHashes[(Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash] = $f.Name }
$files = @(Get-ChildItem -LiteralPath $stu -File -Recurse | Where-Object { $_.FullName -notmatch '[\\/]tests[\\/]doubles[\\/]__pycache__' })
$bad = @($files | Where-Object { $solHashes.ContainsKey((Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash) })
if ($bad) { Fail "fichier(s) identique(s) au corrige cote etudiant : $($bad.Name -join ', ')" } else { Pass "aucun fichier de solution (empreinte sha256) sous student/ ($($files.Count) fichiers examines)" }
# lignes significatives du corrige (regles Rego) absentes de student/
$sig = @(Get-ChildItem -LiteralPath $sol -Filter '*.rego' | ForEach-Object { Get-Content -LiteralPath $_.FullName } | ForEach-Object { $_.Trim() } |
    Where-Object { $_.Length -ge 18 -and $_ -notmatch '^(#|package|import)' } | Sort-Object -Unique)
$hits = @(); foreach ($l in $sig) { foreach ($f in $files) { if ((Get-Content -LiteralPath $f.FullName -Raw -ErrorAction SilentlyContinue) -and (Select-String -LiteralPath $f.FullName -SimpleMatch -Pattern $l -Quiet)) { $hits += "$($f.Name): $l" } } }
if ($hits) { Fail "ligne(s) de regle du corrige retrouvee(s) cote etudiant :`n  $($hits -join "`n  ")" } else { Pass "$($sig.Count) lignes de regle du corrige absentes de student/" }
$kw = @($files | Where-Object { $_.Name -notin 'test_pep.py' } | Select-String -Pattern '(?i)\b(corrige|instructor|solution)\b' -ErrorAction SilentlyContinue)
$allowed = @($kw | Where-Object { $_.Path -match 'qualification-windows.md$' -or $_.Path -match 'README.md$' -or $_.Line -match '(?i)formateur : charger|<tp-c>/instructor' })
$unexpected = @($kw | Where-Object { $_ -notin $allowed })
if ($unexpected) { Fail "mots-cles de corrige cote etudiant :`n  $(($unexpected | ForEach-Object { "$($_.Path):$($_.LineNumber): $($_.Line.Trim())" }) -join "`n  ")" } else { Pass "aucun mot-cle de corrige hors mentions documentees ($($allowed.Count))" }
$st = Get-Content -LiteralPath (Join-Path (Join-Path $stu 'policies') '10-orders.rego') -Raw
$live = @($st -split "`n" | Where-Object { $_ -notmatch '^\s*#' -and ($_ -match '^\s*allow\s+(if|:=)' -or $_ -match '^\s*default\s+allow') })
if ($live) { Fail "le starter contient deja une regle allow/default : $($live -join ' | ')" } else { Pass 'le starter ne contient aucune regle allow ni default (travail etudiant intact)' }
foreach ($d in 'instructor') { if (Test-Path -LiteralPath (Join-Path $stu $d)) { Fail "dossier '$d' present sous student/" } else { Pass "pas de dossier '$d' sous student/" } }
if ($ko) { Write-Host "FUITE DETECTEE : $ko echec(s)"; exit 1 } else { Write-Host 'Aucune fuite detectee.' }
