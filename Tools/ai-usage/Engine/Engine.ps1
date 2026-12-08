# Engine do ai-usage: resolve o ai-usagebar, executa a coleta, normaliza, formata e entrega.

function Invoke-AiUsageEngine {
    # Orquestra a coleta do ai-usagebar, a normalização e a formatação da saída compacta.
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'A única mudança de estado é o clipboard opcional solicitado explicitamente via -Clip.')]
    param(
        [ValidateSet('compact', 'yaml', 'md', 'json')]
        [string]$Format = 'compact',
        [bool]$Clip = $false,
        [string]$Provider = '',
        [string]$Executable = 'ai-usagebar',
        [int]$TimeoutSeconds = 30
    )

    # 1. Resolve o executável (nome no PATH ou caminho informado).
    $cmdPath = Resolve-AiUsageBarCommand -Executable $Executable
    if ([string]::IsNullOrEmpty($cmdPath)) {
        Write-Error -Message "ai-usage: o executável '$Executable' não foi encontrado ou sua instalação automática não é confiável. Instale o ai-usagebar ou informe o caminho completo com -Executable." -ErrorId 'AiUsageBarNotFound'
        return
    }

    # 2. Executa a coleta e trata falhas de execução, JSON inválido e quebra de contrato.
    $payload = Get-AiUsageBarPayload -CommandPath $cmdPath -TimeoutSeconds $TimeoutSeconds
    if ($payload.TimedOut) {
        Write-Error -Message "ai-usage: coleta excedeu o tempo limite de $TimeoutSeconds segundos." -ErrorId 'AiUsageBarTimeout'
        return
    }
    if ($payload.ExitCode -ne 0) {
        $detalheBruto = ([string]$payload.Stderr).Trim()
        if ([string]::IsNullOrEmpty($detalheBruto)) { $detalheBruto = ([string]$payload.Stdout).Trim() }
        $detalhe = Format-AiUsageSafeText -Text $detalheBruto -MaxLength 160
        Write-Error -Message "ai-usage: 'ai-usagebar usage --json' falhou com exit $($payload.ExitCode): $detalhe" -ErrorId 'AiUsageBarExecutionFailed'
        return
    }
    if ([string]::IsNullOrWhiteSpace($payload.Stdout)) {
        Write-Error -Message "ai-usage: 'ai-usagebar usage --json' não retornou dados no stdout." -ErrorId 'AiUsageBarInvalidJson'
        return
    }
    $dados = $null
    $chavesOk = $true
    try {
        # Valida sintaxe JSON via .NET antes do ConvertFrom-Json para não poluir -ErrorVariable do chamador.
        $jsonDoc = [System.Text.Json.JsonDocument]::Parse($payload.Stdout)
        try { $chavesOk = Test-AiUsageJsonChave -Element $jsonDoc.RootElement }
        finally { $jsonDoc.Dispose() }
        # O erro do ConvertFrom-Json repetiria as chaves em -ErrorVariable/$Error: nem chega a ser gerado.
        if ($chavesOk) { $dados = $payload.Stdout | ConvertFrom-Json -ErrorAction Stop }
    }
    catch {
        # Fail-closed: a mensagem da exceção pode conter trechos do payload; saneia antes de expor.
        $msgSegura = Format-AiUsageSafeText -Text ([string]$_.Exception.Message) -MaxLength 160
        Write-Error -Message "ai-usage: a saída do ai-usagebar não é JSON válido: $msgSegura" -ErrorId 'AiUsageBarInvalidJson'
        return
    }
    # Fora do try: com -ErrorAction Stop, o catch acima duplicaria este erro.
    if (-not $chavesOk) {
        Write-Error -Message 'ai-usage: a saída do ai-usagebar não é JSON válido: há chave vazia ou chaves que diferem só em maiúsculas/minúsculas.' -ErrorId 'AiUsageBarInvalidJson'
        return
    }
    if ($null -eq $dados -or -not ($dados -is [pscustomobject]) -or
        -not $dados.PSObject.Properties['schema_version'] -or $dados.schema_version -ne 1 -or
        -not $dados.PSObject.Properties['entries'] -or $null -eq $dados.entries) {
        Write-Error -Message "ai-usage: payload fora do contrato esperado (schema_version=1 e 'entries' obrigatório)." -ErrorId 'AiUsageBarInvalidContract'
        return
    }

    # 3. Normaliza, aplica filtro opcional de provedor/conta e formata.
    $entries = ConvertFrom-AiUsagePayload -Data $dados
    if (-not [string]::IsNullOrEmpty($Provider)) {
        $entries = @($entries | Where-Object {
            foreach ($campo in @($_.Id, $_.Brand, $_.Name, $_.DisplayName, $_.ShortName)) {
                if ($campo -and $campo.IndexOf($Provider, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
            }
            return $false
        })
    }
    $saida = Format-AiUsageReport -Entries $entries -Format $Format

    # 4. Entrega: clipboard opcional com backend multiplataforma (ignorado em SSH; skip gracioso
    #    sem erro fatal em hosts headless/Linux sem wl-copy/xclip/xsel) e saída limpa no pipeline
    #    para o operador e o icp.
    $emSsh = -not [string]::IsNullOrEmpty($env:SSH_CONNECTION)
    if ($Clip -and -not $emSsh) {
        try {
            if (-not (Set-AgentToolsClipboard -Value $saida)) {
                Write-Verbose 'ai-usage: área de transferência indisponível neste ambiente; saída entregue apenas no stdout/pipeline.'
            }
        }
        catch {
            Write-Error -Message "ai-usage: falha ao copiar para a área de transferência: $($_.Exception.Message)" -ErrorId 'AiUsageClipboardFailed'
        }
    }
    return $saida
}

function Test-AiUsageJsonChave {
    # False quando algum objeto tem chave vazia ou chaves que diferem só em maiúsculas/minúsculas,
    # casos que o ConvertFrom-Json rejeita citando trechos do payload.
    param(
        [Parameter(Mandatory)][System.Text.Json.JsonElement]$Element
    )
    if ($Element.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
        $vistas = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($prop in $Element.EnumerateObject()) {
            $nome = $prop.Name
            if ($nome.Length -eq 0) { return $false }
            if ($vistas.ContainsKey($nome) -and $vistas[$nome].Name -cne $nome) { return $false }
            $vistas[$nome] = $prop
        }
        # Como no ConvertFrom-Json, só a última ocorrência de uma chave repetida vale.
        foreach ($prop in $vistas.Values) {
            if (-not (Test-AiUsageJsonChave -Element $prop.Value)) { return $false }
        }
    }
    elseif ($Element.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) {
        foreach ($item in $Element.EnumerateArray()) {
            if (-not (Test-AiUsageJsonChave -Element $item)) { return $false }
        }
    }
    return $true
}

function Resolve-AiUsageBarCommand {
    # Resolve o executável do ai-usagebar: aceita caminho direto ou nome no PATH. Retorna $null quando não encontrado.
    param(
        [Parameter(Mandatory)][string]$Executable
    )
    if ([string]::IsNullOrWhiteSpace($Executable)) { return $null }
    if ($Executable -match '[\\/]') {
        $caminho = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Executable)
        if ($caminho -and (Test-Path -LiteralPath $caminho -PathType Leaf)) { return $caminho }
        return $null
    }
    $cmd = Get-Command -Name $Executable -CommandType Application -ErrorAction Ignore | Select-Object -First 1
    if ($cmd -and -not [string]::IsNullOrEmpty($cmd.Source)) { return $cmd.Source }
    if ($IsWindows -and $Executable -eq 'ai-usagebar' -and $env:LOCALAPPDATA) {
        $fallback = Join-Path $env:LOCALAPPDATA 'Programs/ai-usagebar/ai-usagebar.exe'
        if (Test-Path -LiteralPath $fallback -PathType Leaf) {
            # Não seguir redirecionamentos nas partes específicas da instalação automática.
            # Ignore em vez de SilentlyContinue: SilentlyContinue registraria erros silenciosos
            # em $Error/$global:Error (visíveis ao icp como "+1 erro silencioso").
            $atual = Get-Item -LiteralPath $fallback -Force -ErrorAction Ignore
            for ($i = 0; $i -lt 3 -and $null -ne $atual; $i++) {
                if ($atual.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $null }
                $atual = Get-Item -LiteralPath ([IO.Path]::GetDirectoryName($atual.FullName)) -Force -ErrorAction Ignore
                if ($null -eq $atual) { return $null }
            }
            return $fallback
        }
    }
    return $null
}

function Get-AiUsageBarPayload {
    param([Parameter(Mandatory)][string]$CommandPath, [int]$TimeoutSeconds = 30)
    $process = [System.Diagnostics.Process]::new()
    try {
        $info = $process.StartInfo
        $info.FileName = $CommandPath
        if ($IsWindows -and $CommandPath -match '\.(cmd|bat)$') {
            if ($CommandPath -match '[&|<>^%!]') {
                return [pscustomobject]@{ TimedOut = $false; ExitCode = 1; Stdout = ''; Stderr = 'Caminho de script contém caracteres não permitidos.' }
            }
            $info.FileName = $env:ComSpec
            $info.Arguments = "/d /s /c `"`"$CommandPath`" usage --json`""
        }
        elseif ($CommandPath -match '\.ps1$') {
            $info.FileName = (Get-Process -Id $PID).Path
            $info.ArgumentList.Add('-NoProfile')
            $info.ArgumentList.Add('-NoLogo')
            $info.ArgumentList.Add('-File')
            $info.ArgumentList.Add($CommandPath)
        }
        if (-not ($IsWindows -and $CommandPath -match '\.(cmd|bat)$')) {
            $info.ArgumentList.Add('usage')
            $info.ArgumentList.Add('--json')
        }
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $info.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
        $info.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)
        $relogio = [Diagnostics.Stopwatch]::StartNew()
        $iniciado = $process.Start()
        $outTask = $process.StandardOutput.ReadToEndAsync()
        $errTask = $process.StandardError.ReadToEndAsync()
        while (-not $process.HasExited -and $relogio.ElapsedMilliseconds -lt ($TimeoutSeconds * 1000)) {
            $null = $process.WaitForExit(100)
        }
        $restante = [Math]::Max(0, ($TimeoutSeconds * 1000) - $relogio.ElapsedMilliseconds)
        if (-not $process.HasExited -or -not [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($outTask, $errTask), [int]$restante)) {
            return [pscustomobject]@{ TimedOut = $true; ExitCode = 1; Stdout = ''; Stderr = '' }
        }
        return [pscustomobject]@{ TimedOut = $false; ExitCode = $process.ExitCode; Stdout = $outTask.GetAwaiter().GetResult(); Stderr = $errTask.GetAwaiter().GetResult() }
    }
    catch {
        return [pscustomobject]@{ TimedOut = $false; ExitCode = 1; Stdout = ''; Stderr = 'Não foi possível iniciar a coleta.' }
    }
    finally {
        if ($iniciado -and -not $process.HasExited) {
            try { $process.Kill($true) } catch { $null = $_ }
        }
        $process.Dispose()
    }
}
