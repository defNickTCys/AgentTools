# AgentTools - utilitários do operador. Não dependem do perfil.
# Carregado automaticamente pelo PowerShell na primeira vez que 'icp' é usado.

$script:AgentToolsRoot = $PSScriptRoot
$__psdPath = Join-Path $PSScriptRoot 'AgentTools.psd1'
$script:AgentToolsVersion = try {
    [string](Import-PowerShellDataFile -LiteralPath $__psdPath).ModuleVersion
}
catch {
    '1.1.0'
}
if ([string]::IsNullOrWhiteSpace($script:AgentToolsVersion)) { $script:AgentToolsVersion = '1.1.0' }
Remove-Variable -Name '__psdPath' -ErrorAction Ignore
$script:AgentToolsTypeNamespace = 'AgentTools.V' + ($script:AgentToolsVersion -replace '[^0-9A-Za-z]', '_')

. (Join-Path $PSScriptRoot 'Core\Loader.ps1')
Initialize-AgentToolsLoader

# Descobre as ferramentas em Tools/*/tool.psd1 (ordem alfabética) e carrega apenas os seus
# Entrypoints; os motores ficam sob demanda na 1ª chamada e os módulos Core exigidos por
# cada ferramenta são carregados automaticamente pelo loader. O psm1 é genérico: ferramenta
# nova não exige editar este arquivo.
$__tools = Initialize-AgentToolsToolRegistry
foreach ($__alias in $__tools.Aliases.Keys) {
    Set-Alias -Name $__alias -Value $__tools.Aliases[$__alias]
}
Remove-Variable -Name '__alias' -ErrorAction Ignore
Export-ModuleMember -Function $__tools.ExportedFunctions -Alias @($__tools.Aliases.Keys)
Remove-Variable -Name '__tools' -ErrorAction Ignore
