# Dossiê diário e parecer de tendência semanal — plano de implementação

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A cadeia diária passa a gravar um dossiê determinístico de tendências, e uma vez por semana o Claude escreve um parecer conferido sobre ele.

**Architecture:** Um módulo novo calcula as séries e as tendências (`WinMonitor.Dossie.psm1`), e um driver grava o dossiê. Outro módulo novo (`WinMonitor.Parecer.psm1`) guarda o prompt, o schema e as guardas do parecer. O driver `Invoke-Parecer.ps1` chama o provedor, confere a resposta, grava e entrega. O provedor Claude é atualizado e ganha costuras de teste.

**Tech Stack:** PowerShell 5.1, Messages API por HTTP direto (`anthropic-version: 2026-10-21`), TestKit próprio (`tests\TestKit.ps1`).

**Spec:** `docs/superpowers/specs/2026-12-17-parecer-tendencia-design.md`

## Global Constraints

- PowerShell 5.1 e nenhuma dependência nova. `.ps1` e `.psm1` em CRLF e UTF-8 com BOM. Editar com PowerShell `.Replace`, nunca com `sed -i`.
- TDD: o teste vermelho vem antes do código. Toda suíte nova entra em `tests\Run-All.ps1` com `min =` igual à contagem real.
- Modelo `claude-opus-5-5`; cabeçalho `anthropic-version: 2026-10-21`; nunca enviar `temperature`, `top_p`, `top_k` nem `thinking`.
- Fallback por recusa: cabeçalho `anthropic-beta: server-side-fallback-2026-07-01` e corpo `fallbacks: "default"`.
- O `stop_reason` é conferido antes do conteúdo (`refusal`, `max_tokens`).
- A IA não alerta: o parecer nunca entra em `Test-WMShouldNotify` nem em `data\notify\state.json`.
- Lacuna declarada nunca vira "tudo certo": série sem `n` suficiente sai `trend = $null` com `reason`, e a área sai `sem dado`.
- Falha do parecer não deixa a cadeia diária vermelha. Ela é declarada na saída e gravada em disco.
- Segredos só em `config\secrets.json` ou `ANTHROPIC_API_KEY`. Nenhum teste faz rede: toda chamada passa por `-Transporte`.
- Commit só quando André pedir, sempre com a identidade AndreMurtaX. Os passos de commit abaixo ficam para quando ele autorizar.

## Review Focus

1. **Domingo perdido.** Se a máquina fica desligada no domingo, ou a cadeia não fecha esse dia, o parecer da semana não pode sumir em silêncio. Comportamento esperado: roda no primeiro dia fechado em que não houver parecer gravado nos últimos 7 dias. Teste na Task 5.
2. **Série com buracos.** A GPU chega à carga alta em ~19 de 97 dias. Esperado: a inclinação é calculada só sobre os dias com dado, o `n` é declarado, e abaixo de `minDaysForTrend` ela vira `$null` com motivo, nunca inclinação de 2 pontos. Teste na Task 1.
3. **Volume ou disco que aparece ou some** (pendrive, disco trocado). Esperado: cada volume ou disco é uma série própria. Um volume com poucos dias cai no caso 2, e a projeção de esgotamento só sai com inclinação negativa e `n` suficiente. Teste na Task 2.
4. **Número arredondado pelo modelo** ("cerca de 3,2 GB por mês" contra 3,17 no dossiê). Esperado: passa pela tolerância de 5 % já existente em `Test-WMLaudoNumbers`; número que não está no pacote reprova. Teste na Task 4.
5. **Resposta da API com fallback** (outro modelo respondeu) **ou com recusa.** Esperado: com fallback, o parecer é aceito e grava `model` com o modelo que respondeu; com recusa, ele reprova, é gravado como rejeitado e não é entregue. Teste na Task 3.

---

### Task 1: Matemática de tendência

**Files:**
- Create: `src/WinMonitor.Dossie.psm1`
- Test: `tests/Test-Dossie.ps1` (nova suíte; registrar em `tests/Run-All.ps1`)

**Interfaces:**
- Consumes: `Get-WMPercentile` e `Get-WMRound` de `WinMonitor.Rollup.psm1`.
- Produces:
  - `Get-WMSlopePerMonth -Points <@(@{day='AAAA-MM-DD'; v=<double>})>` devolve `@{ slope=<double por 30 dias, 3 casas>; n=<int> }`. Regressão linear por mínimos quadrados, com x igual aos dias desde o primeiro ponto. Com menos de 2 pontos ou x constante devolve `@{ slope=$null; n }`.
  - `Get-WMSeriesTrend -Points <...> -Day <string> -MinDays <int> -FloorPerMonth <double> [-Baseline <double>]` devolve:
    `[ordered]@{ today; med7; med30; med90; n7; n30; n90; vsBaseline; slopePerMonth; significant; trend; reason }`.
    - `med*` são medianas dos pontos com `day` dentro da janela que termina em `-Day`, inclusive.
    - `today` é o valor de `-Day`, ou `$null` se esse dia não tem ponto.
    - Se `n30 -lt MinDays`, então `slopePerMonth = $null`, `trend = $null`, `significant = $false` e `reason = "n30 = X < MinDays"`.
    - Caso contrário, `slopePerMonth` é calculado sobre a janela de 30 dias, `significant` vale `abs(slope) -ge FloorPerMonth`, e `trend` vale `'subindo'`, `'descendo'` ou `'estavel'`; `'estavel'` quando não é significativo.
    - `vsBaseline` é `today - Baseline`, ou `$null`.

- [ ] **Step 1: Testes vermelhos** em `tests/Test-Dossie.ps1` (dot-source `TestKit.ps1`, grupo "Inclinação e tendência"):
  - 30 pontos com `v = 50 + 0.1*i` (um por dia): `slope` = 3.0 e `n` = 30.
  - 1 ponto: `slope` = `$null`.
  - Pontos em dias alternados (15 em 30 dias), com `MinDays` = 10: `n30` = 15 e a tendência é calculada. Com `MinDays` = 20: `trend` = `$null` e `reason` casa com `^n30 = 15 < 20$`.
  - Inclinação de 0.5/mês com piso 1: `significant` = `$false` e `trend` = `'estavel'`. Inclinação de -2/mês com piso 1: `'descendo'`.
  - `-Day` sem ponto: `today` = `$null`, mas `med7` é calculado com os outros dias.
  - Pontos fora da janela de 90 dias não entram em nenhuma mediana.
- [ ] **Step 2:** Rodar `powershell -File tests\Test-Dossie.ps1`. Esperado: falha, porque o módulo não existe.
- [ ] **Step 3:** Implementar as duas funções e exportá-las.
- [ ] **Step 4:** Rodar de novo. Esperado: todos passam. Registrar a suíte em `Run-All.ps1` com `min` igual à contagem.
- [ ] **Step 5: Commit** (quando autorizado): `git add src/WinMonitor.Dossie.psm1 tests/Test-Dossie.ps1 tests/Run-All.ps1`.

### Task 2: Montagem do dossiê e driver

**Files:**
- Modify: `src/WinMonitor.Dossie.psm1`
- Create: `src/Invoke-Dossie.ps1`
- Modify: `config/config.json` (`paths.dossie = "data\\dossie"`, seção `parecer`), `tests/New-Fixture.ps1` (se for preciso gerar N dias de rollup)
- Test: `tests/Test-Dossie.ps1`

**Interfaces:**
- Consumes: Task 1. Arquivos em `data\rollup`, `data\exam`, `data\baseline\baseline.json` e `data\findings`, com os formatos atuais.
- Produces:
  - `New-WMDossier -Root <string> -Day <string> -Config <obj>` devolve:
    `[ordered]@{ v=1; host; day; madeAt; windows=@{short=7;mid=30;long=90}; series=[ordered]@{...}; events=@(...); coverage=[ordered]@{...}; findings=@(...); gaps=@(...) }`.
  - Chaves de `series`, uma por série, com o valor de `Get-WMSeriesTrend` mais `unit` e `area`:
    - `cpu.mhz.bXX`, `cpu.outOfBand`;
    - `gpuN.tempC.bXX`, `gpuN.coreMHz.bXX`, `gpuN.watts.bXX`, `gpuN.fanPct.bXX`, `gpuN.throttle`, `gpuN.highLoadRuns`;
    - `mem.usedPct`, `mem.commitPct`, `mem.poolNonpagedMB`, `mem.poolPagedMB`;
    - `vol.<letra>.freeGB`, `disk.<id>.busyPct`;
    - `smart.<disco>.tempC`, `smart.readErrorsMax`.
  - `area` é um de `cpu`, `gpu`, `memoria`, `armazenamento` ou `eventos`.
  - Séries de volume com tendência negativa e significativa ganham `daysToFloor`: `(today - floorGB) / -slope * 30`, arredondado. O piso vem de `parecer.volumeFloorGB`.
  - `events`: 13 semanas de `{ weekEnd; reboots; unexpectedShutdowns; whea; kernelPower41 }`.
  - `coverage`: `{ blindDays30; examMissing30; neverMeasured=@('temperatura de núcleo da CPU','setores realocados') }`.
  - `findings`: `{ id; days; first; last }` das últimas 13 semanas.
  - `gaps`: lista de strings que junta `neverMeasured` e as séries com `trend = $null`.
  - `Invoke-Dossie.ps1 [-Day] [-Quiet]` grava `data\dossie\<Day>.json` e imprime `DOSSIE: gravado <Day> (<k> séries, <g> lacunas)`.
- Config `parecer`, com estes valores:
  `{ enabled: true, weekday: "Sunday", provider: "claude", maxRetries: 1, minDaysForTrend: 10, volumeFloorGB: 20, floorsPerMonth: { tempC: 1, mhz: 50, gb: 1, pct: 2, mb: 20, w: 5, count: 1 }, claude: { model: "claude-opus-5-5", maxTokens: 16000, effort: "high", timeoutSec: 300 } }`.

- [ ] **Step 1: Testes vermelhos** (grupo "Dossiê de fixture"). A fixture tem 40 dias de rollup com `volFreeGB.C:` caindo 0,1 GB/dia, `gpu.0.tempCByLoad.b75` presente só em 8 dias, e 1 exame com `unexpectedShutdowns = 2`. Asserções:
  - `series['vol.C:.freeGB'].trend` = `'descendo'` e `daysToFloor` > 0.
  - `series['gpu0.tempC.b75'].trend` = `$null`, e `gaps` contém essa chave.
  - `coverage.neverMeasured` tem 2 itens.
  - A semana do exame em `events` tem `unexpectedShutdowns = 2`.
  - Um volume `F:` que aparece em só 3 dias sai com `trend = $null` e sem `daysToFloor`.
  - Um dia sem rollup não derruba a montagem, só reduz o `n`.
  - O JSON gravado pelo driver relê igual (`ConvertFrom-Json`), e as chaves estão em ordem estável.
- [ ] **Step 2:** Rodar. Esperado: falha.
- [ ] **Step 3:** Implementar `New-WMDossier` e o driver.
- [ ] **Step 4:** Rodar a suíte (verde) e, em seguida, `.\src\Invoke-Dossie.ps1 -Day 2026-12-16` contra os dados reais. Esperado: linha `DOSSIE: gravado`, arquivo entre 10 e 60 KB, e `vol.C:.freeGB.n30` ≥ 10.
- [ ] **Step 5: Commit** (quando autorizado).

### Task 3: Provedor Claude atualizado

**Files:**
- Modify: `src/providers/Provider-Claude.ps1`, `config/config.json` (`laudo.claude.model = "claude-opus-5-5"`)
- Test: `tests/Test-Provider.ps1` (nova suíte; registrar em `Run-All.ps1`)

**Interfaces:**
- Produces: dois parâmetros opcionais novos.
  - `-Settings <obj>`: quando presente, substitui `$Config.laudo.claude`.
  - `-Transporte <scriptblock>`: recebe `(uri, headers, jsonBody)` e devolve o objeto de resposta já desserializado; substitui `Invoke-RestMethod`.
- Retorno de sucesso: `@{ ok; text; model; usage; raw; fallback = <bool> }`. `fallback` é `$true` quando `content` tem um bloco `type = 'fallback'` ou quando `usage.iterations` tem um item `type = 'fallback_message'`.

- [ ] **Step 1: Testes vermelhos** (todos com `-Transporte` que captura a requisição):
  - Cabeçalho `anthropic-version` = `2026-10-21`; `anthropic-beta` = `server-side-fallback-2026-07-01`.
  - No corpo: `fallbacks` = `default`; `model` = valor de `-Settings.model`; `output_config.effort` = `high`.
  - O corpo não tem `temperature`, `top_p`, `top_k` nem `thinking`.
  - Resposta com `stop_reason = 'refusal'` e `stop_details.category = 'cyber'`: `ok` = `$false` e `reason` contém `cyber`.
  - Resposta `max_tokens`: `ok` = `$false`.
  - Resposta com bloco `fallback` e `model = 'claude-opus-4-8'`: `ok` = `$true`, `fallback` = `$true` e `model` = `'claude-opus-4-8'`.
  - Transporte que lança exceção: `ok` = `$false` e `reason` começa com `chamada falhou`.
  - Sem `-Settings`, continua lendo `$Config.laudo.claude`, para não regredir o laudo.
- [ ] **Step 2:** Rodar. Esperado: falha.
- [ ] **Step 3:** Implementar. Atualizar o comentário de cabeçalho do arquivo: Opus 5.5, effort com padrão `medium` e nenhum controle de thinking.
- [ ] **Step 4:** Rodar `Test-Provider.ps1`, `Test-Laudo.ps1` e `Test-LaudoDriver.ps1`. Esperado: tudo verde.
- [ ] **Step 5: Commit** (quando autorizado).

### Task 4: Prompt, schema e guardas do parecer

**Files:**
- Create: `src/WinMonitor.Parecer.psm1`
- Test: `tests/Test-Parecer.ps1` (nova suíte; registrar em `Run-All.ps1`)

**Interfaces:**
- Consumes: `Test-WMLaudoNumbers -Text -Package` e `Get-WMStringsDeep` de `WinMonitor.Laudo.psm1`, com o dossiê no lugar do pacote.
- Produces:
  - `Get-WMParecerSchema`: JSON Schema com `additionalProperties: false` em todos os níveis. Campos:
    `{ resumo: string, areas: [ { area: enum(cpu,gpu,memoria,armazenamento,eventos), estado: enum(estavel,atencao,deteriorando,sem_dado), evidencias: [string], vigiar: string, fazer: string, riscoFalhaSeria: enum(baixo,moderado,alto), confianca: enum(baixa,media,alta) } ], lacunas: [string] }`.
  - `Get-WMParecerSystemPrompt`: texto em pt-BR. Proíbe calcular número que não esteja no dossiê, manda dizer "nada mudou" quando nada mudou, e diz que o parecer é consultivo e não alerta.
  - `Test-WMParecer -Parecer <obj> -Dossier <obj>` devolve `@{ ok=<bool>; violations=@(<string>) }` e junta cinco conferências:
    1. **forma:** as 5 áreas, cada uma exatamente uma vez, com enums válidos;
    2. **números:** `Test-WMLaudoNumbers` sobre `Get-WMParecerText`;
    3. **sem dado:** área cujas séries têm todas `trend = $null` precisa ser `sem_dado`;
    4. **lacunas:** cada item de `Dossier.coverage.neverMeasured` aparece, como substring sem diferença de maiúsculas, em algum item de `lacunas`;
    5. **deterioração com lastro:** `deteriorando` só onde a área tem pelo menos uma série com `significant = $true`.
  - `Get-WMParecerText -Parecer`: texto legível, a primeira linha é o `resumo`, depois uma linha por área no formato `AREA: estado (risco X, confiança Y)` seguida das evidências.

- [ ] **Step 1: Testes vermelhos.** Usar um dossiê mínimo inline e um parecer válido que passa. Depois, um teste por violação, cada um alterando uma coisa:
  - área repetida;
  - número 7,9 que não está no dossiê;
  - `gpu` como `estavel` sem dado;
  - `lacunas` vazia;
  - `memoria` como `deteriorando` sem série significativa.

  Mais o caso do arredondamento: evidência com "3,2 GB" contra 3,17 no dossiê passa (Review Focus 4).
- [ ] **Step 2:** Rodar. Esperado: falha.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** Rodar. Esperado: verde.
- [ ] **Step 5: Commit** (quando autorizado).

### Task 5: Driver do parecer, entrega e cadeia diária

**Files:**
- Create: `src/Invoke-Parecer.ps1`
- Modify: `src/notifiers/Notify-Telegram.ps1`, `src/Invoke-Diario.ps1`, `config/config.json` (`paths.parecer = "data\\parecer"`)
- Test: `tests/Test-Parecer.ps1` (grupo do driver), `tests/Test-Drivers.ps1` (grupo da cadeia)

**Interfaces:**
- Consumes: Tasks 2, 3 e 4.
- Produces:
  - `Invoke-Parecer.ps1 [-Day] [-Provider claude|ollama] [-DryRun] [-Force] [-ProviderScript <path>] [-Quiet]`.
    - `-ProviderScript` é costura de teste: substitui o provedor e recebe os mesmos parâmetros que `Provider-*.ps1`.
    - Sem `-Force`, o driver só roda se `Test-WMParecerDue -Root -Day -Config` for verdadeiro: `-Day` cai em `parecer.weekday`, **ou** não há `data\parecer\*.json` com dia nos 7 dias anteriores a `-Day`.
    - Fluxo:
      - lê ou monta o dossiê de `-Day`;
      - chama o provedor com `-Settings $cfg.parecer.claude`, o schema e o prompt;
      - roda `Test-WMParecer`. Se reprovar, reapresenta até `parecer.maxRetries` vezes, com as violações anexadas à mensagem do usuário;
      - grava `data\parecer\<Day>.json` como `{ day; status = aceito|rejeitado|falhou; model; fallback; usage; attempts; violations; parecer }` e, quando aceito, `data\parecer\<Day>.txt` com `Get-WMParecerText`;
      - entrega pelos canais de `notify`.
    - Saída declarada na cadeia, com uma destas formas:
      - `PARECER: entregue <Day>`
      - `PARECER: nao e dia (proximo: <data>)`
      - `PARECER: rejeitado - <motivo>`
      - `PARECER: falhou - <motivo>`
  - `Notify-Telegram.ps1`: quando `$Report.kind -eq 'parecer'`, a mensagem é `"WinMonitor - <host> - parecer semanal <day>"` mais `$Text` sem alteração, e pula as linhas de veredito e achados. O resto do comportamento não muda.
  - `Invoke-Diario.ps1`: duas etapas novas depois de `avaliar` e antes de `entregar`.
    - `@{ nome='dossie'; script='Invoke-Dossie.ps1'; produz='dossie' }`.
    - `@{ nome='parecer'; script='Invoke-Parecer.ps1'; declara='parecer'; opcional=$true }`. `opcional` quer dizer que falha ou exceção imprime a declaração e **não** marca a cadeia como falha. Regex da declaração: `^\s*PARECER: (entregue|nao e dia|rejeitado|falhou)\b`.

- [ ] **Step 1: Testes vermelhos.**
  - Driver, com `-ProviderScript` falso:
    - provedor devolve parecer válido: status `aceito`, Telegram chamado (pela costura `-Transporte`) com texto que começa por `WinMonitor - <host> - parecer semanal`;
    - provedor devolve parecer inválido duas vezes: status `rejeitado`, nada é entregue além de uma linha `parecer da semana não saiu: ...`;
    - provedor lança exceção: status `falhou`;
    - dia não é domingo, mas existe parecer de 3 dias atrás: `nao e dia`;
    - dia não é domingo e o último parecer é de 9 dias atrás: roda (Review Focus 1);
    - `-DryRun` grava o pacote e não chama o provedor;
    - o `state.json` de notificação fica byte a byte igual antes e depois.
  - Cadeia (`Test-Drivers.ps1`):
    - a ordem das etapas é agregar, linha-base, avaliar, dossie, parecer, entregar;
    - com o parecer falhando, a cadeia sai com código 0 e imprime `PARECER: falhou`;
    - sem `dossie` gravado, a cadeia acusa falha, porque `dossie` não é opcional.
- [ ] **Step 2:** Rodar. Esperado: falha.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** Rodar as suítes e depois `.\src\Invoke-Parecer.ps1 -Day 2026-12-16 -DryRun`. Esperado: pacote gravado e nenhuma rede.
- [ ] **Step 5: Commit** (quando autorizado).

### Task 6: Mutantes, pisos, README e uma chamada real

**Files:**
- Modify: `tools/Test-Mutantes.ps1`, `tests/Run-All.ps1`, `README.md`, `tools/Register-Tasks.ps1` (texto do "porquê" da tarefa Daily)

- [ ] **Step 1:** Adicionar mutantes `PT-*`, cada `de` casando exatamente uma vez. Cada um precisa morrer:
  - inclinação sem a divisão pelo número de dias;
  - `-lt MinDays` trocado por `-le`;
  - conferência de `sem_dado` removida;
  - conferência de lacunas removida;
  - `deteriorando` aceito sem série significativa;
  - `anthropic-version` antigo;
  - `fallbacks` removido;
  - etapa `parecer` sem `opcional`;
  - `Test-WMParecerDue` sem a recuperação de 7 dias.
- [ ] **Step 2:** Rodar `tools\Test-Mutantes.ps1 -Somente 'PT-'`. Esperado: todos mortos. Subir `MutantesMin`.
- [ ] **Step 3:** Rodar `tests\Run-All.ps1 -Rapido`. Esperado: exit 0, total igual à soma dos pisos e varreduras limpas.
- [ ] **Step 4:** README: seção "Parecer de tendência" com o que é, quando roda, o custo esperado, que é consultivo, como rodar à mão e a lista do que ele não enxerga.
- [ ] **Step 5:** **Chamada real, só com autorização de André** (gasta crédito): `.\src\Invoke-Parecer.ps1 -Day 2026-12-16 -Force`. Esperado: status `aceito` ou `rejeitado` com motivo legível, e `usage` gravado. Mostrar o texto do parecer a André.
- [ ] **Step 6: Commit** (quando autorizado).
