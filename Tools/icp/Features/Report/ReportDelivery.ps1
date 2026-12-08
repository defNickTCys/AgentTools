# Entrega de relatórios v2 do icp: pasta icp-logs (criação exclusiva e retenção), -OutFile, stdout e clipboard.

function Get-IcpLogDirectory {
    # Retorna o caminho da pasta de logs do icp sem criá-la.
    if ($env:AGENTTOOLS_ICP_LOGDIR) { return $env:AGENTTOOLS_ICP_LOGDIR }
    $tmp = if ($env:TEMP) { $env:TEMP } else { [System.IO.Path]::GetTempPath() }
    # Join-Path aninhado: 'AgentTools\icp-logs' com '\' literal viraria um único nome de pasta em Linux/macOS.
    return (Join-Path (Join-Path $tmp 'AgentTools') 'icp-logs')
}

function Clear-IcpOldLog {
    # Remove apenas relatórios antigos (icp-*.txt|json|md|yaml|toml) com mais de Days dias em Directory.
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Limpeza automática de retenção em pasta temporária de logs do icp.')]
    param([string]$Directory, [int]$Days = 7)
    if ([string]::IsNullOrWhiteSpace($Directory) -or -not (Test-Path -LiteralPath $Directory -PathType Container)) { return }
    try {
        $corte = (Get-Date).AddDays(-$Days)
        Get-ChildItem -LiteralPath $Directory -File -ErrorAction Ignore |
            Where-Object { $_.Name -match '(?i)^icp-.+\.(txt|json|md|yaml|toml)$' -and $_.LastWriteTime -lt $corte } |
            Remove-Item -Force -ErrorAction Ignore
    }
    catch { $null = $_ }
}

function Write-IcpLogFileExclusive {
    # Grava relatório em disco usando FileMode.CreateNew, repetindo apenas em colisão de arquivo existente.
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Cria arquivo de log exclusivo quando o relatório excede o limite da área de transferência.')]
    param(
        [Parameter(Mandatory)][string]$Directory,
        [Parameter(Mandatory)][string]$Content,
        [ValidateSet('xml', 'json', 'markdown', 'yaml', 'toml')][string]$Format = 'xml'
    )
    $ext = switch ($Format) {
        'json'     { '.json' }
        'markdown' { '.md' }
        'yaml'     { '.yaml' }
        'toml'     { '.toml' }
        default    { '.txt' }
    }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $base = Join-Path $Directory "icp-$stamp"
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    $bytes = $utf8NoBom.GetBytes($Content)

    for ($k = 1; $k -le 1000; $k++) {
        $candidate = if ($k -eq 1) { "$base$ext" } else { "$base-$k$ext" }
        $fs = $null
        try {
            $fs = [System.IO.File]::Open($candidate, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        }
        catch [System.IO.IOException] {
            $hr = $_.Exception.HResult
            $colidiu = ($hr -eq -2147024816) -or ($hr -eq -2147024713) -or [System.IO.File]::Exists($candidate)
            if (-not $colidiu) { throw }
            if ($k -lt 1000) { continue }

            $fallback = "$base-$([guid]::NewGuid().ToString('N').Substring(0, 8))$ext"
            $fs = [System.IO.File]::Open($fallback, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
            $candidate = $fallback
        }

        try {
            $fs.Write($bytes, 0, $bytes.Length)
        }
        catch {
            try { $fs.Dispose() } catch { $null = $_ }
            $fs = $null
            Remove-Item -LiteralPath $candidate -Force -ErrorAction Ignore
            throw
        }
        finally {
            if ($null -ne $fs) { $fs.Dispose() }
        }
        return $candidate
    }
}

function Get-IcpLogCount {
    # Conta relatórios icp-*.{txt,json,md,yaml,toml} existentes em icp-logs sem criar diretório.
    $dir = Get-IcpLogDirectory
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return 0 }
    return @(Get-ChildItem -LiteralPath $dir -File -ErrorAction Ignore | Where-Object { $_.Name -match '(?i)^icp-.+\.(txt|json|md|yaml|toml)$' }).Count
}

function Complete-IcpReportDelivery {
    # Consolida o modelo v2, entrega em -OutFile/icp-logs/stdout/clipboard e exibe o rodapé final.
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '',
        Justification = 'Emite rodapé e avisos de entrega para o operador na tela.')]
    param(
        [Parameter(Mandatory)]$Eng,
        [int]$MsTotal,
        $AmbienteInfo,
        [switch]$InterrompidoCtrlC
    )
    if ($null -eq $AmbienteInfo) { $AmbienteInfo = Get-IcpAmbienteInfo }

    $emitLine = {
        param([string]$Txt, [ConsoleColor]$Color = [ConsoleColor]::Gray, [switch]$NoColorArg)
        if ($Eng.ModoStdout) {
            # Em -Stdout a UI do operador vai para o stderr para manter o stdout apenas com o relatório v2.
            try { [Console]::Error.WriteLine($Txt) } catch { $null = $_ }
            return
        }
        if ($InterrompidoCtrlC) {
            try { [Console]::WriteLine($Txt) } catch { $null = $_ }
        }
        elseif ($NoColorArg) {
            Write-Host $Txt
        }
        else {
            Write-Host $Txt -ForegroundColor $Color
        }
    }

    $falhas = @($Eng.Res | Where-Object Status -eq 'FALHOU' | ForEach-Object N)
    $naoExec = @($Eng.Res | Where-Object Status -eq 'NAO_EXECUTADO')
    $executadosCount = @($Eng.Res | Where-Object Status -ne 'NAO_EXECUTADO').Count
    $resultado = if ($Eng.Bloqueado) { "BLOQUEADO no pré-voo (0 de $($Eng.Total) executados)" }
    elseif ($InterrompidoCtrlC -or ($falhas.Count -eq 0 -and $Eng.ParadoOperador)) { "INTERROMPIDO pelo operador ($executadosCount de $($Eng.Total) executados)" }
    elseif ($falhas.Count -eq 0) { 'OK' }
    elseif ($naoExec.Count -gt 0 -or -not $Eng.Continuar) { "FALHOU no comando $($falhas[0]) de $($Eng.Total)" }
    else { "COM FALHAS nos comandos $($falhas -join ', ') de $($Eng.Total)" }

    $algumInterativo = $Eng.ModoInterativo -or (@($Eng.Res | Where-Object { $_.Interativo }).Count -gt 0)
    $flags = Get-IcpFlagList -Explain:$Eng.Explicar -Raw:$Eng.Raw -ContinueOnError:$Eng.Continuar `
        -Step:$Eng.PassoAPassoInicial -NoMask:(-not $Eng.Mascarar) -AllowTrailingBackslash:$Eng.PermitirBarra `
        -AllowedExitCodes $Eng.AllowedExitCodes -CommandTimeoutSeconds $(if ($Eng.TemProcessTree) { $Eng.TimeoutSeg } else { 0 }) `
        -Interactive:$algumInterativo

    $model = New-IcpReportModel -VersaoIcp $script:AgentToolsVersion -Formato $Eng.Formato -Explain:$Eng.Explicar `
        -Resultado $resultado -MsTotal $MsTotal -Flags $flags -Bloqueios $Eng.Bloqueios `
        -AmbienteInfo $AmbienteInfo -Mascarar $Eng.Mascarar -Ocultos $Eng.Ocultos -Registros $Eng.Res.ToArray()

    $maxFileChars = Get-IcpMaxFileChar
    $serFull = Format-IcpReportText -Model $model -Format $Eng.Formato -MaxFileChars $(if ($Eng.ModoOut) { $maxFileChars } else { 0 })
    $texto = $serFull.Text

    $arquivo = $null
    $clip = $texto
    $outCaminho = $Eng.OutCaminho
    if ($Eng.ModoOut) {
        if ($Eng.OutVazio) {
            & $emitLine 'icp: -OutFile vazio; o relatório não foi gravado nem copiado.' ([ConsoleColor]::Yellow)
        }
        elseif ($Eng.OutErro) {
            & $emitLine "icp: não consegui gravar o relatório em '$($Eng.OutArq)' ($($Eng.OutErro)); nada foi copiado." ([ConsoleColor]::Yellow)
        }
        else {
            try { [System.IO.File]::WriteAllText($outCaminho, $texto, [System.Text.UTF8Encoding]::new($false)) }
            catch {
                & $emitLine "icp: não consegui gravar o relatório em '$($Eng.OutArq)' ($($_.Exception.Message)); nada foi copiado." ([ConsoleColor]::Yellow)
                $outCaminho = $null
            }
        }
    }
    elseif (-not $Eng.ModoStdout -and $texto.Length -gt $Eng.MaxClip) {
        try {
            $dir = Get-IcpLogDirectory
            $null = New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop
            Clear-IcpOldLog -Directory $dir -Days 7

            $serArq = Format-IcpReportText -Model $model -Format $Eng.Formato -MaxFileChars $maxFileChars
            $arquivo = Write-IcpLogFileExclusive -Directory $dir -Content $serArq.Text -Format $Eng.Formato
            $texto = $serArq.Text

            $model.arquivo = [pscustomobject]@{
                caminho       = $arquivo
                formato       = $Eng.Formato
                chars         = $serArq.CharCount
                bytes         = $serArq.ByteCount
                truncado_teto = $serArq.Truncated
            }
            $serSum = Format-IcpReportText -Model $model -Format $Eng.Formato -Summary
            $clip = $serSum.Text
            if ($Eng.Formato -eq 'xml' -and $Eng.MaxClip -ge 1000) {
                $clip = Format-IcpBudgetSummaryXml -Model $model -MaxChars $Eng.MaxClip
            }
        }
        catch {
            if ($Eng.SemClip) { & $emitLine "icp: não consegui gravar o arquivo ($_); o relatório não foi gravado nem copiado (-NoClipboard)." ([ConsoleColor]::Yellow) }
            else { & $emitLine "icp: não consegui gravar o arquivo ($_); copiando o relatório inteiro." ([ConsoleColor]::Yellow) }
            $arquivo = $null
        }
    }

    $copiou = $false
    if (-not $Eng.ModoOut -and -not $Eng.ModoStdout -and -not $Eng.SemClip) {
        # Backend multiplataforma: indisponibilidade (headless/Linux sem utilitário) avisa sem
        # erro fatal; no backend Windows a exceção do Set-Clipboard propaga e o diagnóstico
        # real é preservado na mensagem ao operador.
        try {
            if (Set-AgentToolsClipboard -Value $clip) { $copiou = $true }
            else { & $emitLine 'icp: não consegui copiar para a área de transferência (indisponível neste ambiente).' ([ConsoleColor]::Yellow) }
        }
        catch { & $emitLine "icp: não consegui copiar para a área de transferência: $_" ([ConsoleColor]::Yellow) }
    }

    if ($Eng.ModoStdout) {
        # Entrega do relatório v2 completo no stdout/pipeline: sem clipboard, sem icp-logs e
        # sem resumo/reduções por limite do clipboard. Em Ctrl+C o pipeline pode ser descartado
        # durante o desenrolar, então o relatório sai direto no stdout real.
        if ($InterrompidoCtrlC) {
            try { [Console]::Out.WriteLine($texto) } catch { $null = $_ }
        }
        else {
            $texto
        }
    }

    $modoRel = if ($Eng.Explicar) { 'completo/-Explain' } else { 'compacto' }
    if ($Eng.Formato -ne 'xml') { $modoRel += " · $($Eng.Formato)" }
    $durTotal = Format-AgentToolsDuration -Ms $MsTotal
    if ($Eng.Interativo) {
        $corResT = if ($resultado -eq 'OK') { 'Oliva' } elseif (($InterrompidoCtrlC -or $Eng.ParadoOperador) -and $falhas.Count -eq 0) { 'Ambar' } else { 'Terracota' }
        $icRes = if ($resultado -eq 'OK') { '✓' } elseif (($InterrompidoCtrlC -or $Eng.ParadoOperador) -and $falhas.Count -eq 0) { '■' } else { '✗' }
        & $emitLine "$(Format-AgentToolsColor '╰─' 'Petroleo') $(Format-AgentToolsColor "$icRes Resultado: $resultado" $corResT -Negrito) $(Format-AgentToolsColor "($durTotal · $modoRel)" 'Neutro')" -NoColorArg
        if ($Eng.ModoOut) {
            if ($outCaminho) { & $emitLine (Format-AgentToolsColor "--- Relatório ($($texto.Length) caracteres) gravado em: $outCaminho" 'Ambar') -NoColorArg }
        }
        elseif ($arquivo) {
            & $emitLine (Format-AgentToolsColor "--- Relatório ($($texto.Length) caracteres) gravado em: $arquivo" 'Ambar') -NoColorArg
            if ($Eng.SemClip) { & $emitLine (Format-AgentToolsColor '--- Área de transferência: não usada (-NoClipboard).' 'Neutro') -NoColorArg }
            else { & $emitLine (Format-AgentToolsColor "--- Área de transferência: resumo de $($clip.Length) caracteres com o caminho. Anexe o arquivo." 'Ambar') -NoColorArg }
        }
        elseif ($Eng.ModoStdout) {
            & $emitLine (Format-AgentToolsColor "--- Relatório v2 completo ($($texto.Length) caracteres) entregue no stdout/pipeline." 'Ambar') -NoColorArg
        }
        elseif ($Eng.SemClip) { & $emitLine (Format-AgentToolsColor '--- Área de transferência: não usada (-NoClipboard).' 'Neutro') -NoColorArg }
        elseif ($copiou) { & $emitLine (Format-AgentToolsColor "--- Relatório copiado para a área de transferência ($($clip.Length) caracteres)." 'Oliva') -NoColorArg }
        if ($naoExec.Count -gt 0) {
            & $emitLine (Format-AgentToolsColor "--- Comandos não executados: $($naoExec.Count)" 'Neutro') -NoColorArg
        }
        if ($Eng.Ocultos -gt 0) {
            & $emitLine (Format-AgentToolsColor "--- Segredos ocultados no relatório: $($Eng.Ocultos) (a tela mostra o original)" 'Ambar') -NoColorArg
        }
    }
    else {
        $corRes = if ($resultado -eq 'OK') { 'Green' } elseif (($InterrompidoCtrlC -or $Eng.ParadoOperador) -and $falhas.Count -eq 0) { 'Yellow' } else { 'Red' }
        $sep = ('─' * [Math]::Min(60, $Eng.LarguraTela))
        if ($InterrompidoCtrlC) {
            try {
                if ($Eng.ModoStdout) { [Console]::Error.WriteLine($sep) }
                else { [Console]::WriteLine($sep) }
                if ($Eng.ModoStdout) { [Console]::Error.WriteLine("--- Resultado: $resultado ($durTotal · $modoRel)") }
                else { [Console]::WriteLine("--- Resultado: $resultado ($durTotal · $modoRel)") }
            }
            catch { $null = $_ }
        }
        else {
            Write-Host $sep -ForegroundColor DarkGray
            Write-Host "--- Resultado: $resultado" -ForegroundColor $corRes -NoNewline
            Write-Host " ($durTotal · $modoRel)" -ForegroundColor DarkGray
        }
        if ($Eng.ModoOut) {
            if ($outCaminho) { & $emitLine "--- Relatório ($($texto.Length) caracteres) gravado em: $outCaminho" ([ConsoleColor]::Yellow) }
        }
        elseif ($arquivo) {
            & $emitLine "--- Relatório ($($texto.Length) caracteres) gravado em: $arquivo" ([ConsoleColor]::Yellow)
            if ($Eng.SemClip) { & $emitLine '--- Área de transferência: não usada (-NoClipboard).' ([ConsoleColor]::Yellow) }
            else { & $emitLine "--- Área de transferência: resumo de $($clip.Length) caracteres com o caminho. Anexe o arquivo." ([ConsoleColor]::Yellow) }
        }
        elseif ($Eng.ModoStdout) {
            & $emitLine "--- Relatório v2 completo ($($texto.Length) caracteres) entregue no stdout/pipeline." ([ConsoleColor]::Yellow)
        }
        elseif ($Eng.SemClip) { & $emitLine '--- Área de transferência: não usada (-NoClipboard).' -NoColorArg }
        elseif ($copiou) { & $emitLine "--- Relatório copiado para a área de transferência ($($clip.Length) caracteres)." ([ConsoleColor]::Green) }
        & $emitLine "--- Comandos não executados: $($naoExec.Count)" -NoColorArg
        if ($Eng.Ocultos -gt 0) { & $emitLine "--- Segredos ocultados no relatório: $($Eng.Ocultos) (a tela mostra o original)" ([ConsoleColor]::Yellow) }
    }
}
