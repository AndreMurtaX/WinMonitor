#requires -Version 5.1
<#
    Bateria de mutação: prova que uma trava é defendida por teste.

    POR QUE ESTA FERRAMENTA EXISTE
    ------------------------------
    Sete verificações adversariais seguidas reprovaram este projeto, e a sétima
    nomeou a causa raiz — que não era o código:

        "Não é o código que não converge — é o método de aceitação."

    O método era: medir à mão, escrever o comentário com a medição, comitar. Ele
    produz código majoritariamente CERTO e defesa sistematicamente AUSENTE. Por
    isso a contagem de bloqueadores não caía — 6, 6, 4, 4, 5, 6, 6 — e por isso
    a mesma correção era refeita três vezes: ninguém segurava a anterior.

    A REGRA NOVA, e esta ferramenta é ela
    -------------------------------------
    Nenhuma correção entra sem um MUTANTE MORTO. Reverter a correção tem de
    deixar a suíte vermelha, e isso tem de ser DEMONSTRADO, não afirmado.

    Na primeira aplicação, contra dez correções que eu daria por prontas:
    CINCO mutantes sobreviveram. Metade do trabalho daquela sessão estava
    indefeso, e eu não saberia sem rodar isto.

    COMO USAR
    ---------
    Cada entrada reverte UMA correção numa cópia do projeto e roda a suíte que
    deveria defendê-la. Verde depois da reversão = trava indefesa.

        .\tools\Test-Mutantes.ps1
        .\tools\Test-Mutantes.ps1 -Somente 'BL-1'

    Ao acrescentar uma trava, acrescente aqui a mutação que a reverte. Se você
    não consegue escrever a mutação, provavelmente não sabe o que a trava
    defende.

    O QUE ISTO NÃO PEGA: teste que virou vácuo. Um 'Assert-True $true' não é
    revertido por mutação nenhuma. Só leitura humana e verificação adversarial
    pegam aquilo — está dito aqui em vez de negado.
#>
[CmdletBinding()]
param([string]$Somente)

$raiz = Split-Path -Parent $PSScriptRoot
$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

<#
    ÂNCORAS SEM ALTERNATIVA. Uma asserção 'A|B' sobrevive à mutação de A porque
    B ainda satisfaz — medido, aconteceu na primeira versão de uma destas.
    Uma obrigação, uma âncora.
#>

<#
    As linhas da lista de etapas da cadeia diária, para BL-DI6 trocar a ordem
    entre linha-base e avaliar. Ficam aqui, literais, porque a mutação precisa
    casar o texto exato do arquivo - e $true dentro delas não pode ser expandido.
#>
$diLB1  = '    @{ nome = ''linha-base''; script = ''New-Baseline.ps1'';  declara = ''baseline'''
$diLB2  = '       args = @{ IfMissing = $true; Reason = ''primeira linha-base, congelada pela cadeia diaria ao atingir a elegibilidade'' } }'
$diAval = '    @{ nome = ''avaliar'';    script = ''Invoke-Rules.ps1'';  produz = ''findings'' }'

$mutantes = @(
    @{ id='BL-1a'; nome='achado incompleto é categoria própria';  arq='src\WinMonitor.Laudo.psm1'
       de='ok         = ($inventados.Count -eq 0 -and $omitidos.Count -eq 0 -and $incompletos.Count -eq 0)'
       para='ok         = ($inventados.Count -eq 0 -and $omitidos.Count -eq 0)'; suite='Test-Laudo.ps1' }

    @{ id='BL-1b'; nome='o prompt nomeia os três campos';         arq='src\WinMonitor.Laudo.psm1'
       de='ruleId, reading e action'; para='os campos'; suite='Test-Laudo.ps1' }

    @{ id='BL-1c'; nome='o prompt diz que campo vazio é rejeitado'; arq='src\WinMonitor.Laudo.psm1'
       de='campo vazio é rejeitado'; para='campo livre'; suite='Test-Laudo.ps1' }

    @{ id='BL-1d'; nome='o prompt manda preencher, não remover';  arq='src\WinMonitor.Laudo.psm1'
       de='PREENCHA o campo: não remova o achado'; para='faça como preferir'; suite='Test-Laudo.ps1' }

    @{ id='BL-1e'; nome='o prompt ensina o que escrever sem ação'; arq='src\WinMonitor.Laudo.psm1'
       de='quando não há ação necessária, escreva isso'; para='algo'; suite='Test-Laudo.ps1' }

    @{ id='BL-5';  nome='regra sem id não mata o motor';          arq='src\WinMonitor.Rules.psm1'
       de='if ([string]::IsNullOrWhiteSpace($rid)) {'; para='if ($false) {'; suite='Test-Rules.ps1' }

    <#
        PROCEDÊNCIA DE MUTANTE: este assevera no módulo MAIS DISTANTE que
        consome o resultado, e não na linha do diff.

        O mutante acima prova que o motor não morre. Ele parava na fronteira do
        módulo — e o defeito estava um módulo adiante: o nome sintético que eu
        escolhi continha '#', o separador de campo do protocolo, e o laudo
        ficava ESTRUTURALMENTE INAPROVÁVEL. "Não mata o motor" era verdade e
        insuficiente; a consequência escrita no comentário era "e o dia
        continua", e é ELA que precisa de mutante.
    #>
    @{ id='BL-5b'; nome='o nome sintético não quebra o laudo';    arq='src\WinMonitor.Rules.psm1'
       de='"(regra sem id na posicao $indice)"'; para='"(regra #$indice sem id)"'; suite='Test-Laudo.ps1' }

    @{ id='BL-5c'; nome='duas regras sem id não colapsam';        arq='src\WinMonitor.Rules.psm1'
       de='"(regra sem id na posicao $indice)"'; para='"(regra sem id)"'; suite='Test-Rules.ps1' }

    @{ id='BL-Ea'; nome='campo de fachada é recusado';            arq='src\WinMonitor.Laudo.psm1'
       de='if (-not (Test-WMTextoSubstantivo $a.reading)) { $faltantes += ''reading'' }'
       para='if ([string]::IsNullOrWhiteSpace([string]$a.reading)) { $faltantes += ''reading'' }'; suite='Test-Laudo.ps1' }

    @{ id='BL-Eb'; nome='action de fachada é recusado';           arq='src\WinMonitor.Laudo.psm1'
       de='if (-not (Test-WMTextoSubstantivo $a.action))  { $faltantes += ''action'' }'
       para='if ([string]::IsNullOrWhiteSpace([string]$a.action))  { $faltantes += ''action'' }'; suite='Test-Laudo.ps1' }

    @{ id='BL-B';  nome='o dia decorrido é o dia LOCAL';          arq='src\WinMonitor.Report.psm1'
       de='$agoraLocal = $NowUtc.ToLocalTime()'; para='$agoraLocal = $NowUtc'; suite='Test-Report.ps1' }

    @{ id='BL-Cb'; nome='o frescor usa o MAIOR carimbo do passado'; arq='src\WinMonitor.Report.psm1'
       de='$ultimoReal = ($passado | Sort-Object)[-1]'; para='$ultimoReal = $passado[0]'; suite='Test-Report.ps1' }

    @{ id='BL-6';  nome='zero regra avaliada = cobertura incompleta'; arq='src\WinMonitor.Rules.psm1'
       de='if (@($avaliadas).Count -eq 0) {'; para='if ($false) {'; suite='Test-Rules.ps1' }

    @{ id='BL-3';  nome='carimbo no futuro não prova frescor';    arq='src\WinMonitor.Report.psm1'
       de='if ($atraso -lt 0) {'; para='if ($false) {'; suite='Test-Report.ps1' }

    @{ id='BL-2a'; nome='a razão da coleta sai com ok=true';      arq='src\WinMonitor.Report.psm1'
       de='} elseif (-not [string]::IsNullOrWhiteSpace([string]$Report.health.reason)) {'
       para='} elseif ($false) {'; suite='Test-Report.ps1' }

    @{ id='BL-2b'; nome='cobertura contra o dia DECORRIDO';       arq='src\WinMonitor.Report.psm1'
       de='$esperadasAteAgora = [Math]::Max(1.0, $minutosDoDia / [Math]::Max(1, $IntervalMinutes))'
       para='$esperadasAteAgora = [double]$saude.expectedPerDay'; suite='Test-Report.ps1' }

    <#
        A LEITURA DE SAIDA DETECTA A CODIFICACAO EM VEZ DE ESCOLHE-LA.

        Estes dois substituem os antigos, que trocavam '-Encoding OEM' por
        '-Encoding UTF8'. Aquela escolha estava MEDIDA byte a byte, e a medicao
        ENVELHECEU: a pagina de codigo desta maquina passou a ser 65001, o filho
        passou a escrever UTF-8, e a leitura OEM passou a destruir o acento.
        Sete assercoes vermelhas - todas as que casavam palavra acentuada, e
        nenhuma das que nao casavam.

        BL-4a fixa a leitura em cp850: numa maquina com console UTF-8 o acento
        das mensagens do portao chega quebrado e os cenarios acentuados acusam.

        BL-4a2 fixa o RECUO em UTF-8, matando o ramo que existe para console
        cp850. Os testes de bytes sinteticos do Test-Gate sao a unica forma de
        exercitar esse ramo numa maquina cujo console e UTF-8.

        Os tres miram o Run-All. Antes BL-4a2 e BL-4a3 miravam uma COPIA do
        leitor que o Test-Gate mantinha, e era a copia que os bytes sinteticos
        exercitavam; o leitor do Run-All so tinha os cenarios de ponta a ponta,
        que leem na pagina do console. Medido pela bateria completa: rodando de
        um console cp850, BL-4a SOBREVIVIA - cp850 era a resposta certa por
        coincidencia. Agora o Test-Gate extrai a funcao do Run-All pela AST.
    #>
    @{ id='BL-4a'; nome='a leitura nao e fixada em cp850';        arq='tests\Run-All.ps1'
       de='$estrito = New-Object System.Text.UTF8Encoding($false, $true)'
       para='$estrito = [System.Text.Encoding]::GetEncoding(850)'; suite='Test-Gate.ps1' }

    <#
        Ler COMPARTILHADO. ReadAllBytes abre sem compartilhamento e estoura se
        outro processo ainda segura o arquivo - que e o caso sempre que o portao
        mata um filho por prazo e le a saida dele em seguida.
    #>
    @{ id='BL-4a3'; nome='a leitura de saida e compartilhada';    arq='tests\Run-All.ps1'
       de='$fs = New-Object System.IO.FileStream($Caminho, [System.IO.FileMode]::Open,'
       para='$bytes = [System.IO.File]::ReadAllBytes($Caminho); $fs = New-Object System.IO.FileStream($Caminho, [System.IO.FileMode]::Open,'
       suite='Test-Gate.ps1' }

    @{ id='BL-4a2'; nome='o recuo para cp850 existe e funciona';  arq='tests\Run-All.ps1'
       de='$oem = [System.Text.Encoding]::GetEncoding([System.Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)'
       para='$oem = [System.Text.Encoding]::UTF8'; suite='Test-Gate.ps1' }

    <#
        O canal local monta XML. Sem escapar, um '&' vindo de nome de disco
        quebra o documento e a notificacao some SEM ERRO - o pior desfecho para
        um canal de aviso. A mutacao remove o escape.
    #>
    @{ id='BL-T';  nome='o canal local escapa XML';               arq='src\notifiers\Notify-Toast.ps1'
       de='function Protege { param([string]$s) [System.Security.SecurityElement]::Escape($s) }'
       para='function Protege { param([string]$s) $s }'; suite='Test-Report.ps1' }

    <#
        As quatro travas que nasceram da comparacao de modelos: o pacote passou
        a DAR a resposta em vez de pedir deducao, e a remocao de literais passou
        a conhecer o nome da maquina e os caminhos dentro das razoes.
    #>
    @{ id='BL-G';  nome='o pacote traz a lista pronta de lacunas'; arq='src\WinMonitor.Laudo.psm1'
       de='$pacote.gapsToDeclare = @($lacunas)'; para='$pacote.gapsToDeclare = @()'; suite='Test-Laudo.ps1' }

    @{ id='BL-O';  nome='o pacote diz se hipotese e permitida';    arq='src\WinMonitor.Laudo.psm1'
       de='$pacote.observationsAllowed = (@($Findings.findings).Count -gt 0)'
       para='$pacote.observationsAllowed = $true'; suite='Test-Laudo.ps1' }

    @{ id='BL-H';  nome='o nome da maquina nao vira numero inventado'; arq='src\WinMonitor.Laudo.psm1'
       de='[void]$literais.Add([string]$Package.host)'; para='$null = $Package'; suite='Test-Laudo.ps1' }

    <#
        A substituição não pode quebrar a sintaxe do arquivo mutado: '# removido'
        numa linha dentro de bloco engole a chave de fechamento que vem depois,
        a suíte morre no parse e a bateria classifica como INCONCLUSIVO. Foi o
        que aconteceu aqui — e a classificação nova estava certa: ela recusou-se
        a chamar de morto o que não tinha rodado.
    #>
    @{ id='BL-R';  nome='o caminho dentro da razao da lacuna some'; arq='src\WinMonitor.Laudo.psm1'
       de='[void]$literais.Add($m.Value)'
       para='$null = $m'; suite='Test-Laudo.ps1' }

    <#
        AS TRAVAS DA PRÓPRIA AFERIÇÃO — impossíveis de mutar até o sandbox
        passar a copiar 'tools'. A ferramenta que decide o portão era a única
        peça do repositório que ninguém podia sabotar.
    #>
    @{ id='BL-91a'; nome='o portao reprova bateria com codigo != 0'; arq='tests\Run-All.ps1'
       de='if ($codBat -ne 0) {'; para='if ($false) {'; suite='Test-Gate.ps1' }

    @{ id='BL-91b'; nome='bateria muda nao prova nada';            arq='tests\Run-All.ps1'
       de="[void]`$falhas.Add('bateria de mutação: saiu com zero mas não declarou quantos mutantes morreram')"
       para='$null = $codBat'; suite='Test-Gate.ps1' }

    @{ id='BL-91c'; nome='bateria com ZERO mutantes nao prova nada'; arq='tests\Run-All.ps1'
       de='if ($qtd -lt 1) {'; para='if ($false) {'; suite='Test-Gate.ps1' }

    @{ id='BL-91d'; nome='a contagem da bateria e conferida';       arq='tests\Run-All.ps1'
       de='if ($mortos -ne $qtd) {'; para='if ($false) {'; suite='Test-Gate.ps1' }

    @{ id='BL-92';  nome='a bateria tem prazo';                     arq='tests\Run-All.ps1'
       de='if (-not $pb.WaitForExit($BateriaTimeoutSec * 1000)) {'
       para='if ($false) { $pb.WaitForExit()'; suite='Test-Gate.ps1' }

    @{ id='BL-93';  nome='o sandbox da bateria copia tools';        arq='tools\Test-Mutantes.ps1'
       de="foreach (`$d in 'src', 'config', 'tests', 'tools') {"
       para="foreach (`$d in 'src', 'config', 'tests') {"; suite='Test-Gate.ps1' }

    <#
        As tres travas que b5543bf introduziu sem mutante - medidas vivas pela
        nona verificacao.
    #>
    @{ id='BL-95a'; nome='piso de dois alfanumericos';            arq='src\WinMonitor.Laudo.psm1'
       de='(@([regex]::Matches($s, ''[\p{L}\d]'')).Count -ge 2)'
       para='(@([regex]::Matches($s, ''[\p{L}\d]'')).Count -ge 1)'; suite='Test-Laudo.ps1' }

    @{ id='BL-95b'; nome='Trim antes da denylist de fachada';     arq='src\WinMonitor.Laudo.psm1'
       de='$s = $s.Trim()'; para='$s = $s'; suite='Test-Laudo.ps1' }

    @{ id='BL-95c'; nome='ramo do dia FECHADO na cobertura';      arq='src\WinMonitor.Report.psm1'
       de='if ($ehHoje) {'; para='if ($true) {'; suite='Test-Report.ps1' }

    <#
        Saude de disco: so 'Healthy' conta como saudavel. A mutacao troca a
        comparacao por "nao e Unhealthy", que aceita Warning como sao - o
        degrau que o Windows usa justamente para avisar antes de desistir.
    #>
    @{ id='BL-D1';  nome='so Healthy conta como saudavel';        arq='src\probes\Probe-DiskHealth.ps1'
       de='$ok = ($saude -ceq ''Healthy'')'; para='$ok = ($saude -cne ''Unhealthy'')'; suite='Test-Exam.ps1' }

    @{ id='BL-D2';  nome='sonda de disco que falha devolve NULO'; arq='src\probes\Probe-DiskHealth.ps1'
       de='disks    = $null'; para='disks    = @()'; suite='Test-Exam.ps1' }

    <#
        -ceq E NAO -eq: '-eq' e insensivel a caixa, entao 'healthy' minusculo
        passava por saudavel. Nao e preciosismo - HealthStatus chega como texto
        de fonte externa, e "aceito qualquer caixa" e como um valor que eu nao
        reconheco vira aprovacao silenciosa.
    #>
    @{ id='BL-D3';  nome='saude de disco compara com caixa';      arq='src\probes\Probe-DiskHealth.ps1'
       de='$ok = ($saude -ceq ''Healthy'')'; para='$ok = ($saude -eq ''Healthy'')'; suite='Test-Exam.ps1' }

    <#
        ZERO DISCO NAO E ZERO DOENTE. Sem este ramo, a maquina que nao devolve
        disco nenhum sai com unhealthy=0 - a leitura mais tranquilizadora
        possivel para a situacao em que nada foi lido.
    #>
    @{ id='BL-D4';  nome='zero disco lido nao vira zero doente';  arq='src\probes\Probe-DiskHealth.ps1'
       de='if ($lidos.Count -eq 0) {'; para='if ($false) {'; suite='Test-Exam.ps1' }

    <#
        A CADEIA DA REGRA, ponta a ponta: sonda registrada no exame, regra
        apontando para a chave que a sonda escreve, motor avaliando. Cada elo
        sozinho passa com o vizinho quebrado - foi assim que a regra de disco
        ficou tres fases declarada e nunca avaliada.
    #>
    @{ id='BL-X1';  nome='a sonda de disco esta no exame';        arq='config\config.json'
       de='"name":  "DiskHealth",'; para='"name":  "DiskHealthX",'; suite='Test-Exam.ps1' }

    @{ id='BL-X3';  nome='a regra le a chave que a sonda escreve'; arq='config\thresholds.json'
       de='"metric":  "dsk.unhealthy",'; para='"metric":  "dsk.doentes",'; suite='Test-Exam.ps1' }

    <#
        O X2 QUE FALTAVA - e a lista pulava de X1 para X3 sem que ninguem
        notasse. Este e o enxerto do exame na raiz da avaliacao: o UNICO caminho
        de producao que poe 'evt' e 'dsk' no objeto que o motor de regras le.

        Medido pela decima primeira verificacao: descartar as duas chaves
        deixava as OITO suites verdes, 822 de 822, e um 'throw' dentro do bloco
        provava que nenhuma linha dali jamais executara sob teste. Em producao
        isso desliga as duas regras de falha de hardware do projeto, e o
        veredito continua "normal".

        O Test-Exam AFIRMAVA que esta mutacao estava defendida. Ela nao estava:
        aquele teste fazia o enxerto ele mesmo, com Add-Member. Testar a propria
        imitacao do codigo nao e testar o codigo.
    #>
    @{ id='BL-X2';  nome='o enxerto do exame chega ao motor';     arq='src\Invoke-Rules.ps1'
       de="if (`$k -in 'v', 'host', 'at', 'mode', 'coverage', 'complete') { continue }"
       para="if (`$k -in 'v', 'host', 'at', 'mode', 'coverage', 'complete', 'dsk', 'evt') { continue }"
       suite='Test-Drivers.ps1' }

    <#
        SMART FINO: as tres promessas da sonda nova, cada uma nascida de um
        detalhe MEDIDO na maquina real e nao suposto.

        BL-S1  ausencia por CAMPO. Um dos tres discos desta maquina responde
               temperatura e nao responde horas nem erros de leitura - e e o
               mais quente dos tres. Campo vazio virando zero faz "zero erro de
               leitura" ser afirmado sobre um disco que nao informou erro
               nenhum.

        BL-S2  casamento por DeviceId, nao por posicao. Com um disco sem
               contador, casar por posicao faz todos os seguintes deslizarem, e
               cada numero passa a descrever o disco errado - continuando a
               parecer medido.

        BL-S3  cobertura parcial DECLARADA. A previsao de falha responde por 1
               dos 3 discos aqui. "Nenhum disco preve falha" seria verdade sobre
               o coberto e silencio sobre os outros dois.
    #>
    @{ id='BL-S1'; nome='campo vazio de contador vira NULO';      arq='src\probes\Probe-SmartDetail.ps1'
       de='if ([string]::IsNullOrWhiteSpace($texto)) { return $null }'
       para='if ([string]::IsNullOrWhiteSpace($texto)) { return 0.0 }'; suite='Test-Exam.ps1' }

    @{ id='BL-S2'; nome='contador casa por DeviceId, nao posicao'; arq='src\probes\Probe-SmartDetail.ps1'
       de='$c  = if ($porId.ContainsKey($id)) { $porId[$id] } else { $null }'
       para='$c  = @($lidosContadores)[$lista.Count]'; suite='Test-Exam.ps1' }

    @{ id='BL-S3'; nome='cobertura parcial de previsao e dita';   arq='src\probes\Probe-SmartDetail.ps1'
       de='} elseif ($null -ne $entradas -and $entradas -ne $qtdDiscos) {'
       para='} elseif ($false) {'; suite='Test-Exam.ps1' }

    <#
        A RONDA E AS SONDAS DELA, que ate agora nao tinham defensor nenhum.

        A decima segunda verificacao mediu o buraco em vez de estima-lo: 'throw'
        como primeira instrucao executavel de dez arquivos de producao, e as
        OITO suites continuaram verdes - 871 de 871, codigo 0. 916 linhas em que
        a mutacao mais detectavel que existe sobrevivia, incluindo o caminho que
        roda a cada minuto nesta maquina.
    #>
    @{ id='BL-W1'; nome='sonda de CPU nao escreve arquivo';       arq='src\probes\Probe-Cpu.ps1'
       de="param(`r`n    `$Facts,`r`n    [int]`$TimeoutSec = 8`r`n)"
       para="param(`r`n    `$Facts,`r`n    [int]`$TimeoutSec = 8`r`n)`r`nif (`$null -eq `$Facts) { `$Facts = Get-WMHostFacts }"
       suite='Test-Patrol.ps1' }

    @{ id='BL-W2'; nome='sonda de memoria nao escreve arquivo';   arq='src\probes\Probe-Memory.ps1'
       de="param(`r`n    `$Facts,`r`n    [int]`$TimeoutSec = 8`r`n)"
       para="param(`r`n    `$Facts,`r`n    [int]`$TimeoutSec = 8`r`n)`r`nif (`$null -eq `$Facts) { `$Facts = Get-WMHostFacts }"
       suite='Test-Patrol.ps1' }

    <#
        O CONTRATO DA AMOSTRA. 'mode' e o que o armazem usa para separar ronda de
        exame; trocar o literal faz o dia inteiro de coleta virar amostra de tipo
        desconhecido, sem erro nenhum no caminho.
    #>
    @{ id='BL-W3'; nome='a amostra se declara como ronda';        arq='src\Invoke-Patrol.ps1'
       de="mode = 'patrol'"; para="mode = 'ronda'"; suite='Test-Patrol.ps1' }

    <#
        ANEXAR, NUNCA SUBSTITUIR. Uma amostra por minuto durante o dia inteiro:
        trocar a anexacao por escrita deixa o arquivo com a ULTIMA amostra e
        descarta as 1439 anteriores - e o arquivo continua existindo, com
        carimbo recente, parecendo coleta saudavel.
    #>
    @{ id='BL-W4'; nome='a amostra e ANEXADA, nao substituida';   arq='src\WinMonitor.psm1'
       de='[System.IO.File]::AppendAllText($Path, $line + "`r`n", $enc)'
       para='[System.IO.File]::WriteAllText($Path, $line + "`r`n", $enc)'; suite='Test-Patrol.ps1' }

    <#
        A FERRAMENTA QUE PROTEGE O ACENTO DESTRUIA O ACENTO.

        [Encoding]::UTF8.GetString() nao falha: substitui byte invalido por
        U+FFFD e devolve a string. Gravar de volta torna a corrupcao permanente,
        com a mensagem "BOM adicionado" anunciando sucesso. Medido: 5 acentos
        CP1252 -> 5 U+FFFD, bytes originais perdidos.
    #>
    @{ id='BL-E1'; nome='UTF-8 invalido nao vira U+FFFD gravado'; arq='tools\Repair-Encoding.ps1'
       de='$estrito = New-Object System.Text.UTF8Encoding($false, $true)'
       para='$estrito = New-Object System.Text.UTF8Encoding($false, $false)'; suite='Test-Patrol.ps1' }

    @{ id='BL-E2'; nome='UTF-8 valido nao e lido como ANSI';      arq='tools\Repair-Encoding.ps1'
       de='$text = $estrito.GetString($bytes)'
       para='$text = [System.Text.Encoding]::Default.GetString($bytes)'; suite='Test-Patrol.ps1' }

    <#
        A TERCEIRA sonda com o efeito colateral. O commit anterior disse "as
        outras duas" - eram tres, e esta escapou porque o exame SEMPRE passa
        -Facts: o ramo do default nunca executava sob o teste que a exercita.
    #>
    @{ id='BL-W5'; nome='sonda de eventos nao escreve arquivo';   arq='src\probes\Probe-Events.ps1'
       de="param(`r`n    `$Facts,"
       para="param(`r`n    `$Facts,`r`n    `$Ignorado = `$(`$Facts = Get-WMHostFacts),"
       suite='Test-Patrol.ps1' }

    <#
        A PROMESSA QUE O DONO DA MAQUINA LEU ANTES DE DAR TOKEN DE ADMINISTRADOR
        a uma tarefa que roda a cada minuto. Ela era falsa nas duas metades, e o
        MESMO commit que a escreveu mediu as duas como falsas.
    #>
    @{ id='BL-P3'; nome='o plano nao promete o que nao destrava'; arq='tools\Register-PatrolTask.ps1'
       de='ATENCAO: a RONDA em si nao le SMART fino'
       para='a ronda passa a poder ler SMART detalhado'; suite='Test-Drivers.ps1' }
    <#
        AS TRES INVARIANTES DA RONDA que nenhuma das nove suites defendia.
        Medidas vivas pela 13a verificacao: zerar cov.gap, por sonda que FALHOU
        dentro de cov.ok, e trocar exit 2 por exit 0 passavam as tres.

        O bloco de cobertura e o que o proprio Invoke-Patrol chama de razao de
        ser: "impede 'nenhum problema encontrado' de se confundir com 'nao
        consegui olhar'". A frase estava la, sem ninguem a segurando.
    #>
    @{ id='BL-W6'; nome='sonda que falha vira lacuna declarada'; arq='src\Invoke-Patrol.ps1'
       de='$gap[$probe.key] = $r.reason'; para='$null = $r'; suite='Test-Patrol.ps1' }

    @{ id='BL-W7'; nome='sonda que falha NAO entra em cov.ok';   arq='src\Invoke-Patrol.ps1'
       de="            default {`r`n                `$gap[`$probe.key] = `$r.reason"
       para="            default {`r`n                `$ok += `$probe.key`r`n                `$gap[`$probe.key] = `$r.reason"
       suite='Test-Patrol.ps1' }

    @{ id='BL-W8'; nome='sem modulo a ronda sai com 2';          arq='src\Invoke-Patrol.ps1'
       de='exit 2'; para='exit 0'; suite='Test-Patrol.ps1' }
    <#
        B-13.2 e B-13.3, medidos vivos pela 13a verificacao na sonda que entrou
        no dia anterior. Ela nasceu dos dados de UMA maquina, e o verificador
        achou as formas que eu nao previ.
    #>
    @{ id='BL-S4'; nome='ressalva de previsao nos DOIS sentidos'; arq='src\probes\Probe-SmartDetail.ps1'
       de='} elseif ($null -ne $entradas -and $entradas -ne $qtdDiscos) {'
       para='} elseif ($null -ne $entradas -and $entradas -lt $qtdDiscos) {'; suite='Test-Exam.ps1' }

    @{ id='BL-S5'; nome='o resumo diz sobre quantos discos fala'; arq='src\probes\Probe-SmartDetail.ps1'
       de='$respErros = @(@($lista) | Where-Object { $null -ne $_.readErrorsTotal }).Count'
       para='$respErros = $qtdDiscos'; suite='Test-Exam.ps1' }

    @{ id='BL-S6'; nome='PredictFailure comparado como TEXTO';    arq='src\probes\Probe-SmartDetail.ps1'
       de="if ([string]`$pv.PredictFailure -ceq 'True') { `$falhando++ }"
       para='if ($pv.PredictFailure) { $falhando++ }'; suite='Test-Exam.ps1' }

    @{ id='BL-S7'; nome='linha sem o campo e INDETERMINADA';      arq='src\probes\Probe-SmartDetail.ps1'
       de='if ($null -eq $pv -or $null -eq $pv.PredictFailure) { $indeterminadas++; continue }'
       para='if ($false) { $indeterminadas++; continue }'; suite='Test-Exam.ps1' }
    <#
        B-13.5: contador negado NAO e falha da sonda.

        O catch do Get-StorageReliabilityCounter e o caminho que ESTA maquina
        percorre em sessao comum, e nenhum teste o executava - o comentario do
        Test-Exam afirmava que -Falhar passava por ali, e -Falhar estoura antes,
        no Get-PhysicalDisk, que funciona sem elevacao.

        Em producao a troca muda o exame de "sonda com ressalva e dados nulos
        declarados" para "sonda falhou". Sao coisas diferentes: a primeira diz o
        que nao foi possivel medir, a segunda joga fora tudo que a sonda tinha a
        dizer sobre si.
    #>
    @{ id='BL-S8'; nome='contador negado nao e falha da sonda';   arq='src\probes\Probe-SmartDetail.ps1'
       de="return @{ ok = `$true; reason = `"Get-StorageReliabilityCounter falhou (exige elevação): `$(`$_.Exception.Message)`""
       para="return @{ ok = `$false; reason = `"Get-StorageReliabilityCounter falhou (exige elevação): `$(`$_.Exception.Message)`""
       suite='Test-Exam.ps1' }
    <#
        O CANAL TELEGRAM. Ele existe porque os outros dois falham exatamente
        quando mais precisam funcionar: o de arquivo escreve num disco que pode
        ser o que esta morrendo, e o toast aparece na sessao interativa - que a
        ronda deixou de ter quando passou para S4U.

        BL-TG1 e o que mais importa: o Telegram responde HTTP 200 COM ok=false.
        Tratar "houve resposta" como "entregou" faria o driver avancar o estado
        do dia e nunca mais tentar - o aviso sumiria com o sistema achando que
        avisou.
    #>
    @{ id='BL-TG1'; nome='200 com ok=false NAO e entrega';        arq='src\notifiers\Notify-Telegram.ps1'
       de='if ($resp -and $resp.ok -eq $true) {'; para='if ($resp) {'; suite='Test-Report.ps1' }

    @{ id='BL-TG2'; nome='nao configurado nao vira entrega';      arq='src\notifiers\Notify-Telegram.ps1'
       de='return @{ ok = $false; detail = "não configurado: $arqCfg não existe (crie com token e chatId do bot)" }'
       para='return @{ ok = $true; detail = "não configurado: $arqCfg não existe (crie com token e chatId do bot)" }'
       suite='Test-Report.ps1' }

    @{ id='BL-TG3'; nome='o corte da mensagem e DITO';            arq='src\notifiers\Notify-Telegram.ps1'
       de='$corpo = $corpo.Substring(0, $LIMITE_TELEGRAM - $aviso.Length) + $aviso'
       para='$corpo = $corpo.Substring(0, $LIMITE_TELEGRAM)'; suite='Test-Report.ps1' }

    @{ id='BL-TG4'; nome='cobertura incompleta vai na mensagem';  arq='src\notifiers\Notify-Telegram.ps1'
       de='if ($Report.coverage -and $Report.coverage.complete -ne $true) {'
       para='if ($false) {'; suite='Test-Report.ps1' }

    @{ id='BL-TG5'; nome='coleta parada vai na mensagem';         arq='src\notifiers\Notify-Telegram.ps1'
       de='if ($Report.health -and $Report.health.ok -ne $true) {'
       para='if ($false) {'; suite='Test-Report.ps1' }
    <#
        A CADEIA DIARIA, e as duas travas dela nasceram de defeitos da propria
        peca, medidos na primeira execucao dela.

        BL-DI1: a primeira versao so olhava se a etapa ESTOURAVA. Os scripts do
        projeto nao lancam - avisam com Write-Warning e retornam -, entao as
        tres emitiram aviso, nenhuma produziu arquivo, e a cadeia imprimiu
        "COMPLETA: agregado, avaliado e entregue" saindo com ZERO. E o defeito
        assinatura deste projeto dentro da peca escrita para acabar com ele.

        BL-DI2: a deteccao de aviso usava '-match', que e INSENSIVEL A CAIXA, e
        casava "Motivo do aviso: pulso" - texto legitimo de todo relatorio
        entregue. A cadeia reprovava num dia em que as tres etapas produziram
        tudo. Mesma armadilha do '-eq' da saude de disco, noutra roupa.
    #>
    @{ id='BL-DI1'; nome='etapa que nao produz nao e sucesso';    arq='src\Invoke-Diario.ps1'
       de='if ($qtd -eq 0) {'; para='if ($false) {'; suite='Test-Drivers.ps1' }

    @{ id='BL-DI2'; nome='so o PREFIXO de aviso conta';           arq='src\Invoke-Diario.ps1'
       de='if ($linha -cmatch ''^\s*(AVISO|WARNING):'') {'
       para='if ($linha -match ''AVISO|WARNING'') {'; suite='Test-Drivers.ps1' }

    <#
        A LINHA-BASE NA CADEIA DIARIA (17/12). Ela estava elegivel havia semanas
        e ninguem a congelava; as regras relativas cairam em "sem linha-base"
        por 97 dias. As quatro travas abaixo defendem o conserto de cada jeito
        de errar que ele tem:

        BL-DI3: -IfMissing deixa de conferir se ja existe, e a cadeia passa a
        REFAZER a linha-base todo dia - a janela movel que absorve em silencio
        a degradacao que o projeto existe para ver.
        BL-DI4: a etapa termina calada e conta como verde.
        BL-DI5: a etapa declara 'congelada' sem ter gravado nada, e conta.
        BL-DI6: a linha-base vem DEPOIS de avaliar, e o dia em que ela nasce e
        avaliado sem ela.
        BL-NB1: -IfMissing passa a aceitar -Force, e uma tarefa agendada pode
        forcar referencia sobre dado insuficiente.
    #>
    @{ id='BL-DI3'; nome='a cadeia nunca refaz a linha-base';     arq='src\New-Baseline.ps1'
       de='if ($IfMissing -and (Test-Path -LiteralPath $alvoExistente)) {'
       para='if ($false) {'; suite='Test-Drivers.ps1' }

    @{ id='BL-DI4'; nome='linha-base calada nao e sucesso';       arq='src\Invoke-Diario.ps1'
       de='if ($linhaDesfecho.Count -eq 0) {'; para='if ($false) {'; suite='Test-Drivers.ps1' }

    @{ id='BL-DI5'; nome='congelada exige o arquivo';             arq='src\Invoke-Diario.ps1'
       de='-and -not (Test-Path -LiteralPath $arqDecl)) {'; para='-and $false) {'; suite='Test-Drivers.ps1' }

    @{ id='BL-DI6'; nome='linha-base antes de avaliar';           arq='src\Invoke-Diario.ps1'
       de=($diLB1 + "`r`n" + $diLB2 + "`r`n" + $diAval)
       para=($diAval + "`r`n" + $diLB1 + "`r`n" + $diLB2); suite='Test-Drivers.ps1' }

    @{ id='BL-NB1'; nome='-IfMissing nunca forca';                arq='src\New-Baseline.ps1'
       de='if ($IfMissing -and $Force) {'; para='if ($false) {'; suite='Test-Drivers.ps1' }

    <#
        BL-RW1: a janela da linha-base v2 e um objeto, e o relatorio a
        imprimia cru ("@{from=...; dayList=System.Object[]}"). Invisivel por 97
        dias porque nunca houve linha-base; apareceu no primeiro relatorio
        depois da primeira. A mutacao volta a formatar o objeto direto.
    #>
    @{ id='BL-RW1'; nome='a janela da linha-base sai legivel';    arq='src\WinMonitor.Report.psm1'
       de='& $add ("  linha-base de {0}" -f $janTexto)'
       para='& $add ("  linha-base de {0}" -f $jan)'; suite='Test-Report.ps1' }

    <#
        CEGO E FALHA DE OLHAR, NAO COBERTURA INCOMPLETA (17/12). O aviso saiu 97
        dias seguidos sem cegueira nenhuma: duas regras desligadas por falta de
        fonte e uma faixa de carga que o dia nao alcancava. Reavaliados os 98
        dias reais pelo criterio novo: 17 cegos de verdade (exame que nao
        rodou), maior sequencia de 2, zero avisos.

        Cada mutante reabre um jeito de errar dos dois lados - o aviso voltar a
        ser permanente, ou a cegueira real passar a ser engolida:
        BL-CG1 faixa nao alcancada volta a contar como cegueira (o ruido volta).
        BL-CG2 placa sem serie nenhuma passa por ocio (sonda morta engolida).
        BL-CG3 faixa alcancada sem leitura passa por ocio (sensor mudo engolido).
        BL-CG4 regra malformada deixa de ser cegueira.
        BL-CG5 nenhuma regra avaliada deixa de ser cegueira.
        BL-CG6 a decisao volta a olhar 'complete' em vez de 'blind'.
        BL-CG7 achado antigo, sem o campo, passa a contar como sem cegueira.
        BL-CG8 o contador deixa de zerar em dia sem cegueira (os 97 voltam).
        BL-CG9 o texto passa a chamar de CEGA o que sao lacunas conhecidas.
    #>
    @{ id='BL-CG1'; nome='faixa nao alcancada nao e cegueira';    arq='src\WinMonitor.Rules.psm1'
       de='if (Test-WMBandNotReached -Root $Rollup -Path $rule.metric) {'; para='if ($false) {'; suite='Test-Rules.ps1' }

    @{ id='BL-CG2'; nome='placa sem serie e cegueira';            arq='src\WinMonitor.Rules.psm1'
       de='if ($series.Count -eq 0) { return $false }'; para='if ($series.Count -eq 0) { return $true }'; suite='Test-Rules.ps1' }

    @{ id='BL-CG3'; nome='faixa alcancada sem leitura e cegueira'; arq='src\WinMonitor.Rules.psm1'
       de='if ($null -ne (Get-WMNodeChild $s.value $faixa)) { return $false }'; para='$null = $faixa'; suite='Test-Rules.ps1' }

    @{ id='BL-CG4'; nome='regra malformada e cegueira';           arq='src\WinMonitor.Rules.psm1'
       de='$cegueira[$rule.id] = $forma.reason'; para='$null = $forma.reason'; suite='Test-Rules.ps1' }

    @{ id='BL-CG5'; nome='nada avaliado e cegueira';              arq='src\WinMonitor.Rules.psm1'
       de='$cegueira[''(nenhuma regra avaliada)'']'; para='$descartado'; suite='Test-Rules.ps1' }

    @{ id='BL-CG6'; nome='o aviso de cego le blind';              arq='src\WinMonitor.Report.psm1'
       de='if ((Test-WMBlind -Coverage $Findings.coverage) -and $cego -ge $BlindDays) {'
       para='if ($Findings.coverage -and -not $Findings.coverage.complete -and $cego -ge $BlindDays) {'; suite='Test-Report.ps1' }

    @{ id='BL-CG7'; nome='sem o campo, o lado de avisar';         arq='src\WinMonitor.Report.psm1'
       de='-not [bool]$Coverage.complete'; para='$false'; suite='Test-Report.ps1' }

    @{ id='BL-CG8'; nome='dia sem cegueira zera o contador';      arq='src\WinMonitor.Report.psm1'
       de='if (Test-WMBlind -Coverage $Coverage) { return ($Previous + 1) }'; para='return ($Previous + 1)'; suite='Test-Report.ps1' }

    @{ id='BL-CG9'; nome='lacuna conhecida nao e chamada de CEGA'; arq='src\WinMonitor.Report.psm1'
       de='else { ''INCOMPLETA (lacunas conhecidas'; para='else { ''INCOMPLETA - CEGA (lacunas conhecidas'; suite='Test-Report.ps1' }

    <#
        OS HORARIOS DAS TAREFAS CARREGAM UMA DECISAO INVISIVEL.

        O exame grava o dia CORRENTE; a cadeia fecha o dia ANTERIOR. Roda-los
        juntos depois da meia-noite deixaria todo dia sem exame, e as duas
        regras de falha de hardware cairiam em "sem dado" para sempre - em
        silencio, com o veredito saindo 'normal'.

        BL-RT1 junta os dois no mesmo horario, que e o que alguem faria ao
        "arrumar" a lista achando que sao intercambiaveis.
        BL-RT2 tira o teto de tempo do exame, que le o log de eventos - a unica
        sonda deste projeto sem prazo confiavel.
    #>
    @{ id='BL-RT1'; nome='exame e cadeia nao rodam juntos';       arq='tools\Register-Tasks.ps1'
       de="hora = '23:50'"; para="hora = '00:20'"; suite='Test-Drivers.ps1' }

    @{ id='BL-RT2'; nome='o exame tem teto de tempo';             arq='tools\Register-Tasks.ps1'
       de='limite = 20'; para='limite = 999'; suite='Test-Drivers.ps1' }
    <#
        AS TRES TRAVAS QUE NASCERAM DE DANO REAL NO CELULAR DO DONO.

        BL-TG6: a suite roda Invoke-Report contra projetos COPIADOS, com host
        'FIXTURE-HOST'. Com o canal no config, cada execucao mandava mensagem de
        verdade - onze em poucos minutos, sobre uma maquina que nao existe.
        Teste com efeito colateral no mundo treina a pessoa a ignorar o canal.

        BL-TG7: repetir a mesma frase todo dia produz o mesmo efeito por outro
        caminho. Mensagem identica e sem erro nao e reenviada.

        BL-TG8: e a EXCECAO importa mais que a regra. Com achado, ou com a coleta
        doente, a mensagem sai mesmo identica: "o disco continua doente" e
        noticia todo dia que continuar, e silenciar por repeticao seria a
        ausencia virando boa noticia.
    #>
    @{ id='BL-TG6'; nome='so avisa sobre ESTA maquina';           arq='src\notifiers\Notify-Telegram.ps1'
       de='([string]$Report.host) -ne $daquiMesmo) {'; para='$false) {'; suite='Test-Report.ps1' }

    @{ id='BL-TG7'; nome='mensagem identica nao e reenviada';     arq='src\notifiers\Notify-Telegram.ps1'
       de='if (([string]$anterior).Trim() -ceq ([string]$corpo).Trim()) {'
       para='if ($false) {'; suite='Test-Report.ps1' }

    @{ id='BL-TG8'; nome='com erro, repete mesmo assim';          arq='src\notifiers\Notify-Telegram.ps1'
       de='if (-not $temErro) {'; para='if ($true) {'; suite='Test-Report.ps1' }

    @{ id='BL-TG9'; nome='so grava o corpo APOS confirmacao';     arq='src\notifiers\Notify-Telegram.ps1'
       de='        try { [System.IO.File]::WriteAllText($arqUltimo, $corpo, (New-Object System.Text.UTF8Encoding($false))) } catch { }
        return @{ ok = $true; detail = "enviado ao chat'
       para='        return @{ ok = $true; detail = "enviado ao chat'
       suite='Test-Report.ps1' }
    <#
        PRAZO ESTOURADO NAO APAGA O QUE JA FOI MEDIDO. A versao anterior zerava
        a saida da bateria morta: 101 mutantes, 90 minutos de trabalho, e o
        portao imprimia "estourou o prazo" e mais nada. Trava indefesa entre os
        avaliados ficaria invisivel justamente na execucao mais demorada.
    #>
    @{ id='BL-93b'; nome='o parcial da bateria morta sobrevive';  arq='tests\Run-All.ps1'
       de='            $saidaBat = (Read-WMSaidaFilho $batOut) + "`n" +
                        (Read-WMSaidaFilho ($batOut + ''.err''))
            $avaliados'
       para='            $saidaBat = ''''
            $avaliados'; suite='Test-Gate.ps1' }
    @{ id='BL-93c'; nome='-Quiet nao esconde bateria morta';      arq='tests\Run-All.ps1'
       de='if ($Quiet -and $codBat -ne -1) {'; para='if ($Quiet) {'; suite='Test-Gate.ps1' }
    @{ id='A5';    nome='regra malformada conta como lacuna';     arq='src\WinMonitor.Rules.psm1'
       de='$lacunas = $semFonte.Count + $malformadas.Count + $semDado.Count'
       para='$lacunas = $semFonte.Count + $semDado.Count'; suite='Test-Rules.ps1' }

    <#
        AS TRAVAS DA DECIMA RODADA. Todas nasceram de defeitos que o portao
        deixava passar VERDE, e por isso todas apontam para o portao ou para a
        propria bateria: o instrumento de medida errando e a categoria de erro
        que nenhuma outra trava pega.
    #>
    @{ id='BL-94a'; nome='dois resumos de bateria nao sao um';    arq='tests\Run-All.ps1'
       de='if ($mbs.Count -gt 1) {'; para='if ($false) {'; suite='Test-Gate.ps1' }

    @{ id='BL-94b'; nome='o piso de mutantes vale';               arq='tests\Run-All.ps1'
       de='} elseif ($qtd -lt $MutantesMin) {'; para='} elseif ($false) {'; suite='Test-Gate.ps1' }

    <#
        A propria bateria: silencio nao e morte. Este mutante roda dentro do
        sandbox que copia 'tools', e Test-Gate executa a bateria MUTADA contra
        um mutante cuja suite nao existe. Sem o ramo, ela anuncia sucesso sobre
        o que nao rodou.
    #>
    @{ id='BL-96a'; nome='suite que nao roda e INCONCLUSIVO';     arq='tools\Test-Mutantes.ps1'
       de='if ([string]::IsNullOrWhiteSpace($linha)) {'; para='if ($false) {'; suite='Test-Gate.ps1' }

    <#
        A TERCEIRA PORTA DA MESMA SALA. Este arquivo ja defendia "silencio nao e
        morte" (BL-96a) e "inconclusivo conta no veredito" (BL-96b), e deixava
        aberta a do meio: VERDE NAO E MORTE.

        Sem o ramo VIVO, a regua da regua vira uma maquina que so sabe anunciar
        sucesso total - e as outras cinquenta travas passam a ser "defendidas"
        por um instrumento incapaz de reprovar.
    #>
    @{ id='BL-96c'; nome='verde depois da mutacao e trava VIVA'; arq='tools\Test-Mutantes.ps1'
       de="} elseif (`$linha -match ',\s*0\s+falhou') {"; para='} elseif ($false) {'; suite='Test-Gate.ps1' }

    @{ id='BL-96b'; nome='inconclusivo conta no veredito final';  arq='tools\Test-Mutantes.ps1'
       de='if ($vivos.Count -eq 0 -and $naoAplic.Count -eq 0 -and $inconclusivos.Count -eq 0) {'
       para='if ($vivos.Count -eq 0 -and $naoAplic.Count -eq 0) {'; suite='Test-Gate.ps1' }

    <#
        A VARREDURA DE SOMBRA DE PARAMETRO, e ela entra COM os mutantes que a
        atacam - a primeira versao dela nasceu morta por usar '-eq', que e
        insensivel a caixa e descartava exatamente o que ela procurava.

        BL-97a reverte para '-eq': a varredura deixa de acusar qualquer coisa.
        BL-97b apaga o descarte legitimo: ela acusa reatribuicao normal e vira
        ruido, que e o outro jeito de uma varredura morrer.
    #>
    @{ id='BL-97a'; nome='a varredura compara com caixa';         arq='tools\Find-ParamShadow.ps1'
       de='if ($simples -ceq $nomeP) { continue }'; para='if ($simples -eq $nomeP) { continue }'; suite='Test-Gate.ps1' }

    @{ id='BL-97b'; nome='mesma grafia nao e colisao';            arq='tools\Find-ParamShadow.ps1'
       de='if ($simples -ceq $nomeP) { continue }'; para='if ($false) { continue }'; suite='Test-Gate.ps1' }

    <#
        O terceiro jeito de a varredura morrer: acusar o que e legitimo. Sem o
        recuo, o escopo do script engole os corpos das funcoes e '$discos = 1'
        DENTRO de uma funcao vira colisao - e nao e: ali nasce variavel nova.
    #>
    <#
        TODA FUNCAO E ESCOPO, tenha parametro ou nao. Sem isso, a atribuicao
        dentro de uma funcao interna sobe para o escopo de quem a contem, e
        'function A { param($Discos); function B { $discos = 1 } }' - que e
        LEGITIMA - vira acusacao. Falso positivo e o outro jeito de a varredura
        morrer: pelo relatorio que ninguem mais le.
    #>
    @{ id='BL-97d'; nome='funcao sem parametro tambem e escopo'; arq='tools\Find-ParamShadow.ps1'
       de='              else { @() }'; para='              else { continue }'; suite='Test-Gate.ps1' }

    <#
        AS TRES FORMAS QUE A VARREDURA NAO VIA, cada uma medida executando o
        PowerShell antes de virar teste. A de scriptblock estava EM USO na
        producao deste projeto - Report.psm1, Laudo.psm1 (duas vezes), Rollup -
        e a varredura passava limpa por cima das quatro ocorrencias.
    #>
    @{ id='BL-97e'; nome='parametro inline conta como parametro'; arq='tools\Find-ParamShadow.ps1'
       de='elseif ($f.Parameters) { $f.Parameters }'; para='elseif ($false) { $f.Parameters }'; suite='Test-Gate.ps1' }

    @{ id='BL-97f'; nome='prefixo script: alcanca o parametro';   arq='tools\Find-ParamShadow.ps1'
       de="if (`$prefixo -eq 'script') {"; para='if ($false) {'; suite='Test-Gate.ps1' }

    @{ id='BL-97g'; nome='scriptblock com param e escopo proprio'; arq='tools\Find-ParamShadow.ps1'
       de='if (-not $sb.ScriptBlock) { continue }'; para='continue'; suite='Test-Gate.ps1' }

    <#
        FALHA FECHADA. A versao anterior estourava no Substring, a excecao ia
        para stderr e ela declarava LIMPO com codigo 0 - havendo colisao real no
        arquivo. Falha aberta e pior que trava nenhuma: ausencia ninguem confia,
        falha aberta todo mundo confia.
    #>
    @{ id='BL-97h'; nome='arquivo ilegivel e vermelho';           arq='tools\Find-ParamShadow.ps1'
       de='if (@($errosParse).Count -gt 0) {'; para='if ($false) {'; suite='Test-Gate.ps1' }

    <#
        O ALCANCE DAS DUAS GUARDAS. Medido vivo pela decima primeira
        verificacao: reduzir a guarda de LF aos modulos, faze-la pular tests e
        tools, ou a varredura de sombra ignorar os modulos - as tres passavam
        com o portao verde, porque cada cenario sabota UM arquivo e alcancar
        aquele arquivo bastava. E a regra nascendo com o alcance do defeito que
        a gerou, pela terceira vez nesta serie.
    #>
    @{ id='BL-99b'; nome='o piso de arquivos com CRLF vale';      arq='tests\Run-All.ps1'
       de='if ($varridos.Count -lt $ArquivosCrlfMin) {'; para='if ($false) {'; suite='Test-Gate.ps1' }

    @{ id='BL-99c'; nome='o piso da varredura de sombra vale';    arq='tests\Run-All.ps1'
       de='} elseif ([int]$mSom.Groups[1].Value -lt $ArquivosSombraMin) {'
       para='} elseif ($false) {'; suite='Test-Gate.ps1' }

    @{ id='BL-99d'; nome='sem contagem nao ha como conferir piso'; arq='tests\Run-All.ps1'
       de='if (-not $mSom.Success) {'; para='if ($false) {'; suite='Test-Gate.ps1' }

    <#
        BL-97i E BL-97k VIVERAM AQUI, e sairam quando o modelo trocou de EIXO.

        Eles defendiam "scriptblock sem param() e transparente" e "& { } nao e
        transparente" - as duas metades do eixo errado. A 13a verificacao mediu
        27 idiomas executando: quem decide a transparencia e o CMDLET que recebe
        o bloco, nao o bloco. Bloco COM param() dentro de ForEach-Object continua
        transparente, e Sort-Object abre escopo proprio com ou sem param().

        As duas promessas continuam defendidas, com o eixo certo, por BL-97l (a
        lista de cmdlets transparentes) e BL-97m (o padrao fora dela).

        E a bateria acusou os dois como ANCORA OBSOLETA em vez de conta-los como
        mortos, reprovando o portao - o comportamento que a 9a rodada pediu,
        funcionando em campo pela terceira vez.
    #>

    @{ id='BL-97j'; nome='local: e private: alcancam o parametro'; arq='tools\Find-ParamShadow.ps1'
       de="} elseif (`$prefixo -ne '' -and `$prefixo -ne 'local' -and `$prefixo -ne 'private') {"
       para="} elseif (`$prefixo -ne '') {"; suite='Test-Gate.ps1' }


    <#
        O PORTAO DISTINGUE ILEGIVEL DE COLISAO. Mapear os dois para a mesma
        mensagem da vermelho na direcao segura com diagnostico FALSO - e a
        doutrina deste repositorio e que vermelho com mensagem errada e como
        alguem aprende a desligar o portao.
    #>
    @{ id='BL-101'; nome='ilegivel nao e o mesmo que colisao';    arq='tests\Run-All.ps1'
       de='if ($psom.ExitCode -eq 2) {'; para='if ($false) {'; suite='Test-Gate.ps1' }

    <#
        B-13.8: a transparencia e do CMDLET, nao do bloco. Terceira volta neste
        modelo; as duas anteriores erraram de EIXO, nao de detalhe.

        BL-97l tira ForEach-Object/Where-Object da lista: os quatro falsos
        negativos voltam.
        BL-97m torna tudo transparente: os seis falsos positivos voltam, entre
        eles '& $sb', que e idioma corriqueiro - e falso positivo e o modo de
        morte que nao deixa vestigio no portao.
    #>
    @{ id='BL-97l'; nome='a lista de cmdlets transparentes vale'; arq='tools\Find-ParamShadow.ps1'
       de="`$TRANSPARENTES = @('foreach-object', 'where-object', '%', '?', 'foreach', 'where')"
       para="`$TRANSPARENTES = @()"; suite='Test-Gate.ps1' }

    @{ id='BL-97m'; nome='fora da lista, o escopo e PROPRIO';    arq='tools\Find-ParamShadow.ps1'
       de='if ($ehTransparente) { continue }'; para='continue'; suite='Test-Gate.ps1' }
    @{ id='BL-97c'; nome='o portao reprova por sombra';           arq='tests\Run-All.ps1'
       de='if ($psom.ExitCode -ne 0) {'; para='if ($false) {'; suite='Test-Gate.ps1' }

    <#
        Os bytes executados sao os publicados. O .gitattributes declara CRLF e a
        arvore estava em LF: o verde valia para uma versao que so existia nesta
        maquina. O mutante desliga a conferencia; o cenario copia o projeto,
        reescreve um arquivo em LF e exige vermelho.
    #>
    @{ id='BL-99';  nome='LF solto num script reprova';           arq='tests\Run-All.ps1'
       de='if ($lfSoltos.Count -gt 0) {'; para='if ($false) {'; suite='Test-Gate.ps1' }

    <#
        O VERDE NAO PODE DEPENDER DE ONDE O PROJETO ESTA NO DISCO.

        Write-Error passa pelo formatador, que quebra a mensagem em 120 colunas
        numa posicao que depende do COMPRIMENTO DO CAMINHO do script. Medido: a
        mesma arvore reprovava com caminho de 87 caracteres e passava com 70.
        Faixa que reprova: 72 a 91. Um zip do GitHub descompactado como
        '...\Projetos\WinMonitor-main' tem 76 e chegaria vermelho ao usuario.
    #>
    @{ id='BL-100'; nome='erro de uso sai cru, sem formatador';   arq='tests\Run-All.ps1'
       de='[Console]::Error.WriteLine("ERRO: $Mensagem")'; para='Write-Error $Mensagem'; suite='Test-Gate.ps1' }

    <#
        O SEGUNDO LUGAR do erro de uso cru. BL-100 ancora em tests\Run-All.ps1;
        este ancora na bateria. Medido pela 13a verificacao: sabotar so este
        ficava VERDE numa raiz de 24 caracteres e so reprovava com 166 - e a
        raiz do autor tem 35. O defensor so funcionava onde o defeito nao
        aparece.
    #>
    @{ id='BL-102'; nome='erro da bateria sai cru tambem';        arq='tools\Test-Mutantes.ps1'
       de='[Console]::Error.WriteLine("ERRO: nenhum mutante casa ''$Somente''")'
       para='Write-Error "nenhum mutante casa ''$Somente''"'; suite='Test-Gate.ps1' }
    @{ id='BL-98';  nome='-BateriaPath confinado a afericao';     arq='tests\Run-All.ps1'
       de='if ($BateriaPath -and -not $SuiteDir) {'; para='if ($false) {'; suite='Test-Gate.ps1' }

    <#
        O QUE O REGISTRO PROMETE AO DONO DA MAQUINA.

        Registrei a ronda em modo Interactive sem dizer que isso faz o Windows
        piscar uma janela de console por minuto na tela dele. Ele notou sozinho
        no dia seguinte e teve de perguntar o que era. Ressalva sem teste some
        no commit seguinte, e some justamente porque ninguem sente falta dela.
    #>
    <#
        O mutante ataca a DEFINICAO da ressalva, nao um dos lugares que a
        imprimem. Os tres caminhos - simulacao, registro na pasta e recuo para a
        raiz - emitem a mesma variavel, e so o primeiro e observavel por teste
        (registrar tarefa de verdade nao e coisa que suite faz). Mutar um dos
        outros dois produziria mutante VIVO com aparencia de defesa; mutar a
        origem cobre os tres de uma vez, que e o que a promessa vale.
    #>
    @{ id='BL-P1'; nome='o modo interativo declara a piscada';    arq='tools\Register-PatrolTask.ps1'
       de="`$avisoPiscar = 'RESSALVA:"; para="`$avisoPiscar = ''; `$ignorado = 'RESSALVA:"; suite='Test-Drivers.ps1' }

    @{ id='BL-P2'; nome='-Elevado muda o nivel de execucao';      arq='tools\Register-PatrolTask.ps1'
       de="`$nivel = if (`$Elevado) { 'Highest' } else { 'Limited' }"
       para="`$nivel = 'Limited'"; suite='Test-Drivers.ps1' }

    @{ id='BL-4b'; nome='recuo de exam.probes ausente';           arq='src\Invoke-Exam.ps1'
       de='$sondas = @($cfg.exam.probes | Where-Object { $_ -and $_.name -and $_.key })'
       para='$sondas = @($cfg.exam.probes)'; suite='Test-Exam.ps1' }

    @{ id='BL-4c'; nome='filtro de exam.missing';                 arq='src\Invoke-Exam.ps1'
       de='foreach ($p in @($cfg.exam.missing | Where-Object { $_ -and $_.key })) {'
       para='foreach ($p in @($cfg.exam.missing)) {'; suite='Test-Exam.ps1' }

    <#
        PARECER DE TENDENCIA (17/12). O dossie faz as contas para o modelo nunca
        precisar fazer, e as conferencias recusam o parecer que afirma sem
        lastro. Cada trava abaixo e um jeito de o parecer voltar a dizer, com
        cara de diagnostico, algo que ninguem mediu:

        PT-SL1  inclinacao por dia vendida como por mes (30 vezes menor).
        PT-MD1  serie com exatamente MinDays dias perde a tendencia.
        PT-TS1  ruido alto vira tendencia significativa (sem a estatistica t).
        PT-LS1  degrau (troca de disco, faxina) vira rampa de 1400 GB/mes.
        PT-SD1  area sem dado sai "estavel".
        PT-LC1  o que nunca foi medido some das lacunas.
        PT-DT1  "deteriorando" sem serie significativa no dossie.
        PT-TL1  tolerancia de 5% libera 77,9 inventado perto de um n90 = 80.
        PT-DU1  domingo perdido some: sem a recuperacao de 7 dias.
        PT-HG1  dado de outra maquina (fixture) vai para a API.
        PT-PV1  versao antiga da API.
        PT-PV2  sem fallback por recusa.
        PT-CD1  parecer que falha deixa a cadeia diaria vermelha.
    #>
    @{ id='PT-SL1'; nome='inclinacao e por mes';                  arq='src\WinMonitor.Dossie.psm1'
       de='@{ slope = (Get-WMRound ($b * 30) 3); n = $n; t = $t }'
       para='@{ slope = (Get-WMRound ($b) 3); n = $n; t = $t }'; suite='Test-Dossie.ps1' }

    @{ id='PT-MD1'; nome='MinDays e limite inclusivo';            arq='src\WinMonitor.Dossie.psm1'
       de='if ($j30.Count -lt $MinDays) {'; para='if ($j30.Count -le $MinDays) {'; suite='Test-Dossie.ps1' }

    @{ id='PT-TS1'; nome='ruido nao e tendencia';                 arq='src\WinMonitor.Dossie.psm1'
       de=' -and ($null -ne $s.t) -and ([math]::Abs([double]$s.t) -ge 2)'; para=''; suite='Test-Dossie.ps1' }

    @{ id='PT-LS1'; nome='degrau nao e rampa';                    arq='src\WinMonitor.Dossie.psm1'
       de='$deg = Find-WMLevelShift -Points $j30 -MinJump $FloorPerMonth'; para='$deg = $null'; suite='Test-Dossie.ps1' }

    @{ id='PT-SD1'; nome='area sem dado nao e estavel';           arq='src\WinMonitor.Parecer.psm1'
       de='if (-not $temDado -and $estado -ne ''sem_dado'') {'; para='if ($false) {'; suite='Test-Parecer.ps1' }

    @{ id='PT-LC1'; nome='nunca medido vai para as lacunas';      arq='src\WinMonitor.Parecer.psm1'
       de='if (@($lac | Where-Object { $_.Contains($alvo) }).Count -eq 0) {'; para='if ($false) {'; suite='Test-Parecer.ps1' }

    @{ id='PT-DT1'; nome='deteriorando exige lastro';             arq='src\WinMonitor.Parecer.psm1'
       de='if (-not $sig) {'; para='if ($false) {'; suite='Test-Parecer.ps1' }

    @{ id='PT-TL1'; nome='tolerancia do parecer e 2%';            arq='src\WinMonitor.Parecer.psm1'
       de='[double]$Tolerance = 0.02'; para='[double]$Tolerance = 0.05'; suite='Test-Parecer.ps1' }

    @{ id='PT-DU1'; nome='domingo perdido e recuperado';          arq='src\WinMonitor.Parecer.psm1'
       de='if ($recentes.Count -eq 0) { return @{ due = $true'; para='if ($false) { return @{ due = $true'; suite='Test-Parecer.ps1' }

    @{ id='PT-HG1'; nome='so dado desta maquina vai a API';       arq='src\Invoke-Parecer.ps1'
       de='if ([string]$dossie.host -ne [string]$env:COMPUTERNAME) {'; para='if ($false) {'; suite='Test-Parecer.ps1' }

    @{ id='PT-PV1'; nome='versao atual da API';                   arq='src\providers\Provider-Claude.ps1'
       de="'anthropic-version' = '2026-10-21'"; para="'anthropic-version' = '2023-06-01'"; suite='Test-Provider.ps1' }

    @{ id='PT-PV2'; nome='fallback por recusa ligado';            arq='src\providers\Provider-Claude.ps1'
       de="    fallbacks  = 'default'"; para=''; suite='Test-Provider.ps1' }

    @{ id='PT-PV3'; nome='resposta lida como UTF-8';              arq='src\providers\Provider-Claude.ps1'
       de='[System.Text.Encoding]::UTF8.GetString($web.RawContentStream.ToArray())'; para='$web.Content'; suite='Test-Provider.ps1' }

    @{ id='PT-DU2'; nome='chamada que falhou nao segura a semana'; arq='src\WinMonitor.Parecer.psm1'
       de='if ($st -eq ''falhou'') { return ([string]$r.reason -match ''^(sem chave|dossie e de)'') }'; para='if ($st -eq ''falhou'') { return $true }'; suite='Test-Parecer.ps1' }

    @{ id='PT-DT2'; nome='deteriorando olha o sentido';           arq='src\WinMonitor.Parecer.psm1'
       de='(-not $pi) -or ('; para='$true -or ('; suite='Test-Parecer.ps1' }

    @{ id='PT-GP1'; nome='lacunas do dossie vao no texto';        arq='src\WinMonitor.Parecer.psm1'
       de='$gaps = @($(if ($Dossier) { $Dossier.gaps }) | Where-Object { $_ })'; para='$gaps = @()'; suite='Test-Parecer.ps1' }

    @{ id='PT-NB1'; nome='leitura decimal so quando exata';       arq='src\WinMonitor.Laudo.psm1'
       de='if ($exato) { continue }'; para='continue'; suite='Test-Parecer.ps1' }

    @{ id='PT-VZ1'; nome='dossie sem series nao vai ao modelo';   arq='src\Invoke-Parecer.ps1'
       de='} elseif (@($dossie.series.PSObject.Properties).Count -eq 0) {'; para='} elseif ($false) {'; suite='Test-Parecer.ps1' }

    @{ id='PT-UN1'; nome='numero com unidade e medida'; arq='src\WinMonitor.Parecer.psm1'
       de='if ($comUnidade.Count -gt 0) {'; para='if ($false) {'; suite='Test-Parecer.ps1' }

    @{ id='PT-RF1'; nome='recusa e rejeitado'; arq='src\Invoke-Parecer.ps1'
       de='if ($motivo -match ''^o modelo recusou'') { ''rejeitado'' }'; para='if ($motivo -match ''^o modelo recusou'') { ''falhou'' }'; suite='Test-Parecer.ps1' }

    @{ id='PT-TR1'; nome='truncado tenta com o dobro'; arq='src\Invoke-Parecer.ps1'
       de='$novo.maxTokens = 2 * [int]$ajusteAtual.maxTokens'; para='$novo.maxTokens = [int]$ajusteAtual.maxTokens'; suite='Test-Parecer.ps1' }

    @{ id='PT-DR1'; nome='dry-run em qualquer dia'; arq='src\Invoke-Parecer.ps1'
       de='if (-not $Force -and -not $DryRun) {'; para='if (-not $Force) {'; suite='Test-Parecer.ps1' }

    @{ id='PT-PV4'; nome='motivo do 4xx vem do corpo'; arq='src\providers\Provider-Claude.ps1'
       de='if ($detalhe) { $motivo = "$motivo - $detalhe" }'; para=''; suite='Test-Provider.ps1' }

    @{ id='PT-PV5'; nome='pacote compacto'; arq='src\providers\Provider-Claude.ps1'
       de='-Depth 14 -Compress)'; para='-Depth 14)'; suite='Test-Provider.ps1' }

    @{ id='PT-QT1'; nome='cadeia chama o parecer calado'; arq='src\Invoke-Diario.ps1'
       de='args = @{ Quiet = $true } }'; para='args = @{} }'; suite='Test-Drivers.ps1' }

    @{ id='PT-CD1'; nome='parecer nunca derruba a cadeia';        arq='src\Invoke-Diario.ps1'
       de="declara = 'parecer'; opcional = `$true"; para="declara = 'parecer'; opcional = `$false"; suite='Test-Drivers.ps1' }
)

if ($Somente) { $mutantes = @($mutantes | Where-Object { $_.id -like "*$Somente*" }) }
<#
    ERRO DE USO SAI CRU, e nao por Write-Error - pela mesma razao que o
    portao ja adotou e que eu apliquei em UM dos dois lugares.

    O formatador quebra a mensagem em 120 colunas contando o caminho do script
    no cabecalho do ErrorRecord. Medido pela decima segunda verificacao, com a
    ARVORE LIMPA e nada sabotado, so mudando onde o projeto esta:

        raiz com 20, 60, 72 caracteres  ->  871 testes, exit 0
        raiz com 76, 90 caracteres      ->  870 testes, exit 1

    A fronteira e raiz >= 73 caracteres, e desta vez NAO ha faixa: medido ate
    131 e continua reprovando. Test-Gate assertava sobre este texto, e o texto
    chegava cortado.

    Eu tinha declarado essa classe de defeito fechada no commit anterior. Ela
    estava fechada em tests\Run-All.ps1 e aberta aqui, quatrocentas linhas
    abaixo do cenario que a testa - a regra nascendo com o alcance do defeito
    que a gerou, de novo.
#>
if ($mutantes.Count -eq 0) {
    [Console]::Error.WriteLine("ERRO: nenhum mutante casa '$Somente'")
    exit 2
}

$vivos         = New-Object System.Collections.ArrayList
$naoAplic      = New-Object System.Collections.ArrayList
$inconclusivos = New-Object System.Collections.ArrayList

foreach ($m in $mutantes) {
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('wm-mut-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    try {
        <#
            'tools' ENTRA NA CÓPIA, e a omissão era estrutural.

            Sem ela, nenhum mutante podia jamais apontar para esta ferramenta —
            a peça que decide se o portão aprova era a única do repositório
            impossível de sabotar. Medido: os dois consertos que ela recebeu (o
            INCONCLUSIVO e a âncora obsoleta) sobreviviam à reversão, e não
            havia como ser diferente.

            A ferramenta anti-"defesa sem defensor" era a defesa sem defensor.
        #>
        foreach ($d in 'src', 'config', 'tests', 'tools') {
            Copy-Item -LiteralPath (Join-Path $raiz $d) -Destination $tmp -Recurse -Force
        }
        <#
            A COPIA NUNCA LEVA SEGREDO. Varios mutantes desligam de proposito as
            travas que impedem a suite de chamar a API (guarda de host, dossie
            vazio). Medido em 2026-12-17: com config\secrets.json numa copia, a
            suite pagou um parecer real e o entregou no Telegram do dono.
        #>
        Get-ChildItem -LiteralPath (Join-Path $tmp 'config') -Recurse -File -Filter '*secret*.json' | Remove-Item -Force

        $alvo = Join-Path $tmp $m.arq
        $txt  = [System.IO.File]::ReadAllText($alvo)

        <#
            Âncora ausente é FALHA, não silêncio. Uma mutação que não aplica
            passa por "morta" numa leitura desatenta, e a trava fica indefesa com
            aparência de coberta — que é a categoria inteira de defeito que esta
            ferramenta existe para acabar.
        #>
        if (-not $txt.Contains($m.de)) {
            [void]$naoAplic.Add("$($m.id): âncora não encontrada em $($m.arq)")
            "  ?? NÃO APLICOU  {0,-6} {1}" -f $m.id, $m.nome
            continue
        }

        [System.IO.File]::WriteAllText($alvo, $txt.Replace($m.de, $m.para), (New-Object System.Text.UTF8Encoding($true)))

        $saida = & $psExe -NoProfile -NonInteractive -ExecutionPolicy Bypass `
                     -File (Join-Path $tmp ('tests\' + $m.suite)) 2>&1 | Out-String
        $linha = (($saida -split "`n" | Select-String 'passou,').Line -join '').Trim()

        <#
            SILÊNCIO NÃO É MORTE — e esta ferramenta contava como se fosse.

            Sem linha de resumo, a comparação com ',0 falhou' dava falso e o
            código caía no ramo 'morto'. Medido: apontando o mutante para uma
            suíte inexistente, ela imprimia "morto" com a coluna vazia e depois
            "TODOS OS MUTANTES MORRERAM", saindo com zero. Nada tinha rodado.

            É o defeito A-06 deste projeto — etapa que não roda contando como
            verde — dentro da ferramenta construída para acabar com ele. Suíte
            que não chega ao fim é INCONCLUSIVO, e inconclusivo é vermelho:
            não sei se a trava é defendida, e não saber não é aprovar.
        #>
        if ([string]::IsNullOrWhiteSpace($linha)) {
            [void]$inconclusivos.Add("$($m.id): $($m.suite) não imprimiu resumo — a suíte não rodou até o fim")
            "  ?? INCONCLUSIVO {0,-6} {1}" -f $m.id, $m.nome
        } elseif ($linha -match ',\s*0\s+falhou') {
            [void]$vivos.Add("$($m.id) $($m.nome) — $($m.suite) ficou verde com a trava revertida")
            "  VIVO   {0,-6} {1,-48} {2}" -f $m.id, $m.nome, $linha
        } else {
            "  morto  {0,-6} {1,-48} {2}" -f $m.id, $m.nome, $linha
        }
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

""
if ($vivos.Count -eq 0 -and $naoAplic.Count -eq 0 -and $inconclusivos.Count -eq 0) {
    "TODOS OS $($mutantes.Count) MUTANTES MORRERAM — cada trava tem quem a defenda."
    exit 0
}
foreach ($v in $vivos)         { "  x $v" }
foreach ($n in $naoAplic)      { "  x $n" }
foreach ($i in $inconclusivos) { "  x $i" }
"$($vivos.Count) trava(s) indefesa(s), $($naoAplic.Count) âncora(s) obsoleta(s), $($inconclusivos.Count) inconclusivo(s)"
exit 1
