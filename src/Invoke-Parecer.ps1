#requires -Version 5.1
<#
    Parecer de tendência — driver.

    Uma vez por semana, lê o dossiê do dia fechado, pede ao modelo um parecer
    sobre a EVOLUÇÃO da máquina e só o entrega se ele passar pelas conferências
    de WinMonitor.Parecer.psm1. Reprovado, é reapresentado uma vez com os
    motivos; reprovado de novo, fica gravado como rejeitado e o que sai é uma
    linha dizendo que o parecer da semana não saiu. Nunca um texto parcial.

    O PARECER NÃO ALERTA. Não toca data\notify, não entra na decisão de
    notificação e não muda o veredito: quem alerta são as regras. Ele é uma
    leitura do histórico, para quem quer saber para onde a máquina está indo.

    A saída tem sempre uma linha de declaração, que a cadeia diária confere:
      PARECER: entregue <dia>
      PARECER: nao e dia (proximo: <data>)
      PARECER: rejeitado - <motivo>
      PARECER: falhou - <motivo>

    Uso:
      .\src\Invoke-Parecer.ps1                         ontem, se for dia de parecer
      .\src\Invoke-Parecer.ps1 -Day 2026-12-16 -Force  agora, seja que dia for
      .\src\Invoke-Parecer.ps1 -Day 2026-12-16 -DryRun monta o pacote e para
      .\src\Invoke-Parecer.ps1 -Provider ollama -Force teste local, sem custo
#>
[CmdletBinding()]
param(
    [string]$Day,
    [ValidateSet('', 'claude', 'ollama')][string]$Provider = '',
    [switch]$Force,
    [switch]$DryRun,
    [switch]$Quiet,
    # Costuras de teste. Nenhuma é usada em produção.
    [string]$Root,
    [string]$ProviderScript,
    [string]$NotifyConfigPath,
    [scriptblock]$NotifyTransporte
)

$ErrorActionPreference = 'Stop'

try {
    Import-Module (Join-Path $PSScriptRoot 'WinMonitor.psm1')         -Force
    Import-Module (Join-Path $PSScriptRoot 'WinMonitor.Rollup.psm1')  -Force
    Import-Module (Join-Path $PSScriptRoot 'WinMonitor.Rules.psm1')   -Force
    Import-Module (Join-Path $PSScriptRoot 'WinMonitor.Laudo.psm1')   -Force
    Import-Module (Join-Path $PSScriptRoot 'WinMonitor.Dossie.psm1')  -Force
    Import-Module (Join-Path $PSScriptRoot 'WinMonitor.Parecer.psm1') -Force
} catch {
    "PARECER: falhou - modulo nao carregou: $($_.Exception.Message)"
    return
}

function Write-Arquivo {
    param([string]$Path, [string]$Texto)
    $tmp = "$Path.tmp"
    [IO.File]::WriteAllText($tmp, $Texto, (New-Object System.Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}

try {
    $cfg = Get-WMConfig
    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-WMRoot }
    if ([string]::IsNullOrWhiteSpace($Day))  { $Day = (Get-Date).AddDays(-1).ToString('yyyy-MM-dd') }
    $pc = $cfg.parecer

    # --- é dia? ---------------------------------------------------------------
    # -DryRun não chama provedor nem custa nada: monta o pacote em qualquer dia.
    if (-not $Force -and -not $DryRun) {
        if (-not $pc -or $pc.enabled -ne $true) { 'PARECER: nao e dia (desligado em config: parecer.enabled)'; return }
        $due = Test-WMParecerDue -Root $Root -Day $Day -Config $cfg
        if (-not $due.due) { "PARECER: nao e dia (proximo: $($due.next))"; return }
    }

    $dir = Join-Path $Root ([string]$cfg.paths.parecer)
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

    # --- dossiê -------------------------------------------------------------------
    <#
        Lido do arquivo quando existe, e montado na hora quando não. Nos dois
        casos passa por JSON: o que o modelo recebe e o que a conferência lê
        precisam ser o MESMO objeto, com os mesmos números.
    #>
    $arqDossie = Join-Path (Join-Path $Root ([string]$cfg.paths.dossie)) "$Day.json"
    if (Test-Path -LiteralPath $arqDossie) {
        $dossie = Get-Content -LiteralPath $arqDossie -Raw -Encoding UTF8 | ConvertFrom-Json
    } else {
        $dossie = ConvertTo-Json -InputObject (New-WMDossier -Root $Root -Day $Day -Config $cfg) -Depth 12 | ConvertFrom-Json
    }

    $sistema = Get-WMParecerSystemPrompt
    $esquema = Get-WMParecerSchema

    if ($DryRun) {
        $pac = Join-Path $dir "$Day.pacote.json"
        Write-Arquivo $pac (ConvertTo-Json -InputObject ([ordered]@{ system = $sistema; schema = $esquema; dossie = $dossie }) -Depth 14)
        "PARECER: dry-run - pacote gravado em $pac, provedor nao chamado"
        return
    }

    $semSeries = $false
    $registro = [ordered]@{
        day        = $Day
        status     = $null
        madeAt     = (Get-Date).ToString('o')
        provider   = $null
        model      = $null
        fallback   = $false
        usage      = $null
        attempts   = 0
        violations = @()
        reason     = $null
        rejected   = @()
        parecer    = $null
    }

    <#
        SÓ SE MANDA PARA FORA DADO DESTA MÁQUINA — a mesma guarda do Telegram.
        A suíte roda a cadeia diária em projetos copiados, com fixtures cujo
        host é 'FIXTURE-HOST'; sem esta guarda, uma ANTHROPIC_API_KEY no
        ambiente faria cada execução da suíte pagar por um parecer sobre uma
        máquina que não existe.
    #>
    if ([string]$dossie.host -ne [string]$env:COMPUTERNAME) {
        $registro.status = 'falhou'
        $registro.reason = "dossie e de '$($dossie.host)', nao desta maquina ($env:COMPUTERNAME): nao enviado ao modelo"
    } elseif (@($dossie.series.PSObject.Properties).Count -eq 0) {
        <#
            Dossiê sem nenhuma série não tem o que avaliar, e não vai ao modelo
            nem ao Telegram. Medido: um projeto de teste vazio gerou dossiê com
            o host desta máquina (não havia rollup de onde tirar outro), e a
            suíte pagou e entregou um parecer sobre uma máquina sem dado.
        #>
        $registro.status = 'falhou'
        $registro.reason = 'dossie sem nenhuma série: nada para o modelo avaliar (nao enviado)'
        $semSeries = $true
    } else {
        $nome = $Provider
        if ([string]::IsNullOrWhiteSpace($nome)) { $nome = if ($pc -and $pc.provider) { [string]$pc.provider } else { 'claude' } }
        $registro.provider = $nome
        $script = if ($ProviderScript) { $ProviderScript }
                  else { Join-Path $PSScriptRoot ("providers\Provider-{0}.ps1" -f ((Get-Culture).TextInfo.ToTitleCase($nome))) }
        $segredos = Get-WMSecrets
        $maxTent = 1 + $(if ($pc -and $null -ne $pc.maxRetries) { [int]$pc.maxRetries } else { 1 })
        $entrada = $dossie
        $rejeitados = New-Object System.Collections.ArrayList
        $ajusteAtual = $pc.claude

        for ($t = 1; $t -le $maxTent; $t++) {
            $registro.attempts = $t
            $argsProv = @{ Package = $entrada; Config = $cfg; Secrets = $segredos; SystemPrompt = $sistema; Schema = $esquema }
            if ($ProviderScript -or $nome -eq 'claude') { $argsProv.Settings = $ajusteAtual }
            $r = $null
            try { $r = & $script @argsProv } catch { $r = @{ ok = $false; reason = "provedor lançou exceção: $($_.Exception.Message)" } }
            if ($null -eq $r) { $r = @{ ok = $false; reason = 'provedor não devolveu nada' } }

            if (-not $r.ok) {
                $motivo = [string]$r.reason
                <#
                    Truncado em max_tokens: tentar de novo com o MESMO teto
                    truncaria de novo. A nova tentativa vai com o dobro.
                #>
                if ($motivo -match 'truncada em max_tokens' -and $t -lt $maxTent -and $ajusteAtual) {
                    $novo = [ordered]@{}
                    foreach ($pp in $ajusteAtual.PSObject.Properties) { $novo[$pp.Name] = $pp.Value }
                    $novo.maxTokens = 2 * [int]$ajusteAtual.maxTokens
                    $ajusteAtual = [pscustomobject]$novo
                    continue
                }
                # Recusa é o modelo dizendo que não responde: rejeitado, e
                # rejeitado segura a semana (não se repete todo dia).
                $registro.status = $(if ($motivo -match '^o modelo recusou') { 'rejeitado' } else { 'falhou' })
                $registro.reason = $motivo
                break
            }
            $registro.model    = [string]$r.model
            $registro.fallback = [bool]$r.fallback
            $registro.usage    = $r.usage

            $par = $null
            try { $par = [string]$r.text | ConvertFrom-Json } catch { }
            $conf = if ($par) { Test-WMParecer -Parecer $par -Dossier $dossie }
                    else { @{ ok = $false; violations = @('forma: a resposta não é JSON') } }

            if ($conf.ok) {
                $registro.status     = 'aceito'
                $registro.violations = @()
                $registro.parecer    = $par
                break
            }
            [void]$rejeitados.Add([string]$r.text)
            $registro.status     = 'rejeitado'
            $registro.violations = @($conf.violations)
            $registro.reason     = "$(@($conf.violations).Count) violação(ões): $(@($conf.violations)[0])"
            <#
                Reapresentação: o mesmo dossiê, mais a lista do que reprovou. O
                que a conferência lê continua sendo $dossie, não este envelope.
            #>
            $entrada = [ordered]@{
                dossie   = $dossie
                correcao = "A resposta anterior foi recusada pela conferência automática. Corrija exatamente isto e responda de novo: " + (@($conf.violations) -join ' | ')
            }
        }
        $registro.rejected = $rejeitados.ToArray()
    }

    # --- grava ------------------------------------------------------------------------
    $jsonReg = ConvertTo-Json -InputObject $registro -Depth 14
    Write-Arquivo (Join-Path $dir "$Day.json") $jsonReg
    Write-Arquivo (Join-Path $dir 'ultimo.json') $jsonReg
    $texto = $null
    if ($registro.status -eq 'aceito') {
        $texto = Get-WMParecerText -Parecer $registro.parecer -Dossier $dossie
        Write-Arquivo (Join-Path $dir "$Day.txt") $texto
    } else {
        $texto = "O parecer de tendência da semana não saiu: $($registro.reason)"
    }

    # --- entrega ----------------------------------------------------------------------
    <#
        Só pelos canais remotos do parecer (parecer.channels). O canal File
        gravaria por cima do relatório do dia, e o parecer já está em disco.
    #>
    $entregas = New-Object System.Collections.ArrayList
    $canais = @($(if ($pc -and $pc.channels) { $pc.channels } else { @('Telegram') }))
    $relatorio = [pscustomobject]@{ kind = 'parecer'; host = [string]$dossie.host; day = $Day; window = $Day }
    if ([string]$dossie.host -eq [string]$env:COMPUTERNAME -and -not $semSeries) {
        foreach ($canal in $canais) {
            $sc = Join-Path $PSScriptRoot ("notifiers\Notify-{0}.ps1" -f $canal)
            if (-not (Test-Path -LiteralPath $sc)) { [void]$entregas.Add("${canal}: canal desconhecido"); continue }
            $argsN = @{ Text = $texto; Report = $relatorio; Config = $cfg; Secrets = (Get-WMSecrets) }
            if ($canal -eq 'Telegram' -and $NotifyConfigPath) { $argsN.CaminhoConfig = $NotifyConfigPath }
            if ($canal -eq 'Telegram' -and $NotifyTransporte) { $argsN.Transporte = $NotifyTransporte }
            try { $rn = & $sc @argsN; [void]$entregas.Add("${canal}: $($rn.detail)") }
            catch { [void]$entregas.Add("${canal}: falhou: $($_.Exception.Message)") }
        }
    }

    if (-not $Quiet) {
        if ($registro.status -eq 'aceito') { $texto; '' }
        foreach ($e in $entregas) { "  entrega $e" }
    }
    switch ($registro.status) {
        'aceito'    { "PARECER: entregue $Day" }
        'rejeitado' { "PARECER: rejeitado - $($registro.reason)" }
        default     { "PARECER: falhou - $($registro.reason)" }
    }
} catch {
    "PARECER: falhou - $($_.Exception.Message)"
}
