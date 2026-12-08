function Get-IcpStatusBarType {
    # Retorna o tipo .NET versionado IcpStatusBar carregado para a versão atual do módulo.
    $ns = if ($script:AgentToolsTypeNamespace) { $script:AgentToolsTypeNamespace } else { 'AgentTools.V1_1_0' }
    return ("$ns.IcpStatusBar" -as [type])
}

function Get-IcpStatusBarPalette {
    # Extrai as 7 cores ordenadas para AgentTools.IcpStatusBar a partir do tema ativo (Core/Theme).
    $t = Get-AgentToolsTheme
    return [string[]]@($t.Petroleo, $t.PetroleoClaro, $t.Pedra, $t.Creme, $t.Ambar, $t.Laranja, $t.Terracota)
}

function Get-IcpStatusBarSourcePath {
    # Resolve o caminho do arquivo .cs dedicado da barra de status dentro de Tools/icp/Native/.
    # Join-Path aninhado e caminho relativo com '/': barras invertidas literais virariam um
    # único nome de segmento em Linux/macOS.
    $toolRoot = if ($script:AgentToolsRoot) {
        Join-Path (Join-Path $script:AgentToolsRoot 'Tools') 'icp'
    }
    elseif ($PSScriptRoot) {
        Split-Path -Parent $PSScriptRoot
    }
    else {
        return $null
    }
    if (Get-Command Test-AgentToolsRelativeChildPath -ErrorAction Ignore) {
        return (Test-AgentToolsRelativeChildPath -BaseDir $toolRoot -RelativePath 'Native/IcpStatusBar.cs')
    }
    return (Join-Path (Join-Path $toolRoot 'Native') 'IcpStatusBar.cs')
}

function Initialize-IcpStatusBar {
    # Compila helper C# versionado a partir de Native/IcpStatusBar.cs, ligado via delegates ao ProcessTree.
    if (-not (Initialize-AgentToolsProcessTree)) { return $false }
    $ns = if ($script:AgentToolsTypeNamespace) { $script:AgentToolsTypeNamespace } else { 'AgentTools.V1_1_0' }
    if ($null -eq (Get-IcpStatusBarType)) {
        try {
            $csPath = Get-IcpStatusBarSourcePath
            if (-not $csPath -or -not (Test-Path -LiteralPath $csPath -PathType Leaf)) { return $false }
            $rawSrc = [System.IO.File]::ReadAllText($csPath, [System.Text.Encoding]::UTF8)
            $src = [regex]::Replace($rawSrc, '(?m)^\s*namespace\s+[A-Za-z0-9_.]+\s*\{', "namespace $ns {", 1)
            Add-Type -TypeDefinition $src -ErrorAction Stop
        }
        catch {
            return $false
        }
    }
    try {
        $ptType = Get-AgentToolsProcessTreeType
        $sbType = Get-IcpStatusBarType
        if ($null -eq $ptType -or $null -eq $sbType) { return $false }
        $dictLong = [System.Collections.Generic.Dictionary[int, long]]
        if ($null -eq $sbType::DescendantsProvider) {
            $sbType::DescendantsProvider = [Delegate]::CreateDelegate(
                [Func[int, System.Collections.Generic.Dictionary[int, string]]],
                $ptType.GetMethod('GetDescendantsMap', [type[]]@([int]))
            )
        }
        if ($null -eq $sbType::CaptureBaselineProvider) {
            $sbType::CaptureBaselineProvider = [Delegate]::CreateDelegate(
                [Func[int, System.Collections.Generic.Dictionary[int, long]]],
                $ptType.GetMethod('CaptureBaseline', [type[]]@([int]))
            )
        }
        if ($null -eq $sbType::NewChildrenProvider) {
            $sbType::NewChildrenProvider = [Delegate]::CreateDelegate(
                [Func[int, System.Collections.Generic.Dictionary[int, long], string[]]],
                $ptType.GetMethod('GetNewChildren', [type[]]@([int], $dictLong))
            )
        }
        if ($null -eq $sbType::KillNewChildrenProvider) {
            $sbType::KillNewChildrenProvider = [Delegate]::CreateDelegate(
                [Func[int, System.Collections.Generic.Dictionary[int, long], string[]]],
                $ptType.GetMethod('KillNewChildren', [type[]]@([int], $dictLong))
            )
        }
        return $true
    }
    catch {
        return $false
    }
}

function Measure-IcpLinhasBloco {
    # Calcula quantas linhas visuais o bloco invocado ocupou na tela e se cabe para recolher.
    param(
        [string]$InvocationLine,
        [string]$ScriptBlockText,
        [int]$WindowWidth = 120,
        [int]$WindowHeight = 30,
        [int]$PromptWidth = 0
    )
    $w = if ($WindowWidth -lt 20) { 20 } else { $WindowWidth }
    $sbTexto = if ($null -eq $ScriptBlockText) { '' } else { $ScriptBlockText }
    $sbLinhas = @($sbTexto -split '\r?\n')
    $invTexto = if ($null -eq $InvocationLine) { '' } else { $InvocationLine.TrimEnd() }
    $visuais = [System.Collections.Generic.List[string]]::new()
    if ($sbLinhas.Count -le 1) {
        $primeira = if ($invTexto) { $invTexto } else { $sbTexto.TrimEnd() }
        if ($primeira) { $visuais.Add($primeira) }
    }
    else {
        $primeira = if ($invTexto) { $invTexto } else { $sbLinhas[0] }
        $visuais.Add($primeira)
        for ($i = 1; $i -lt $sbLinhas.Count; $i++) {
            $visuais.Add($sbLinhas[$i])
        }
    }
    $total = 0
    for ($i = 0; $i -lt $visuais.Count; $i++) {
        $extra = if ($i -eq 0 -and $PromptWidth -gt 0) { $PromptWidth } else { 0 }
        $len = $extra + $visuais[$i].Length
        $total += [Math]::Max(1, [int][Math]::Ceiling($len / [double]$w))
    }
    $cabe = ($total -gt 0) -and ($WindowHeight -ge 4) -and ($total -lt ($WindowHeight - 2))
    return [pscustomobject]@{
        Linhas   = $total
        Cabe     = $cabe
        Recolher = if ($cabe) { $total } else { 0 }
    }
}

function Show-IcpDemo {
    # Simulação visual (~4s) dos estados da barra sem rodar comandos reais e sem tocar o clipboard.
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '',
        Justification = 'Exibe simulação visual no terminal sem alterar área de transferência.')]
    param()
    $temBar = Initialize-IcpStatusBar
    $barType = if ($temBar) { Get-IcpStatusBarType } else { $null }
    $interativo = Test-AgentToolsInteractive
    if (-not $interativo) {
        Write-Host 'AgentTools icp -Demo (modo não interativo: saída estática)'
        if ($null -ne $barType) {
            $n1 = $barType::FormatPlainLine(1, 3, 'nativo: git.exe', 'git status --short', 1.4, 0.2, 4, 0, 0, 0, @(), $false, 0, 100)
            $n2 = $barType::FormatPlainLine(2, 3, 'nativo: pwsh.exe', 'Invoke-Build -Target Test', 9.2, 9.2, 0, 0, 1, 0, @('pwsh.exe'), $false, 0, 100)
            Write-Host "[Normal] $n1"
            Write-Host "[Alerta 8s] $n2"
        }
        else {
            Write-Host '[Normal] ╺──── [1/3] 1.4s · nativo: git.exe · git status --short'
            Write-Host '[Alerta 8s] ━╺─── [2/3] 9.2s · ⚠ sem saída há 9s · silencioso: 1 · Invoke-Build'
        }
        Write-Host '[Conclusão] ╰─ ✓ Resultado: OK (10.6s · compacto)'
        return
    }
    # Fora do Windows (Linux/macOS) a barra de status não compila: a demonstração animada
    # não tem BuildFrame/FormatPlainLine e cai para a saída estática em vez de falhar.
    if ($null -eq $barType) {
        Write-Host 'AgentTools icp -Demo (modo estático: barra de status indisponível nesta plataforma)'
        Write-Host '[Normal] ╺──── [1/3] 1.4s · nativo: git.exe · git status --short'
        Write-Host '[Alerta 8s] ━╺─── [2/3] 9.2s · ⚠ sem saída há 9s · silencioso: 1 · Invoke-Build'
        Write-Host '[Conclusão] ╰─ ✓ Resultado: OK (10.6s · compacto)'
        return
    }

    $noColor = -not [string]::IsNullOrEmpty($env:NO_COLOR)
    $pal = Get-IcpStatusBarPalette
    $w = try { [Console]::WindowWidth } catch { 120 }
    if ($w -lt 40) { $w = 120 }
    Write-Host ''
    Write-Host "$(Format-AgentToolsColor '╭─' 'Petroleo') $(Format-AgentToolsColor 'icp' 'Ambar' -Negrito) $(Format-AgentToolsColor '· demonstração animada (sem comandos reais · sem clipboard)' 'Neutro')"
    Write-Host "$(Format-AgentToolsColor '│ ' 'Pedra')$(Format-AgentToolsColor '[1/3]' 'Neutro') $(Format-AgentToolsColor '✓ OK' 'Oliva' -Negrito) $(Format-IcpComandoColorido -Texto 'git status --short') $(Format-AgentToolsColor '(142 ms)' 'Pedra')"

    try {
        $frame = 0
        for ($i = 0; $i -lt 15; $i++) {
            $sec = 0.2 + ($i * 0.09)
            $seq = $barType::BuildFrame($frame, 2, 3, 'nativo: dotnet.exe', 'dotnet build --no-restore',
                $sec, 0.2, 6, 0, 0, 0, @(), $false, 0, $w, $noColor, ($frame -eq 0), '│ ', $pal)
            [Console]::Write($seq)
            $frame++
            Start-Sleep -Milliseconds 90
        }
        for ($i = 0; $i -lt 17; $i++) {
            $sec = 8.2 + ($i * 0.1)
            $seq = $barType::BuildFrame($frame, 2, 3, 'nativo: dotnet.exe', 'dotnet test --no-build',
                $sec, $sec, 0, 0, 1, 0, @('dotnet.exe'), $false, 0, $w, $noColor, $false, '│ ', $pal)
            [Console]::Write($seq)
            $frame++
            Start-Sleep -Milliseconds 90
        }
        [Console]::Write($barType::BuildClearSequence())
        Write-Host "$(Format-AgentToolsColor '│ ' 'Pedra')$(Format-AgentToolsColor '[2/3]' 'Neutro') $(Format-AgentToolsColor '✓ OK' 'Oliva' -Negrito) $(Format-IcpComandoColorido -Texto 'dotnet test --no-build') $(Format-AgentToolsColor '(9.9s)' 'Pedra')"
        Write-Host "$(Format-AgentToolsColor '│ ' 'Pedra')  $(Format-AgentToolsColor '[SILENCIOSO] +1 erro(s) silencioso(s) registrado(s) em $global:Error' 'Laranja')"

        for ($i = 0; $i -lt 11; $i++) {
            $sec = 0.1 + ($i * 0.09)
            $seq = $barType::BuildFrame($frame, 3, 3, 'interno: Invoke-Pester', 'Invoke-Pester -Path Tests',
                $sec, 0.1, 12, 0, 0, 0, @(), $false, 0, $w, $noColor, $true, '│ ', $pal)
            [Console]::Write($seq)
            $frame++
            Start-Sleep -Milliseconds 90
        }
        [Console]::Write($barType::BuildClearSequence())
        Write-Host "$(Format-AgentToolsColor '│ ' 'Pedra')$(Format-AgentToolsColor '[3/3]' 'Neutro') $(Format-AgentToolsColor '✓ OK' 'Oliva' -Negrito) $(Format-IcpComandoColorido -Texto 'Invoke-Pester -Path Tests') $(Format-AgentToolsColor '(1.0s)' 'Pedra')"
    }
    finally {
        if ($null -ne $barType) {
            try { [Console]::Write($barType::BuildClearSequence()) } catch { $null = $_ }
        }
        else {
            try { [Console]::Write("`e[?25h") } catch { $null = $_ }
        }
    }
    Write-Host "$(Format-AgentToolsColor '╰─' 'Petroleo') $(Format-AgentToolsColor '✓ Resultado: OK' 'Oliva' -Negrito) $(Format-AgentToolsColor '(11.0s · demonstração · clipboard intacto)' 'Neutro')"
    Write-Host ''
}
