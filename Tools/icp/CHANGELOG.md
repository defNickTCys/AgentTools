# Changelog do módulo `icp`

Todas as mudanças relevantes da ferramenta `icp` (`Tools/icp/`) ficam registradas aqui, de forma independente do `CHANGELOG.md` raiz do `AgentTools`.

## Não publicado

### Adicionado
- Portabilidade multiplataforma (Windows/Linux/macOS): o monitoramento de processos filhos Win32 (`ProcessTree`/`IcpStatusBar`) agora só compila no Windows (`$IsWindows`); em Linux/macOS o icp segue funcionando sem status bar e sem encerramento de filhos, com `Import-Module` intacto e relatórios preservados.
- Entrega de relatório no clipboard via backend multiplataforma (`Core/Clipboard.ps1`): `Set-Clipboard` no Windows, `wl-copy`/`xclip`/`xsel` no Linux (sessão Wayland/X11 detectada) e `pbcopy` no macOS. Em hosts headless sem backend, a entrega avisa na tela e segue sem erro fatal; override manual via `AGENTTOOLS_CLIPBOARD` (`none|windows|wl-copy|xclip|xsel|pbcopy`).
- `-CommandTimeoutSeconds` fora do Windows: como o rastreamento de filhos Win32 não compila em Linux/macOS, o icp avisa explicitamente na tela (antes de executar) que o limite será ignorado, em vez de falhar em silêncio; documentado na ajuda do parâmetro.

### Corrigido
- `icp -Help -Demo` fora do Windows: sem a barra de status compilada (Linux/macOS), a demonstração cai para a saída estática em vez de tentar invocar `BuildFrame` num tipo ausente.
- `icp -Help`/`-Demo` fora do Windows também se beneficiam do caminho de `IcpStatusBar.cs` com separadores portáveis (`Tools/icp/Native`).
- Bloqueio de symlink em `Test-AgentToolsRelativeChildPath` (Linux/macOS): em Unix o `GetAttributes` segue o link, então cada segmento é agora verificado também por `LinkTarget`; symlink apontando para fora da pasta da ferramenta é rejeitado como junção/reparse point no Windows.
- Detecção de administrador no relatório (`<ambiente> admin:`) sem `WindowsIdentity` fora do Windows (que lança `PlatformNotSupportedException`): usa `id -u` (root = admin), preservando `$LASTEXITCODE`.
- Pasta de logs padrão construída com `Join-Path` aninhado: `'AgentTools\icp-logs'` com `\` literal viraria um único nome de pasta em Linux/macOS.
- Entrega de relatório preserva o diagnóstico real do erro no Windows (mensagem do `Set-Clipboard`) e avisa quando o backend nativo está indisponível ou falha.

### Refatoração
- Decompõe `Tools/icp/Features/Report.ps1` por responsabilidade em três arquivos dedicados dentro de `Tools/icp/Features/Report/`:
  - `ReportModel.ps1`: modelo intermediário `versao="2"`, coleta de ambiente, sanitização de tags/atributos e resumos.
  - `ReportLimits.ps1`: tetos de captura em memória e gravação em disco, deduplicação/corte de saída e truncamento estruturado sob `-MaxFileChars`.
  - `ReportDelivery.ps1`: entrega em `clipboard`, `-OutFile`, `-Stdout`, gravação exclusiva em `icp-logs` e retenção de 7 dias (incluindo `Complete-IcpReportDelivery`, antes em `Engine/Engine.ps1`).
- Extrai o código C# inline de `Tools/icp/Features/StatusBar.ps1` para o arquivo dedicado `Tools/icp/Native/IcpStatusBar.cs`, mantendo o namespace versionado por versão do módulo e a ligação via *delegates* com o `ProcessTree`.
- Mantém 100% de compatibilidade nos 5 formatos públicos (`xml`, `json`, `markdown`, `yaml`, `toml`), em todos os destinos de entrega e no contrato [REPORT_CONTRACT.md](Contracts/REPORT_CONTRACT.md) `versao="2"`.

### Documentação
- Cria `Tools/icp/CHANGELOG.md` próprio do módulo e atualiza [README.md](README.md) com o mapa atualizado de `Tools/icp/`.

## 1.1.0

### Adicionado
- Rótulos descritivos por comando via comentários `#* <descrição>` antes da instrução (e suporte opcional a `#` simples com `AGENTTOOLS_ICP_COMMENT_LABELS=1`), exibidos na barra de status, no prompt `-Step` e no campo `rotulo` de todos os formatos.
- Diretiva `#* keep-output`, modo `-CompactLive` e orçamento prioritário para resumo XML na área de transferência.
- Entrega de relatório XML v2 completo no stdout/pipeline com `-Stdout` (ativado automaticamente em sessões SSH via `SSH_CONNECTION` sem `-OutFile`).
- Novos formatadores `-Format yaml` (`YAML 1.2` com blocos escalares `|2-`) e `-Format toml` (`TOML 1.0`), além de retenção `.yaml`/`.toml` em `icp-logs`.
- Suporte à variável de ambiente `AGENTTOOLS_ICP_FORMAT` (`-Format` > `AGENTTOOLS_ICP_FORMAT` > `xml`).
- Modo interativo direto via `-Interactive`, `#* interactive` ou `:interactive` no compositor.

### Corrigido
- Entrega garantida de relatório parcial em interrupção por `Ctrl+C` (`status="INTERROMPIDO"`), com encerramento de processos filhos reportados em `filho` e registro dos comandos restantes como `NAO_EXECUTADO`.
- Preservação do código de saída (`$global:LASTEXITCODE`) na sondagem Git do ambiente.
- Detecção antecipada de processos filhos ativos na barra de status.

## 1.0.0

- Publicação do módulo `icp` no `AgentTools` com contrato `versao="2"`, alinhamento de `icp -Help` e cobertura de regressão.

## 0.9.5

- Isolamento do motor em `Tools/icp/` com carregamento sob demanda via `tool.psd1` e contrato de relatório `versao="2"` (`xml`, `json`, `markdown`).
