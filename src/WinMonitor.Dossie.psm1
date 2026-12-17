#requires -Version 5.1
<#
    Dossiê de tendências.

    O parecer de tendência só lê isto. Toda conta é feita AQUI, de forma
    determinística e testada, para que o modelo nunca precise calcular nada:
    ele interpreta números prontos, e a conferência numérica recusa qualquer
    número que não esteja no dossiê.

    "NÃO SEI" É RESPOSTA. Uma série com poucos dias sai com trend = $null e o
    motivo escrito, nunca com uma inclinação tirada de meia dúzia de pontos. A
    GPU chega à carga alta em cerca de um dia a cada cinco; uma reta por dois
    desses dias seria ruído apresentado como diagnóstico.
#>

Import-Module (Join-Path $PSScriptRoot 'WinMonitor.Rollup.psm1')

function ConvertTo-WMDia {
    param([string]$Day)
    [datetime]::ParseExact($Day, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
}

<#
    Inclinação por mínimos quadrados, em unidades por 30 dias.

    x é a distância REAL em dias desde o primeiro ponto, não o índice: com
    buracos na série (dias em que a carga não chegou à faixa), usar o índice
    comprimiria o tempo e inflaria a inclinação.
#>
function Get-WMSlopePerMonth {
    param([object[]]$Points)
    $pts = @($Points | Where-Object { $_ -and $null -ne (ConvertTo-WMNumber $_.v) })
    $n = $pts.Count
    if ($n -lt 2) { return @{ slope = $null; n = $n } }

    $d0 = (@($pts | ForEach-Object { ConvertTo-WMDia $_.day }) | Measure-Object -Minimum).Minimum
    $xs = @($pts | ForEach-Object { ((ConvertTo-WMDia $_.day) - $d0).TotalDays })
    $ys = @($pts | ForEach-Object { [double](ConvertTo-WMNumber $_.v) })

    $mx = ($xs | Measure-Object -Average).Average
    $my = ($ys | Measure-Object -Average).Average
    $sxx = 0.0; $sxy = 0.0
    for ($i = 0; $i -lt $n; $i++) {
        $dx = $xs[$i] - $mx
        $sxx += $dx * $dx
        $sxy += $dx * ($ys[$i] - $my)
    }
    if ($sxx -eq 0) { return @{ slope = $null; n = $n; t = $null } }

    <#
        Estatística t da inclinação: inclinação dividida pelo seu erro padrão.
        Uma série que oscila 3000 MHz de um dia para outro produz uma reta de
        mínimos quadrados com inclinação "grande" que é só ruído; |t| baixo é
        como se distingue isso de uma deriva de verdade.
    #>
    $b = $sxy / $sxx
    $a = $my - $b * $mx
    $t = $null
    if ($n -gt 2) {
        $sse = 0.0
        for ($i = 0; $i -lt $n; $i++) { $e = $ys[$i] - ($a + $b * $xs[$i]); $sse += $e * $e }
        $se = [math]::Sqrt($sse / ($n - 2) / $sxx)
        $t = if ($se -eq 0) { if ($b -eq 0) { 0.0 } else { [math]::Sign($b) * 999.0 } } else { [math]::Max(-999.0, [math]::Min(999.0, $b / $se)) }
        $t = Get-WMRound $t 2
    }
    @{ slope = (Get-WMRound ($b * 30) 3); n = $n; t = $t }
}

<#
    Mudança de nível: um degrau, não uma rampa. Uma faxina de 900 GB, um disco
    trocado, uma carga de trabalho que mudou de vez. Uma reta passada por cima
    de um degrau diz "subindo 1400 GB por mês", o que é falso nos dois
    segmentos.

    Critérios, todos necessários, sobre os pontos em ordem de dia:
      - cada lado com pelo menos 5 pontos;
      - diferença das medianas de pelo menos -MinJump (o piso da unidade);
      - diferença das medianas pelo menos 6 vezes a dispersão típica (MAD dos
        resíduos em torno da mediana de cada lado);
      - o salto entre os dois pontos vizinhos da fronteira é pelo menos metade
        da diferença: é isso que separa degrau de rampa, onde cada passo é
        pequeno.
    Entre os candidatos, vence o de maior razão diferença/dispersão.
#>
function Find-WMLevelShift {
    param([object[]]$Points, [double]$MinJump = 0)
    $pts = @($Points | Sort-Object { $_.day })
    $n = $pts.Count
    if ($n -lt 10) { return $null }
    $vals = [double[]]@($pts | ForEach-Object { [double]$_.v })
    $melhor = $null; $melhorScore = 0.0
    for ($k = 5; $k -le $n - 5; $k++) {
        $A = $vals[0..($k - 1)]; $B = $vals[$k..($n - 1)]
        $mA = Get-WMPercentile -Values $A -P 50
        $mB = Get-WMPercentile -Values $B -P 50
        $dif = $mB - $mA
        # Degrau menor que o piso da unidade não muda nada que se leia.
        if ($dif -eq 0 -or [math]::Abs($dif) -lt $MinJump) { continue }
        $res = @($A | ForEach-Object { [math]::Abs($_ - $mA) }) + @($B | ForEach-Object { [math]::Abs($_ - $mB) })
        $mad = Get-WMPercentile -Values $res -P 50
        $score = [math]::Abs($dif) / [math]::Max([double]$mad, 1e-9)
        $salto = [math]::Abs($vals[$k] - $vals[$k - 1])
        if ($score -ge 6 -and $salto -ge 0.5 * [math]::Abs($dif) -and $score -gt $melhorScore) {
            $melhorScore = $score
            $melhor = [ordered]@{ index = $k; day = $pts[$k].day; before = (Get-WMRound $mA 3); after = (Get-WMRound $mB 3) }
        }
    }
    $melhor
}

function Get-WMPontosNaJanela {
    param([object[]]$Points, [datetime]$Fim, [int]$Dias)
    $ini = $Fim.AddDays(-($Dias - 1))
    , @($Points | Where-Object {
        $_ -and $null -ne (ConvertTo-WMNumber $_.v) -and
        ($d = ConvertTo-WMDia $_.day) -ge $ini -and $d -le $Fim
    })
}

function Get-WMMediana {
    param([object[]]$Points)
    if (-not $Points -or $Points.Count -eq 0) { return $null }
    Get-WMRound (Get-WMPercentile -Values @($Points | ForEach-Object { $_.v }) -P 50) 3
}

function Get-WMSeriesTrend {
    param(
        [object[]]$Points,
        [Parameter(Mandatory)][string]$Day,
        [Parameter(Mandatory)][int]$MinDays,
        [Parameter(Mandatory)][double]$FloorPerMonth,
        $Baseline
    )
    $fim = ConvertTo-WMDia $Day
    $j7  = Get-WMPontosNaJanela -Points $Points -Fim $fim -Dias 7
    $j30 = Get-WMPontosNaJanela -Points $Points -Fim $fim -Dias 30
    $j90 = Get-WMPontosNaJanela -Points $Points -Fim $fim -Dias 90

    $hoje = $null
    $pHoje = @($j7 | Where-Object { $_.day -eq $Day })
    if ($pHoje.Count -gt 0) { $hoje = Get-WMRound ([double](ConvertTo-WMNumber $pHoje[-1].v)) 3 }

    $vsBase = $null
    $nBase = ConvertTo-WMNumber $Baseline
    if ($null -ne $hoje -and $null -ne $nBase) { $vsBase = Get-WMRound ($hoje - $nBase) 3 }

    $r = [ordered]@{
        today         = $hoje
        med7          = Get-WMMediana $j7
        med30         = Get-WMMediana $j30
        med90         = Get-WMMediana $j90
        n7            = $j7.Count
        n30           = $j30.Count
        n90           = $j90.Count
        vsBaseline    = $vsBase
        slopePerMonth = $null
        tStat         = $null
        nTrend        = $j30.Count
        levelShift    = $null
        significant   = $false
        trend         = $null
        reason        = $null
    }

    if ($j30.Count -lt $MinDays) {
        $r.reason = "n30 = $($j30.Count) < $MinDays"
        return $r
    }
    $base = $j30
    $deg = Find-WMLevelShift -Points $j30 -MinJump $FloorPerMonth
    if ($deg) {
        $r.levelShift = [ordered]@{ day = $deg.day; before = $deg.before; after = $deg.after }
        $base = @($j30 | Sort-Object { $_.day } | Select-Object -Skip $deg.index)
        $r.nTrend = $base.Count
        if ($base.Count -lt $MinDays) {
            $r.reason = "mudança de nível em $($deg.day) ($($deg.before) -> $($deg.after)); n depois = $($base.Count) < $MinDays"
            return $r
        }
    }
    $s = Get-WMSlopePerMonth -Points $base
    if ($null -eq $s.slope) {
        $r.reason = 'sem variação de dia para calcular inclinação'
        return $r
    }
    $r.slopePerMonth = $s.slope
    $r.tStat         = $s.t
    $r.significant   = ([math]::Abs([double]$s.slope) -ge $FloorPerMonth) -and ($null -ne $s.t) -and ([math]::Abs([double]$s.t) -ge 2)
    $r.trend = if (-not $r.significant) { 'estavel' } elseif ($s.slope -gt 0) { 'subindo' } else { 'descendo' }
    $r
}

# ------------------------------------------------------------------ dossiê ---

function Read-WMJsonSafe {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try { Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null }
}

function Get-WMArquivosDoDia {
    <# Arquivos AAAA-MM-DD.json de $Dir com data em [$Ini, $Fim], como lista de @{ day; path }. #>
    param([string]$Dir, [datetime]$Ini, [datetime]$Fim)
    if (-not (Test-Path -LiteralPath $Dir)) { return }
    @(Get-ChildItem -LiteralPath $Dir -Filter '*.json' -File |
        Where-Object { $_.BaseName -match '^\d{4}-\d{2}-\d{2}$' } |
        Where-Object { ($d = ConvertTo-WMDia $_.BaseName) -ge $Ini -and $d -le $Fim } |
        Sort-Object Name |
        ForEach-Object { @{ day = $_.BaseName; path = $_.FullName } })
}

function Get-WMProp {
    <# Lê um caminho a.b.c num objeto vindo de JSON; $null se qualquer passo faltar. #>
    param($Obj, [string[]]$Path)
    $cur = $Obj
    foreach ($p in $Path) {
        if ($null -eq $cur) { return $null }
        $prop = $cur.PSObject.Properties[$p]
        if (-not $prop) { return $null }
        $cur = $prop.Value
    }
    $cur
}

function Get-WMNomesProp {
    param($Obj)
    if ($null -eq $Obj) { return }
    @($Obj.PSObject.Properties | ForEach-Object { $_.Name })
}

<#
    O que nunca foi medido nesta máquina. Fica escrito aqui, e não inferido,
    porque a ausência de uma série não aparece em série nenhuma: sem esta lista
    o parecer não teria como saber que não sabe.
#>
$script:NuncaMedido = @('temperatura de núcleo da CPU', 'setores realocados')

function New-WMDossier {
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$Day,
        [Parameter(Mandatory)]$Config
    )
    $pc = $Config.parecer
    $minDias = if ($pc -and $pc.minDaysForTrend) { [int]$pc.minDaysForTrend } else { 10 }
    $pisoVol = if ($pc -and $null -ne $pc.volumeFloorGB) { [double]$pc.volumeFloorGB } else { 20 }
    $pisos   = if ($pc) { $pc.floorsPerMonth } else { $null }

    $dFim = ConvertTo-WMDia $Day
    $dIni = $dFim.AddDays(-89)
    $dir  = { param($k) Join-Path $Root ([string]$Config.paths.$k) }

    $rollups = @(Get-WMArquivosDoDia -Dir (& $dir 'rollup') -Ini $dIni -Fim $dFim |
        ForEach-Object { @{ day = $_.day; r = (Read-WMJsonSafe $_.path) } } | Where-Object { $_.r })
    $exames  = @(Get-WMArquivosDoDia -Dir (& $dir 'exam') -Ini $dIni -Fim $dFim |
        ForEach-Object { @{ day = $_.day; r = (Read-WMJsonSafe $_.path) } } | Where-Object { $_.r })
    $base    = Get-WMProp (Read-WMJsonSafe (Join-Path (& $dir 'baseline') 'baseline.json')) @('profile')

    # --- coleta dos pontos: chave -> @{ area; unit; floor; base; pts } ---
    $acc = @{}
    $add = {
        param([string]$Key, [string]$Area, [string]$Unit, [string]$Floor, [string]$Dia, $Valor, $BaseVal)
        if (-not $acc.ContainsKey($Key)) {
            $acc[$Key] = @{ area = $Area; unit = $Unit; floor = $Floor; base = $BaseVal; pts = (New-Object System.Collections.ArrayList) }
        }
        $n = ConvertTo-WMNumber $Valor
        if ($null -ne $n) { [void]$acc[$Key].pts.Add(@{ day = $Dia; v = $n }) }
    }

    foreach ($ro in $rollups) {
        $r = $ro.r; $d = $ro.day
        $mhz = Get-WMProp $r @('cpu', 'mhzByLoad')
        foreach ($b in (Get-WMNomesProp $mhz)) {
            & $add "cpu.mhz.$b" 'cpu' 'MHz' 'mhz' $d (Get-WMProp $mhz @($b, 'p50')) (Get-WMProp $base @('cpu', 'mhzByLoad', $b, 'p50'))
        }
        & $add 'cpu.outOfBand' 'cpu' 'contagem' 'count' $d (Get-WMProp $r @('cpu', 'outOfBand')) $null

        $gpus = Get-WMProp $r @('gpu')
        foreach ($g in (Get-WMNomesProp $gpus)) {
            $gp = $gpus.$g
            foreach ($m in @(
                @{ src = 'tempCByLoad';   nome = 'tempC';   unit = '°C';  floor = 'tempC' }
                @{ src = 'coreMHzByLoad'; nome = 'coreMHz'; unit = 'MHz'; floor = 'mhz' }
                @{ src = 'wattsByLoad';   nome = 'watts';   unit = 'W';   floor = 'w' }
                @{ src = 'fanPctByLoad';  nome = 'fanPct';  unit = '%';   floor = 'pct' })) {
                $porFaixa = Get-WMProp $gp @($m.src)
                foreach ($b in (Get-WMNomesProp $porFaixa)) {
                    & $add "gpu$g.$($m.nome).$b" 'gpu' $m.unit $m.floor $d (Get-WMProp $porFaixa @($b, 'p50')) (Get-WMProp $base @('gpu', $g, $m.src, $b, 'p50'))
                }
            }
            & $add "gpu$g.throttle" 'gpu' 'contagem' 'count' $d (Get-WMProp $gp @('throttle', 'thermal')) $null
            & $add "gpu$g.highLoadRuns" 'gpu' 'contagem' 'count' $d (Get-WMProp $gp @('highLoadRuns')) $null
        }

        foreach ($m in @(
            @{ k = 'usedPct'; unit = '%'; floor = 'pct' }, @{ k = 'commitPct'; unit = '%'; floor = 'pct' },
            @{ k = 'poolNonpagedMB'; unit = 'MB'; floor = 'mb' }, @{ k = 'poolPagedMB'; unit = 'MB'; floor = 'mb' })) {
            & $add "mem.$($m.k)" 'memoria' $m.unit $m.floor $d (Get-WMProp $r @('mem', $m.k, 'p50')) (Get-WMProp $base @('mem', $m.k, 'p50'))
        }

        $vols = Get-WMProp $r @('sto', 'volFreeGB')
        foreach ($v in (Get-WMNomesProp $vols)) {
            & $add "vol.$v.freeGB" 'armazenamento' 'GB' 'gb' $d (Get-WMProp $vols @($v, 'p50')) $null
        }
        $busy = Get-WMProp $r @('sto', 'diskBusyPct')
        foreach ($k in (Get-WMNomesProp $busy)) {
            & $add "disk.$k.busyPct" 'armazenamento' '%' 'pct' $d (Get-WMProp $busy @($k, 'p50')) $null
        }
    }

    foreach ($ex in $exames) {
        foreach ($dk in @(Get-WMProp $ex.r @('smt', 'disks'))) {
            if ($dk) { & $add "smart.$($dk.id).tempC" 'armazenamento' '°C' 'tempC' $ex.day $dk.temperatureC $null }
        }
        & $add 'smart.readErrorsMax' 'armazenamento' 'contagem' 'count' $ex.day (Get-WMProp $ex.r @('smt', 'readErrorsMax')) $null
    }

    # --- tendência de cada série ---
    $series = [ordered]@{}
    $lacunas = New-Object System.Collections.ArrayList
    foreach ($nm in $script:NuncaMedido) { [void]$lacunas.Add("nunca medido: $nm") }
    foreach ($key in @($acc.Keys | Sort-Object)) {
        $a = $acc[$key]
        $piso = 1.0
        if ($pisos -and $null -ne $pisos.($a.floor)) { $piso = [double]$pisos.($a.floor) }
        $t = Get-WMSeriesTrend -Points $a.pts.ToArray() -Day $Day -MinDays $minDias -FloorPerMonth $piso -Baseline $a.base
        <#
            worse: o sentido em que a série piora. Espaço livre e clock pioram
            descendo; temperatura, uso, pool, ventoinha, potência e contagens,
            subindo. A conferência do parecer só aceita "deteriorando" com uma
            série significativa andando NESTE sentido.
        #>
        $pior = if ($a.unit -eq 'GB' -or $a.unit -eq 'MHz') { 'down' } else { 'up' }
        $s = [ordered]@{ area = $a.area; unit = $a.unit; worse = $pior }
        foreach ($k in $t.Keys) { $s[$k] = $t[$k] }
        if ($key -like 'vol.*' -and $s.trend -eq 'descendo') {
            $atual = if ($null -ne $s.today) { $s.today } else { $s.med7 }
            if ($null -ne $atual) {
                $s.daysToFloor = [int][math]::Max(0, [math]::Round(($atual - $pisoVol) / (-[double]$s.slopePerMonth) * 30))
            }
        }
        if ($null -eq $s.trend) { [void]$lacunas.Add("série $key sem tendência: $($s.reason)") }
        $series[$key] = $s
    }

    # --- eventos por semana ---
    $eventos = New-Object System.Collections.ArrayList
    for ($w = 0; $w -lt 13; $w++) {
        $wFim = $dFim.AddDays(-7 * $w); $wIni = $wFim.AddDays(-6)
        $naSemana = { param($dia) ($x = ConvertTo-WMDia $dia) -ge $wIni -and $x -le $wFim }
        $rs = @($rollups | Where-Object { & $naSemana $_.day })
        $reb = $null
        if ($rs.Count -gt 0) { $reb = 0; foreach ($x in $rs) { $n = ConvertTo-WMNumber $x.r.reboots; if ($null -ne $n) { $reb += $n } } }
        $ult = @($exames | Where-Object { & $naSemana $_.day }) | Select-Object -Last 1
        $ev = if ($ult) { Get-WMProp $ult.r @('evt') } else { $null }
        [void]$eventos.Add([ordered]@{
            weekEnd                = $wFim.ToString('yyyy-MM-dd')
            daysWithRollup         = $rs.Count
            reboots                = $reb
            unexpectedShutdowns30d = Get-WMProp $ev @('unexpectedShutdowns')
            whea30d                = Get-WMProp $ev @('wheaErrors')
            kernelPower41_30d      = Get-WMProp $ev @('kernelPower41')
        })
    }

    # --- cobertura e histórico de achados ---
    $d30 = $dFim.AddDays(-29)
    $exDias = @{}; foreach ($ex in $exames) { $exDias[$ex.day] = $true }
    $semExame = 0
    for ($i = 0; $i -lt 30; $i++) { if (-not $exDias.ContainsKey($d30.AddDays($i).ToString('yyyy-MM-dd'))) { $semExame++ } }

    $cegos = 0
    $hist = @{}
    foreach ($fa in (Get-WMArquivosDoDia -Dir (& $dir 'findings') -Ini $dFim.AddDays(-90) -Fim $dFim)) {
        $f = Read-WMJsonSafe $fa.path
        if (-not $f) { continue }
        <#
            So blind = $true EXPLICITO conta. Diferente de Test-WMBlind (Report),
            que, sem o campo, cai em 'not complete': achados gravados antes da
            correcao do cego (commit 5065353) nao tem blind, e ler 'incompleto'
            como cegueira traria de volta o falso 'cego todo dia' para o dossie.
        #>
        if ((ConvertTo-WMDia $fa.day) -ge $d30 -and (Get-WMProp $f @('coverage', 'blind')) -eq $true) { $cegos++ }
        $ids = @($f.findings | Where-Object { $_ } | ForEach-Object { [string]$_.ruleId } | Select-Object -Unique)
        foreach ($id in $ids) {
            if (-not $hist.ContainsKey($id)) { $hist[$id] = @{ days = 0; first = $fa.day; last = $fa.day } }
            $hist[$id].days++; $hist[$id].last = $fa.day
        }
    }
    $achados = @($hist.Keys | Sort-Object | ForEach-Object {
        [ordered]@{ id = $_; days = $hist[$_].days; first = $hist[$_].first; last = $hist[$_].last } })

    $hostNome = $env:COMPUTERNAME
    if ($rollups.Count -gt 0 -and $rollups[-1].r.host) { $hostNome = [string]$rollups[-1].r.host }

    [ordered]@{
        v        = 1
        host     = $hostNome
        day      = $Day
        madeAt   = (Get-Date).ToString('o')
        windows  = [ordered]@{ short = 7; mid = 30; long = 90 }
        series   = $series
        events   = $eventos.ToArray()
        coverage = [ordered]@{ blindDays30 = $cegos; examMissing30 = $semExame; neverMeasured = $script:NuncaMedido }
        findings = $achados
        gaps     = $lacunas.ToArray()
    }
}

Export-ModuleMember -Function Get-WMSlopePerMonth, Get-WMSeriesTrend, New-WMDossier
