@{
    Name              = 'ai-usage'
    Version           = '1.1.0'
    Entrypoint        = 'ai-usage.ps1'
    ExportedFunctions = @('Get-AiUsage')
    Aliases           = @{ 'aiu' = 'Get-AiUsage' }
    RequiresCore      = @('Loader', 'Masking', 'Clipboard')
    Files             = @(
        'Engine\Parser.ps1'
        'Features\Formatter.ps1'
        'Engine\Engine.ps1'
    )
    NativeBinaries    = @{}
}
