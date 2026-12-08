# Changelog — ai-usage

## Não lançado

- Portabilidade multiplataforma (Windows/Linux/macOS): `-Clip` usa backend multiplataforma (`Set-Clipboard` no Windows; `wl-copy`/`xclip`/`xsel` no Linux e `pbcopy` no macOS com sessão gráfica) e faz *skip* gracioso, sem erro fatal, em hosts headless/Linux sem utilitário de clipboard. Override manual via `AGENTTOOLS_CLIPBOARD`.
- Correção do erro silencioso em `Resolve-AiUsageBarCommand`: `Get-Command`/`Get-Item` internos usam `-ErrorAction Ignore`, eliminando o `+1 erro silencioso` em `$global:Error` detectado pelo `icp { aiu }` (com teste de regressão que compara `$Error` antes/depois do fallback).
- Limite configurável para coleta e descoberta da instalação local no Windows.
- Correção de escalares YAML ambíguos, pacing ahead e erros numéricos sanitizados.
