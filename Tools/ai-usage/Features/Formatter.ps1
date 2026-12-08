# Formatter do ai-usage: rende o resumo normalizado em formatos compactos (< 1.000 caracteres).

function Format-AiUsageReport {
    # Formata as contas normalizadas em compacto (padrão), YAML, Markdown ou JSON.
    param(
        [AllowEmptyCollection()]
        [object[]]$Entries = @(),
        [ValidateSet('compact', 'yaml', 'md', 'json')]
        [string]$Format = 'compact'
    )
    switch ($Format) {
        'yaml' { return Format-AiUsageYaml -Entries $Entries }
        'md' { return Format-AiUsageMarkdown -Entries $Entries }
        'json' { return Format-AiUsageJson -Entries $Entries }
        default { return Format-AiUsageCompact -Entries $Entries }
    }
}

function Format-AiUsageCompact {
    # Uma linha por conta: provedor/conta, plano, marca de estado, janelas e créditos de reset.
    param([object[]]$Entries = @())
    if ($Entries.Count -eq 0) { return '(nenhuma conta)' }

    $linhas = foreach ($e in $Entries) {
        $prefixo = [string]$e.ShortName
        if ([string]::IsNullOrEmpty($prefixo)) { $prefixo = [string]$e.Id }
        if (-not [string]::IsNullOrEmpty($e.Plan)) { $prefixo += " $($e.Plan)" }
        if ($e.StateMark -ne 'ok') { $prefixo += " [$($e.StateMark)]" }
        if (-not [string]::IsNullOrEmpty($e.Error)) {
            $msgErro = [string]$e.Error
            if ($msgErro.Length -gt 60) { $msgErro = $msgErro.Substring(0, 60) + '…' }
            $prefixo += " $msgErro"
        }

        $tokens = foreach ($m in @($e.Metrics)) {
            Get-AiUsageMetricToken -Metric $m
        }
        $corpo = ($tokens | Where-Object { $_ }) -join ' · '

        $sufixo = ''
        if ($e.Credits -gt 0) { $sufixo = " | rc:$($e.Credits)" }

        if ([string]::IsNullOrEmpty($corpo)) { "$prefixo$sufixo" }
        else { "$prefixo | $corpo$sufixo" }
    }
    return ($linhas -join "`n")
}

function Get-AiUsageMetricToken {
    # Token compacto de métrica: '5h 6%/94% in:1h54m e:61% u55' (ou sem a janela, com -SemJanela).
    param(
        $Metric,
        [switch]$SemJanela
    )
    $partes = @()
    if (-not $SemJanela) {
        $janela = [string]$Metric.Window
        if ([string]::IsNullOrEmpty($janela)) { $janela = '?' }
        $partes += $janela
    }
    $partes += Get-AiUsageUsoToken -Metric $Metric
    if (-not [string]::IsNullOrEmpty($Metric.ResetsIn)) { $partes += "in:$($Metric.ResetsIn)" }
    if ($null -ne $Metric.ElapsedPercent) { $partes += "e:$($Metric.ElapsedPercent)%" }
    $pace = Get-AiUsagePaceToken -Metric $Metric
    if ($pace) { $partes += $pace }
    return ($partes -join ' ')
}

function Get-AiUsageUsoToken {
    # Percentual usado/restante (ex.: '6%/94%') ou '?%/?%' quando ausente.
    param($Metric)
    $usado = if ($null -eq $Metric.Percent) { '?' } else { [string]$Metric.Percent }
    $rest = if ($null -eq $Metric.Remaining) { '?' } else { [string]$Metric.Remaining }
    return "${usado}%/${rest}%"
}

function Get-AiUsagePaceToken {
    # Pacing compacto: 'u55' (under), 'o26' (over) ou vazio.
    param($Metric)
    if ([string]::IsNullOrEmpty($Metric.Pacing)) { return '' }
    $letra = switch ($Metric.Pacing) {
        'under' { 'u' }
        'over' { 'o' }
        'ahead' { 'a' }
        default { '' }
    }
    if ([string]::IsNullOrEmpty($letra)) { return '' }
    if ($null -ne $Metric.PacingPoints) { return "$letra$($Metric.PacingPoints)" }
    return $letra
}

function Format-AiUsageYaml {
    # YAML compacto e válido: mapeamento por conta com métricas por chave única de janela.
    param([object[]]$Entries = @())
    if ($Entries.Count -eq 0) { return '[]' }

    $linhas = [System.Collections.Generic.List[string]]::new()
    foreach ($e in $Entries) {
        $linhas.Add('- id: ' + (ConvertTo-AiUsageYamlScalar ([string]$e.Id)))
        $short = [string]$e.ShortName
        if (-not [string]::IsNullOrEmpty($short)) { $linhas.Add('  short: ' + (ConvertTo-AiUsageYamlScalar $short)) }
        $linhas.Add('  st: ' + (ConvertTo-AiUsageYamlScalar ([string]$e.StateMark)))
        if (-not [string]::IsNullOrEmpty($e.Plan)) { $linhas.Add('  plan: ' + (ConvertTo-AiUsageYamlScalar ([string]$e.Plan))) }
        if (-not [string]::IsNullOrEmpty($e.Error)) { $linhas.Add('  msg: ' + (ConvertTo-AiUsageYamlScalar ([string]$e.Error))) }
        if ($e.Credits -gt 0) { $linhas.Add("  rc: $($e.Credits)") }
        $metricas = @($e.Metrics)
        if ($metricas.Count -eq 0) {
            $linhas.Add('  m: {}')
        }
        else {
            $linhas.Add('  m:')
            foreach ($m in $metricas) {
                $chave = ConvertTo-AiUsageYamlKey ([string]$m.Window)
                $valor = Get-AiUsageMetricToken -Metric $m -SemJanela
                $linhas.Add("    ${chave}: $valor")
            }
        }
    }
    return ($linhas -join "`n")
}

function ConvertTo-AiUsageYamlKey {
    # Chave YAML: rótulos com dígito inicial, espaço ou caracteres especiais precisam de aspas simples.
    param([string]$Chave)
    if ([string]::IsNullOrEmpty($Chave)) { return "''" }
    if ($Chave -notmatch '^[A-Za-z_][A-Za-z0-9_-]*$' -or $Chave -match '^(?i:true|false|null|yes|no|on|off)$') {
        return "'$($Chave -replace "'", "''")'"
    }
    return $Chave
}

function ConvertTo-AiUsageYamlScalar {
    # Escala um valor como escalar YAML: texto simples direto, demais valores entre aspas escapadas.
    param([string]$Valor)
    if ([string]::IsNullOrEmpty($Valor)) { return "''" }
    if ($Valor -match '^(?i:true|false|null|yes|no|on|off|~)$' -or $Valor -match '^[0-9]') { return "'$Valor'" }
    if ($Valor -match '^[A-Za-z0-9][A-Za-z0-9_@./ +()-]*$' -and $Valor -notmatch ': ' -and -not $Valor.EndsWith(':')) {
        return $Valor
    }
    $escapado = $Valor -replace '\\', '\\' -replace '"', '\"' -replace "`r", '\r' -replace "`n", '\n'
    return "`"$escapado`""
}

function Format-AiUsageMarkdownCell {
    # Escapa pipes e quebras de linha para não corromper tabelas Markdown.
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    return (($Text -replace '\s+', ' ').Trim() -replace '\|', '\|')
}

function Format-AiUsageMarkdown {
    # Tabela Markdown compacta: preserva métricas (inclusive em stale), créditos de reset e contas vazias.
    param([object[]]$Entries = @())
    $linhas = [System.Collections.Generic.List[string]]::new()
    $linhas.Add('| conta | janela | uso | reset | ritmo |')
    $linhas.Add('|---|---|---|---|---|')
    foreach ($e in $Entries) {
        $contaBase = [string]$e.ShortName
        if ([string]::IsNullOrEmpty($contaBase)) { $contaBase = [string]$e.Id }
        $contaRotulo = $contaBase
        if ($e.StateMark -ne 'ok') { $contaRotulo += " [$($e.StateMark)]" }
        if ($e.Credits -gt 0) { $contaRotulo += " rc:$($e.Credits)" }
        $contaBaseCell = Format-AiUsageMarkdownCell -Text $contaBase
        $contaPrimeiraCell = Format-AiUsageMarkdownCell -Text $contaRotulo

        $metricas = @($e.Metrics)
        if ($metricas.Count -eq 0) {
            $estado = if ($e.StateMark -ne 'ok') { [string]$e.StateMark } else { '-' }
            if (-not [string]::IsNullOrEmpty($e.Error)) { $estado += ": $([string]$e.Error)" }
            $estadoCell = Format-AiUsageMarkdownCell -Text $estado
            $linhas.Add("| $contaPrimeiraCell | - | - | - | $estadoCell |")
            continue
        }
        $primeira = $true
        foreach ($m in $metricas) {
            $contaCell = if ($primeira) { $contaPrimeiraCell } else { $contaBaseCell }
            $primeira = $false
            $janela = [string]$m.Window
            if ([string]::IsNullOrEmpty($janela)) { $janela = '?' }
            $janelaCell = Format-AiUsageMarkdownCell -Text $janela
            $uso = Get-AiUsageUsoToken -Metric $m
            $reset = [string]$m.ResetsIn
            if ([string]::IsNullOrEmpty($reset)) { $reset = '-' }
            $ritmo = Get-AiUsageRitmoToken -Metric $m
            $linhas.Add("| $contaCell | $janelaCell | $uso | $reset | $ritmo |")
        }
    }
    return ($linhas -join "`n")
}

function Get-AiUsageRitmoToken {
    # Ritmo para Markdown: 'e:61% u55' com partes ausentes omitidas.
    param($Metric)
    $partes = @()
    if ($null -ne $Metric.ElapsedPercent) { $partes += "e:$($Metric.ElapsedPercent)%" }
    $pace = Get-AiUsagePaceToken -Metric $Metric
    if ($pace) { $partes += $pace }
    if ($partes.Count -eq 0) { return '-' }
    return ($partes -join ' ')
}

function Format-AiUsageJson {
    # JSON compacto e válido via ConvertTo-Json -Compress (inclui usado 'p' e restante 'r').
    param([object[]]$Entries = @())
    $lista = foreach ($e in $Entries) {
        $obj = [ordered]@{
            id    = [string]$e.Id
            short = [string]$e.ShortName
        }
        if ($e.StateMark -ne 'ok') { $obj.st = [string]$e.StateMark }
        if (-not [string]::IsNullOrEmpty($e.Error)) { $obj.msg = [string]$e.Error }
        if ($e.Credits -gt 0) { $obj.rc = [int]$e.Credits }
        $metricas = foreach ($m in @($e.Metrics)) {
            $mj = [ordered]@{
                w = [string]$m.Window
                p = $m.Percent
            }
            if ($null -ne $m.Remaining) { $mj.r = [int]$m.Remaining }
            if (-not [string]::IsNullOrEmpty($m.ResetsIn)) { $mj.i = [string]$m.ResetsIn }
            if ($null -ne $m.ElapsedPercent) { $mj.e = [int]$m.ElapsedPercent }
            $pace = Get-AiUsagePaceToken -Metric $m
            if ($pace) { $mj.s = $pace }
            $mj
        }
        $obj.m = @($metricas)
        $obj
    }
    return (ConvertTo-Json -InputObject @($lista) -Compress -Depth 5)
}
