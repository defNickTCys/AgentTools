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
        [string]$Executable = 'ai-usagebar'
    )

    # 1. Resolve o executável (nome no PATH ou caminho informado).
    $cmdPath = Resolve-AiUsageBarCommand -Executable $Executable
    if ([string]::IsNullOrEmpty($cmdPath)) {
        Write-Error -Message "ai-usage: o executável '$Executable' não foi encontrado no PATH. Instale o ai-usagebar ou informe o caminho completo com -Executable." -ErrorId 'AiUsageBarNotFound'
        return
    }

    # 2. Executa a coleta e trata falhas de execução, JSON inválido e quebra de contrato.
    $payload = Get-AiUsageBarPayload -CommandPath $cmdPath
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

    # 4. Entrega: clipboard opcional (ignorado em SSH) e saída limpa no pipeline para o operador e o icp.
    $emSsh = -not [string]::IsNullOrEmpty($env:SSH_CONNECTION)
    if ($Clip -and -not $emSsh) {
        try {
            Set-Clipboard -Value $saida -ErrorAction Stop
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
    $cmd = Get-Command -Name $Executable -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd -and -not [string]::IsNullOrEmpty($cmd.Source)) { return $cmd.Source }
    return $null
}

function Get-AiUsageBarPayload {
    # Executa 'ai-usagebar usage --json' forçando UTF-8 na captura para preservar símbolos (ex.: '·') mesmo em CP850.
    param(
        [Parameter(Mandatory)][string]$CommandPath
    )
    $encAntes = $null
    $alterouEnc = $false
    try {
        $encAntes = [Console]::OutputEncoding
        [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
        $alterouEnc = $true
    }
    catch {
        $alterouEnc = $false
    }
    $captura = @()
    $exitCode = 0
    $erroExec = ''
    try {
        $captura = & $CommandPath usage --json 2>&1
        $exitCode = if ($null -ne $LASTEXITCODE) { [int]$LASTEXITCODE } else { 0 }
    }
    catch {
        $exitCode = 1
        $erroExec = $_.Exception.Message
    }
    finally {
        if ($alterouEnc -and $null -ne $encAntes) {
            try { [Console]::OutputEncoding = $encAntes } catch { $null = $_ }
        }
    }
    $stdout = [string]::Join("`n", @($captura | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] } | ForEach-Object { [string]$_ }))
    $stderr = if (-not [string]::IsNullOrEmpty($erroExec)) {
        $erroExec
    }
    else {
        [string]::Join("`n", @($captura | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] } | ForEach-Object { [string]$_ }))
    }
    return [pscustomobject]@{
        ExitCode = $exitCode
        Stdout   = $stdout
        Stderr   = $stderr
    }
}
