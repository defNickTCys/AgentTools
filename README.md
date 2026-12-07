<p align="center">
  <img src="docs/assets/banner-agenttools.svg" alt="AgentTools" width="880">
</p>

<p align="center">
  <img alt="PowerShell 7.2+" src="https://img.shields.io/badge/PowerShell-7.2%2B-458588?logo=powershell&logoColor=FBF1C7&labelColor=282828">
  <img alt="Windows 11" src="https://img.shields.io/badge/Windows-11-83A598?labelColor=282828">
  <img alt="Versão 1.1.0" src="https://img.shields.io/badge/vers%C3%A3o-1.1.0-FABD2F?labelColor=282828">
  <img alt="Licença MIT" src="https://img.shields.io/badge/licen%C3%A7a-MIT-B8BB26?labelColor=282828">
  <a href="https://github.com/defNickTCys/AgentTools/actions/workflows/ci.yml"><img alt="CI: Validate PowerShell Module" src="https://github.com/defNickTCys/AgentTools/actions/workflows/ci.yml/badge.svg"></a>
</p>

# AgentTools

AgentTools é um módulo para PowerShell 7.2+ no Windows 11 que reúne utilitários de terminal pensados para operadores e para agentes de IA. Cada ferramenta é isolada e carregada apenas quando é usada. Hoje o módulo exporta os comandos `icp` e `Get-AiUsage` (alias `aiu`).

## Visão do módulo

O módulo é macro: um núcleo compartilhado e ferramentas independentes.

- **`Core/`** concentra o que todas as ferramentas usam: carregamento, ocultação de segredos, temas, controle do terminal e inspeção de processos.
- **`Tools/<nome>/`** guarda cada ferramenta com manifesto, motor e contrato próprios. O código da ferramenta só entra em memória na primeira chamada que precisa dele.
- **`skills/`** traz *skills* no padrão aberto *Agent Skills*, para que agentes de IA saibam usar as ferramentas.

## Ferramentas

| Ferramenta | Comando | O que faz | Documentação |
|---|---|---|---|
| `icp` | `icp { ... }` | Executa cada comando de um bloco uma vez, em sequência e em escopo isolado, para na primeira falha e gera um relatório estruturado `versao="2"` em XML, JSON, Markdown, YAML ou TOML. | [Guia do `icp`](Tools/icp/README.md) · [Contrato do relatório](Tools/icp/Contracts/REPORT_CONTRACT.md) · [Skill para agentes](skills/icp/SKILL.md) |
| `ai-usage` | `aiu` / `Get-AiUsage` | Executa `ai-usagebar usage --json` e resume as cotas de uso de IA (janelas de reset, usado/restante, pacing e créditos) em formato compacto de menos de 1.000 caracteres, pronto para terminal, `icp` e clipboard. | [Guia do `ai-usage`](Tools/ai-usage/README.md) |

## Requisitos

- Windows 11.
- PowerShell 7.2 ou superior (`pwsh`).
- Git para clonar o repositório e Pester 5 ou superior para rodar os testes.

## Instalação rápida

Clone o repositório em uma pasta chamada `AgentTools` dentro de um diretório listado em `$env:PSModulePath`. Para listar esses diretórios, rode `$env:PSModulePath -split [IO.Path]::PathSeparator`. O exemplo abaixo usa o diretório de módulos do usuário, dentro de `Documents\PowerShell\Modules`.

```powershell
$modulos = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\Modules'
New-Item -ItemType Directory -Path $modulos -Force | Out-Null
$destino = Join-Path $modulos 'AgentTools'
git clone https://github.com/defNickTCys/AgentTools.git $destino
Import-Module AgentTools
icp -Help
```

Se você já mantém uma cópia do repositório em outro local, abra o PowerShell na raiz dessa cópia e crie uma *junction* NTFS, um vínculo de diretório que faz a cópia aparecer no caminho de módulos. O destino `Documents\PowerShell\Modules\AgentTools` precisa estar livre.

```powershell
$origem = (Get-Location).Path
$modulos = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\Modules'
New-Item -ItemType Directory -Path $modulos -Force | Out-Null
$destino = Join-Path $modulos 'AgentTools'
New-Item -ItemType Junction -Path $destino -Target $origem | Out-Null
Import-Module AgentTools
```

## Exemplo rápido

```powershell
icp { Get-Location; Get-ChildItem -Name }
icp -Format json -OutFile .\relatorio.json { Get-Location }
icp -Help -Full
aiu
aiu -Format json -Provider antigravity
```

A referência completa de parâmetros, variáveis de ambiente e exemplos está no [guia do `icp`](Tools/icp/README.md) e no [guia do `ai-usage`](Tools/ai-usage/README.md).

## Skills para agentes de IA

O repositório inclui a skill oficial do `icp` no padrão aberto *Agent Skills* em [skills/icp/SKILL.md](skills/icp/SKILL.md), alinhada ao contrato `versao="2"` e aos parâmetros da `1.1.0`.

Ela pode ser instalada com `npx skills add defNickTCys/AgentTools` ou vinculada diretamente a partir do diretório `skills/icp` do seu clone local.

## Arquitetura

- `AgentTools.psd1` declara os metadados do módulo e as exportações estáticas (`icp`, `Get-AiUsage` e o alias `aiu`). `AgentTools.psm1` carrega o `Loader`, descobre as ferramentas em `Tools/*/tool.psd1` e carrega o ponto de entrada de cada uma, exportando funções e aliases declarados nos manifestos.
- `Core/` reúne carregamento, ocultação de segredos, temas, controle do terminal e inspeção de processos.
- `Tools/<nome>/` contém as ferramentas isoladas. Os motores de `icp` e de `ai-usage` são carregados na primeira chamada que precisa deles.
- `skills/` guarda as *skills* para agentes de IA.
- `Tests/` reúne os testes Pester.

## Verificação

Na raiz do repositório, em um processo limpo iniciado com `pwsh -NoProfile -NoLogo`, execute:

```powershell
Test-ModuleManifest .\AgentTools.psd1
Import-Module Pester -MinimumVersion 5.0
Invoke-Pester -Path .\Tests
```

## Contribuição e autoria

Abra uma branch de tarefa e use o [template de pull request](.github/pull_request_template.md) para registrar escopo e verificações. Escreva mensagens de commit em português no formato `TASK-NNN Un: descrição`.

`Author` e `Committer` identificam a conta do mantenedor, `defNickTCys`, com o e-mail `noreply` do GitHub. Registre a participação de pessoas e agentes nos *Git trailers*, campos no rodapé da mensagem de commit, com `Actor`, `Agent-Role`, `Agent-Model` e `Reviewed-By-Model`. Use os rótulos `actor:*`, `review:*` e `area:*` no PR. [Guia de contribuição](AGENTS.md)

## Licença

O AgentTools é distribuído sob a [licença MIT](LICENSE).
