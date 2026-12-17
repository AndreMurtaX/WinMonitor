#requires -Version 5.1
<#
    Testes do dossiê de tendências.

    O dossiê é a única coisa que o parecer de tendência lê. Se uma inclinação
    sair de dois pontos, ou uma série sem dado sair como "estável", o parecer
    afirma com confiança algo que ninguém mediu. Por isso cada regra de
    "não afirmar" tem teste próprio aqui.

      .\tests\Test-Dossie.ps1
#>
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'TestKit.ps1')
Import-Module (Join-Path $root 'src\WinMonitor.psm1')        -Force
Import-Module (Join-Path $root 'src\WinMonitor.Rollup.psm1') -Force
Import-Module (Join-Path $root 'src\WinMonitor.Dossie.psm1') -Force

function New-Pontos {
    <# Pontos diários terminando em $Fim, um a cada $Passo dias, v = $Base + $PorDia * dias desde o primeiro. #>
    param([string]$Fim, [int]$Quantos, [double]$Base, [double]$PorDia, [int]$Passo = 1)
    $dFim = [datetime]::ParseExact($Fim, 'yyyy-MM-dd', $null)
    $ini = $dFim.AddDays(-($Quantos - 1) * $Passo)
    $l = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $Quantos; $i++) {
        $d = $ini.AddDays($i * $Passo)
        [void]$l.Add(@{ day = $d.ToString('yyyy-MM-dd'); v = $Base + $PorDia * ($i * $Passo) })
    }
    , $l.ToArray()
}

# ---------------------------------------------------------------------------
Start-TestGroup 'Inclinação por mês'

$p30 = New-Pontos -Fim '2026-12-16' -Quantos 30 -Base 50 -PorDia 0.1
$s = Get-WMSlopePerMonth -Points $p30
Assert-Equal 3.0 $s.slope 'reta de 0,1 por dia dá 3,0 por mês' -Tolerance 0.0001
Assert-Equal 30 $s.n 'n conta os 30 pontos'

$s1 = Get-WMSlopePerMonth -Points @(@{ day = '2026-12-16'; v = 5 })
Assert-Null $s1.slope 'um ponto só não tem inclinação'
Assert-Equal 1 $s1.n 'n = 1 mesmo sem inclinação'

$sMesmoDia = Get-WMSlopePerMonth -Points @(@{ day = '2026-12-16'; v = 5 }, @{ day = '2026-12-16'; v = 9 })
Assert-Null $sMesmoDia.slope 'dois pontos no mesmo dia (x constante) não têm inclinação'

$pDesc = New-Pontos -Fim '2026-12-16' -Quantos 30 -Base 100 -PorDia (-0.5)
Assert-Equal (-15.0) (Get-WMSlopePerMonth -Points $pDesc).slope 'reta descendo 0,5 por dia dá -15 por mês' -Tolerance 0.0001

$pBuraco = New-Pontos -Fim '2026-12-16' -Quantos 15 -Base 10 -PorDia 0.2 -Passo 2
Assert-Equal 6.0 (Get-WMSlopePerMonth -Points $pBuraco).slope 'dias alternados: a inclinação usa a distância real entre os dias' -Tolerance 0.0001

# ---------------------------------------------------------------------------
Start-TestGroup 'Tendência de uma série'

$t = Get-WMSeriesTrend -Points $p30 -Day '2026-12-16' -MinDays 10 -FloorPerMonth 1
Assert-Equal 30 $t.n30 'n30 = 30'
Assert-Equal 7 $t.n7 'n7 = 7'
Assert-Equal 'subindo' $t.trend 'inclinação 3/mês acima do piso 1: subindo'
Assert-True ($t.significant -eq $true) 'significativa'
Assert-Equal 52.9 $t.today 'today é o valor do dia' -Tolerance 0.0001
Assert-Equal 52.6 $t.med7 'med7 é a mediana dos últimos 7 dias' -Tolerance 0.0001
Assert-Null $t.vsBaseline 'sem linha-base, vsBaseline é nulo'
Assert-Null $t.reason 'tendência calculada não tem motivo de recusa'

$tB = Get-WMSeriesTrend -Points $p30 -Day '2026-12-16' -MinDays 10 -FloorPerMonth 1 -Baseline 50
Assert-Equal 2.9 $tB.vsBaseline 'vsBaseline = today - linha-base' -Tolerance 0.0001

$tAlt = Get-WMSeriesTrend -Points $pBuraco -Day '2026-12-16' -MinDays 10 -FloorPerMonth 1
Assert-Equal 15 $tAlt.n30 'dias alternados: n30 = 15'
Assert-NotNull $tAlt.slopePerMonth 'com MinDays 10, 15 dias bastam'

$tPouco = Get-WMSeriesTrend -Points $pBuraco -Day '2026-12-16' -MinDays 20 -FloorPerMonth 1
Assert-Null $tPouco.trend 'com MinDays 20, 15 dias não bastam: trend nulo'
Assert-Null $tPouco.slopePerMonth 'e slopePerMonth nulo'
Assert-True ($tPouco.significant -eq $false) 'e não significativa'
Assert-True ([string]$tPouco.reason -match '^n30 = 15 < 20$') "motivo declarado (veio '$($tPouco.reason)')"

$tLimite = Get-WMSeriesTrend -Points $pBuraco -Day '2026-12-16' -MinDays 15 -FloorPerMonth 1
Assert-NotNull $tLimite.trend 'n30 igual a MinDays basta (limite inclusivo)'

$pLento = New-Pontos -Fim '2026-12-16' -Quantos 30 -Base 50 -PorDia (0.5 / 30)
$tLento = Get-WMSeriesTrend -Points $pLento -Day '2026-12-16' -MinDays 10 -FloorPerMonth 1
Assert-Equal 'estavel' $tLento.trend '0,5/mês abaixo do piso 1: estável'
Assert-True ($tLento.significant -eq $false) 'e não significativa'

$pCai = New-Pontos -Fim '2026-12-16' -Quantos 30 -Base 50 -PorDia (-2 / 30)
Assert-Equal 'descendo' (Get-WMSeriesTrend -Points $pCai -Day '2026-12-16' -MinDays 10 -FloorPerMonth 1).trend '-2/mês com piso 1: descendo'

$semHoje = @($p30 | Where-Object { $_.day -ne '2026-12-16' })
$tSem = Get-WMSeriesTrend -Points $semHoje -Day '2026-12-16' -MinDays 10 -FloorPerMonth 1
Assert-Null $tSem.today 'dia sem ponto: today nulo'
Assert-NotNull $tSem.med7 'mas med7 sai dos outros dias'
Assert-Equal 6 $tSem.n7 'e n7 conta só os dias com ponto'

$velho = @(@{ day = '2026-08-01'; v = 1000 }) + $p30
$tV = Get-WMSeriesTrend -Points $velho -Day '2026-12-16' -MinDays 10 -FloorPerMonth 1
Assert-Equal 30 $tV.n90 'ponto de mais de 90 dias fica fora de n90'
Assert-LessThan $tV.med90 100 'e fora da mediana de 90 dias'

$futuro = $p30 + @(@{ day = '2026-12-20'; v = 1000 })
$tF = Get-WMSeriesTrend -Points $futuro -Day '2026-12-16' -MinDays 10 -FloorPerMonth 1
Assert-Equal 30 $tF.n30 'ponto depois de -Day não entra'

$tVazio = Get-WMSeriesTrend -Points @() -Day '2026-12-16' -MinDays 10 -FloorPerMonth 1
Assert-Null $tVazio.trend 'série vazia: trend nulo'
Assert-Null $tVazio.med30 'série vazia: med30 nulo, nunca zero'

# ---------------------------------------------------------------------------
Start-TestGroup 'Ruído e degrau não viram tendência'

# Ruído: alterna 2000/5000 com deriva pequena. A reta de mínimos quadrados sai
# com inclinação "grande", mas indistinguível do ruído.
$ruido = New-Object System.Collections.ArrayList
$dRu = [datetime]'2026-11-17'
for ($i = 0; $i -lt 30; $i++) {
    $v = $(if ($i % 2) { 5000 } else { 2000 }) - 5 * $i
    if ($i -in 3, 8, 21, 26) { $v = 5000 - 5 * $i }
    [void]$ruido.Add(@{ day = $dRu.AddDays($i).ToString('yyyy-MM-dd'); v = $v })
}
$tR = Get-WMSeriesTrend -Points $ruido.ToArray() -Day '2026-12-16' -MinDays 10 -FloorPerMonth 50
Assert-True ($tR.significant -eq $false) "ruído alto não é tendência significativa (slope $($tR.slopePerMonth), t $($tR.tStat))"
Assert-Equal 'estavel' $tR.trend 'e sai estável'
Assert-NotNull $tR.tStat 'a estatística t é declarada'

$tLimpo = Get-WMSeriesTrend -Points $p30 -Day '2026-12-16' -MinDays 10 -FloorPerMonth 1
Assert-GreaterThan ([math]::Abs($tLimpo.tStat)) 2 'reta limpa tem |t| alto'

# Degrau: 15 dias perto de 200, depois 15 dias perto de 1150 (troca de disco).
$degrau = New-Object System.Collections.ArrayList
for ($i = 0; $i -lt 30; $i++) {
    $v = $(if ($i -lt 15) { 200 } else { 1150 }) + $(if ($i % 2) { 1 } else { -1 })
    [void]$degrau.Add(@{ day = $dRu.AddDays($i).ToString('yyyy-MM-dd'); v = $v })
}
$tD = Get-WMSeriesTrend -Points $degrau.ToArray() -Day '2026-12-16' -MinDays 10 -FloorPerMonth 1
Assert-NotNull $tD.levelShift 'mudança de nível detectada'
Assert-Equal '2026-12-02' $tD.levelShift.day 'no dia do salto'
Assert-Equal 200 $tD.levelShift.before 'nível antes' -Tolerance 1
Assert-Equal 1150 $tD.levelShift.after 'nível depois' -Tolerance 1
Assert-Equal 'estavel' $tD.trend 'depois do degrau a série é estável, não "subindo"'
Assert-Equal 15 $tD.nTrend 'a tendência usa só os 15 dias depois do degrau'

$degrauCurto = @($degrau.ToArray() | Select-Object -First 25)
$tDc = Get-WMSeriesTrend -Points $degrauCurto -Day '2026-12-11' -MinDays 12 -FloorPerMonth 1
Assert-Null $tDc.trend 'degrau recente demais (10 dias depois, MinDays 12): sem tendência'
Assert-True ([string]$tDc.reason -match 'mudança de nível em 2026-12-02') "e o motivo cita o degrau (veio '$($tDc.reason)')"

$tSemDegrau = Get-WMSeriesTrend -Points $p30 -Day '2026-12-16' -MinDays 10 -FloorPerMonth 1
Assert-Null $tSemDegrau.levelShift 'reta contínua não é confundida com degrau'
Assert-Equal 30 $tSemDegrau.nTrend 'e usa os 30 dias'

$miudo = @($degrau.ToArray() | ForEach-Object { @{ day = $_.day; v = $(if ($_.v -gt 500) { 601.1 } else { 601.0 }) } })
$tM = Get-WMSeriesTrend -Points $miudo -Day '2026-12-16' -MinDays 10 -FloorPerMonth 1
Assert-Null $tM.levelShift 'salto de 0,1 GB com piso de 1 GB não é degrau, mesmo com dispersão zero'

# ---------------------------------------------------------------------------
Start-TestGroup 'Dossiê de fixture'


$fx = Join-Path ([System.IO.Path]::GetTempPath()) ('wm-dossie-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
foreach ($sub in 'data\rollup', 'data\exam', 'data\findings', 'data\baseline') {
    New-Item -ItemType Directory -Path (Join-Path $fx $sub) -Force | Out-Null
}
function Save-Json { param($Obj, [string]$Rel) ($Obj | ConvertTo-Json -Depth 12) | Set-Content -LiteralPath (Join-Path $fx $Rel) -Encoding UTF8 }

$dFimFx = [datetime]'2026-12-16'
for ($i = 0; $i -lt 40; $i++) {
    if ($i -eq 20) { continue }    # um dia sem rollup
    $dia = $dFimFx.AddDays(-(39 - $i)).ToString('yyyy-MM-dd')
    $tempC = [ordered]@{ b00 = @{ n = 900; p50 = 40 } }
    if ($i -ge 32) { $tempC.b75 = @{ n = 30; p50 = 70 } }    # carga alta só em 8 dias
    $vol = [ordered]@{ 'C:' = @{ n = 1000; p50 = (500 - 0.1 * $i) } }
    if ($i -ge 37) { $vol.'F:' = @{ n = 1000; p50 = 30 } }    # pendrive: 3 dias
    Save-Json -Rel "data\rollup\$dia.json" -Obj ([ordered]@{
        v = 2; host = 'FX'; day = $dia; reboots = $(if ($i -eq 38) { 1 } else { 0 })
        cpu = @{ mhzByLoad = @{ b00 = @{ n = 900; p50 = 3200 } }; outOfBand = 0 }
        mem = @{ usedPct = @{ n = 1000; p50 = 30 }; commitPct = @{ n = 1000; p50 = 32 }; poolNonpagedMB = @{ n = 1000; p50 = 2200 }; poolPagedMB = @{ n = 1000; p50 = 2500 } }
        sto = @{ volFreeGB = $vol; diskBusyPct = @{ '1 C:' = @{ n = 1000; p50 = 2 } } }
        gpu = @{ '0' = @{ tempCByLoad = $tempC; throttle = @{ thermal = 0 }; highLoadRuns = 0 } }
    })
}
Save-Json -Rel 'data\exam\2026-12-10.json' -Obj @{
    v = 1; at = '2026-12-10T05:00:00-03:00'
    evt = @{ windowDays = 30; unexpectedShutdowns = 2; wheaErrors = 0; kernelPower41 = 2 }
    smt = @{ readErrorsMax = 0; disks = @(@{ id = '1'; name = 'NVMe'; temperatureC = 44 }) }
}

$cfgFx = Get-WMConfig
$dos = New-WMDossier -Root $fx -Day '2026-12-16' -Config $cfgFx

Assert-Equal 'descendo' $dos.series['vol.C:.freeGB'].trend 'C: perdendo 3 GB/mês: descendo'
Assert-GreaterThan $dos.series['vol.C:.freeGB'].daysToFloor 0 'e com projeção de dias até o piso'
Assert-Equal 'armazenamento' $dos.series['vol.C:.freeGB'].area 'volume pertence à área armazenamento'
Assert-Equal 'GB' $dos.series['vol.C:.freeGB'].unit 'e tem unidade GB'
Assert-Equal 'down' $dos.series['vol.C:.freeGB'].worse 'espaço livre piora descendo'
Assert-Equal 'up' $dos.series['gpu0.tempC.b00'].worse 'temperatura piora subindo'
Assert-Equal 'down' $dos.series['cpu.mhz.b00'].worse 'clock piora descendo'
Assert-Equal 'up' $dos.series['mem.poolPagedMB'].worse 'pool piora subindo'
Assert-Equal 29 $dos.series['vol.C:.freeGB'].n30 'o dia sem rollup só reduz o n (29 de 30)'
Assert-Null $dos.series['gpu0.tempC.b75'].trend 'faixa alta da GPU com 8 dias: sem tendência'
Assert-True (@($dos.gaps | Where-Object { $_ -like '*gpu0.tempC.b75*' }).Count -eq 1) 'e a lacuna é declarada em gaps'
Assert-Equal 'estavel' $dos.series['gpu0.tempC.b00'].trend 'faixa ociosa constante: estável'
Assert-Equal 'gpu' $dos.series['gpu0.tempC.b00'].area 'temperatura da GPU pertence à área gpu'
Assert-Null $dos.series['vol.F:.freeGB'].trend 'pendrive com 3 dias: sem tendência'
Assert-True (-not $dos.series['vol.F:.freeGB'].Contains('daysToFloor')) 'e sem projeção de esgotamento'
Assert-Equal 2 @($dos.coverage.neverMeasured).Count 'duas coisas nunca medidas declaradas'
Assert-True (@($dos.gaps | Where-Object { $_ -like '*temperatura de núcleo da CPU*' }).Count -eq 1) 'o que nunca foi medido também está em gaps'
Assert-Equal 2 $dos.events[0].unexpectedShutdowns30d 'a semana do exame traz os desligamentos da janela de 30 dias'
Assert-Equal 1 $dos.events[0].reboots 'reinícios da semana somados dos rollups'
Assert-Null $dos.events[1].unexpectedShutdowns30d 'semana sem exame: nulo, não zero'
Assert-Equal 13 @($dos.events).Count '13 semanas de eventos'
Assert-NotNull $dos.series['smart.1.tempC'] 'temperatura SMART do disco vira série'
Assert-NotNull $dos.series['mem.poolNonpagedMB'] 'pool não paginado vira série'
Assert-NotNull $dos.series['cpu.mhz.b00'] 'clock da CPU por faixa vira série'
Assert-Equal 29 $dos.coverage.examMissing30 'exames ausentes nos últimos 30 dias contados'

$chaves = @($dos.series.Keys)
$ordenadas = @($chaves | Sort-Object)
Assert-True ((($chaves -join '|') -ceq ($ordenadas -join '|'))) 'chaves de series em ordem estável'

& (Join-Path $root 'src\Invoke-Dossie.ps1') -Day '2026-12-16' -Root $fx -Quiet | Out-Null
$gravado = Join-Path $fx 'data\dossie\2026-12-16.json'
Assert-True (Test-Path -LiteralPath $gravado) 'o driver grava data\dossie\<dia>.json'
$relido = Get-Content -LiteralPath $gravado -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-Equal '2026-12-16' $relido.day 'o arquivo relido traz o dia'
Assert-Equal $chaves.Count @($relido.series.PSObject.Properties).Count 'e as mesmas séries'
$saida = (& (Join-Path $root 'src\Invoke-Dossie.ps1') -Day '2026-12-16' -Root $fx) -join "`n"
Assert-True ($saida -match 'DOSSIE: gravado 2026-12-16 \(\d+ séries, \d+ lacunas\)') "o driver declara o que gravou (veio '$saida')"

Remove-Item -LiteralPath $fx -Recurse -Force -ErrorAction SilentlyContinue

Show-TestSummary

exit (Get-TestExitCode)
