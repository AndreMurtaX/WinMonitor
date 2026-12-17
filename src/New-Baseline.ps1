#requires -Version 5.1
<#
    Congela a linha-base — a referência contra a qual toda deriva futura é medida.

    A JANELA É UMA SÓ
    -----------------
    Uma versão anterior media elegibilidade sobre TODOS os agregados já
    existentes e construía o perfil sobre os ÚLTIMOS 14 arquivos brutos. Nada
    garantia que os dois conjuntos se referissem ao mesmo período, e o resultado
    medido foi uma linha-base congelada SEM a faixa de carga alta — a faixa que
    é o motivo de o projeto existir — declarando 80 janelas de evidência.

    Aqui a janela é determinada primeiro, e tanto a elegibilidade quanto o
    perfil saem dela.

    ELEGIBILIDADE
    -------------
    Exige 14 dias E pelo menos 20 janelas de carga alta sustentada, ambos DENTRO
    da janela. As duas condições, não uma: 14 dias de máquina ociosa não
    caracterizam comportamento térmico nenhum, e 20 rajadas em três dias não
    capturam variação de temperatura ambiente ao longo das semanas.

    E o perfil resultante precisa realmente conter a faixa de carga alta. Sem
    ela não há contra o que comparar, e uma linha-base que não serve para
    comparar é pior que nenhuma — porque parece que serve.

    Antes disso o agente responde "ainda não sei", que é honesto.

    REFAZER É MANUAL, E EXIGE MOTIVO
    --------------------------------
    De propósito. Depois de limpar o gabinete, a queda de temperatura é
    INFORMAÇÃO, não ruído a ser absorvido em silêncio por uma janela móvel. Quem
    manda a referência andar é você, dizendo por quê, e a anterior vai para o
    arquivo em vez do lixo.

    O MODO DA CADEIA DIÁRIA: -IfMissing
    -----------------------------------
    A regra acima ficou sem a outra metade, e o custo foi medido: em 17/12 a
    janela era elegível havia semanas, 97 dias de ronda, e nenhuma linha-base.
    Congelar a PRIMEIRA era um passo manual que nenhuma tarefa executava, e as
    regras relativas caíram em "sem linha-base" todos os dias, em silêncio.

    -IfMissing é o que a cadeia diária chama. Ele congela só quando NÃO há
    linha-base, e só se a elegibilidade passar. Havendo uma, não toca nela:
    refazer continua sendo o gesto manual descrito acima. E não aceita -Force,
    porque uma tarefa agendada forçando referência sobre dado insuficiente é
    exatamente a fraqueza que este script existe para recusar.

    Nesse modo, "ainda não dá" é o estado normal dos primeiros 14 dias, e não
    vira Write-Warning, que reprovaria a cadeia todo dia por motivo nenhum.
    Em troca, o script termina SEMPRE com uma linha de desfecho, que a cadeia
    confere:

        LINHA-BASE: existente  (...)
        LINHA-BASE: congelada  (...)
        LINHA-BASE: aguardando - <o que falta>

    Uso:
      .\src\New-Baseline.ps1 -CheckOnly
      .\src\New-Baseline.ps1 -Reason "primeira linha-base"
      .\src\New-Baseline.ps1 -Reason "limpeza do gabinete e troca de pasta"
      .\src\New-Baseline.ps1 -IfMissing -Reason "..."      (o que a cadeia diária roda)
#>
[CmdletBinding()]
param(
    [string]$Reason,
    [int]$WindowDays = 14,
    [int]$MinDays = 14,
    [int]$MinHighLoadRuns = 20,
    [int]$MinSamplesPerDay = 60,
    [switch]$Force,
    [switch]$CheckOnly,
    [switch]$IfMissing
)

$ErrorActionPreference = 'Stop'

if ($IfMissing -and $Force) {
    Write-Warning '-IfMissing não aceita -Force: a congelada automática nunca força referência sobre dado insuficiente. Para forçar, rode à mão, sem -IfMissing, e assuma a fraqueza.'
    return
}

Import-Module (Join-Path $PSScriptRoot 'WinMonitor.psm1')        -Force
Import-Module (Join-Path $PSScriptRoot 'WinMonitor.Rollup.psm1') -Force

$cfg     = Get-WMConfig
$rawDir  = Get-WMPath $cfg.paths.patrol
$rollDir = Get-WMPath $cfg.paths.rollup
$baseDir = Confirm-WMDirectory (Get-WMPath $cfg.paths.baseline)

$DAY_RE = '^\d{4}-\d{2}-\d{2}$'
$today  = Get-WMDayId

<#
    Recusa por falta de dado. Fora da cadeia é aviso, como sempre foi: quem
    rodou à mão pediu uma linha-base e precisa saber por que não veio. Dentro
    dela (-IfMissing) é o desfecho 'aguardando', declarado numa linha só.
#>
function Write-Recusa {
    param([string]$Aviso, [string]$Curto)
    if ($IfMissing) { "LINHA-BASE: aguardando - $Curto" } else { Write-Warning $Aviso }
}

# --------------------------------------------- -IfMissing: já existe? -------

<#
    Antes de tudo, e antes de olhar dado nenhum: havendo linha-base, o modo da
    cadeia termina aqui. Conferir depois da elegibilidade faria a cadeia
    recalcular a janela inteira todo dia para não usar o resultado.
#>
$alvoExistente = Join-Path $baseDir 'baseline.json'
if ($IfMissing -and (Test-Path -LiteralPath $alvoExistente)) {
    $janela = ''
    try {
        $bx = Get-Content -LiteralPath $alvoExistente -Raw -Encoding UTF8 | ConvertFrom-Json
        $janela = " ({0} a {1}, congelada em {2})" -f $bx.window.from, $bx.window.to, $bx.createdAt
    } catch {
        # Ilegível não é ausente: refazer em cima apagaria a evidência do defeito.
        # Quem decide o que fazer com ela é uma pessoa, à mão.
        Write-Warning "baseline.json existe e está ilegível - a cadeia NÃO a substitui. Confira o arquivo e, se for o caso, refaça à mão com -Reason."
        return
    }
    "LINHA-BASE: existente$janela - refazer é manual, com -Reason"
    return
}

# ------------------------------------------------------------- a janela -----

if (-not (Test-Path -LiteralPath $rawDir)) {
    Write-Recusa "não há dado bruto em $rawDir — a ronda já rodou alguma vez?" 'não há dado bruto de ronda'
    return
}

# Nome estrito e sem o dia corrente, que ainda está sendo escrito e entraria
# como um dia curto que baixa todas as estatísticas da janela.
$rawFiles = @(
    Get-ChildItem -LiteralPath $rawDir -Filter '*.jsonl' -File |
        Where-Object { $_.BaseName -match $DAY_RE -and $_.BaseName -ne $today } |
        Sort-Object Name
)

if ($rawFiles.Count -eq 0) {
    Write-Recusa 'não há nenhum dia completo de ronda ainda.' 'nenhum dia completo de ronda ainda'
    return
}

$window = @($rawFiles | Select-Object -Last $WindowDays)

<#
    O nome NÃO pode ser $windowDays.

    Nomes de variável em PowerShell são case-insensitive, então $windowDays É o
    parâmetro [int]$WindowDays, e atribuir um array a ele lança
    ArgumentTransformationMetadataException e mata o script. Esse defeito
    existiu aqui e ficou invisível porque, sem nenhum dia completo de ronda, a
    execução retornava antes desta linha — o script parecia funcionar
    exatamente porque ainda não havia dado.
#>
$windowIds = @($window | ForEach-Object { $_.BaseName })

# ---------------------------------------------------- elegibilidade ---------

$rollups   = @()
$semRollup = @()
foreach ($d in $windowIds) {
    $p = Join-Path $rollDir "$d.json"
    if (-not (Test-Path -LiteralPath $p)) { $semRollup += $d; continue }
    try {
        $rollups += (Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json)
    } catch {
        # Agregado ilegível é lacuna declarada, não dia que some calado.
        $semRollup += $d
        Write-Warning "agregado ilegível e ignorado: $d.json"
    }
}

# Um dia com três amostras não é um dia. Sem este piso, 14 arquivos de uma
# amostra cada passariam na elegibilidade. Agregado marcado como parcial
# também não conta: descreve um dia que ainda não terminou.
$diasValidos = @($rollups | Where-Object { $_.samples -ge $MinSamplesPerDay -and $_.partial -ne $true })

<#
    Janelas de carga alta contadas em QUALQUER subsistema, não só na CPU.

    Contar apenas a CPU deixava uma máquina GPU-bound — inferência,
    transcodificação, hospedagem de modelos — permanentemente inelegível: a
    placa a 90% o dia inteiro com o processador a 20% produzia 0/20, e a única
    saída era -Force, que grava a fraqueza dentro da linha-base. É o próprio
    módulo contradizendo o comentário que diz "a placa pode estar a 100%
    enquanto o processador dorme".

    Por dia toma-se o MÁXIMO entre os subsistemas, não a soma: quando CPU e GPU
    trabalham juntas, a mesma rajada de trabalho apareceria duas vezes e
    inflaria a evidência.
#>
$runs       = 0
$diasSemRun = 0
$fonteRuns  = @{}

foreach ($r in $diasValidos) {
    $melhor = $null
    $quem   = $null

    if ($r.cpu -and $null -ne $r.cpu.highLoadRuns) {
        $melhor = [int]$r.cpu.highLoadRuns
        $quem   = 'cpu'
    }
    if ($r.gpu) {
        foreach ($idx in $r.gpu.PSObject.Properties.Name) {
            $g = $r.gpu.$idx.highLoadRuns
            if ($null -eq $g) { continue }
            if ($null -eq $melhor -or [int]$g -gt $melhor) {
                $melhor = [int]$g
                $quem   = "gpu$idx"
            }
        }
    }

    if ($null -eq $melhor) { $diasSemRun++; continue }   # nunca medido: não soma como zero
    $runs += $melhor
    if ($quem) {
        if (-not $fonteRuns.ContainsKey($quem)) { $fonteRuns[$quem] = 0 }
        $fonteRuns[$quem] += $melhor
    }
}

$okDays = $diasValidos.Count -ge $MinDays
$okRuns = $runs -ge $MinHighLoadRuns

""
"Janela candidata: {0} a {1}  ({2} arquivo(s) bruto(s))" -f $windowIds[0], $windowIds[-1], $window.Count
"Elegibilidade da linha-base — medida DENTRO desta janela"
"  dias com >= {0,4} amostras : {1,4}  / {2}   {3}" -f $MinSamplesPerDay, $diasValidos.Count, $MinDays, $(if ($okDays) { 'ok' } else { 'ainda não' })
"  janelas de carga alta      : {0,4}  / {1}   {2}" -f $runs, $MinHighLoadRuns, $(if ($okRuns) { 'ok' } else { 'ainda não' })
if ($fonteRuns.Count -gt 0)  { "  origem das janelas         : {0}" -f (($fonteRuns.Keys | Sort-Object | ForEach-Object { "$_=$($fonteRuns[$_])" }) -join ', ') }
if ($semRollup.Count -gt 0)  { "  dias sem agregado utilizável : {0}" -f ($semRollup -join ', ') }
if ($diasSemRun -gt 0)       { "  dias sem medida de carga     : {0}" -f $diasSemRun }
""

if ($CheckOnly) {
    if ($okDays -and $okRuns) { 'Pronto para congelar a linha-base.' }
    else { 'Ainda não há dado suficiente. Deixe a ronda acumular.' }
    return
}

if (-not ($okDays -and $okRuns) -and -not $Force) {
    if ($IfMissing) {
        "LINHA-BASE: aguardando - {0}/{1} dias válidos, {2}/{3} janelas de carga alta" -f $diasValidos.Count, $MinDays, $runs, $MinHighLoadRuns
        return
    }
    Write-Warning @'
Dado insuficiente para uma linha-base honesta.

Congelar agora produziria uma referência que descreve um período curto demais, e
toda comparação futura mediria contra ruído. Deixe a ronda acumular.

Se você tem motivo para forçar mesmo assim (laboratório, teste), use -Force — e
saiba que a referência vai carregar essa fraqueza registrada dentro dela.
'@
    return
}

if ([string]::IsNullOrWhiteSpace($Reason)) {
    Write-Warning 'Informe -Reason. Linha-base sem motivo registrado vira um número órfão que ninguém sabe explicar seis meses depois.'
    return
}

# ------------------------------------------------------------- construção ---

"Recalculando a partir do bruto: {0} dia(s)..." -f $window.Count

$perfil = New-WMDayRollup -Path @($window | ForEach-Object { $_.FullName }) `
                          -DayId ('{0}..{1}' -f $windowIds[0], $windowIds[-1]) `
                          -Bands $cfg.loadBands

if ($null -eq $perfil) {
    Write-Recusa 'a janela não produziu nenhuma amostra utilizável' 'a janela não produziu nenhuma amostra utilizável'
    return
}

<#
    A recusa que a versão anterior não fazia: sem a faixa de carga alta no
    perfil, não existe contra o que comparar a métrica que mais importa. Uma
    linha-base assim parece funcional e não é.
#>
function Test-FaixaAlta {
    param($Banda)
    # n -gt 0 importa: uma faixa pode existir com n=0 quando houve amostras e
    # nenhuma medida legível. Faixa sem medida não serve de referência.
    ($null -ne $Banda) -and ($null -ne $Banda['b75']) -and ([int]$Banda['b75'].n -gt 0)
}

$temFaixaAlta = $false
$motivoFalta  = ''

$gpusSemRef = @()

if ($perfil.gpu -and $perfil.gpu.Count -gt 0) {
    <#
        Havendo GPU, a referência térmica de GPU é obrigatória — o b75 da CPU
        não substitui. Uma versão anterior aceitava esse atalho e congelava uma
        linha-base cuja GPU só tinha a faixa ociosa.

        Mas exigir a faixa alta de TODAS as placas é estrito demais e cria um
        impasse permanente: uma integrada, uma placa só de vídeo ou uma
        secundária ociosa nunca passa de 75%, e a linha-base ficaria impossível
        numa máquina cuja GPU principal tem a referência completa.

        Basta UMA com referência. As demais ficam registradas em
        evidence.gpusWithoutReference, para a camada de parecer saber que não
        tem contra o que comparar aquelas — em vez de descobrir isso tarde e
        comparar contra nada.
    #>
    $comB75 = @()
    foreach ($idx in $perfil.gpu.Keys) {
        if (Test-FaixaAlta $perfil.gpu[$idx].tempCByLoad) { $comB75 += $idx } else { $gpusSemRef += $idx }
    }
    $temFaixaAlta = ($comB75.Count -gt 0)
    if (-not $temFaixaAlta) {
        $motivoFalta = "nenhuma GPU tem medida de temperatura na faixa de carga alta"
    }
} elseif (Test-FaixaAlta $perfil.cpu.mhzByLoad) {
    $temFaixaAlta = $true
} else {
    $motivoFalta = 'não há nenhuma amostra medida na faixa de carga alta'
}

if (-not $temFaixaAlta) {
    if ($IfMissing) {
        "LINHA-BASE: aguardando - recusada: $motivoFalta"
        return
    }
    Write-Warning @"
Linha-base recusada: $motivoFalta.

Ela existe para comparar comportamento sob carga contra a mesma carga meses
depois. Sem a faixa de 75-100% medida, não há contra o que comparar — e uma
linha-base assim pareceria funcional e falharia calada na primeira comparação.

Deixe a máquina trabalhar e a ronda acumular.
"@
    return
}

if ($window.Count -lt $WindowDays) {
    Write-Warning ("a janela tem {0} dia(s), menos que os {1} pedidos — só há isso de bruto disponível." -f $window.Count, $WindowDays)
}

$baseline = [ordered]@{
    v         = 2
    createdAt = Get-WMTimestamp
    reason    = $Reason
    forced    = [bool]($Force -and -not ($okDays -and $okRuns))
    window    = [ordered]@{
        from  = $windowIds[0]
        to    = $windowIds[-1]
        days  = $window.Count
        # Os dias exatos ficam gravados: sem isso, ninguém consegue conferir
        # depois se a evidência descrevia mesmo o período congelado.
        dayList = $windowIds
    }
    evidence  = [ordered]@{
        validDays        = $diasValidos.Count
        highLoadRuns     = $runs
        daysWithoutRollup = $semRollup
        minSamplesPerDay = $MinSamplesPerDay
        # Qual subsistema forneceu as janelas de carga da evidência.
        highLoadRunsBy   = $fonteRuns
        # GPUs que nunca chegaram à faixa de carga alta nesta janela: ficam sem
        # referência térmica, e quem for comparar precisa saber disso.
        gpusWithoutReference = $gpusSemRef
    }
    profile   = $perfil
}

# ------------------------------------------------------------- gravação -----

$target = Join-Path $baseDir 'baseline.json'

# A anterior vai para o arquivo, nunca para o lixo: a sequência de referências
# ao longo do tempo é ela própria um registro de manutenção da máquina.
if (Test-Path -LiteralPath $target) {
    $archDir = Confirm-WMDirectory (Join-Path $baseDir 'archive')
    $stamp   = (Get-Date).ToString('yyyyMMdd-HHmmss', [System.Globalization.CultureInfo]::InvariantCulture)
    Move-Item -LiteralPath $target -Destination (Join-Path $archDir "baseline-$stamp.json") -Force
    "linha-base anterior arquivada em baseline\archive\baseline-$stamp.json"
}

$json = ConvertTo-Json -InputObject ([pscustomobject]$baseline) -Depth 14
[System.IO.File]::WriteAllText($target, $json, (New-Object System.Text.UTF8Encoding($false)))

Write-WMLog -Source 'baseline' -Message "linha-base congelada ($($windowIds[0])..$($windowIds[-1])): $Reason"

""
"Linha-base congelada."
"  janela  : {0} a {1}  ({2} dia(s), {3} amostras)" -f $baseline.window.from, $baseline.window.to, $baseline.window.days, $perfil.samples
"  carga   : {0} janela(s) de carga alta na evidência" -f $runs
"  motivo  : $Reason"
"  arquivo : $target"
""
"LINHA-BASE: congelada ({0} a {1})" -f $baseline.window.from, $baseline.window.to
if ($gpusSemRef.Count -gt 0) {
    Write-Warning ("GPU(s) [{0}] nunca passaram de 75% de carga nesta janela e ficaram SEM referência térmica. Comparações futuras não terão contra o que medi-las. Registrado em evidence.gpusWithoutReference." -f ($gpusSemRef -join ', '))
}
if ($baseline.forced) { Write-Warning 'Congelada com -Force sobre dado insuficiente. A referência carrega essa fraqueza, registrada em forced=true.' }
