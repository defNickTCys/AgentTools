# ai-usage

Ferramenta lazy-loaded do AgentTools que resume as cotas de uso de IA reportadas pelo
`ai-usagebar` em formato compacto de **menos de 1.000
caracteres**, pronto para terminal, para o `icp` e para a área de transferência.

## Por que existe

O comando bruto `ai-usagebar usage --json` retorna todas as cotas, janelas de reset e métricas de
ritmo, mas também inclui blocos `sections` de UI, o que leva a saída acima de 8.500 caracteres e a
faz truncar no clipboard padrão do `icp`. O `ai-usage` descarta os blocos `sections` por design,
normaliza cada conta do JSON e devolve um resumo enxuto.

## Uso

```powershell
aiu                          # resumo compacto (padrão) de todas as contas
aiu -Format yaml             # YAML compacto e válido
aiu -Format md               # tabela Markdown compacta
aiu -Format json             # JSON compacto e válido (ConvertTo-Json -Compress)
aiu -Provider antigravity    # filtra contas por substring (id, brand, name, display_name, short_name)
aiu -Clip                    # copia a saída para a área de transferência
icp { aiu }                  # captura o resumo inteiro no relatório do icp, sem truncamento
```

O executável do `ai-usagebar` é resolvido pelo nome (`ai-usagebar`) no PATH. Para usar outro caminho:

```powershell
aiu -Executable 'C:\ferramentas\ai-usagebar.exe'
```

## Parâmetros

| Parâmetro | Tipo | Padrão | Descrição |
|---|---|---|---|
| `-Format` | `compact \| yaml \| md \| json` | `compact` | Formato da saída. Todos os formatos ficam abaixo de 1.000 caracteres para o conjunto típico de 5 contas e 15 métricas. |
| `-Clip` | `switch` | desligado | Copia a saída formatada com `Set-Clipboard`. Ignorado em sessão SSH (`SSH_CONNECTION` preenchida): a saída vai apenas para o stdout/pipeline. |
| `-Provider` | `string` | vazio | Filtro case-insensitive por substring em `id`, `brand`, `name`, `display_name` ou `short_name`. |
| `-Executable` | `string` | `ai-usagebar` | Nome ou caminho do executável do `ai-usagebar`. |

## Contrato de entrada

JSON vindo de `ai-usagebar usage --json` (`schema_version: 1`). Para cada `entry`, a ferramenta
preserva:

- **Separação por conta**: `id`, `brand`, `name`, `display_name` e `short_name` são mantidos, de modo
  que contas distintas do mesmo `brand` (ex.: `custom:antigravity_a` com `short_name: aga` e
  `custom:antigravity_b` com `short_name: agb`) continuam inequívocas.
- **Janela e família**: `window_secs` convertido em rótulo curto (`5h`, `7d`, `mo` para janelas mensais, inclusive quando `Monthly` vem sem `window_secs`). Quando uma conta tem múltiplas famílias com a mesma janela (ex.: `Gemini` e `Claude & GPT OSS` no Antigravity), a família é abreviada (`Gem 5h`, `Gem 7d`, `C&G 5h`, `C&G 7d`) para desambiguar todos os formatos e manter chaves únicas no YAML.
- **Usado/restante**: `percent` é o percentual usado; o restante é `100 - percent` (limitado a 0..100).
- **Tempo para reset**:
  - quando o `detail` contém `Resets in ... · NN% elapsed · MMpts under|over|ahead`, extrai `resets_in`,
    `elapsed_percent` e o pacing (`under`/`over` + pontos);
  - quando o `detail` vem vazio, calcula `resets_in` (ex.: `4h59m`, `6d23h`, `1d7h`) a partir de
    `reset_at - fetched_at`, com fallback para `UtcNow` quando `fetched_at` está ausente.
- **Créditos de reset**: quando `reset_credits.available > 0`, inclui a contagem (ex.: `rc:2`).
- **Problemas da conta**: entradas com `status -ne 'ready'`, `error` não nulo ou `stale: true` são
  sinalizadas de forma compacta (`[erro]`, `[stale]` ou o próprio status) sem abortar as demais contas.
  Mensagens de erro e `stderr` são saneadas (colapso de quebras de linha, ocultação de segredos/e-mails e truncamento).

Blocos `sections` são completamente ignorados.

## Exemplos de saída

Compacto (padrão), uma linha por conta:

```text
cld Claude Pro | 5h 6%/94% in:1h54m e:61% u55 · 7d 41%/59% in:3d2h e:9% u112 · mo 12%/88% in:19d6h e:38% o26 | rc:2
```

JSON:

```json
[{"id":"anthropic","short":"cld","rc":2,"m":[{"w":"5h","p":6,"r":94,"i":"1h54m","e":61,"s":"u55"},...]}]
```

Legenda dos campos compactos: `p`/`r` = percentual usado/restante; `in:`/`i` = tempo para o reset; `e:` = janela decorrida; `u55`/`o26` =
ritmo em pontos abaixo/acima da meta (`under`/`over`); `rc:` = créditos de reset disponíveis.

## Tratamento de erros

| Situação | Erro |
|---|---|
| Executável não encontrado no PATH | `AiUsageBarNotFound` |
| Exit code diferente de 0 na coleta | `AiUsageBarExecutionFailed` |
| Saída com JSON inválido ou stdout vazio | `AiUsageBarInvalidJson` |
| Payload JSON fora do contrato (`schema_version=1` / `entries`) | `AiUsageBarInvalidContract` |
| Falha ao copiar para a área de transferência | `AiUsageClipboardFailed` |

Todos os erros usam `Write-Error` limpo, sem exceção não tratada, e não interrompem a execução de
outras contas — quando a coleta falha por completo, nenhuma conta é emitida.

## Compatibilidade com o icp

A saída é uma única string no pipeline, sem `Write-Host`, de modo que
`icp { aiu }` (ou `icp { Get-AiUsage -Format json }`) captura o resumo completo no relatório,
sem truncamento do clipboard.

## Arquivos

- `ai-usage.ps1`: entrypoint com `Get-AiUsage` (help completo em português do Brasil).
- `Engine/Parser.ps1`: normalização do payload JSON (`ConvertFrom-AiUsagePayload`).
- `Features/Formatter.ps1`: formatadores compactos (`Format-AiUsageReport`).
- `Engine/Engine.ps1`: orquestração, resolução do executável, coleta e entrega (`Invoke-AiUsageEngine`).

## Testes

A suíte está em `Tests/ai-usage.Tests.ps1` com a fixture sanitizada
`Tests/Fixtures/ai-usagebar.sample.json` (5 contas, 15 métricas, sem dados pessoais). Para rodar:

```powershell
pwsh -NoProfile -NoLogo -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path .\Tests"
```

A coleta tem limite de 30 segundos, configurável com `-TimeoutSeconds` (1 a 3600). No Windows, quando o nome padrão não está no PATH, é usado `%LOCALAPPDATA%\Programs\ai-usagebar\ai-usagebar.exe`, se existir. Um `-Executable` diferente é resolvido exclusivamente pelo caminho ou PATH informado.

Se o processo principal já tiver terminado, um descendente que mantenha os canais de saída abertos pode continuar ativo após o tempo limite.
