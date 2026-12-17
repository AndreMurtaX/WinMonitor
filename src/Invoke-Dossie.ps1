#requires -Version 5.1
<#
    Dossiê de tendências — driver.

    Lê rollups, exames, linha-base e achados dos últimos 90 dias e grava
    data\dossie\<dia>.json. Determinístico e sem rede: é a entrada do parecer de
    tendência, e é também um arquivo que dá para abrir e ler sem IA nenhuma.

    Uso:
      .\src\Invoke-Dossie.ps1                  ontem (o último dia fechado)
      .\src\Invoke-Dossie.ps1 -Day 2026-12-16
#>
[CmdletBinding()]
param(
    [string]$Day,
    [switch]$Quiet,
    [switch]$PassThru,
    # Costura de teste: outra raiz de dados no lugar da do repositório.
    [string]$Root
)

$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'WinMonitor.psm1')        -Force
Import-Module (Join-Path $PSScriptRoot 'WinMonitor.Rollup.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'WinMonitor.Dossie.psm1') -Force

$cfg = Get-WMConfig
if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-WMRoot }
if ([string]::IsNullOrWhiteSpace($Day))  { $Day = (Get-Date).AddDays(-1).ToString('yyyy-MM-dd') }

$dossie = New-WMDossier -Root $Root -Day $Day -Config $cfg

$destDir = Join-Path $Root ([string]$cfg.paths.dossie)
if (-not (Test-Path -LiteralPath $destDir)) { New-Item -ItemType Directory -Path $destDir -Force | Out-Null }
$dest = Join-Path $destDir "$Day.json"
$tmp  = "$dest.tmp"
[IO.File]::WriteAllText($tmp, (ConvertTo-Json -InputObject $dossie -Depth 12), (New-Object System.Text.UTF8Encoding($false)))
Move-Item -LiteralPath $tmp -Destination $dest -Force

# A declaração sai mesmo com -Quiet: a cadeia diária confere por ela.
"DOSSIE: gravado $Day ($(@($dossie.series.Keys).Count) séries, $(@($dossie.gaps).Count) lacunas)"
if (-not $Quiet) { "  -> $dest" }
if ($PassThru) { $dossie }
