## Resumo e Escopo

Descreva em poucas linhas o que muda e por quê. Liste o que fica fora do escopo.

## Autoria e Rastreio

| Papel (Operador / Orquestrador / Subagente) | Modelo / Conexão | Escopo da contribuição |
|---|---|---|
| Operador | | |
| Orquestrador | | |
| Subagente | | |

> `Author` e `Committer` dos commits feitos por agentes são a identidade neutra do papel (`ADR-033`): um GitHub App na forma `<slug>[bot]` — para implementação e documentação, `eco-agent-builder[bot]`. A conta pessoal do mantenedor (`defNickTCys`) deixa de ser essa identidade. O rastreio de quem fez o quê fica nos *Git trailers* `Actor`, `Agent-Role`, `Agent-Model` e `Reviewed-By-Model`, e nos *labels* `actor:*`, `review:*` e `area:*` deste PR.

> Mudanças em `.github/workflows/**` mantêm o commit `[bot]`, mas o push e o PR ficam com o operador: o App `builder` não tem acesso a `Workflows` (`Workflows: No access`).

## Verificações Executadas

- [ ] `Test-ModuleManifest .\AgentTools.psd1`
- [ ] `Invoke-Pester -Path .\Tests` (em `pwsh -NoProfile -NoLogo`)
- [ ] `Invoke-ScriptAnalyzer` em todas as regras, sem achados
- [ ] Conferência de BOM e EOL dos arquivos alterados
- [ ] CI verde na matriz Windows + Linux (PR só de documentação, exceto `Tools/icp/Contracts/**`: `validate-linux` fica *skipped* e `validate` executa só a conferência de BOM e EOL, em `ubuntu-latest`)

Cole abaixo as contagens e saídas objetivas. Registre o que não foi executado.

## Riscos, Decisões e Pendências

- Riscos:
- Decisões:
- Pendências:
