# Dossiê diário e parecer de tendência semanal (API do Claude)

Data: 2026-12-17 · Aprovado por André ("pode seguir com a API do Claude")

## Intenção

O WinMonitor já diz, todo dia, o que **está** errado: as regras disparam contra limiar e linha-base.
Ele ainda não diz se a máquina está **ficando** pior. Um disco que perde 2 GB por semana, uma GPU que
esquenta 1 °C por mês na mesma faixa de carga ou um pool de kernel que sobe devagar ficam abaixo de
todos os limiares até o dia em que deixam de ficar.

O parecer de tendência lê o histórico condensado e escreve, uma vez por semana, um diagnóstico por
área: o que está estável, o que merece atenção, o que está deteriorando, com que evidência, e qual o
risco de falha séria.

## Objetivos

- Calcular todo dia um **dossiê** determinístico com a evolução de cada métrica relevante.
- Gerar, uma vez por semana (domingo), um **parecer** escrito pelo Claude a partir desse dossiê.
- Fazer o parecer passar por guardas determinísticas antes de ser aceito, como o laudo diário já passa.
- Entregar o parecer por Telegram e em arquivo, e permitir gerá-lo sob demanda.

## Fora do escopo

- **A IA não dispara alerta.** Quem alerta continua sendo as regras. O parecer é consultivo e não
  entra na decisão de notificação (`Test-WMShouldNotify`).
- Sem novas sondas. O que não é medido hoje (temperatura de núcleo da CPU, setores realocados) aparece
  no dossiê como lacuna declarada, e o parecer é obrigado a citá-la.
- Sem agente com ferramentas ou laço de várias voltas: é uma chamada única à Messages API.

## O que tornaria isso um fracasso, mesmo funcionando

- O parecer **calcular** um número. Tendência, mediana e inclinação vêm prontas no dossiê. O modelo
  só interpreta, e a conferência numérica recusa qualquer número que não esteja no pacote.
- O parecer dizer "estável" sobre uma área sem dado ("lacuna declarada nunca vira 'tudo certo'").
- O parecer virar barulho semanal: se nada mudou, ele precisa poder dizer só isso, em poucas linhas.
- O custo ou a falha da API derrubar a cadeia diária. O parecer é uma etapa que pode falhar sozinha.

## Abordagens consideradas

1. **Dossiê determinístico + parecer semanal (escolhida).** O código calcula as tendências e o modelo
   escreve o texto. Reaproveita as guardas do laudo. O custo é uma chamada por semana, com 20–40 KB
   de entrada.
2. **Mandar os rollups crus ao modelo.** Seriam 98 arquivos, centenas de KB. O modelo teria de fazer a
   conta, e a conferência numérica não conseguiria distinguir número derivado de número inventado.
   Descartada pela regra de que o modelo nunca é o termômetro.
3. **Agente gerenciado com acesso aos arquivos.** Daria flexibilidade, mas exige subir os dados da
   máquina para um sandbox remoto e um laço de várias voltas sem conferência determinística no fim.
   É desproporcional para um relatório semanal de formato fixo.

## Desenho

### 1. Dossiê diário (`data\dossie\AAAA-MM-DD.json`)

Nova etapa `dossie` na cadeia diária, **depois de `avaliar` e antes de `entregar`**. Ela lê os
rollups, os exames, a linha-base e os achados já existentes. É determinística, não chama rede e é
testada como o resto.

Para cada **série** abaixo, o dossiê traz: valor do dia, medianas de 7, 30 e 90 dias (das medianas
diárias), diferença para a linha-base quando houver, inclinação por mês (regressão linear simples
sobre os dias com dado) e `n` de dias com dado em cada janela. Uma série com menos dias que o mínimo
(proposta: 10 dias na janela de 30) sai com `trend = null` e um motivo, nunca com inclinação de
poucos pontos.

Séries:

- **CPU:** `mhzByLoad` p50 por faixa (b00–b75); `outOfBand`.
- **GPU (cada uma):** `tempCByLoad`, `coreMHzByLoad`, `wattsByLoad` e `fanPctByLoad` p50 por faixa;
  `throttle`; `highLoadRuns` (quantos dias a GPU chegou à carga alta).
- **Memória:** `usedPct`, `commitPct`, `poolNonpagedMB` e `poolPagedMB` (p50 e p95).
- **Armazenamento:** `volFreeGB` por volume (com projeção de dias até um piso, só quando a inclinação
  é negativa e o `n` basta); `diskBusyPct` por disco.
- **SMART / exame:** temperatura máxima por disco, `readErrorsMax`, `predictFailing`, discos sem
  saúde.
- **Eventos:** reinícios, desligamentos inesperados, WHEA e Kernel-Power 41, somados por semana nas
  últimas 13 semanas.
- **Cobertura:** dias cegos (`blind`, já existente), exames ausentes, lacunas conhecidas que nunca
  foram medidas.
- **Achados:** histórico das regras disparadas nas últimas 13 semanas (id, dias disparados, primeiro
  e último dia).

Quando a carga não chega a uma faixa, a série dessa faixa tem menos dias, o que é esperado. O `n`
mostra isso e o dossiê não o trata como falha, mesma regra que a correção de cegueira estabeleceu.

O dossiê é **dado derivado** e não é versionado, como `findings`.

### 2. Parecer semanal

Novo driver `src\Invoke-Parecer.ps1`, chamado pela cadeia diária como etapa `parecer` **só no
domingo**, ou à mão a qualquer momento (`-Day`, `-DryRun`, `-Provider`).

- **Pacote:** o dossiê do dia, sem nada a mais. A lista de números permitidos sai dele, como no laudo.
- **Saída estruturada** (`output_config.format`, JSON Schema): uma lista de áreas, cada uma com:
  - `estado` (estável, atenção, deteriorando ou sem dado);
  - `evidencias` (frases que citam números do dossiê);
  - `vigiar` e `fazer`;
  - `riscoFalhaSeria` (baixo, moderado ou alto) e `confianca` (baixa, média ou alta).

  Além das áreas, um `resumo` curto e `lacunas` (o que o parecer não pôde avaliar).
- **Guardas determinísticas antes de aceitar** (reaproveitando `WinMonitor.Laudo.psm1`):
  - conferência numérica contra o dossiê;
  - forma do JSON;
  - toda área com `n` insuficiente precisa sair como `sem dado`;
  - toda lacuna declarada no dossiê precisa aparecer em `lacunas`;
  - `deteriorando` só é aceito em série cuja inclinação o dossiê marcou como significativa.

  Se reprovar, o parecer é reapresentado uma vez com os motivos. Se reprovar de novo, fica gravado
  como rejeitado para perícia e não é entregue como parecer.
- **Gravação:** `data\parecer\AAAA-MM-DD.json` (pacote, resposta, veredito das guardas, uso de
  tokens) e um texto legível.
- **Entrega:** Telegram, pelo notificador existente, em mensagem própria marcada como parecer
  semanal. Se reprovar ou falhar, vai uma linha curta dizendo que o parecer da semana não saiu e por
  quê, nunca um texto parcial.

### 3. Provedor Claude (`src\providers\Provider-Claude.ps1`)

- Modelo `claude-opus-5-5` (o atual em config, `claude-opus-5`, é da geração anterior).
- `anthropic-version: 2026-10-21`. A troca é segura: o provedor não envia `temperature`, `top_p` ou
  `top_k`, nem bloco `document` em mensagem do assistente, nem `citations` em mensagem do usuário,
  que são as três mudanças que quebram nessa versão.
- `output_config.effort` explícito (`high` no parecer, porque o padrão do Opus 5.5 é `medium`).
  Raciocínio adaptativo, que no Opus 5.5 está sempre ligado, sem o campo `thinking`.
- **Fallback por recusa** ligado: cabeçalho `anthropic-beta: server-side-fallback-2026-07-01` com
  `fallbacks: "default"`. O `stop_reason` continua sendo conferido antes do conteúdo, e o modelo que
  efetivamente respondeu fica gravado.
- O laudo diário passa a usar o mesmo modelo. O provedor padrão do laudo (`ollama`) não muda.
- A chave continua vindo de `config\secrets.json` (gitignored) ou de `ANTHROPIC_API_KEY`, e nunca
  entra no repositório.

### 4. Configuração

Nova seção `parecer` em `config\config.json`: `enabled`, `weekday` (padrão domingo), `provider`
(padrão `claude`), `effort`, `maxTokens`, `minDaysForTrend` e as janelas. O parecer também funciona
com `ollama`, para teste sem custo.

### 5. Custo esperado

Uma chamada por semana, com 20–40 KB de entrada (algo como 8–15 mil tokens) e alguns milhares de
tokens de saída: centavos de dólar por semana no Opus 5.5. O dossiê diário não tem custo.

## Restrições

- PowerShell 5.1, sem dependências novas. HTTP direto porque não há SDK oficial para PowerShell.
- CRLF e UTF-8 com BOM nos `.ps1` e `.psm1`. Testes primeiro (TDD), suítes isoladas no
  `tests\Run-All.ps1` com mínimo de testes por suíte, mutantes novos na bateria `tools\Test-Mutantes.ps1`.
- A cadeia diária não pode ficar vermelha por causa da API: a falha do parecer é declarada e
  registrada, e as etapas anteriores não são afetadas.
- Limites conhecidos dos dados, que o parecer tem de declarar:
  - não há temperatura de núcleo da CPU;
  - não há setores realocados;
  - a GPU chega à carga alta em só cerca de 19 de 97 dias, então as faixas altas têm `n` pequeno.

## Deixado para quem implementa

- O critério de "inclinação significativa". Proposta: o módulo da inclinação maior que um piso por
  métrica (por exemplo 1 °C/mês, 50 MHz/mês, 1 GB/mês) **e** um `n` mínimo. Fica em config e tem
  teste.
- O texto do prompt de sistema e o formato da mensagem de Telegram.
- A ordem das áreas e o nome exato dos campos do schema.
