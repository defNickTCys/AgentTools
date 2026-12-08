function Get-AiUsage {
    <#
    .SYNOPSIS
    Resume as cotas de uso de IA reportadas pelo ai-usagebar em formato compacto (< 1.000 caracteres), pronto para terminal, icp e clipboard.
    .DESCRIPTION
    A ferramenta 'ai-usage' é carregada sob demanda (lazy loading) na primeira chamada. Ela executa o comando
    'ai-usagebar usage --json', descarta os blocos 'sections' (a principal causa do inchaço da saída bruta) e
    normaliza cada conta do JSON: provedor/conta (preservando contas distintas do mesmo brand, como as duas
    contas Antigravity), janela (5h/7d/mo), percentual usado/restante, tempo para reset (extraído de
    'Resets in ... · NN% elapsed · MMpts under|over|ahead' ou calculado de reset_at - fetched_at), pacing e
    créditos de reset disponíveis (rc).

    A saída é uma única string compacta, sem Write-Host, compatível com o pipeline do PowerShell e com o
    clipboard do icp: `icp { aiu }` captura o resumo inteiro sem truncamento.

    Em sessão SSH (SSH_CONNECTION preenchida), -Clip é ignorado e a saída vai apenas para o stdout/pipeline,
    alinhado ao padrão do icp. Entradas com status diferente de 'ready', erro preenchido ou stale são
    sinalizadas de forma compacta sem abortar as demais contas.

    Requer o executável 'ai-usagebar' instalado e acessível no PATH (ou um caminho informado em -Executable).
    .PARAMETER Format
    Formato da saída: 'compact' (padrão: uma linha por conta, legível no terminal), 'yaml' (YAML compacto
    válido), 'md' (tabela Markdown compacta) ou 'json' (JSON válido e compacto, ConvertTo-Json -Compress).
    Todos os formatos ficam abaixo de 1.000 caracteres para um conjunto típico de 5 contas e 15 métricas.
    .PARAMETER Clip
    Copia a saída formatada para a área de transferência com backend multiplataforma
    (Set-Clipboard no Windows; wl-copy/xclip/xsel no Linux e pbcopy no macOS com sessão
    gráfica). Ignorado em sessão SSH (SSH_CONNECTION preenchida) e em hosts headless/Linux
    sem utilitário de clipboard: a saída é entregue normalmente no stdout/pipeline.
    .PARAMETER Provider
    Filtro opcional, case-insensitive, por provedor ou conta: casa com id, brand, name, display_name ou
    short_name da entrada (busca por substring). Exemplos: 'antigravity', 'aga', 'Claude'.
    .PARAMETER Executable
    Nome ou caminho do executável ai-usagebar. Padrão: 'ai-usagebar'.
    .PARAMETER TimeoutSeconds
    Limite de tempo da coleta em segundos (padrão: 30).
    .OUTPUTS
    System.String: a string formatada no formato escolhido, sem poluição de Write-Host.
    .EXAMPLE
    aiu
    Gera o resumo compacto padrão de todas as contas reportadas pelo ai-usagebar.
    .EXAMPLE
    aiu -Format json
    Gera o resumo em JSON compacto e válido, útil para consumo por agentes e scripts.
    .EXAMPLE
    aiu -Provider antigravity
    Resume apenas as contas cujos campos de identificação contêm 'antigravity' (case-insensitive).
    .EXAMPLE
    aiu -Clip
    Gera o resumo compacto e copia para a área de transferência (a menos que a sessão seja SSH).
    .EXAMPLE
    icp { aiu }
    Usa o resumo dentro de um bloco icp: o relatório captura a string compacta inteira, sem truncamento.
    .NOTES
    Contrato de entrada: JSON vindo de 'ai-usagebar usage --json' (schema_version 1). Os blocos 'sections'
    são ignorados por design. Documentação completa em Tools/ai-usage/README.md.
    #>
    [CmdletBinding()]
    param(
        [ValidateSet('compact', 'yaml', 'md', 'json')]
        [string]$Format = 'compact',
        [switch]$Clip,
        [string]$Provider = '',
        [string]$Executable = 'ai-usagebar',
        [ValidateRange(1, 3600)][int]$TimeoutSeconds = 30
    )
    try {
        Import-AgentToolsTool -Name 'ai-usage'
    }
    catch {
        Write-Error -Message "ai-usage: falha ao carregar a ferramenta 'ai-usage': $($_.Exception.Message)" -ErrorId 'AiUsageLoadFailure'
        return
    }
    $paramsAiUsage = @{
        Format     = $Format
        Clip       = [bool]$Clip
        Provider   = $Provider
        Executable = $Executable
        TimeoutSeconds = $TimeoutSeconds
    }
    Invoke-AiUsageEngine @paramsAiUsage
}
