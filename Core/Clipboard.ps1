function Resolve-AgentToolsClipboardBackend {
    # Resolve o backend de área de transferência disponível nesta plataforma/sessão.
    # Retorna 'setclipboard' no Windows; 'wl-copy'/'xclip'/'xsel' no Linux e 'pbcopy' no macOS
    # quando há sessão gráfica/utilitário detectável; $null em hosts headless (skip gracioso,
    # sem erro fatal). Override neutro via AGENTTOOLS_CLIPBOARD (none|windows|wl-copy|xclip|xsel|pbcopy).
    $override = if ($env:AGENTTOOLS_CLIPBOARD) { $env:AGENTTOOLS_CLIPBOARD.Trim().ToLowerInvariant() } else { '' }
    switch ($override) {
        'none' { return $null }
        { $_ -eq 'setclipboard' -or $_ -eq 'windows' } { return 'setclipboard' }
        { $_ -eq 'wl-copy' -or $_ -eq 'xclip' -or $_ -eq 'xsel' -or $_ -eq 'pbcopy' } { return $_ }
        default { }
    }
    if ($IsWindows) { return 'setclipboard' }
    if ($IsMacOS) { return 'pbcopy' }
    # Linux: o Set-Clipboard do PowerShell 7 lança PlatformNotSupportedException e utilitários
    # de clipboard só funcionam com sessão gráfica (Wayland ou X11) detectável no ambiente.
    if (-not [string]::IsNullOrEmpty($env:WAYLAND_DISPLAY) -and
        (Get-Command 'wl-copy' -CommandType Application -ErrorAction Ignore)) { return 'wl-copy' }
    if (-not [string]::IsNullOrEmpty($env:DISPLAY)) {
        if (Get-Command 'xclip' -CommandType Application -ErrorAction Ignore) { return 'xclip' }
        if (Get-Command 'xsel' -CommandType Application -ErrorAction Ignore) { return 'xsel' }
    }
    return $null
}

function Set-AgentToolsClipboard {
    # Copia Value para a área de transferência pelo backend disponível nesta plataforma.
    # Retorna $true em sucesso e $false quando não há backend (skip gracioso em hosts
    # headless/Linux sem wl-copy/xclip/xsel), quando o utilitário nativo não executa ou
    # quando a escrita falha; no backend 'setclipboard' (Windows) a exceção do cmdlet
    # propaga para o chamador (diagnóstico real preservado).
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Copia o texto solicitado explicitamente pelo chamador para a área de transferência.')]
    param([Parameter(Mandatory)][string]$Value)

    $backend = Resolve-AgentToolsClipboardBackend
    if ([string]::IsNullOrEmpty($backend)) { return $false }

    if ($backend -eq 'setclipboard') {
        Set-Clipboard -Value $Value -ErrorAction Stop
        return $true
    }

    # Utilitários nativos (wl-copy/xclip/xsel/pbcopy): resolve o caminho absoluto via Get-Command
    # (o override AGENTTOOLS_CLIPBOARD pode forçar um nome que não está no PATH) e leem o
    # conteúdo pela entrada padrão.
    $resolvido = Get-Command -Name $backend -CommandType Application -ErrorAction Ignore | Select-Object -First 1
    if (-not $resolvido -or [string]::IsNullOrEmpty($resolvido.Source)) { return $false }

    # wl-copy/xclip/xsel/pbcopy leem o conteúdo pela entrada padrão.
    $argumentos = switch ($backend) {
        'xclip' { @('-selection', 'clipboard') }
        'xsel' { @('--clipboard', '--input') }
        default { @() }
    }
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $resolvido.Source
    foreach ($arg in $argumentos) { [void]$psi.ArgumentList.Add($arg) }
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $proc = $null
    try { $proc = [System.Diagnostics.Process]::Start($psi) }
    catch { return $false }
    if ($null -eq $proc) { return $false }
    try {
        # Drena o stderr de forma assíncrona: sem isso, um utilitário que escreve muita
        # saída de erro pode encher o pipe e bloquear enquanto aguardamos o stdin (deadlock).
        $proc.BeginErrorReadLine()
        $proc.BeginOutputReadLine()
        $relogio = [Diagnostics.Stopwatch]::StartNew()
        try {
            $stdin = $proc.StandardInput
            $stdin.AutoFlush = $true
            $escrita = $stdin.WriteAsync($Value)
            if (-not $escrita.Wait(5000)) {
                try { $proc.Kill($true) } catch { $null = $_ }
                return $false
            }
            $stdin.Close()
        }
        catch {
            # Falha na escrita (processo saiu antes, pipe quebrado): encerra e falha graciosamente.
            try { $proc.Kill($true) } catch { $null = $_ }
            return $false
        }
        $restante = [Math]::Max(0, 5000 - [int]$relogio.ElapsedMilliseconds)
        if (-not $proc.WaitForExit($restante)) {
            try { $proc.Kill($true) } catch { $null = $_ }
            return $false
        }
        return ($proc.ExitCode -eq 0)
    }
    finally {
        try { $proc.CancelErrorRead() } catch { $null = $_ }
        try { $proc.CancelOutputRead() } catch { $null = $_ }
        $proc.Dispose()
    }
}
