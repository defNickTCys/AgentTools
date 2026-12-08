# Parser do ai-usage: normaliza o JSON do 'ai-usagebar usage --json' em objetos compactos.
# Os blocos 'sections' são ignorados por design (principal causa do inchaço da saída bruta).

function ConvertFrom-AiUsagePayload {
    # Converte o payload JSON já desserializado do ai-usagebar em uma lista de contas normalizadas.
    param(
        [Parameter(Mandatory)]$Data
    )

    $entries = @()
    if ($null -ne $Data -and $Data.PSObject.Properties['entries']) {
        $entries = @($Data.entries)
    }

    $normalizadas = foreach ($entry in $entries) {
        if ($null -eq $entry) { continue }

        $erroTexto = ''
        if ($null -ne $entry.PSObject.Properties['error'] -and $null -ne $entry.error) {
            $erroTexto = Format-AiUsageSafeText -Text ([string]$entry.error) -MaxLength 60
        }

        $stale = $false
        if ($entry.PSObject.Properties['stale'] -and $entry.stale) { $stale = [bool]$entry.stale }

        $status = 'ready'
        if ($entry.PSObject.Properties['status'] -and $entry.status) {
            $status = Format-AiUsageSafeText -Text ([string]$entry.status) -MaxLength 40
            if ([string]::IsNullOrEmpty($status)) { $status = 'ready' }
        }

        $plan = ''
        if ($entry.PSObject.Properties['plan'] -and $null -ne $entry.plan) {
            $plan = Format-AiUsageSafeText -Text ([string]$entry.plan) -MaxLength 40
        }

        $credits = 0
        if ($entry.PSObject.Properties['reset_credits'] -and $null -ne $entry.reset_credits -and
            $entry.reset_credits.PSObject.Properties['available']) {
            $credits = (ConvertTo-AiUsageSafeInteger -Value $entry.reset_credits.available -Int64:$false)
        }

        $metricsBrutas = @()
        if ($entry.PSObject.Properties['metrics'] -and $null -ne $entry.metrics) {
            $metricsBrutas = @($entry.metrics)
        }
        $metricas = @(foreach ($m in $metricsBrutas) {
            if ($null -eq $m) { continue }
            ConvertFrom-AiUsageMetric -Metric $m -Entry $entry
        })

        # Desambigua janelas repetidas na mesma conta (ex.: Gemini e Claude & GPT OSS em Antigravity).
        if ($metricas.Count -gt 1) {
            $contagem = @{}
            foreach ($m in $metricas) {
                $w = [string]$m.Window
                if (-not $contagem.ContainsKey($w)) { $contagem[$w] = 0 }
                $contagem[$w]++
            }
            $usadas = @{}
            foreach ($m in $metricas) {
                $w = [string]$m.Window
                if ($contagem[$w] -gt 1 -and -not [string]::IsNullOrEmpty($m.Family)) {
                    $w = "$($m.Family) $w"
                }
                if ($usadas.ContainsKey($w)) {
                    $usadas[$w]++
                    $w = "$w#$($usadas[$w])"
                }
                else {
                    $usadas[$w] = 1
                }
                $m.Window = $w
            }
        }

        # Marca de estado compacta: 'ok', 'stale', 'erro' ou o próprio status quando difere de 'ready'.
        $marca = 'ok'
        if (-not [string]::IsNullOrEmpty($erroTexto)) {
            $marca = 'erro'
        }
        elseif ($stale) {
            $marca = 'stale'
        }
        elseif ($status -ne 'ready') {
            $marca = $status
        }

        [pscustomobject]@{
            Id          = [string]$entry.id
            Brand       = [string]$entry.brand
            Name        = [string]$entry.name
            DisplayName = [string]$entry.display_name
            ShortName   = [string]$entry.short_name
            Plan        = $plan
            Status      = $status
            Stale       = $stale
            Error       = $erroTexto
            StateMark   = $marca
            Credits     = $credits
            Metrics     = $metricas
        }
    }

    return @($normalizadas)
}

function ConvertFrom-AiUsageMetric {
    # Normaliza uma métrica individual: família, janela, usado/restante, tempo para reset e pacing.
    param(
        [Parameter(Mandatory)]$Metric,
        $Entry
    )

    $percent = $null
    if ($Metric.PSObject.Properties['percent'] -and $null -ne $Metric.percent) {
        $percent = (ConvertTo-AiUsageSafeInteger -Value $Metric.percent -Int64:$false)
    }
    $restante = $null
    if ($null -ne $percent) {
        $restante = [Math]::Max(0, [Math]::Min(100, 100 - $percent))
    }

    $resetAtRaw = $null
    if ($Metric.PSObject.Properties['reset_at'] -and $null -ne $Metric.reset_at) {
        $resetAtRaw = $Metric.reset_at
    }
    $fetchedAtRaw = $null
    if ($null -ne $Entry -and $Entry.PSObject.Properties['fetched_at'] -and $null -ne $Entry.fetched_at) {
        $fetchedAtRaw = $Entry.fetched_at
    }

    $detail = ''
    if ($Metric.PSObject.Properties['detail'] -and $null -ne $Metric.detail) {
        $detail = ([string]$Metric.detail).Trim()
    }

    $resetsIn = ''
    $elapsed = $null
    $pacing = ''
    $pacingPoints = $null
    if ($detail -match 'Resets\s+in\s+(?<t>[^·]+?)\s*·\s*(?<e>\d+)\s*%\s*elapsed\s*·\s*(?<p>\d+)\s*pts\s+(?<d>under|over|ahead)') {
        $resetsIn = ($Matches['t'] -replace '\s+', '')
        $elapsed = (ConvertTo-AiUsageSafeInteger -Value $Matches['e'] -Int64:$false)
        $pacing = $Matches['d']
        $pacingPoints = (ConvertTo-AiUsageSafeInteger -Value $Matches['p'] -Int64:$false)
    }
    elseif ($detail -match 'Resets\s+in\s+(?<t>[^·]+?)$') {
        $resetsIn = ($Matches['t'] -replace '\s+', '')
    }
    elseif ($null -ne $resetAtRaw -and -not [string]::IsNullOrEmpty([string]$resetAtRaw)) {
        # Sem detalhe de pacing: calcula o tempo para reset a partir de reset_at - fetched_at.
        $resetsIn = Get-AiUsageResetsIn -ResetAt $resetAtRaw -FetchedAt $fetchedAtRaw
    }

    $windowSecs = $null
    if ($Metric.PSObject.Properties['window_secs'] -and $null -ne $Metric.window_secs) {
        $windowSecs = (ConvertTo-AiUsageSafeInteger -Value $Metric.window_secs -Int64:$true)
    }
    $labelBruto = ''
    if ($Metric.PSObject.Properties['label'] -and $null -ne $Metric.label) {
        $labelBruto = ([string]$Metric.label).Trim()
    }
    $janela = Get-AiUsageWindowLabel -WindowSecs $windowSecs -Label $labelBruto
    $familia = Get-AiUsageMetricFamily -Label $labelBruto

    [pscustomobject]@{
        Label          = $labelBruto
        Family         = $familia
        Window         = $janela
        WindowSecs     = $windowSecs
        Percent        = $percent
        Remaining      = $restante
        ResetsIn       = $resetsIn
        ElapsedPercent = $elapsed
        Pacing         = $pacing
        PacingPoints   = $pacingPoints
        ResetAt        = if ($null -ne $resetAtRaw) { [string]$resetAtRaw } else { '' }
    }
}

function Get-AiUsageMetricFamily {
    # Extrai e abrevia a família de modelo do label (ex.: 'Gemini (5h)' -> 'Gem', 'Claude & GPT OSS (Weekly)' -> 'C&G').
    param(
        [string]$Label
    )
    if ([string]::IsNullOrWhiteSpace($Label)) { return '' }
    $base = ($Label -replace '\s*\([^)]*\)\s*$', '').Trim()
    if ([string]::IsNullOrWhiteSpace($base)) { return '' }
    if ($base -match '^(?i)(Session|Rolling|Weekly|Monthly|Daily)$') { return '' }
    if ($base -match '(?i)^Gemini\b') { return 'Gem' }
    if ($base -match '(?i)Claude\s*&\s*GPT') { return 'C&G' }
    $limpo = ($base -replace '\s+(5h|7d|weekly|monthly|daily)$', '').Trim()
    if ([string]::IsNullOrWhiteSpace($limpo)) { return '' }
    if ($limpo.Length -le 4) { return $limpo }
    return $limpo.Substring(0, 3)
}

function ConvertTo-AiUsageUtcOffset {
    # Converte DateTime, DateTimeOffset ou string ISO 8601 para DateTimeOffset em UTC sem perder fuso.
    param(
        $Value
    )
    if ($null -eq $Value) { return $null }
    if ($Value -is [DateTimeOffset]) {
        return $Value.ToUniversalTime()
    }
    if ($Value -is [DateTime]) {
        $dt = [DateTime]$Value
        if ($dt.Kind -eq [DateTimeKind]::Unspecified) {
            $dt = [DateTime]::SpecifyKind($dt, [DateTimeKind]::Utc)
        }
        return [DateTimeOffset]::new($dt.ToUniversalTime())
    }
    $texto = ([string]$Value).Trim()
    if ([string]::IsNullOrEmpty($texto)) { return $null }
    $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
    $resultado = [DateTimeOffset]::MinValue
    if ([DateTimeOffset]::TryParse($texto, [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$resultado)) { return $resultado }
    return $null
}

function Get-AiUsageResetsIn {
    # Calcula 'resets in' (ex.: 4h59m, 6d23h, 1d7h) a partir de reset_at menos fetched_at (fallback: UtcNow).
    param(
        $ResetAt,
        $FetchedAt
    )
    try {
        $alvo = ConvertTo-AiUsageUtcOffset -Value $ResetAt
        if ($null -eq $alvo) { return '' }
        $base = ConvertTo-AiUsageUtcOffset -Value $FetchedAt
        if ($null -eq $base) { $base = [DateTimeOffset]::UtcNow }
        $totalMin = [Math]::Floor(($alvo - $base).TotalMinutes)
        if ($totalMin -lt 0) { return 'overdue' }
        $dias = [Math]::Floor($totalMin / 1440)
        $horas = [Math]::Floor(($totalMin % 1440) / 60)
        $minutos = $totalMin % 60
        if ($dias -ge 1) { return ('{0}d{1}h' -f $dias, $horas) }
        if ($horas -ge 1) { return ('{0}h{1}m' -f $horas, $minutos) }
        return ('{0}m' -f $minutos)
    }
    catch {
        return ''
    }
}

function Get-AiUsageWindowLabel {
    # Converte window_secs (ou label) em rótulo curto de janela: 5h, 7d, mo (mensal) ou duração genérica.
    param(
        $WindowSecs,
        [string]$Label = ''
    )
    if ($null -ne $WindowSecs -and $WindowSecs -gt 0) {
        $secs = [int64]$WindowSecs
        if ($secs -ge 2592000) { return 'mo' }
        if ($secs -ge 86400) {
            return ('{0}d' -f [Math]::Round($secs / 86400.0))
        }
        if ($secs -ge 3600) {
            return ('{0}h' -f [Math]::Round($secs / 3600.0))
        }
        if ($secs -ge 60) {
            return ('{0}m' -f [Math]::Round($secs / 60.0))
        }
        return ('{0}s' -f $secs)
    }
    if (-not [string]::IsNullOrWhiteSpace($Label)) {
        $l = $Label.Trim()
        if ($l -match '(?i)^Monthly\b' -or $l -match '(?i)\(Monthly\)$') { return 'mo' }
        if ($l -match '(?i)^Weekly\b' -or $l -match '(?i)\(Weekly\)$') { return '7d' }
        if ($l -match '(?i)\((\d+h)\)$') { return $Matches[1].ToLowerInvariant() }
        return $l
    }
    return ''
}

function Format-AiUsageSafeText {
    # Saneia texto livre (erros/stderr): colapsa quebras de linha, mascara segredos/e-mails e trunca.
    # Fail-closed: sem Hide-AgentToolsSecret disponível (ou em erro), devolve marcador, nunca o texto original.
    param(
        [string]$Text,
        [int]$MaxLength = 60
    )
    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    $limpo = ($Text -replace '\s+', ' ').Trim()
    # Só confia no Hide-AgentToolsSecret do próprio módulo (a origem é conferida, então função global
    # homônima não vale); -CommandType Function ignora aliases homônimos.
    $mascarar = Get-Command -Name 'Hide-AgentToolsSecret' -CommandType Function -ErrorAction Ignore
    if (-not $script:AgentToolsCoreModules.Contains('Masking') -or -not $mascarar -or
        -not [object]::ReferenceEquals($mascarar.ScriptBlock.Module, $ExecutionContext.SessionState.Module)) {
        return '[segredo ocultado: mascara-indisponivel]'
    }
    try {
        $contagem = 0
        $limpo = & $mascarar -Text $limpo -Contagem ([ref]$contagem)
    }
    catch {
        return '[segredo ocultado: mascara-indisponivel]'
    }
    $limpo = $limpo -replace '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '[email ocultado]'
    if ($MaxLength -gt 0 -and $limpo.Length -gt $MaxLength) {
        $limpo = $limpo.Substring(0, $MaxLength) + '…'
    }
    return $limpo
}

function ConvertTo-AiUsageSafeInteger {
    param($Value, [bool]$Int64 = $false)
    $numero = [decimal]0
    $estilo = [Globalization.NumberStyles]::Float
    if (-not [decimal]::TryParse([string]$Value, $estilo, [Globalization.CultureInfo]::InvariantCulture, [ref]$numero)) { return $null }
    $numero = [Math]::Round($numero, 0, [MidpointRounding]::ToEven)
    if ($Int64) {
        if ($numero -lt [long]::MinValue -or $numero -gt [long]::MaxValue) { return $null }
        return [long]$numero
    }
    if ($numero -lt [int]::MinValue -or $numero -gt [int]::MaxValue) { return $null }
    return [int]$numero
}
