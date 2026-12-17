#requires -Version 5.1
<#
    Parecer de tendência: instrução, schema e conferências.

    O parecer é escrito por um modelo, então nada nele é aceito por confiança.
    Cinco conferências determinísticas rodam antes de qualquer entrega:

      forma          as cinco áreas, cada uma uma vez, com valores do enum;
      número         todo número do texto está no dossiê (com a tolerância
                     de arredondamento de sempre);
      sem dado       área cujas séries não têm tendência nenhuma sai como
                     sem_dado, nunca como "estável";
      lacuna         o que nunca foi medido aparece nas lacunas;
      deteriorando   só onde o dossiê marcou uma série como significativa.

    "Lacuna declarada nunca vira 'tudo certo'" vale aqui como regra de código,
    não como pedido ao modelo.
#>

$script:Areas   = @('cpu', 'gpu', 'memoria', 'armazenamento', 'eventos')
$script:Estados = @('estavel', 'atencao', 'deteriorando', 'sem_dado')
$script:Riscos  = @('baixo', 'moderado', 'alto')
$script:Confs   = @('baixa', 'media', 'alta')
$script:CamposArea = @('area', 'estado', 'evidencias', 'vigiar', 'fazer', 'riscoFalhaSeria', 'confianca')

function Get-WMParecerSchema {
    $area = [ordered]@{
        type                 = 'object'
        additionalProperties = $false
        required             = $script:CamposArea
        properties           = [ordered]@{
            area            = @{ type = 'string'; enum = $script:Areas }
            estado          = @{ type = 'string'; enum = $script:Estados }
            evidencias      = @{ type = 'array'; items = @{ type = 'string' } }
            vigiar          = @{ type = 'string' }
            fazer           = @{ type = 'string' }
            riscoFalhaSeria = @{ type = 'string'; enum = $script:Riscos }
            confianca       = @{ type = 'string'; enum = $script:Confs }
        }
    }
    [ordered]@{
        type                 = 'object'
        additionalProperties = $false
        required             = @('resumo', 'areas', 'lacunas')
        properties           = [ordered]@{
            resumo  = @{ type = 'string' }
            areas   = [ordered]@{ type = 'array'; items = $area }
            lacunas = @{ type = 'array'; items = @{ type = 'string' } }
        }
    }
}

function Get-WMParecerSystemPrompt {
@'
Você é o analista de saúde de uma estação Windows monitorada pelo WinMonitor. Escreva em português do Brasil.

Você recebe um DOSSIÊ em JSON com o histórico condensado da máquina: para cada série, o valor do dia, medianas de 7, 30 e 90 dias, inclinação por mês (slopePerMonth), estatística t (tStat), se a tendência é significativa (significant), mudanças de nível (levelShift), dias até o piso de espaço (daysToFloor), eventos por semana, cobertura e histórico de achados.

Sua tarefa: dizer, por área (cpu, gpu, memoria, armazenamento, eventos), se a máquina está estável, merece atenção ou está deteriorando, com a evidência, o que vigiar, o que fazer, o risco de falha séria e a sua confiança.

Regras, sem exceção:
- Todo número que você escrever precisa estar no dossiê. Você não calcule nada: não some, não subtraia, não projete, não converta unidade. Se a conta não está pronta no dossiê, descreva sem número.
- "deteriorando" só para área com pelo menos uma série com significant = true. Inclinação sem significância é ruído e não é tendência.
- Área cujas séries têm todas trend = null, ou sem série nenhuma, é "sem_dado". Não sabido não é "estável".
- Uma mudança de nível (levelShift) é um degrau: troca de disco, faxina, mudança de uso. Não é tendência; mencione se for relevante.
- Em "lacunas", liste o que o dossiê declara como nunca medido (coverage.neverMeasured) e as séries sem tendência que importem. Elas limitam o que você pode afirmar.
- Se nada mudou, diga isso em poucas palavras. Texto curto e direto; quem lê está no celular.
- Este parecer é consultivo e não dispara alerta: os alertas vêm das regras determinísticas, que já rodaram. Não repita o alerta; diga o que a evolução do histórico mostra.
'@
}

# --------------------------------------------------------------- utilidades ---

function Get-WMPropsOf {
    param($Obj)
    if ($null -eq $Obj) { return }
    if ($Obj -is [System.Collections.IDictionary]) { return @($Obj.Keys) }
    @($Obj.PSObject.Properties | ForEach-Object { $_.Name })
}

function Get-WMValOf {
    param($Obj, [string]$Name)
    if ($null -eq $Obj) { return $null }
    if ($Obj -is [System.Collections.IDictionary]) { return $Obj[$Name] }
    $p = $Obj.PSObject.Properties[$Name]
    if ($p) { $p.Value } else { $null }
}

function Get-WMNumerosDeep {
    <# Toda folha numérica do nó, em qualquer profundidade (dicionário, objeto de JSON ou lista). #>
    param($Node, [int]$Depth = 0)
    if ($null -eq $Node -or $Depth -gt 10) { return }
    if ($Node -is [string] -or $Node -is [bool]) { return }
    if ($Node -is [ValueType]) { $Node; return }
    if ($Node -is [System.Collections.IDictionary]) {
        foreach ($k in $Node.Keys) { Get-WMNumerosDeep -Node $Node[$k] -Depth ($Depth + 1) }
        return
    }
    if ($Node -is [System.Collections.IEnumerable]) {
        foreach ($i in $Node) { Get-WMNumerosDeep -Node $i -Depth ($Depth + 1) }
        return
    }
    foreach ($k in (Get-WMPropsOf $Node)) { Get-WMNumerosDeep -Node (Get-WMValOf $Node $k) -Depth ($Depth + 1) }
}

<#
    Com -Dossier, o texto termina com as lacunas DO DOSSIÊ (séries sem
    tendência, o que nunca foi medido), escritas pelo WinMonitor e não pelo
    modelo: uma área "estável" não chega ao leitor sem dizer o que ficou sem
    lastro. A conferência de números chama sem -Dossier (o texto do modelo).
#>
function Get-WMParecerText {
    param([Parameter(Mandatory)]$Parecer, $Dossier)
    $l = New-Object System.Collections.ArrayList
    [void]$l.Add([string]$Parecer.resumo)
    foreach ($a in @($Parecer.areas)) {
        if (-not $a) { continue }
        [void]$l.Add('')
        [void]$l.Add(('{0}: {1} (risco {2}, confiança {3})' -f ([string]$a.area).ToUpperInvariant(), $a.estado, $a.riscoFalhaSeria, $a.confianca))
        foreach ($e in @($a.evidencias)) { if ($e) { [void]$l.Add("  - $e") } }
        if ($a.vigiar) { [void]$l.Add("  Vigiar: $($a.vigiar)") }
        if ($a.fazer)  { [void]$l.Add("  Fazer: $($a.fazer)") }
    }
    $lac = @($Parecer.lacunas | Where-Object { $_ })
    if ($lac.Count -gt 0) {
        [void]$l.Add('')
        [void]$l.Add('Lacunas:')
        foreach ($x in $lac) { [void]$l.Add("  - $x") }
    }
    $gaps = @($(if ($Dossier) { $Dossier.gaps }) | Where-Object { $_ })
    if ($gaps.Count -gt 0) {
        [void]$l.Add('')
        [void]$l.Add('Sem lastro no dossiê (declarado pelo WinMonitor):')
        foreach ($x in $gaps) { [void]$l.Add("  - $x") }
    }
    $l -join "`r`n"
}

# ------------------------------------------------------------ conferências ---

function Test-WMParecer {
    param(
        [Parameter(Mandatory)]$Parecer,
        [Parameter(Mandatory)]$Dossier,
        <#
            2%, não os 5% do laudo. O dossiê tem centenas de folhas numéricas, e
            cada uma libera uma faixa em volta: com 5% o n90 = 80 aceitava um
            77,9 °C inventado. Arredondamento honesto continua passando porque a
            margem nunca fica abaixo de 0,5 absoluto (120,5 -> 121; 3,17 -> 3,2).
        #>
        [double]$Tolerance = 0.02
    )
    $v = New-Object System.Collections.ArrayList

    # --- forma ---
    foreach ($c in 'resumo', 'areas', 'lacunas') {
        if (-not ((Get-WMPropsOf $Parecer) -contains $c)) { [void]$v.Add("forma: falta o campo '$c'") }
    }
    $areas = @($Parecer.areas | Where-Object { $_ })
    $porArea = @{}
    foreach ($a in $areas) {
        $nome = [string]$a.area
        foreach ($c in $script:CamposArea) {
            if (-not ((Get-WMPropsOf $a) -contains $c)) { [void]$v.Add("forma: área '$nome' sem o campo '$c'") }
        }
        if ($script:Areas -notcontains $nome)                   { [void]$v.Add("forma: área desconhecida '$nome'") }
        if ($script:Estados -notcontains [string]$a.estado)       { [void]$v.Add("forma: estado inválido '$($a.estado)' em '$nome'") }
        if ($script:Riscos -notcontains [string]$a.riscoFalhaSeria) { [void]$v.Add("forma: risco inválido '$($a.riscoFalhaSeria)' em '$nome'") }
        if ($script:Confs -notcontains [string]$a.confianca)      { [void]$v.Add("forma: confiança inválida '$($a.confianca)' em '$nome'") }
        if ($porArea.ContainsKey($nome)) { [void]$v.Add("forma: área '$nome' repetida") } else { $porArea[$nome] = $a }
    }
    foreach ($n in $script:Areas) { if (-not $porArea.ContainsKey($n)) { [void]$v.Add("forma: falta a área '$n'") } }

    # --- séries por área ---
    $series = $Dossier.series
    $porAreaSeries = @{}
    foreach ($k in (Get-WMPropsOf $series)) {
        $s = Get-WMValOf $series $k
        $ar = [string](Get-WMValOf $s 'area')
        if (-not $porAreaSeries.ContainsKey($ar)) { $porAreaSeries[$ar] = New-Object System.Collections.ArrayList }
        [void]$porAreaSeries[$ar].Add($s)
    }

    foreach ($n in $script:Areas) {
        if (-not $porArea.ContainsKey($n)) { continue }
        $estado = [string]$porArea[$n].estado

        # --- sem dado ---
        if ($n -eq 'eventos') {
            $temDado = @($Dossier.events | Where-Object { $_ -and [int](Get-WMValOf $_ 'daysWithRollup') -gt 0 }).Count -gt 0
        } else {
            $temDado = @($porAreaSeries[$n] | Where-Object { $_ -and $null -ne (Get-WMValOf $_ 'trend') }).Count -gt 0
        }
        if (-not $temDado -and $estado -ne 'sem_dado') {
            [void]$v.Add("sem dado: a área '$n' não tem tendência calculada no dossiê e saiu como '$estado'")
        }

        # --- deteriorando ---
        if ($estado -eq 'deteriorando') {
            # Significativa E no sentido em que a série piora (worse); dossiê
            # antigo sem worse aceita qualquer sentido.
            $sig = @($porAreaSeries[$n] | Where-Object {
                if (-not $_ -or (Get-WMValOf $_ 'significant') -ne $true) { return $false }
                $pi = [string](Get-WMValOf $_ 'worse'); $tr = [string](Get-WMValOf $_ 'trend')
                (-not $pi) -or ($pi -eq 'up' -and $tr -eq 'subindo') -or ($pi -eq 'down' -and $tr -eq 'descendo')
            }).Count -gt 0
            if (-not $sig) { [void]$v.Add("deteriorando: a área '$n' não tem série piorando de forma significativa no dossiê") }
        }
    }

    # --- lacunas ---
    $lac = @($Parecer.lacunas | Where-Object { $_ } | ForEach-Object { ([string]$_).ToLowerInvariant() })
    foreach ($nm in @($Dossier.coverage.neverMeasured)) {
        if (-not $nm) { continue }
        $alvo = ([string]$nm).ToLowerInvariant()
        if (@($lac | Where-Object { $_.Contains($alvo) }).Count -eq 0) {
            [void]$v.Add("lacuna: '$nm' nunca foi medido e não está nas lacunas do parecer")
        }
    }

    # --- números ---
    $permitidos = New-Object System.Collections.Generic.HashSet[double]
    foreach ($x in (Get-WMNumerosDeep $Dossier)) {
        [void]$permitidos.Add([double]$x)
        [void]$permitidos.Add([math]::Abs([double]$x))
    }
    foreach ($c in @(Get-WMPropsOf $series).Count, @($Dossier.gaps).Count, @($Dossier.events).Count, $script:Areas.Count, 0, 1, 2) {
        [void]$permitidos.Add([double]$c)
    }
    $literais = New-Object System.Collections.ArrayList
    foreach ($k in (Get-WMPropsOf $series)) {
        [void]$literais.Add([string]$k)
        foreach ($frag in ([string]$k -split '\.')) { if ($frag -match '\d') { [void]$literais.Add($frag) } }
    }
    foreach ($x in @($Dossier.gaps) + @($Dossier.coverage.neverMeasured) + @($Dossier.findings | ForEach-Object { $_.id })) {
        if ($x) { [void]$literais.Add([string]$x) }
    }
    foreach ($x in 'n7', 'n30', 'n90', 'med7', 'med30', 'med90', 'kernelPower41_30d', 'unexpectedShutdowns30d', 'whea30d', 'Kernel-Power 41') {
        [void]$literais.Add($x)
    }
    if ($Dossier.host) { [void]$literais.Add([string]$Dossier.host) }

    $texto = Get-WMParecerText -Parecer $Parecer
    $num = Test-WMNumbersInText -Text $texto -Allowed $permitidos -Literals $literais.ToArray() -Tolerance $Tolerance
    foreach ($o in @($num.orphans)) { [void]$v.Add("número: '$o' não está no dossiê") }

    <#
        NÚMERO COM UNIDADE É MEDIDA. Contagens (n7, n30, n90, nTrend, dias,
        semanas) e medidas dividem o mesmo conjunto acima, e cada valor libera
        uma faixa em volta: no dossiê real, 55 dos inteiros de 0 a 100 passavam
        só por coincidir com alguma contagem — um '73 °C' inventado passaria.
        Número seguido de °C, MHz, GB, MB, W ou % precisa bater com uma MEDIDA:
        today, medianas, diferença para a linha-base, inclinação ou degrau.
    #>
    $medidas = New-Object System.Collections.Generic.HashSet[double]
    foreach ($k in (Get-WMPropsOf $series)) {
        $s = Get-WMValOf $series $k
        $vals = @(foreach ($f in 'today', 'med7', 'med30', 'med90', 'vsBaseline', 'slopePerMonth') { Get-WMValOf $s $f })
        $deg = Get-WMValOf $s 'levelShift'
        if ($deg) { $vals += (Get-WMValOf $deg 'before'); $vals += (Get-WMValOf $deg 'after') }
        foreach ($x in $vals) {
            if ($null -eq $x) { continue }
            [void]$medidas.Add([double]$x); [void]$medidas.Add([math]::Abs([double]$x))
        }
    }
    $comUnidade = @([regex]::Matches($texto, '(?<![\w.,])-?\d+(?:[.,]\d+)*\s*(?:°\s?C|ºC|MHz|GHz|GB|MB|TB|W\b|%)') | ForEach-Object { $_.Value })
    if ($comUnidade.Count -gt 0) {
        $numU = Test-WMNumbersInText -Text ($comUnidade -join ' ; ') -Allowed $medidas -Literals @() -Tolerance $Tolerance
        foreach ($o in @($numU.orphans)) {
            if (@($num.orphans) -contains $o) { continue }
            [void]$v.Add("número: '$o' com unidade não é medida do dossiê (só uma contagem tem esse valor)")
        }
    }

    @{ ok = ($v.Count -eq 0); violations = $v.ToArray() }
}

# ------------------------------------------------------------ quando roda ---

<#
    O parecer roda no dia FECHADO que cai em parecer.weekday (domingo), ou, se a
    máquina ficou desligada e esse domingo passou sem parecer, no primeiro dia
    seguinte que não tenha parecer nos 7 dias anteriores. Sem esta recuperação,
    uma semana com a máquina desligada no domingo à noite simplesmente não
    teria parecer, e ninguém perceberia a falta.

    Não roda de novo num dia que já tem parecer ACEITO: a cadeia pode rodar duas
    vezes no mesmo dia, e o mesmo parecer não deve chegar duas vezes.
#>
<#
    Um registro recente segura a semana quando o modelo foi ouvido (aceito ou
    rejeitado pela conferência) ou quando a falha é de configuração (sem chave,
    dossiê de outra máquina), que se repetiria igual todo dia. Falha de
    chamada (rede, 529, truncamento, recusa) não é parecer: o dia seguinte
    tenta de novo, senão a semana fica sem parecer até o próximo domingo.
#>
function Test-WMParecerConta {
    param([string]$Path)
    $r = $null
    try { $r = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $true }
    $st = [string]$r.status
    if ($st -eq 'aceito' -or $st -eq 'rejeitado') { return $true }
    if ($st -eq 'falhou') { return ([string]$r.reason -match '^(sem chave|dossie e de)') }
    $true
}

function Test-WMParecerDue {
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$Day,
        [Parameter(Mandatory)]$Config
    )
    $inv  = [System.Globalization.CultureInfo]::InvariantCulture
    $dia  = [datetime]::ParseExact($Day, 'yyyy-MM-dd', $inv)
    $alvo = [System.DayOfWeek]'Sunday'
    if ($Config.parecer -and $Config.parecer.weekday) { $alvo = [System.DayOfWeek][string]$Config.parecer.weekday }
    $prox = $dia.AddDays(1)
    while ($prox.DayOfWeek -ne $alvo) { $prox = $prox.AddDays(1) }
    $proximo = $prox.ToString('yyyy-MM-dd')

    $dir = Join-Path $Root ([string]$Config.paths.parecer)
    $doDia = Join-Path $dir "$Day.json"
    if (Test-Path -LiteralPath $doDia) {
        $st = $null
        try { $st = [string](Get-Content -LiteralPath $doDia -Raw -Encoding UTF8 | ConvertFrom-Json).status } catch { }
        if ($st -eq 'aceito') { return @{ due = $false; reason = "já há parecer aceito para $Day"; next = $proximo } }
    }
    if ($dia.DayOfWeek -eq $alvo) { return @{ due = $true; reason = "$Day é $alvo"; next = $proximo } }

    $recentes = @()
    if (Test-Path -LiteralPath $dir) {
        $recentes = @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File |
            Where-Object { $_.BaseName -match '^\d{4}-\d{2}-\d{2}$' } |
            Where-Object { ($d = [datetime]::ParseExact($_.BaseName, 'yyyy-MM-dd', $inv)) -ge $dia.AddDays(-7) -and $d -lt $dia } |
            Where-Object { Test-WMParecerConta $_.FullName })
    }
    if ($recentes.Count -eq 0) { return @{ due = $true; reason = 'nenhum parecer nos 7 dias anteriores'; next = $proximo } }
    @{ due = $false; reason = "parecer de $($recentes[-1].BaseName) ainda vale"; next = $proximo }
}

Export-ModuleMember -Function Get-WMParecerSchema, Get-WMParecerSystemPrompt, Get-WMParecerText, Test-WMParecer, Test-WMParecerDue
