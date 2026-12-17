#requires -Version 5.1
<#
    Testes do parecer de tendência: schema, conferências e driver.

    O parecer é texto de modelo. Ele só é entregue se passar por conferências
    determinísticas; cada conferência tem aqui um caso que a viola de propósito,
    para provar que ela pega o que diz pegar.

      .\tests\Test-Parecer.ps1
#>
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'TestKit.ps1')
Import-Module (Join-Path $root 'src\WinMonitor.psm1')         -Force
Import-Module (Join-Path $root 'src\WinMonitor.Rollup.psm1')  -Force
Import-Module (Join-Path $root 'src\WinMonitor.Rules.psm1')   -Force
Import-Module (Join-Path $root 'src\WinMonitor.Laudo.psm1')   -Force
Import-Module (Join-Path $root 'src\WinMonitor.Parecer.psm1') -Force

$dossieJson = @'
{
  "v": 1, "host": "FX", "day": "2026-12-13",
  "windows": { "short": 7, "mid": 30, "long": 90 },
  "series": {
    "cpu.mhz.b00": { "area": "cpu", "unit": "MHz", "today": 4800, "med7": 4790, "med30": 4785, "med90": 4780,
                     "n7": 7, "n30": 30, "n90": 80, "vsBaseline": -15, "slopePerMonth": -3.2, "tStat": -0.5,
                     "nTrend": 30, "levelShift": null, "significant": false, "trend": "estavel", "reason": null },
    "gpu0.tempC.b75": { "area": "gpu", "unit": "°C", "today": null, "med7": 70, "med30": 70, "med90": 69,
                        "n7": 2, "n30": 7, "n90": 19, "vsBaseline": null, "slopePerMonth": null, "tStat": null,
                        "nTrend": 7, "levelShift": null, "significant": false, "trend": null, "reason": "n30 = 7 < 10" },
    "mem.poolPagedMB": { "area": "memoria", "unit": "MB", "today": 2518, "med7": 2400, "med30": 2300, "med90": 2250,
                         "n7": 7, "n30": 30, "n90": 88, "vsBaseline": null, "slopePerMonth": 120.5, "tStat": 3.1,
                         "nTrend": 30, "levelShift": null, "significant": true, "trend": "subindo", "reason": null },
    "vol.D:.freeGB": { "area": "armazenamento", "unit": "GB", "today": 3455.5, "med7": 3460, "med30": 3490, "med90": 4000,
                       "n7": 7, "n30": 29, "n90": 87, "vsBaseline": null, "slopePerMonth": -202.03, "tStat": -12.06,
                       "nTrend": 13, "levelShift": { "day": "2026-12-03", "before": 4188.9, "after": 3495 },
                       "significant": true, "trend": "descendo", "reason": null, "daysToFloor": 510 }
  },
  "events": [ { "weekEnd": "2026-12-13", "daysWithRollup": 7, "reboots": 6, "unexpectedShutdowns30d": 2, "whea30d": 0, "kernelPower41_30d": 2 } ],
  "coverage": { "blindDays30": 0, "examMissing30": 6, "neverMeasured": [ "temperatura de núcleo da CPU", "setores realocados" ] },
  "findings": [ { "id": "R-REBOOT-UNEXPECTED", "days": 34, "first": "2026-09-17", "last": "2026-12-14" } ],
  "gaps": [ "nunca medido: temperatura de núcleo da CPU", "nunca medido: setores realocados", "série gpu0.tempC.b75 sem tendência: n30 = 7 < 10" ]
}
'@
$dos = $dossieJson | ConvertFrom-Json

$parecerJson = @'
{
  "resumo": "O disco D: perde cerca de 202 GB por mês desde 2026-12-03 e chega ao piso em 510 dias. O pool paginado sobe 120,5 MB por mês.",
  "areas": [
    { "area": "cpu", "estado": "estavel", "evidencias": [ "clock na faixa b00 em 4800 MHz, mediana de 30 dias 4785 MHz" ],
      "vigiar": "nada", "fazer": "nada", "riscoFalhaSeria": "baixo", "confianca": "alta" },
    { "area": "gpu", "estado": "sem_dado", "evidencias": [ "a faixa b75 teve só 7 dias de carga alta em 30" ],
      "vigiar": "dias de carga alta", "fazer": "nada", "riscoFalhaSeria": "baixo", "confianca": "baixa" },
    { "area": "memoria", "estado": "atencao", "evidencias": [ "pool paginado em 2518 MB, subindo 120,5 MB por mês (t = 3,1)" ],
      "vigiar": "pool paginado", "fazer": "ver qual driver aloca", "riscoFalhaSeria": "baixo", "confianca": "media" },
    { "area": "armazenamento", "estado": "deteriorando", "evidencias": [ "D: com 3455,5 GB livres, caindo 202 GB por mês (t = -12,06)" ],
      "vigiar": "espaço em D:", "fazer": "ver o que cresce em D:", "riscoFalhaSeria": "moderado", "confianca": "alta" },
    { "area": "eventos", "estado": "atencao", "evidencias": [ "6 reinícios na semana e 2 desligamentos inesperados em 30 dias" ],
      "vigiar": "desligamentos inesperados", "fazer": "conferir a fonte", "riscoFalhaSeria": "moderado", "confianca": "media" }
  ],
  "lacunas": [ "Sem temperatura de núcleo da CPU", "Sem setores realocados" ]
}
'@
function Get-Parecer { $parecerJson | ConvertFrom-Json }
function Get-Area { param($P, [string]$Nome) @($P.areas | Where-Object { $_.area -eq $Nome })[0] }
function Test-Viola { param($R, [string]$Prefixo) @($R.violations | Where-Object { $_ -like "$Prefixo*" }).Count -gt 0 }

# ---------------------------------------------------------------------------
Start-TestGroup 'Schema'

$sch = Get-WMParecerSchema
Assert-True ($sch.additionalProperties -eq $false) 'raiz fecha propriedades extras'
Assert-True ($sch.properties.areas.items.additionalProperties -eq $false) 'cada área fecha propriedades extras'
Assert-True (@($sch.properties.areas.items.properties.estado.enum) -contains 'sem_dado') 'estado aceita sem_dado'
Assert-Equal 4 @($sch.properties.areas.items.properties.estado.enum).Count 'quatro estados'
Assert-Equal 5 @($sch.properties.areas.items.properties.area.enum).Count 'cinco áreas'
Assert-True (@($sch.required) -contains 'lacunas') 'lacunas é obrigatório'
Assert-True (@($sch.properties.areas.items.required) -contains 'confianca') 'confiança é obrigatória'

$sis = Get-WMParecerSystemPrompt
Assert-True ($sis -match 'não calcule') 'o prompt proíbe calcular'
Assert-True ($sis -match 'não dispara alerta') 'o prompt diz que o parecer é consultivo'

# ---------------------------------------------------------------------------
Start-TestGroup 'Conferências do parecer'

$r = Test-WMParecer -Parecer (Get-Parecer) -Dossier $dos
Assert-True ($r.ok -eq $true) "parecer correto passa (violações: $($r.violations -join ' | '))"

$p = Get-Parecer; (Get-Area $p 'eventos').area = 'cpu'
$r = Test-WMParecer -Parecer $p -Dossier $dos
Assert-True ((Test-Viola $r 'forma:') -and $r.ok -eq $false) 'área repetida e área faltando reprovam na forma'

$p = Get-Parecer; (Get-Area $p 'cpu').estado = 'otimo'
Assert-True (Test-Viola (Test-WMParecer -Parecer $p -Dossier $dos) 'forma:') 'estado fora do enum reprova na forma'

$p = Get-Parecer; (Get-Area $p 'cpu').PSObject.Properties.Remove('confianca')
Assert-True (Test-Viola (Test-WMParecer -Parecer $p -Dossier $dos) 'forma:') 'campo obrigatório ausente reprova na forma'

$p = Get-Parecer; (Get-Area $p 'gpu').evidencias = @('temperatura em 77,9 °C na carga alta')
$r = Test-WMParecer -Parecer $p -Dossier $dos
Assert-True (Test-Viola $r 'número:') "número que não está no dossiê reprova (violações: $($r.violations -join ' | '))"
# Sem unidade, a tolerância é a única trava: 77,9 está a 2,6% de n90 = 80.
# Passa com 5% (a do laudo), reprova com os 2% do parecer.
$p = Get-Parecer; (Get-Area $p 'gpu').evidencias = @('índice de carga em 77,9 na janela')
$r = Test-WMParecer -Parecer $p -Dossier $dos
Assert-True (Test-Viola $r 'número:') "sem unidade, 77,9 contra 80 reprova: a tolerância é 2%, não 5% (violações: $($r.violations -join ' | '))"

$p = Get-Parecer; (Get-Area $p 'memoria').evidencias = @('pool paginado subindo cerca de 121 MB por mês')
$r = Test-WMParecer -Parecer $p -Dossier $dos
Assert-True ($r.ok -eq $true) "arredondamento de 120,5 para 121 passa (violações: $($r.violations -join ' | '))"

# Número com unidade de medida é MEDIDA: não pode se apoiar numa contagem
# (n90 = 88 não licencia "88 °C"). Medido no dossiê real: 55 dos inteiros de
# 0 a 100 passavam por coincidir com alguma contagem.
$p = Get-Parecer; (Get-Area $p 'gpu').evidencias = @('temperatura de 88 °C na carga alta')
$r = Test-WMParecer -Parecer $p -Dossier $dos
Assert-True (Test-Viola $r 'número:') "temperatura igual a uma contagem do dossiê reprova (violações: $($r.violations -join ' | '))"
$p = Get-Parecer; (Get-Area $p 'memoria').evidencias = @('88 dias com dado em 90')
$r = Test-WMParecer -Parecer $p -Dossier $dos
Assert-True ($r.ok -eq $true) "a mesma contagem sem unidade continua passando (violações: $($r.violations -join ' | '))"

# '45.067' é ambíguo em pt-BR: milhar (45067) ou decimal (45,067). Medido no
# primeiro parecer real: o modelo copiou -45.067 do dossiê e a conferência,
# lendo só como milhar, reprovou um número correto (e pagou outra chamada).
$dosTres = $dossieJson | ConvertFrom-Json
$dosTres.series.'vol.D:.freeGB'.vsBaseline = -45.067
$p = Get-Parecer; (Get-Area $p 'armazenamento').evidencias = @('D: caindo -45.067 GB por mês')
$r = Test-WMParecer -Parecer $p -Dossier $dosTres
Assert-True (-not (Test-Viola $r 'número:')) "decimal com três casas e ponto, copiado do dossiê, passa (violações: $($r.violations -join ' | '))"
$p = Get-Parecer; (Get-Area $p 'armazenamento').evidencias = @('D: caindo 45.066 GB por mês')
$r = Test-WMParecer -Parecer $p -Dossier $dosTres
Assert-True (Test-Viola $r 'número:') 'e o ambíguo só parecido (45.066 contra 45.067 no dossiê) continua reprovando'

$p = Get-Parecer; (Get-Area $p 'gpu').estado = 'estavel'
$r = Test-WMParecer -Parecer $p -Dossier $dos
Assert-True (Test-Viola $r 'sem dado:') 'GPU sem nenhuma tendência chamada de estável reprova'

$p = Get-Parecer; $p.lacunas = @()
$r = Test-WMParecer -Parecer $p -Dossier $dos
Assert-True (Test-Viola $r 'lacuna:') 'lacunas vazias reprovam'
$p = Get-Parecer; $p.lacunas = @('Sem temperatura de núcleo da CPU')
Assert-True (Test-Viola (Test-WMParecer -Parecer $p -Dossier $dos) 'lacuna:') 'omitir uma das lacunas reprova'

$p = Get-Parecer; (Get-Area $p 'cpu').estado = 'deteriorando'
$r = Test-WMParecer -Parecer $p -Dossier $dos
Assert-True (Test-Viola $r 'deteriorando:') 'CPU deteriorando sem série significativa reprova'
$p = Get-Parecer; (Get-Area $p 'memoria').estado = 'deteriorando'
$r = Test-WMParecer -Parecer $p -Dossier $dos
Assert-True ($r.ok -eq $true) 'memória deteriorando COM série significativa passa'

# Direção: espaço livre SUBINDO de forma significativa não é deterioração.
$dosMelhor = $dossieJson | ConvertFrom-Json
$vd = $dosMelhor.series.'vol.D:.freeGB'
$vd.trend = 'subindo'; $vd.slopePerMonth = 202.03; $vd.tStat = 12.06
$vd | Add-Member -NotePropertyName worse -NotePropertyValue 'down'
$r = Test-WMParecer -Parecer (Get-Parecer) -Dossier $dosMelhor
Assert-True (Test-Viola $r 'deteriorando:') 'armazenamento deteriorando com o espaço livre SUBINDO reprova'
$dosPior = $dossieJson | ConvertFrom-Json
$dosPior.series.'vol.D:.freeGB' | Add-Member -NotePropertyName worse -NotePropertyValue 'down'
$r = Test-WMParecer -Parecer (Get-Parecer) -Dossier $dosPior
Assert-True (-not (Test-Viola $r 'deteriorando:')) 'e com o espaço livre caindo passa'

$dosSemEventos = $dossieJson | ConvertFrom-Json
$dosSemEventos.events[0].daysWithRollup = 0
$dosSemEventos.events[0].reboots = $null
$r = Test-WMParecer -Parecer (Get-Parecer) -Dossier $dosSemEventos
Assert-True (Test-Viola $r 'sem dado:') 'eventos sem nenhuma semana com rollup não podem sair com estado'

# ---------------------------------------------------------------------------
Start-TestGroup 'Texto legível'

$txt = Get-WMParecerText -Parecer (Get-Parecer)
$linhas = @($txt -split "`r?`n")
Assert-True ($linhas[0] -like 'O disco D: perde*') 'a primeira linha é o resumo'
Assert-True ($txt -match 'ARMAZENAMENTO: deteriorando \(risco moderado, confiança alta\)') 'uma linha por área com estado, risco e confiança'
Assert-True ($txt -match 'Sem setores realocados') 'as lacunas aparecem no texto'

# A série sem tendência é declarada pelo dossiê, não pelo modelo: GPU 'estável'
# não pode chegar sem dizer que a temperatura sob carga é desconhecida.
$txtD = Get-WMParecerText -Parecer (Get-Parecer) -Dossier $dos
Assert-True ($txtD -match 'série gpu0\.tempC\.b75 sem tendência: n30 = 7 < 10') 'com o dossiê, as lacunas DELE vão no texto, venha o que vier do modelo'
Assert-True ($txtD.IndexOf('Sem lastro no dossiê') -gt $txtD.IndexOf('ARMAZENAMENTO')) 'depois das áreas'

# ---------------------------------------------------------------------------
Start-TestGroup 'Telegram: mensagem de parecer'

$tgDir = Join-Path ([System.IO.Path]::GetTempPath()) ('wm-tg-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $tgDir -Force | Out-Null
$tgArq = Join-Path $tgDir 'tg.json'
'{"token":"t","chatId":"c"}' | Set-Content -LiteralPath $tgArq -Encoding UTF8
$cap = @{ n = 0 }
$tr = { param($url, $payload) $cap.n++; $cap.texto = $payload.text; @{ ok = $true } }.GetNewClosure()
$notTg = Join-Path $root 'src\notifiers\Notify-Telegram.ps1'
$relPar = [pscustomobject]@{ kind = 'parecer'; host = $env:COMPUTERNAME; day = '2026-12-13'; window = '2026-12-13' }
$rt = & $notTg -Text "RESUMO`nCPU: estavel" -Report $relPar -Config (Get-WMConfig) -CaminhoConfig $tgArq -Transporte $tr
Assert-True ($rt.ok -eq $true) 'parecer é enviado'
Assert-True ($cap.texto -like "WinMonitor - $($env:COMPUTERNAME) - parecer semanal 2026-12-13*") 'cabeçalho de parecer semanal'
Assert-True ($cap.texto -match 'CPU: estavel') 'com o texto recebido'
Assert-True (-not ($cap.texto -match 'Veredito')) 'sem veredito nem achados do relatório'
$rt = & $notTg -Text "RESUMO`nCPU: estavel" -Report $relPar -Config (Get-WMConfig) -CaminhoConfig $tgArq -Transporte $tr
Assert-Equal 2 $cap.n 'parecer igual ao anterior sai de novo: é semanal, não repetição diária'
Assert-True (-not (Test-Path -LiteralPath (Join-Path $tgDir 'winmonitor-telegram-ultimo.txt'))) 'e não mexe no "último enviado" do relatório diário'
$rt = & $notTg -Text ('x' * 5000) -Report $relPar -Config (Get-WMConfig) -CaminhoConfig $tgArq -Transporte $tr
Assert-True ($cap.texto -match 'data\\parecer$') "parecer cortado aponta para data\parecer, não para o relatório (fim: $($cap.texto.Substring($cap.texto.Length - 60)))"
Remove-Item -LiteralPath $tgDir -Recurse -Force -ErrorAction SilentlyContinue

# ---------------------------------------------------------------------------
Start-TestGroup 'Quando o parecer roda'


$raizP = Join-Path ([System.IO.Path]::GetTempPath()) ('wm-parecer-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path (Join-Path $raizP 'data\parecer') -Force | Out-Null
$cfgP = Get-WMConfig
function Set-Parecer { param([string]$Dia, [string]$Status, [string]$Motivo) (@{ day = $Dia; status = $Status; reason = $Motivo } | ConvertTo-Json) | Set-Content -LiteralPath (Join-Path $raizP "data\parecer\$Dia.json") -Encoding UTF8 }
function Clear-Pareceres { Get-ChildItem -LiteralPath (Join-Path $raizP 'data\parecer') -File | Remove-Item -Force }

Set-Parecer '2026-12-13' 'aceito'
$due = Test-WMParecerDue -Root $raizP -Day '2026-12-16' -Config $cfgP
Assert-True ($due.due -eq $false) 'quarta-feira com parecer de 3 dias atrás: não roda'
Assert-Equal '2026-12-20' $due.next 'e o próximo é o domingo seguinte'

Clear-Pareceres; Set-Parecer '2026-12-07' 'aceito'
Assert-True ((Test-WMParecerDue -Root $raizP -Day '2026-12-16' -Config $cfgP).due -eq $true) 'domingo perdido: último parecer há 9 dias, roda na quarta'

Clear-Pareceres; Set-Parecer '2026-12-10' 'aceito'
Assert-True ((Test-WMParecerDue -Root $raizP -Day '2026-12-13' -Config $cfgP).due -eq $true) 'domingo roda mesmo com parecer recente'

Clear-Pareceres; Set-Parecer '2026-12-13' 'aceito'
Assert-True ((Test-WMParecerDue -Root $raizP -Day '2026-12-13' -Config $cfgP).due -eq $false) 'domingo que já tem parecer aceito não roda de novo'
Clear-Pareceres; Set-Parecer '2026-12-13' 'falhou'
Assert-True ((Test-WMParecerDue -Root $raizP -Day '2026-12-13' -Config $cfgP).due -eq $true) 'domingo cujo parecer falhou tenta de novo'
Clear-Pareceres
Assert-True ((Test-WMParecerDue -Root $raizP -Day '2026-12-16' -Config $cfgP).due -eq $true) 'sem parecer nenhum: roda'

# Domingo cuja chamada falhou (rede, 529, truncamento) não é parecer: a semana
# não pode ficar sem ele até o domingo seguinte.
Clear-Pareceres; Set-Parecer '2026-12-13' 'falhou' 'chamada falhou: (529) Overloaded'
Assert-True ((Test-WMParecerDue -Root $raizP -Day '2026-12-14' -Config $cfgP).due -eq $true) 'domingo com chamada que falhou: a segunda tenta de novo'
Clear-Pareceres; Set-Parecer '2026-12-13' 'falhou' 'resposta truncada em max_tokens; aumente maxTokens'
Assert-True ((Test-WMParecerDue -Root $raizP -Day '2026-12-14' -Config $cfgP).due -eq $true) 'domingo truncado: a segunda tenta de novo'
# Falha de configuração repetiria todo dia a mesma mensagem: essa vale pela semana.
Clear-Pareceres; Set-Parecer '2026-12-13' 'falhou' 'sem chave: preencha claude.apiKey em config\secrets.json ou defina ANTHROPIC_API_KEY'
Assert-True ((Test-WMParecerDue -Root $raizP -Day '2026-12-14' -Config $cfgP).due -eq $false) 'domingo sem chave: não insiste todo dia'
Clear-Pareceres; Set-Parecer '2026-12-13' 'rejeitado' '1 violação(ões): número'
Assert-True ((Test-WMParecerDue -Root $raizP -Day '2026-12-14' -Config $cfgP).due -eq $false) 'domingo rejeitado pela conferência: o modelo já foi ouvido, não repete'
Clear-Pareceres

# ---------------------------------------------------------------------------
Start-TestGroup 'Driver do parecer'

$driver = Join-Path $root 'src\Invoke-Parecer.ps1'
$dDia = '2026-12-13'
New-Item -ItemType Directory -Path (Join-Path $raizP 'data\dossie') -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $raizP 'data\notify') -Force | Out-Null
$dosAqui = $dossieJson | ConvertFrom-Json
$dosAqui.host = $env:COMPUTERNAME
($dosAqui | ConvertTo-Json -Depth 12) | Set-Content -LiteralPath (Join-Path $raizP "data\dossie\$dDia.json") -Encoding UTF8
$estadoArq = Join-Path $raizP 'data\notify\state.json'
'{"lastNotifiedDay":"2026-12-12"}' | Set-Content -LiteralPath $estadoArq -Encoding UTF8
$estadoAntes = [IO.File]::ReadAllBytes($estadoArq)

$tgCfg = Join-Path $raizP 'tg.json'
'{"token":"t","chatId":"c"}' | Set-Content -LiteralPath $tgCfg -Encoding UTF8
$enviado = @{}
$tgTransp = { param($url, $payload) $enviado.texto = $payload.text; @{ ok = $true } }.GetNewClosure()

function New-ProvFalso {
    param([string]$Corpo)
    $p = Join-Path $raizP ('prov-' + [guid]::NewGuid().ToString('N').Substring(0, 6) + '.ps1')
    @"
param(`$Package, `$Config, `$Secrets, [string]`$SystemPrompt, `$Schema, `$Settings, [scriptblock]`$Transporte)
$Corpo
"@ | Set-Content -LiteralPath $p -Encoding UTF8
    $p
}
$jsonOk  = $parecerJson.Replace("'", "''")
$provOk  = New-ProvFalso "@{ ok = `$true; text = '$jsonOk'; model = 'falso'; fallback = `$false; usage = @{ input_tokens = 1 } }"
$jsonRuim = ($parecerJson -replace '"area": "gpu", "estado": "sem_dado"', '"area": "gpu", "estado": "estavel"').Replace("'", "''")
$provRuim = New-ProvFalso "@{ ok = `$true; text = '$jsonRuim'; model = 'falso'; fallback = `$false; usage = @{} }"
$provBoom = New-ProvFalso "throw 'provedor explodiu'"

function Invoke-Driver { param([string]$Prov, [switch]$DryRun)
    $enviado.Remove('texto')
    $o = & $driver -Day $dDia -Root $raizP -Force -ProviderScript $Prov -NotifyConfigPath $tgCfg -NotifyTransporte $tgTransp -DryRun:$DryRun 3>&1 2>&1 | Out-String
    $o
}
function Read-Registro { Get-Content -LiteralPath (Join-Path $raizP "data\parecer\$dDia.json") -Raw -Encoding UTF8 | ConvertFrom-Json }

$o = Invoke-Driver $provOk
Assert-True ($o -match "PARECER: entregue $dDia") "parecer válido é entregue (saída: $($o.Trim()))"
$reg = Read-Registro
Assert-Equal 'aceito' $reg.status 'registro com status aceito'
Assert-Equal 'falso' $reg.model 'com o modelo que respondeu'
Assert-True (Test-Path -LiteralPath (Join-Path $raizP "data\parecer\$dDia.txt")) 'texto legível gravado'
Assert-True (Test-Path -LiteralPath (Join-Path $raizP 'data\parecer\ultimo.json')) 'e o ultimo.json que a cadeia confere'
Assert-True ([string]$enviado.texto -like "WinMonitor - $($env:COMPUTERNAME) - parecer semanal $dDia*") "Telegram recebe a mensagem de parecer (veio '$([string]$enviado.texto | Select-Object -First 1)')"
Assert-True ([string]$enviado.texto -match 'ARMAZENAMENTO: deteriorando') 'com o texto do parecer'
Assert-True ([string]$enviado.texto -match 'gpu0\.tempC\.b75 sem tendência') 'e com as lacunas do dossiê'
Assert-True (-not ([string]$enviado.texto -match 'Veredito:')) 'e sem as linhas de veredito do relatório diário'

$o = Invoke-Driver $provRuim
Assert-True ($o -match 'PARECER: rejeitado') "parecer reprovado duas vezes é rejeitado (saída: $($o.Trim()))"
$reg = Read-Registro
Assert-Equal 'rejeitado' $reg.status 'registro com status rejeitado'
Assert-Equal 2 $reg.attempts 'depois de duas tentativas (maxRetries = 1)'
Assert-True (@($reg.violations | Where-Object { $_ -like 'sem dado:*' }).Count -gt 0) 'com as violações gravadas'
Assert-True ([string]$enviado.texto -match 'não saiu') 'o Telegram recebe só a linha de que o parecer não saiu'
Assert-True (-not ([string]$enviado.texto -match 'GPU: estavel|GPU: estável')) 'e nunca o texto reprovado'

$o = Invoke-Driver $provBoom
Assert-True ($o -match 'PARECER: falhou') "provedor que lança vira falhou, não exceção (saída: $($o.Trim()))"
Assert-Equal 'falhou' (Read-Registro).status 'registro com status falhou'

Remove-Item -LiteralPath (Join-Path $raizP "data\parecer\$dDia.json") -Force
$o = Invoke-Driver $provBoom -DryRun
Assert-True ($o -match 'dry-run') 'dry-run declara que não chamou o provedor'
Assert-True (-not (Test-Path -LiteralPath (Join-Path $raizP "data\parecer\$dDia.json"))) 'e não grava registro'
Assert-True (Test-Path -LiteralPath (Join-Path $raizP "data\parecer\$dDia.pacote.json")) 'mas grava o pacote'

$dosOutra = $dossieJson | ConvertFrom-Json
($dosOutra | ConvertTo-Json -Depth 12) | Set-Content -LiteralPath (Join-Path $raizP "data\dossie\$dDia.json") -Encoding UTF8
$o = Invoke-Driver $provOk
Assert-True ($o -match "PARECER: falhou.*FX") "dossiê de outra máquina não vai para o modelo (saída: $($o.Trim()))"
Assert-Null $enviado.texto 'e nada sai pelo Telegram'

$o = & $driver -Day '2026-12-16' -Root $raizP -ProviderScript $provOk -NotifyConfigPath $tgCfg -NotifyTransporte $tgTransp 3>&1 2>&1 | Out-String
Assert-True ($o -match 'PARECER: nao e dia \(proximo: 2026-12-20\)') "sem -Force, fora do dia declara o próximo (saída: $($o.Trim()))"

<#
    DOSSIÊ SEM NENHUMA SÉRIE NÃO VAI AO MODELO. Medido: um projeto de teste sem
    dado nenhum gerou dossiê com o host desta máquina (não havia rollup de onde
    tirar outro), a guarda de host deixou passar, e a suíte pagou um parecer
    real sobre uma máquina vazia — entregue no Telegram do dono.
#>
$marca = Join-Path $raizP 'provedor-chamado.txt'
$provMarca = New-ProvFalso "Set-Content -LiteralPath '$marca' -Value 'sim'; @{ ok = `$true; text = '$jsonOk'; model = 'falso'; fallback = `$false; usage = @{} }"
$dosVazio = $dossieJson | ConvertFrom-Json
$dosVazio.host = $env:COMPUTERNAME
$dosVazio.series = [pscustomobject]@{}
($dosVazio | ConvertTo-Json -Depth 12) | Set-Content -LiteralPath (Join-Path $raizP "data\dossie\$dDia.json") -Encoding UTF8
$o = Invoke-Driver $provMarca
Assert-True ($o -match 'PARECER: falhou - .*nenhuma série') "dossiê sem séries declara que não há o que avaliar (saída: $($o.Trim()))"
Assert-True (-not (Test-Path -LiteralPath $marca)) 'e o provedor NÃO é chamado'
Assert-Null $enviado.texto 'e nada sai pelo Telegram'
($dosAqui | ConvertTo-Json -Depth 12) | Set-Content -LiteralPath (Join-Path $raizP "data\dossie\$dDia.json") -Encoding UTF8

# Recusa é o modelo DIZENDO que não responde: rejeitado, não falha de chamada.
# Rejeitado segura a semana (Test-WMParecerDue), e a recusa não se repete todo dia.
$provRecusa = New-ProvFalso "@{ ok = `$false; reason = 'o modelo recusou a requisição (categoria: cyber)' }"
$o = Invoke-Driver $provRecusa
Assert-True ($o -match 'PARECER: rejeitado - o modelo recusou') "recusa do modelo é declarada como rejeitado (saída: $($o.Trim()))"
Assert-Equal 'rejeitado' (Read-Registro).status 'e gravada como rejeitado'

# Truncado em max_tokens: a nova tentativa vai com o dobro do teto, não igual.
$provCurto = New-ProvFalso "if ([int]`$Settings.maxTokens -lt 20000) { @{ ok = `$false; reason = 'resposta truncada em max_tokens; aumente maxTokens' } } else { @{ ok = `$true; text = '$jsonOk'; model = 'falso'; fallback = `$false; usage = @{} } }"
$o = Invoke-Driver $provCurto
Assert-True ($o -match "PARECER: entregue $dDia") "resposta truncada tenta de novo com teto maior e é entregue (saída: $($o.Trim()))"
Assert-Equal 2 ([int](Read-Registro).attempts) 'na segunda tentativa'

# -DryRun não custa nada: monta o pacote mesmo fora do dia de parecer.
Set-Parecer '2026-12-13' 'aceito'
Assert-True (-not (Test-WMParecerDue -Root $raizP -Day '2026-12-16' -Config $cfgP).due) 'pré-condição: 2026-12-16 não é dia de parecer'
$o = & $driver -Day '2026-12-16' -Root $raizP -DryRun -ProviderScript $provBoom -NotifyConfigPath $tgCfg -NotifyTransporte $tgTransp 3>&1 2>&1 | Out-String
Assert-True ($o -match 'PARECER: dry-run') "-DryRun sem -Force monta o pacote mesmo fora do dia (saída: $($o.Trim()))"

# ---------------------------------------------------------------------------
Start-TestGroup 'A suíte nunca alcança a API nem o Telegram de verdade'

Assert-True ([string]::IsNullOrEmpty($env:ANTHROPIC_API_KEY)) 'o TestKit apaga ANTHROPIC_API_KEY do processo de teste'
Assert-True (-not [string]::IsNullOrEmpty($env:WINMONITOR_TELEGRAM_CONFIG) -and -not (Test-Path -LiteralPath $env:WINMONITOR_TELEGRAM_CONFIG)) 'e aponta o Telegram para um arquivo que não existe'
$cfgCopia = Join-Path $raizP 'copia-config'
New-Item -ItemType Directory -Path (Join-Path $raizP 'cfg-origem\config') -Force | Out-Null
'{}' | Set-Content -LiteralPath (Join-Path $raizP 'cfg-origem\config\config.json') -Encoding UTF8
'{"claude":{"apiKey":"x"}}' | Set-Content -LiteralPath (Join-Path $raizP 'cfg-origem\config\secrets.json') -Encoding UTF8
New-Item -ItemType Directory -Path $cfgCopia -Force | Out-Null
Copy-WMTestConfig -Source (Join-Path $raizP 'cfg-origem\config') -Destination $cfgCopia
Assert-True (Test-Path -LiteralPath (Join-Path $cfgCopia 'config\config.json')) 'a cópia de config para projeto de teste leva o config.json'
Assert-True (-not (Test-Path -LiteralPath (Join-Path $cfgCopia 'config\secrets.json'))) 'mas nunca o secrets.json'
$copiasCruas = @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.ps1' -File | Select-String -Pattern ("Copy-Item[^`r`n]*'con" + "fig'") | ForEach-Object { "$($_.Filename):$($_.LineNumber)" })
Assert-Equal 0 $copiasCruas.Count "nenhum teste copia config com Copy-Item cru (achados: $($copiasCruas -join ', '))"
$mutSrc = Get-Content -LiteralPath (Join-Path $root 'tools\Test-Mutantes.ps1') -Raw -Encoding UTF8
Assert-True (@($mutSrc -split "`n" | Where-Object { $_ -match 'Remove-Item' -and $_ -match "'\*secret\*\.json'" -and $_ -notmatch '^\s*#' }).Count -ge 1) 'a bateria de mutação apaga *secret*.json da cópia em que aplica cada mutante'
$tgPadrao = & (Join-Path $root 'src\notifiers\Notify-Telegram.ps1') -Text 'x' -Report ([pscustomobject]@{ kind = 'parecer'; host = $env:COMPUTERNAME; day = 'd'; window = 'd' }) -Config (Get-WMConfig) -Transporte { param($u, $p) throw 'NAO PODIA ENVIAR' }
Assert-True ($tgPadrao.ok -ne $true -and [string]$tgPadrao.detail -notmatch 'NAO PODIA') "sem -CaminhoConfig, o Telegram da suíte não acha configuração e não envia (veio: $($tgPadrao.detail))"


$estadoDepois = [IO.File]::ReadAllBytes($estadoArq)
Assert-True ([Convert]::ToBase64String($estadoAntes) -eq [Convert]::ToBase64String($estadoDepois)) 'o estado de notificação fica intocado: o parecer não alerta'

Remove-Item -LiteralPath $raizP -Recurse -Force -ErrorAction SilentlyContinue

Show-TestSummary
exit (Get-TestExitCode)
