#requires -Version 5.1
<#
    Testes do provedor Claude, sem rede.

    O transporte é substituído por um bloco que guarda a requisição e devolve a
    resposta que o teste escolheu. Assim dá para conferir o que é ENVIADO
    (versão da API, fallback, campos proibidos) e o que é feito com cada
    resposta (recusa, truncamento, fallback), que são as partes que um engano
    de memória sobre a API quebraria sem ninguém perceber.

      .\tests\Test-Provider.ps1
#>
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'TestKit.ps1')
$prov = Join-Path $root 'src\providers\Provider-Claude.ps1'

$cfg = [pscustomobject]@{
    laudo = [pscustomobject]@{
        claude = [pscustomobject]@{ model = 'modelo-do-laudo'; maxTokens = 1000; effort = 'medium'; timeoutSec = 5 }
    }
}
$segredos = [pscustomobject]@{ claude = [pscustomobject]@{ apiKey = 'chave-de-teste' } }
$ajuste = [pscustomobject]@{ model = 'claude-opus-5-5'; maxTokens = 16000; effort = 'high'; timeoutSec = 5 }

# Tabela compartilhada: dentro de GetNewClosure, $script: é OUTRO escopo.
$captura = @{}
function New-Transporte {
    param($Resposta)
    $r = $Resposta; $c = $captura
    { param($uri, $headers, $json) $c.pedido = @{ uri = $uri; headers = $headers; json = $json }; $r }.GetNewClosure()
}
function New-Resposta {
    param([string]$Stop = 'end_turn', [string]$Texto = '{"ok":true}', [string]$Modelo = 'claude-opus-5-5', $Extra = @())
    [pscustomobject]@{
        model       = $Modelo
        stop_reason = $Stop
        content     = @($Extra) + @([pscustomobject]@{ type = 'text'; text = $Texto })
        usage       = [pscustomobject]@{ input_tokens = 10; output_tokens = 5 }
    }
}

# ---------------------------------------------------------------------------
Start-TestGroup 'O que é enviado'

$r = & $prov -Package @{ a = 1 } -Config $cfg -Secrets $segredos -SystemPrompt 'sis' -Settings $ajuste -Transporte (New-Transporte (New-Resposta))
Assert-True ($r.ok -eq $true) "resposta normal é aceita (veio '$($r.reason)')"
Assert-Equal 'https://api.anthropic.com/v1/messages' $captura.pedido.uri 'endpoint da Messages API'
Assert-Equal '2026-10-21' $captura.pedido.headers['anthropic-version'] 'anthropic-version 2026-10-21'
Assert-Equal 'server-side-fallback-2026-07-01' $captura.pedido.headers['anthropic-beta'] 'beta do fallback por recusa'
Assert-Equal 'chave-de-teste' $captura.pedido.headers['x-api-key'] 'chave vinda de secrets'
$corpo = $captura.pedido.json | ConvertFrom-Json
Assert-Equal 'default' $corpo.fallbacks 'fallbacks = "default"'
Assert-Equal 'claude-opus-5-5' $corpo.model 'modelo vem de -Settings'
Assert-Equal 16000 $corpo.max_tokens 'max_tokens vem de -Settings'
Assert-Equal 'high' $corpo.output_config.effort 'effort vem de -Settings'
foreach ($proibido in 'temperature', 'top_p', 'top_k', 'thinking') {
    Assert-True (-not ($corpo.PSObject.Properties.Name -contains $proibido)) "o corpo não envia $proibido"
}

$null = & $prov -Package @{ a = 1 } -Config $cfg -Secrets $segredos -SystemPrompt 'sis' -Transporte (New-Transporte (New-Resposta))
$corpoLaudo = $captura.pedido.json | ConvertFrom-Json
Assert-Equal 'modelo-do-laudo' $corpoLaudo.model 'sem -Settings, continua lendo laudo.claude'
Assert-Equal 'medium' $corpoLaudo.output_config.effort 'e o effort do laudo'

# ---------------------------------------------------------------------------
Start-TestGroup 'O que é feito com a resposta'

$rec = New-Resposta -Stop 'refusal' -Texto ''
$rec | Add-Member -NotePropertyName stop_details -NotePropertyValue ([pscustomobject]@{ type = 'refusal'; category = 'cyber' })
$r = & $prov -Package @{} -Config $cfg -Secrets $segredos -Settings $ajuste -Transporte (New-Transporte $rec)
Assert-True ($r.ok -eq $false) 'recusa não é aceita'
Assert-True ([string]$r.reason -match 'cyber') "e o motivo cita a categoria (veio '$($r.reason)')"

$r = & $prov -Package @{} -Config $cfg -Secrets $segredos -Settings $ajuste -Transporte (New-Transporte (New-Resposta -Stop 'max_tokens'))
Assert-True ($r.ok -eq $false) 'resposta truncada em max_tokens não é aceita'

$fb = [pscustomobject]@{ type = 'fallback'; from = [pscustomobject]@{ model = 'claude-opus-5-5' }; to = [pscustomobject]@{ model = 'claude-opus-4-8' } }
$r = & $prov -Package @{} -Config $cfg -Secrets $segredos -Settings $ajuste -Transporte (New-Transporte (New-Resposta -Modelo 'claude-opus-4-8' -Extra $fb))
Assert-True ($r.ok -eq $true) 'resposta servida pelo modelo de fallback é aceita'
Assert-True ($r.fallback -eq $true) 'e marcada como fallback'
Assert-Equal 'claude-opus-4-8' $r.model 'com o modelo que de fato respondeu'
Assert-Equal '{"ok":true}' $r.text 'o bloco fallback não entra no texto'

$r = & $prov -Package @{} -Config $cfg -Secrets $segredos -Settings $ajuste -Transporte (New-Transporte (New-Resposta))
Assert-True ($r.fallback -eq $false) 'resposta normal não é fallback'

$explode = { param($uri, $headers, $json) throw 'rede caiu' }
$r = & $prov -Package @{} -Config $cfg -Secrets $segredos -Settings $ajuste -Transporte $explode
Assert-True ($r.ok -eq $false) 'transporte que lança não derruba o provedor'
Assert-True ([string]$r.reason -match '^chamada falhou') "e o motivo diz que a chamada falhou (veio '$($r.reason)')"

$semChave = [pscustomobject]@{ claude = [pscustomobject]@{ apiKey = '' } }
$envAntes = $env:ANTHROPIC_API_KEY
$env:ANTHROPIC_API_KEY = $null
$r = & $prov -Package @{} -Config $cfg -Secrets $semChave -Settings $ajuste -Transporte (New-Transporte (New-Resposta))
$env:ANTHROPIC_API_KEY = $envAntes
Assert-True ($r.ok -eq $false -and [string]$r.reason -match '^sem chave') 'sem chave, recusa antes de chamar'

# ---------------------------------------------------------------------------
Start-TestGroup 'O caminho HTTP de verdade (servidor local)'
<#
    Todo o resto passa por -Transporte e nunca exercita a decodificação. Aqui
    um servidor TCP local responde como a API, com Content-Type sem charset:
    no PowerShell 5.1, Invoke-RestMethod decodifica isso como Latin-1 e
    "núcleo" vira "nÃºcleo" — e a conferência de lacunas reprovaria todo
    parecer em português.
#>
function Invoke-ProvedorLocal {
    # Servidor TCP local que responde UMA vez com o status e o corpo dados.
    param([string]$Status, [string]$Corpo)
    $tcp = New-Object System.Net.Sockets.TcpListener ([System.Net.IPAddress]::Loopback, 0)
    $tcp.Start()
    $porta = $tcp.LocalEndpoint.Port
    $servidor = [powershell]::Create()
    [void]$servidor.AddScript({
        param($tcp, $corpo, $status)
        $c = $tcp.AcceptTcpClient(); $s = $c.GetStream()
        $cab = New-Object System.Collections.Generic.List[byte]
        while (-not ($cab.Count -ge 4 -and $cab[$cab.Count - 4] -eq 13 -and $cab[$cab.Count - 3] -eq 10 -and $cab[$cab.Count - 2] -eq 13 -and $cab[$cab.Count - 1] -eq 10)) {
            $x = $s.ReadByte(); if ($x -lt 0) { break }; $cab.Add([byte]$x)
        }
        $txt = [Text.Encoding]::ASCII.GetString($cab.ToArray())
        $len = 0; if ($txt -match '(?im)^Content-Length:\s*(\d+)') { $len = [int]$Matches[1] }
        $buf = New-Object byte[] ([math]::Max(1, $len)); $lido = 0
        while ($lido -lt $len) { $n = $s.Read($buf, $lido, $len - $lido); if ($n -le 0) { break }; $lido += $n }
        $b = [Text.Encoding]::UTF8.GetBytes($corpo)
        $h = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 $status`r`nContent-Type: application/json`r`nContent-Length: $($b.Length)`r`nConnection: close`r`n`r`n")
        $s.Write($h, 0, $h.Length); $s.Write($b, 0, $b.Length); $s.Flush(); $c.Close()
    }).AddArgument($tcp).AddArgument($Corpo).AddArgument($Status)
    $alca = $servidor.BeginInvoke()
    $r = $null
    try {
        $r = & $prov -Package @{} -Config $cfg -Secrets $segredos -Settings $ajuste -Uri "http://127.0.0.1:$porta/v1/messages"
    } catch {
        $r = @{ ok = $false; reason = "lançou: $($_.Exception.Message)" }
    } finally {
        $tcp.Stop()   # desbloqueia o Accept se a chamada nem chegou a conectar
        try { [void]$servidor.EndInvoke($alca) } catch { }
        $servidor.Dispose()
    }
    $r
}

$r = Invoke-ProvedorLocal '200 OK' '{"model":"claude-opus-5-5","stop_reason":"end_turn","content":[{"type":"text","text":"temperatura de núcleo da CPU"}],"usage":{"input_tokens":1,"output_tokens":1}}'
Assert-True ($r.ok -eq $true) "a chamada HTTP local responde (motivo: $($r.reason))"
Assert-Equal 'temperatura de núcleo da CPU' ([string]$r.text) 'resposta sem charset é lida como UTF-8, não Latin-1'

# O motivo de um 4xx está no CORPO. Medido: "(400) Solicitação Incorreta"
# escondia "Your credit balance is too low", e só um script à parte o revelou.
$r = Invoke-ProvedorLocal '400 Bad Request' '{"type":"error","error":{"type":"invalid_request_error","message":"Your credit balance is too low to access the Anthropic API."}}'
Assert-True ($r.ok -eq $false) 'um 400 é falha'
Assert-True ([string]$r.reason -match 'credit balance is too low') "e o motivo traz a mensagem da API (veio: $($r.reason))"
Assert-True ([string]$r.reason -notmatch 'chave-de-teste') 'sem nunca vazar a chave no motivo'

# O dossiê vai compacto: indentado, ele dobrava de tamanho em tokens.
$null = & $prov -Package @{ a = @{ b = 1; c = @(1, 2) } } -Config $cfg -Secrets $segredos -Settings $ajuste -Transporte (New-Transporte (New-Resposta))
$conteudo = [string](($captura.pedido.json | ConvertFrom-Json).messages[0].content)
Assert-True ($conteudo -notmatch "`n") "o pacote vai em JSON compacto, sem quebras de linha (veio: $conteudo)"


Show-TestSummary
exit (Get-TestExitCode)
