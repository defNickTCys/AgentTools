# AGENTS.md: guia de contribuição e de agentes do AgentTools

`AgentTools` é um módulo PowerShell 7.2+ que exporta a função `icp`. Este guia vale para pessoas e para agentes de IA que contribuem com o repositório. Responda e documente em português do Brasil com acentos.

## Comandos

Rode sempre em um processo limpo (`pwsh -NoProfile -NoLogo`), na raiz do repositório.

| Intenção | Comando |
|---|---|
| Instalar as versões fixadas no CI (uma única vez) | `Install-Module Pester -RequiredVersion 6.2.0 -Repository PSGallery -Scope CurrentUser -Force -AllowClobber -SkipPublisherCheck` e `Install-Module PSScriptAnalyzer -RequiredVersion 1.25.0 -Repository PSGallery -Scope CurrentUser -Force -AllowClobber` (o CI também marca a `PSGallery` como confiável) |
| Validar (portão local) | bloco `pwsh -NoProfile -NoLogo -Command { ... }` de [Portão local](#portão-local-espelho-do-ci) |
| Checar os checks do PR | `gh pr checks <número-do-PR>` e `gh run view <id-da-execução>` |

## Validação

### Portão local (espelho do CI)

Antes de abrir ou atualizar um PR que toque código, testes, manifesto ou `Tools/icp/Contracts/`, rode o portão local abaixo. Ele reproduz, sob `$ErrorActionPreference = 'Stop'`, os passos de PowerShell do job `validate` de `.github/workflows/ci.yml`: manifesto, `PSScriptAnalyzer` em todas as regras e suíte Pester. O `ci.yml` é a fonte da verdade: se ele mudar, atualize este bloco no mesmo PR.

```powershell
pwsh -NoProfile -NoLogo -Command {
    $ErrorActionPreference = 'Stop'
    Import-Module Pester -RequiredVersion 6.2.0 -Force
    Import-Module PSScriptAnalyzer -RequiredVersion 1.25.0 -Force

    # Validate AgentTools manifest
    $psd = Import-PowerShellDataFile -LiteralPath 'AgentTools.psd1'
    $m = Test-ModuleManifest -Path 'AgentTools.psd1' -ErrorAction Stop
    if ($m.Version.ToString() -ne [string]$psd.ModuleVersion) {
        throw "Versão divergente no manifesto: $($m.Version) vs $($psd.ModuleVersion)"
    }
    if ([version]$m.PowerShellVersion -lt [version]'7.2') {
        throw "PowerShellVersion inesperada no manifesto: $($m.PowerShellVersion)"
    }
    $exports = @($m.ExportedFunctions.Keys)
    $exportsEsperadas = @('icp', 'Get-AiUsage')
    if ((($exports | Sort-Object) -join ',') -ne (($exportsEsperadas | Sort-Object) -join ',')) {
        throw "Exportações de funções inesperadas no manifesto: $($exports -join ', ')"
    }
    $alias = @($m.ExportedAliases.Keys)
    if ((($alias | Sort-Object) -join ',') -ne 'aiu') {
        throw "Exportações de aliases inesperadas no manifesto: $($alias -join ', ')"
    }
    Write-Host "Manifest OK: $($m.Version) (PS >= $($m.PowerShellVersion)) | Exports: $($exports -join ', ') | Aliases: $($alias -join ', ')"

    # Run PSScriptAnalyzer across all rules
    $rules = @(Get-ScriptAnalyzerRule | Select-Object -ExpandProperty RuleName)
    $files = @(Get-ChildItem -Path '.' -Recurse -File -Include '*.ps1', '*.psm1', '*.psd1' | Where-Object { $_.FullName -notmatch '[\\/](Tests|\.git|\.alethe)[\\/]' })
    $findings = [System.Collections.Generic.List[object]]::new()

    foreach ($f in $files) {
        $def = Get-Content -LiteralPath $f.FullName -Raw
        foreach ($rule in $rules) {
            $res = @(Invoke-ScriptAnalyzer -ScriptDefinition $def -IncludeRule $rule)
            foreach ($item in $res) {
                $findings.Add([pscustomobject]@{
                    File     = $f.FullName
                    Line     = $item.Line
                    RuleName = $item.RuleName
                    Severity = $item.Severity
                    Message  = $item.Message
                })
            }
        }
    }

    if ($findings.Count -gt 0) {
        $findings | Format-Table -AutoSize
        throw "PSScriptAnalyzer encontrou $($findings.Count) achado(s)."
    }
    Write-Host "PSScriptAnalyzer OK: 0 achados ($($rules.Count) regras x $($files.Count) arquivos)."

    # Run Pester unit suite (clean process)
    pwsh -NoProfile -NoLogo -Command {
        $ErrorActionPreference = 'Stop'
        Import-Module Pester -RequiredVersion 6.2.0 -Force
        $cfg = New-PesterConfiguration
        $cfg.Run.Path = @('Tests')
        $cfg.Filter.ExcludeTag = @('InteractiveConsole')
        $cfg.Run.PassThru = $true
        $cfg.Output.Verbosity = 'Normal'
        $r = Invoke-Pester -Configuration $cfg
        Write-Host "Pester Result=$($r.Result) Passed=$($r.PassedCount) Failed=$($r.FailedCount) Skipped=$($r.SkippedCount)"
        if ($r.Result -ne 'Passed' -or $r.FailedCount -gt 0 -or $r.PassedCount -eq 0) {
            exit 1
        }
    }
    if ($LASTEXITCODE -ne 0) {
        throw "A suíte Pester terminou com código de saída $LASTEXITCODE."
    }
}
```

Regras da validação:

- `$ErrorActionPreference = 'Stop'` é sempre a primeira linha de cada passo. Sem ela, um erro vira aviso e a validação termina sem ter conferido nada.
- Valide com o bloco acima, não com um trecho próprio. Rodar o `PSScriptAnalyzer` em uma regra só ou chamar `Invoke-Pester` sem `New-PesterConfiguration` não reproduz o CI.
- O critério de aprovação é o do CI, com código de saída 0: `Manifest OK`, `PSScriptAnalyzer OK` com 0 achados e `Pester Result=Passed` com `Failed=0` e `Passed` maior que zero. Chamado como acima, o processo repassa a falha. Guardado em um arquivo `.ps1` e chamado com `pwsh -File`, o arquivo sai com 0 mesmo quando o portão falha: aí o que denuncia a falha é a ausência de uma dessas linhas ou a exceção impressa.
- Confira BOM e quebras de linha dos arquivos alterados antes do push, conforme a tabela em [Arquivos, codificação e quebras de linha](#arquivos-codificação-e-quebras-de-linha). No CI, o passo `Check BOM and EOL conventions` roda em todo PR.
- No PR, cole as linhas `Manifest OK`, `PSScriptAnalyzer OK` e `Pester Result=`. Relato de worker ou de subagente não é evidência: valem a saída do comando, o CI e o `git diff`.

### Checks do CI antes de declarar entrega

- Depois de cada push, confira os checks do PR no commit mais recente. Os jobs `Hygiene (secrets, links, scope)` e `Validate PowerShell Module` do workflow `AgentTools CI` precisam terminar com sucesso.
- Para mudanças que executam a validação completa, confira também o job `Validate PowerShell Module (ubuntu-latest)`, que executa manifesto, PSScriptAnalyzer e Pester no Linux, excluindo os testes `Windows` e `InteractiveConsole`.
- Com check pendente, cancelado ou vermelho, a entrega não está concluída. Relate o estado e o link da execução, corrija a causa na mesma branch e envie novo push. Não contorne o check.
- PR que só altera documentação (`*.md`, `LICENSE` ou imagens de `docs/`) pula os passos de PowerShell no CI, e `Validate PowerShell Module` fica só com a conferência de BOM e quebras de linha. Aí o portão local não é exigido, mas a conferência de BOM e quebras de linha continua valendo.
- Exceção: mudança em `Tools/icp/Contracts/`, mesmo em arquivo `.md`, faz o CI rodar a validação completa. Um PR assim precisa passar pelo portão local.
- Confira os checks depois do push e outra vez antes do relatório final.

## Convenções

### Arquitetura

- `Core/`: núcleo compartilhado (`Loader`, `Masking`, `Theme`, `Terminal`, `Process`).
- `Tools/<nome>/`: ferramentas isoladas, carregadas sob demanda (hoje, `icp`).
- `Tests/`: testes Pester.
- `AgentTools.psd1` é o manifesto e `AgentTools.psm1` é o módulo raiz.

### Arquivos, codificação e quebras de linha

| Arquivos | Codificação | Quebra de linha |
|---|---|---|
| `.ps1`, `.psm1`, `.psd1` | UTF-8 com BOM | CRLF |
| `.md` (exceto `AGENTS.md`) | UTF-8 sem BOM | CRLF |
| `AGENTS.md`, `LICENSE`, `.gitattributes`, `.gitignore`, `*.yml` | UTF-8 sem BOM | LF |

Confira BOM e quebras de linha antes e depois de editar.

### Testes

- Rode os testes sempre em `pwsh -NoProfile -NoLogo`, nunca na sessão interativa.
- Use mock de `Set-Clipboard`; nunca sobrescreva a área de transferência real.
- Grave arquivos temporários apenas em `$env:TEMP`.
- Com Pester 5 ou superior, use `Should -Invoke` e mocks sem filtro.

### Fluxo de trabalho (ponte ACP no T3 Code)

No perfil ACP do Antigravity dentro do T3 Code, as regras globais do ecossistema podem não ser injetadas na sessão. Por isso as que valem para este repositório estão registradas aqui.

- **Escopo:** `1 Issue = 1 Thread = 1 PR`, com `Closes #N`. Atualize um PR já aberto com `gh pr edit`; não feche e recrie.
- **PRs completos:** ao abrir o PR, preencha integralmente `.github/pull_request_template.md` (todas as seções, sem omitir nenhuma), envie-o com `--body-file <arquivo>` e informe sempre `--label` (no mínimo `area:*`; ex.: `gh pr create --draft --body-file <arquivo> --label <labels>`). Corpo reduzido que omita seções do template ou PR sem label não é aceito.
- **Delegação:** é autônoma dentro de Issues já autorizadas, no menor tier suficiente. Overage, decisão de arquitetura e qualquer saída do escopo pedem confirmação do operador.
- **Briefs de delegação:** liste os comandos um por chamada, com caminhos literais. Não encadeie com `;`, `&&` ou `|`, não passe caminho por variável (`$var = "..."; comando "$var\..."`) e não use `python -c`. No Windows (`pwsh`), prefira caminhos literais em comando único. Diante de bloqueio ou pedido de aprovação, não reformule o comando para contornar.
- **`AV`/`AT` (`ADR-031`):** os perfis consumer do Antigravity (`antigravity`, ou `AV`, e `antigravity_2`, ou `AT`) têm uso estritamente sequencial. Nunca rode threads, subagentes ou delegações dos dois perfis em paralelo no mesmo host; a troca entre eles é manual. Para paralelizar, use provedores distintos. Nunca leia nem reutilize tokens OAuth do Antigravity fora do runtime oficial.
- **Pós-merge:** antes de `t3_thread_organize`, ofereça ou rode a skill `session-learn`, auditando as threads filhas.

### API pública

Preserve as assinaturas públicas da `icp`: `icp { ... }` continua válido, com `$ScriptBlock` na posição 0. Parâmetros novos devem ser opcionais, nomeados e com valor padrão, e a ajuda `.PARAMETER` precisa ser atualizada.

### Autoria e rastreio

- `Author` e `Committer` dos commits feitos por agentes são a identidade neutra do papel, um GitHub App na forma `<slug>[bot]` (`ADR-033`, aceita em `ecossistema-agentes`). A conta pessoal do mantenedor (`defNickTCys`) deixa de ser essa identidade.
- Quem commita é o Lead, com o App `builder`, na Opção B do ecossistema: frente autorizada pelo operador, `git commit` só na branch de trabalho, push não destrutivo e PR aberto depois dos portões. Workers e subagentes continuam sem `git commit`, `push` ou `merge` (`ADR-004`). O merge é manual e fica com o operador. Em `.github/workflows/**`, o commit continua `[bot]`, mas o push e o PR ficam com o operador (`Workflows: No access`).
- A identidade e o token vêm só do helper `C:\Users\vieir\Documents\ecossistema-agentes\scripts\agent-identity.ps1 -Action Run -Role builder -Repository defNickTCys/AgentTools -- <comando> [args...]` (caminho canônico do script no host do operador, dentro do repositório `ecossistema-agentes`; `-Action Run` exige o comando-filho após as opções). O token de instalação vale apenas para aquele processo e é revogado ao final. Não use PAT pessoal nem `git config --global` de identidade ou token, e não execute o helper a partir de worker ou subagente.

| Papel | Identidade git | Permissões |
|---|---|---|
| Implementação e documentação | `eco-agent-builder[bot]` | Escrita em `Contents`, `Pull requests` e `Issues`; sem acesso a `Workflows` |
| Revisão e verificação | `eco-agent-reviewer[bot]` | Escrita em `Pull requests`, `Issues` e `Discussions`; leitura de `Contents` e `Checks` |
| Planejamento, orquestração e pesquisa | `eco-agent-planner[bot]` | Escrita em `Issues` e `Discussions`; leitura de `Metadata` |
| Exploração | `eco-agent-scout[bot]` | Escrita em `Issues` e `Discussions`; leitura de `Contents`, `Pull requests` e `Checks` |
| Sala de Comando e cockpit | `neonzin-command[bot]` | Escrita em `Projects`, `Issues`, `Discussions` e `Pull requests`; leitura de `Contents`, `Checks`, `Actions` e `Administration` |

- O rastreio de quem contribuiu continua nos *Git trailers* `Actor`, `Agent-Role`, `Agent-Model` e `Reviewed-By-Model`, no template de PR (`.github/pull_request_template.md`) e nos *labels* `actor:*`, `review:*` e `area:*`. As tags `vX.Y.Z` continuam sob `HUMAN_GATE`.
- Mensagens de commit em português, no formato `TASK-NNN Un: descrição`.

## Segurança

- Não grave chaves, senhas, e-mails pessoais nem caminhos de usuário local em arquivos do repositório.
- Não use `git reset --hard`, `git clean` ou `--force` sem autorização.
- Não faça push direto na `main`; use branch e PR com CI verde.
