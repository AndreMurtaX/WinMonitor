#requires -Version 5.1
<#
    A CADEIA DIARIA: agrega, congela a linha-base (so a primeira), avalia e
    entrega.

    POR QUE ELE EXISTE
    ------------------
    A ronda tinha tarefa agendada e coletava havia oito dias, perfeitamente. A
    cadeia que TRANSFORMA aquilo em diagnostico nao tinha tarefa nenhuma: ela
    rodou nos dois primeiros dias porque alguem a invocou a mao, e parou quando
    essa pessoa parou.

    Medido em 22/08: 8 dias de bruto integro, e o ultimo agregado era de 16/08.
    O que a maquina tinha era um gravador de caixa-preta excelente com ninguem
    lendo a fita.

    A ORDEM, E POR QUE ELA IMPORTA
    ------------------------------
    Agregar -> linha-base -> avaliar -> dossie -> entregar -> parecer. Cada etapa le o que a
    anterior gravou, e pular uma faz a seguinte trabalhar sobre dado velho SEM
    ERRO NENHUM - que e a forma de falha que este projeto inteiro existe para
    nao ter.

    A LINHA-BASE ENTROU AQUI em 17/12, depois de medido que ela estava elegivel
    havia semanas e ninguem a congelava: congelar era passo manual, e as regras
    relativas cairam em "sem linha-base" por 97 dias. A etapa so congela a
    PRIMEIRA (New-Baseline -IfMissing) e nunca refaz uma existente - refazer
    continua manual e com motivo. Vem depois de agregar, porque a elegibilidade
    le os agregados, e antes de avaliar, para que o dia em que ela nasce ja
    seja avaliado contra ela.

    O EXAME NAO ESTA AQUI, e a ausencia e deliberada. Ele grava o arquivo do dia
    CORRENTE; esta cadeia fecha o dia ANTERIOR. Rodar os dois juntos depois da
    meia-noite deixaria todo dia sem exame, e as duas regras de falha de
    hardware cairiam em "sem dado" para sempre - em silencio, com o veredito
    saindo 'normal'. Por isso o exame tem tarefa propria, no fim do dia que ele
    descreve.

    O CODIGO DE SAIDA E O CONTRATO COM O AGENDADOR
    ----------------------------------------------
    E a unica coisa que alguem olha ao perguntar se isto esta vivo:

        0  a cadeia inteira rodou
        1  alguma etapa falhou, e a saida diz QUAL
        2  o modulo nao carregou: nada rodou

    Etapa que falha NAO interrompe as seguintes por padrao. Um agregado que
    falhou num dia nao deve impedir o relatorio de dizer que a coleta parou -
    calar o aviso porque a etapa anterior quebrou seria o pior desfecho
    possivel.

      .\src\Invoke-Diario.ps1
#>
[CmdletBinding()]
param(
    [switch]$Quiet,
    <#
        Costura de teste: troca a raiz dos scripts invocados. Nao e usada em
        producao, e existe para a suite exercitar a ORDEM e o tratamento de
        falha sem depender do estado real da maquina.
    #>
    [string]$RaizScripts
)

$raiz = if ($RaizScripts) { $RaizScripts } else { $PSScriptRoot }

<#
    CADA ETAPA DECLARA O QUE PRECISA TER PRODUZIDO, e a producao e CONFERIDA.

    A primeira versao deste arquivo so olhava se a etapa estourava. Medido na
    primeira execucao: as tres emitiram aviso, nenhuma produziu arquivo, e a
    cadeia imprimiu 'COMPLETA: agregado, avaliado e entregue' saindo com ZERO.

    Os scripts nao lancam - eles avisam com Write-Warning e retornam. Um
    orquestrador que so escuta excecao nao ouve nada disso, e o Agendador de
    Tarefas registra sucesso para um dia em que nada aconteceu.

    E o defeito assinatura deste projeto - etapa que nao roda contando como
    verde - cometido dentro da peca escrita para acabar com ele.
#>
<#
    A LINHA-BASE NAO PRODUZ ARQUIVO TODO DIA, e mesmo assim nao fica sem
    conferencia. Nos primeiros 14 dias o desfecho certo e 'aguardando', sem
    arquivo; depois, 'existente', sem arquivo novo. Exigir artefato reprovaria
    a cadeia todo dia; dispensar a conferencia reabriria o defeito que ela
    existe para fechar - etapa que nao faz nada contando como verde.

    Por isso ela declara o desfecho numa linha 'LINHA-BASE: ...', e o que se
    confere e a DECLARACAO: sem ela, a etapa nao disse o que fez; e quem
    declara 'congelada' ou 'existente' precisa ter o baseline.json para provar.
#>
$etapas = @(
    @{ nome = 'agregar';    script = 'Invoke-Rollup.ps1'; produz = 'rollup'   }
    @{ nome = 'linha-base'; script = 'New-Baseline.ps1';  declara = 'baseline'
       args = @{ IfMissing = $true; Reason = 'primeira linha-base, congelada pela cadeia diaria ao atingir a elegibilidade' } }
    @{ nome = 'avaliar';    script = 'Invoke-Rules.ps1';  produz = 'findings' }
    @{ nome = 'dossie';     script = 'Invoke-Dossie.ps1'; produz = 'dossie'   }
    @{ nome = 'entregar';   script = 'Invoke-Report.ps1'; produz = 'report'   }
    <#
        O parecer vem DEPOIS de entregar: o relatorio do dia nunca espera pela
        API nem morre com ela. -Quiet: a saida do parecer traz o texto do
        MODELO, e um resumo que comecasse com 'AVISO:' seria lido pela cadeia
        como aviso da etapa; com -Quiet so sai a declaracao.
    #>
    @{ nome = 'parecer';    script = 'Invoke-Parecer.ps1'; declara = 'parecer'; opcional = $true
       args = @{ Quiet = $true } }
)

<#
    O QUE CADA DECLARACAO PRECISA DIZER, e o que prova o que ela disse.

    O PARECER E OPCIONAL, e so ele. Ele depende da API, da chave e do dia da
    semana; quando falha, a falha e DECLARADA ('PARECER: falhou - ...') e
    registrada, mas nao deixa vermelho o dia em que coleta, regras e relatorio
    funcionaram. Um 401 da Anthropic nao e a maquina com defeito.

    O DOSSIE NAO E OPCIONAL: e deterministico, sem rede, e e o que o parecer
    le. Se ele nao sai, a cadeia falhou como em qualquer outra etapa.
#>
$declaracoes = @{
    baseline = @{ rotulo = 'LINHA-BASE'; padrao = '^\s*LINHA-BASE: (existente|congelada|aguardando)\b'
                  opcoes = 'existente, congelada ou aguardando'
                  lastroSe = '^LINHA-BASE: (existente|congelada)\b'; lastro = 'baseline\baseline.json' }
    parecer  = @{ rotulo = 'PARECER'; padrao = '^\s*PARECER: (entregue|nao e dia|rejeitado|falhou)\b'
                  opcoes = 'entregue, nao e dia, rejeitado ou falhou'
                  lastroSe = '^PARECER: entregue\b'; lastro = 'parecer\ultimo.json' }
}

<#
    A raiz de dados vem do config, e nao de um caminho fixo: a suite roda contra
    copias, e um caminho fixo faria o teste medir os dados reais da maquina.
#>
$raizProjeto = Split-Path -Parent $raiz
$dirDados = Join-Path $raizProjeto 'data'

$falhas = New-Object System.Collections.ArrayList
$desfechos = New-Object System.Collections.ArrayList

# Falha de etapa opcional vira desfecho declarado; de etapa obrigatoria, falha.
function Add-Falha {
    param($Etapa, [string]$Msg)
    if ($Etapa.opcional) {
        $rot = $declaracoes[$Etapa.declara].rotulo
        [void]$desfechos.Add("${rot}: falhou - $Msg")
    } else {
        [void]$falhas.Add("$($Etapa.nome): $Msg")
    }
}

foreach ($e in $etapas) {
    $alvo = Join-Path $raiz $e.script
    if (-not (Test-Path -LiteralPath $alvo)) {
        Add-Falha $e "$($e.script) nao existe"
        continue
    }
    $argsEtapa = $(if ($e.args) { $e.args } else { @{} })
    try {
        $saida = & $alvo @argsEtapa 2>&1 | Out-String
        if (-not $Quiet) { "########  $($e.nome)  ########"; $saida.TrimEnd() }
        <#
            $LASTEXITCODE nao serve aqui: estes scripts sao invocados no MESMO
            processo, entao ele guarda o codigo do ultimo comando NATIVO - que
            pode ser de outra etapa, ou de nenhuma. E exatamente o defeito que o
            portao teve e que invalidou 135 testes de uma vez.

            Etapa que estoura cai no catch; etapa que termina, terminou.
        #>
    } catch {
        Add-Falha $e $_.Exception.Message
        if (-not $Quiet) { "########  $($e.nome): FALHOU  ########"; $_.Exception.Message }
        continue
    }

    <#
        NAO ESTOURAR NAO E TER PRODUZIDO. A conferencia e do ARTEFATO: sem
        arquivo no diretorio da etapa, ela nao fez o trabalho dela, e dizer o
        contrario seria o Agendador registrando sucesso sobre um dia vazio.
    #>
    if ($e.declara) {
        $dc = $declaracoes[$e.declara]
        $linhaDesfecho = @($saida -split "`n" | Where-Object { $_ -cmatch $dc.padrao })
        if ($linhaDesfecho.Count -eq 0) {
            Add-Falha $e "nao declarou o desfecho ($($dc.opcoes)) - terminar calada nao prova que fez o trabalho"
        } else {
            $decl = $linhaDesfecho[-1].Trim()
            $arqDecl = Join-Path $dirDados $dc.lastro
            if ($decl -cmatch $dc.lastroSe -and -not (Test-Path -LiteralPath $arqDecl)) {
                Add-Falha $e "declarou '$decl' mas nao ha data\$($dc.lastro) - a declaracao nao tem lastro"
            } else {
                [void]$desfechos.Add($decl)
            }
        }
    } else {
        $dirEtapa = Join-Path $dirDados $e.produz
        $qtd = @(Get-ChildItem -LiteralPath $dirEtapa -File -ErrorAction SilentlyContinue).Count
        if ($qtd -eq 0) {
            [void]$falhas.Add("$($e.nome): nao produziu nada em data\$($e.produz) - a etapa nao fez o trabalho dela")
        }
    }

    <#
        E o AVISO da etapa sobe para o resumo. Write-Warning nao interrompe
        nada, entao um 'nenhum agregado completo disponivel' ficava enterrado no
        meio da saida enquanto a cadeia anunciava sucesso.
    #>
    <#
        -cmatch E ANCORADO NO INICIO DA LINHA, e as duas coisas importam.

        A primeira versao usava -match 'AVISO|WARNING'. '-match' e INSENSIVEL A
        CAIXA, entao ela casava a palavra 'aviso' no corpo legitimo do relatorio
        - "Motivo do aviso: pulso" - e reprovava a cadeia inteira num dia em que
        as tres etapas produziram tudo. Medido na primeira execucao contra os
        oito dias reais.

        E a mesma armadilha do '-eq' que ja mordeu a saude de disco, noutra
        roupa: operador insensivel a caixa fazendo a condicao pegar o que ela
        nao queria.

        O que interessa e o PREFIXO que o PowerShell emite ao inicio da linha
        quando alguem chama Write-Warning, e nada mais.
    #>
    foreach ($linha in @($saida -split "`n")) {
        if ($linha -cmatch '^\s*(AVISO|WARNING):') { Add-Falha $e ("avisou: " + $linha.Trim()) }
    }
}

""
# Os desfechos (linha-base, parecer) saem mesmo com -Quiet: e o unico lugar em
# que o dono da maquina ve, sem abrir arquivo, o que aconteceu com cada um.
foreach ($d in $desfechos) { $d }
if ($falhas.Count -eq 0) {
    'CADEIA DIARIA COMPLETA: agregado, avaliado e entregue.'
    exit 0
}
foreach ($f in $falhas) { "  x $f" }
"$($falhas.Count) etapa(s) da cadeia diaria falharam"
exit 1
