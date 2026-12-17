#requires -Version 5.1
<#
    Provedor: API da Anthropic, por HTTP direto.

    HTTP e não SDK porque não existe SDK oficial da Anthropic para PowerShell —
    é o caso em que a chamada crua é a escolha certa, não um atalho.

    O QUE A REFERÊNCIA DA API CORRIGIU, e que se erraria de memória:

      1. Modelo claude-opus-5-5. No Opus 5.5 o raciocínio (thinking) está
         SEMPRE ligado: mandar {type: "disabled"} ou budget_tokens dá 400. Por
         isso o campo thinking não é enviado. max_tokens limita raciocínio MAIS
         resposta somados, então um teto apertado trunca no meio.
      2. A profundidade se controla só por output_config.effort, e o padrão do
         Opus 5.5 é "medium", um nível abaixo do Opus 5. Quem chama diz o nível.
      3. temperature, top_p e top_k são rejeitados com 400. O controle de
         variação é o texto da instrução.
      4. anthropic-version 2026-10-21. A troca a partir de 2023-06-01 é segura
         aqui porque este provedor não envia nada do que essa versão passou a
         recusar (amostragem, document em mensagem do assistente, citations em
         mensagem do usuário).
      5. A resposta pode voltar com HTTP 200 e stop_reason "refusal". O
         stop_reason é conferido ANTES do conteúdo. Com fallbacks: "default" a
         própria API repassa a outro modelo numa recusa; o modelo que de fato
         respondeu é o campo model da resposta, e é ele que se registra.

    Costuras (nenhuma muda o comportamento em produção):
      -Settings    substitui $Config.laudo.claude (o parecer usa a sua seção).
      -Uri         endereço da API; o teste aponta para um servidor local.
      -Transporte  recebe (uri, headers, json) e devolve a resposta já
                   desserializada, no lugar de Invoke-WebRequest. Os testes
                   usam isto para nunca fazer rede.
#>
param(
    [Parameter(Mandatory)]$Package,
    [Parameter(Mandatory)]$Config,
    $Secrets,
    [string]$SystemPrompt,
    $Schema,
    $Settings,
    [scriptblock]$Transporte,
    [string]$Uri = 'https://api.anthropic.com/v1/messages'
)

$cfg = if ($Settings) { $Settings } else { $Config.laudo.claude }

$chave = $null
if ($Secrets -and $Secrets.claude) { $chave = [string]$Secrets.claude.apiKey }
if ([string]::IsNullOrWhiteSpace($chave)) { $chave = $env:ANTHROPIC_API_KEY }
if ([string]::IsNullOrWhiteSpace($chave)) {
    return @{ ok = $false; reason = 'sem chave: preencha claude.apiKey em config\secrets.json ou defina ANTHROPIC_API_KEY' }
}

$corpo = [ordered]@{
    model      = [string]$cfg.model
    max_tokens = [int]$cfg.maxTokens
    system     = $SystemPrompt
    messages   = @(
        # Compacto: indentado, o dossiê quase dobrava em tokens de entrada.
        @{ role = 'user'; content = (ConvertTo-Json -InputObject $Package -Depth 14 -Compress) }
    )
    fallbacks  = 'default'
}

# effort e format convivem dentro de output_config; effort vazio não é enviado.
$saida = [ordered]@{}
if (-not [string]::IsNullOrWhiteSpace([string]$cfg.effort)) { $saida.effort = [string]$cfg.effort }
if ($Schema) { $saida.format = [ordered]@{ type = 'json_schema'; schema = $Schema } }
if ($saida.Count -gt 0) { $corpo.output_config = $saida }

$json = ConvertTo-Json -InputObject ([pscustomobject]$corpo) -Depth 20
$cabecalhos = @{
    'x-api-key'         = $chave
    'anthropic-version' = '2026-10-21'
    'anthropic-beta'    = 'server-side-fallback-2026-07-01'
}

try {
    if ($Transporte) {
        $resp = & $Transporte $Uri $cabecalhos $json
    } else {
        <#
            Bytes decodificados aqui como UTF-8, nunca pelo cabeçalho: no
            PowerShell 5.1, uma resposta application/json sem charset sai de
            Invoke-RestMethod como Latin-1, e todo acento do parecer vira lixo
            (a conferência de lacunas reprovaria todos). O teste com servidor
            local prova isto.
        #>
        $web = Invoke-WebRequest -Method Post -Uri $Uri -Headers $cabecalhos -UseBasicParsing `
            -ContentType 'application/json' `
            -Body ([System.Text.Encoding]::UTF8.GetBytes($json)) `
            -TimeoutSec ([int]$cfg.timeoutSec) `
            -ErrorAction Stop
        $resp = [System.Text.Encoding]::UTF8.GetString($web.RawContentStream.ToArray()) | ConvertFrom-Json
    }
} catch {
    <#
        O motivo de um 4xx/5xx está no CORPO da resposta, não na mensagem da
        exceção. Medido: "(400) Solicitação Incorreta" escondia "Your credit
        balance is too low". O corpo é JSON de erro da API; a chave só vai no
        cabeçalho da requisição e nunca aparece aqui.
    #>
    $motivo = $_.Exception.Message
    $detalhe = $null
    try {
        $wr = $_.Exception.Response
        if ($wr) {
            $leitor = New-Object System.IO.StreamReader($wr.GetResponseStream(), [System.Text.Encoding]::UTF8)
            $bruto = $leitor.ReadToEnd()
            $leitor.Dispose()
            try { $detalhe = [string]($bruto | ConvertFrom-Json).error.message } catch { }
            if ([string]::IsNullOrWhiteSpace($detalhe) -and $bruto) { $detalhe = $bruto.Substring(0, [math]::Min(300, $bruto.Length)) }
        }
    } catch { }
    if (-not $detalhe -and $_.ErrorDetails -and $_.ErrorDetails.Message) {
        try { $detalhe = [string]($_.ErrorDetails.Message | ConvertFrom-Json).error.message } catch { $detalhe = [string]$_.ErrorDetails.Message }
    }
    if ($detalhe) { $motivo = "$motivo - $detalhe" }
    return @{ ok = $false; reason = "chamada falhou: $motivo" }
}
if ($null -eq $resp) { return @{ ok = $false; reason = 'chamada falhou: resposta vazia' } }

<#
    stop_reason ANTES do conteúdo. Uma recusa volta com HTTP 200 e content
    vazio (recusa antes de qualquer saída) ou parcial (recusa no meio) — nos
    dois casos, ler content[0] direto estoura ou entrega meio texto como se
    fosse inteiro. Com fallback, recusa no fim quer dizer que a cadeia inteira
    recusou.
#>
if ($resp.stop_reason -eq 'refusal') {
    $cat = 'sem categoria'
    if ($resp.stop_details -and $resp.stop_details.category) { $cat = [string]$resp.stop_details.category }
    return @{ ok = $false; reason = "o modelo recusou a requisição (categoria: $cat)"; raw = $resp }
}

$texto = ($resp.content | Where-Object { $_.type -eq 'text' } | ForEach-Object { $_.text }) -join "`n"
if ([string]::IsNullOrWhiteSpace($texto)) {
    return @{ ok = $false; reason = "resposta sem texto (stop_reason: $($resp.stop_reason))"; raw = $resp }
}

if ($resp.stop_reason -eq 'max_tokens') {
    # Truncado: o texto pode estar pela metade e o JSON, inválido.
    return @{ ok = $false; reason = 'resposta truncada em max_tokens; aumente maxTokens'; raw = $resp }
}

<#
    Quem respondeu. Um bloco "fallback" marca a troca de modelo nesta volta; o
    uso por iteração marca também a volta servida pelo fallback sem bloco.
#>
$houveFallback = @($resp.content | Where-Object { $_.type -eq 'fallback' }).Count -gt 0
if (-not $houveFallback -and $resp.usage -and $resp.usage.iterations) {
    $houveFallback = @($resp.usage.iterations | Where-Object { $_.type -eq 'fallback_message' }).Count -gt 0
}

@{
    ok       = $true
    text     = $texto
    model    = [string]$resp.model
    fallback = [bool]$houveFallback
    usage    = $resp.usage
    raw      = $resp
}
