# Limites de captura em memória, teto de gravação em disco e truncamento estruturado do relatório v2.
$script:IcpMaxCaptureChars = 2097152
$script:IcpMaxFileChars = 5242880

function Get-IcpMaxCaptureChar {
    # Retorna o limite em memória por comando para captura de saída (configurável em testes via env var).
    $raw = $env:AGENTTOOLS_ICP_MAX_CAPTURE_CHARS
    $parsed = 0
    if (-not [string]::IsNullOrWhiteSpace($raw) -and [int]::TryParse($raw, [ref]$parsed) -and $parsed -ge 1024) {
        return $parsed
    }
    return $script:IcpMaxCaptureChars
}

function Get-IcpMaxFileChar {
    # Retorna o limite máximo de caracteres ao gravar relatórios completos em disco.
    $raw = $env:AGENTTOOLS_ICP_MAX_FILE_CHARS
    $parsed = 0
    if (-not [string]::IsNullOrWhiteSpace($raw) -and [int]::TryParse($raw, [ref]$parsed) -and $parsed -ge 512) {
        return $parsed
    }
    return $script:IcpMaxFileChars
}

function Limit-IcpSaida {
    # Deduplicação, corte de linha longa e corte de muitas linhas, nesta ordem.
    param([string[]]$Linhas, [int]$MaxLinhas, [int]$MaxLargura)
    $dedup = [System.Collections.Generic.List[string]]::new()
    $i = 0
    while ($i -lt $Linhas.Count) {
        $j = $i
        while ($j + 1 -lt $Linhas.Count -and $Linhas[$j + 1] -ceq $Linhas[$i]) { $j++ }
        $rep = $j - $i
        $dedup.Add($Linhas[$i])
        if ($rep -eq 1) { $dedup.Add($Linhas[$i]) }
        elseif ($rep -ge 2) { $dedup.Add("  [... linha acima repetida $rep vezes ...]") }
        $i = $j + 1
    }
    $curtas = foreach ($l in $dedup) {
        if ($l.Length -gt $MaxLargura) { $l.Substring(0, $MaxLargura) + "... [truncado: total $($l.Length) chars]" } else { $l }
    }
    $curtas = @($curtas)
    if ($curtas.Count -le $MaxLinhas) { return $curtas }
    $ini = [int][Math]::Floor(2 * $MaxLinhas / 3)
    $fim = [int][Math]::Floor($MaxLinhas / 5)
    $curtas[0..($ini - 1)]
    "... [$($curtas.Count - $ini - $fim) linhas intermediárias omitidas pelo icp; use -Raw para ver tudo] ..."
    $curtas[($curtas.Count - $fim)..($curtas.Count - 1)]
}

function Limit-IcpReportModelOutput {
    # Reduz as saídas de um clone raso dos comandos para tentar respeitar MaxChars antes do corte bruto em disco.
    param($Model, [int]$MaxChars)
    $cmds = @($Model.comandos)
    $clones = foreach ($c in $cmds) {
        [pscustomobject]@{
            n              = $c.n
            status         = $c.status
            rotulo         = $c.rotulo
            interativo     = $c.interativo
            keep_output    = $c.keep_output
            ms             = $c.ms
            exit           = $c.exit
            exit_permitido = $c.exit_permitido
            silenciosos    = $c.silenciosos
            segundo_plano  = $c.segundo_plano
            filho          = $c.filho
            sem_saida_s    = $c.sem_saida_s
            entrada        = $c.entrada
            entrada_resumo = $c.entrada_resumo
            atribuicao     = $c.atribuicao
            saida          = @($c.saida)
            linhas         = $c.linhas
            chars          = $c.chars
            previa         = $c.previa
            erro_resumo    = $c.erro_resumo
        }
    }
    $orcamento = [Math]::Max(128, [int]($MaxChars * 0.65))
    $usado = 0
    foreach ($c in $clones) {
        if ($c.status -eq 'NAO_EXECUTADO' -or $c.saida.Count -eq 0) { continue }
        $novas = [System.Collections.Generic.List[string]]::new()
        $cortou = $false
        foreach ($l in $c.saida) {
            if ($usado + $l.Length + 2 -le $orcamento) {
                $novas.Add($l)
                $usado += $l.Length + 2
            }
            else {
                $cortou = $true
                break
            }
        }
        if ($cortou) {
            $novas.Add("[teto de disco do icp atingido em $MaxChars chars; restante omitido]")
            $c.saida = @($novas)
        }
    }
    return [pscustomobject]@{
        versao        = $Model.versao
        versao_icp    = $Model.versao_icp
        formato       = $Model.formato
        modo          = $Model.modo
        explain       = $Model.explain
        resultado     = $Model.resultado
        ms_total      = $Model.ms_total
        flags         = $Model.flags
        aviso         = $Model.aviso
        aviso_pre_voo = $Model.aviso_pre_voo
        legenda       = $Model.legenda
        ambiente      = $Model.ambiente
        resumo        = $Model.resumo
        comandos      = @($clones)
        arquivo       = $Model.arquivo
    }
}

function Invoke-IcpReportFormatter {
    # Despacha o modelo v2 para o formatador escolhido.
    param(
        $Model,
        [ValidateSet('xml', 'json', 'markdown', 'yaml', 'toml')][string]$Format = 'xml',
        [switch]$Summary,
        [switch]$CompressJson
    )
    switch ($Format) {
        'json'     { Format-IcpReportJson -Model $Model -Summary:$Summary -Compress:$CompressJson }
        'markdown' { Format-IcpReportMarkdown -Model $Model -Summary:$Summary }
        'yaml'     { Format-IcpReportYaml -Model $Model -Summary:$Summary }
        'toml'     { Format-IcpReportToml -Model $Model -Summary:$Summary }
        default    { Format-IcpReportXml -Model $Model -Summary:$Summary }
    }
}

function Get-IcpOpenMarkdownFence {
    # Retorna a cerca de crases ainda aberta no final de Text, ou '' se todas estiverem fechadas.
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $openLen = 0
    foreach ($ln in ($Text -split '\r?\n')) {
        if ($openLen -eq 0) {
            if ($ln -match '^\s*(`{3,})[^`]*$') {
                $openLen = $Matches[1].Length
            }
        }
        elseif ($ln -match '^\s*(`+)\s*$' -and $Matches[1].Length -ge $openLen) {
            $openLen = 0
        }
    }
    if ($openLen -gt 0) { return ([string]::new([char]96, $openLen)) }
    return ''
}

function Format-IcpMinimalStructuredReport {
    # Gera relatório mínimo válido estrito quando o teto de disco impede listar comandos completos em JSON/YAML/TOML.
    param(
        $Model,
        [ValidateSet('json', 'yaml', 'toml')][string]$Format,
        [switch]$Summary,
        [int]$Omitidos,
        [int]$MaxFileChars
    )
    $res = $Model.resumo
    $resStr = [string]$Model.resultado
    for ($pass = 0; $pass -lt 2; $pass++) {
        if ($Format -eq 'json') {
            $minDoc = [ordered]@{
                versao            = $Model.versao
                versao_icp        = $Model.versao_icp
                formato           = 'json'
                resultado         = $resStr
                ms_total          = $Model.ms_total
                truncado_teto     = $true
                comandos_omitidos = $Omitidos
                resumo            = $res
                comandos          = @()
            }
            if ($Summary) { $minDoc['completo'] = 'arquivo' }
            $txt = ((ConvertTo-Json -InputObject $minDoc -Depth 10 -Compress) -replace '\r?\n', "`r`n")
        }
        elseif ($Format -eq 'yaml') {
            $yl = [System.Collections.Generic.List[string]]::new()
            $yl.Add("versao: $($Model.versao)")
            $yl.Add("versao_icp: $(Format-IcpYamlScalar -Value $Model.versao_icp)")
            $yl.Add('formato: "yaml"')
            $yl.Add("resultado: $(Format-IcpYamlScalar -Value $resStr)")
            $yl.Add("ms_total: $($Model.ms_total)")
            if ($Summary) { $yl.Add('completo: "arquivo"') }
            $yl.Add('truncado_teto: true')
            $yl.Add("comandos_omitidos: $Omitidos")
            $yl.Add('resumo:')
            $yl.Add("  total: $($res.total)")
            $yl.Add("  executados: $($res.executados)")
            $yl.Add("  ok: $($res.ok)")
            $yl.Add("  falharam: $($res.falharam)")
            $yl.Add("  nao_executados: $($res.nao_executados)")
            if ($res.Contains('interrompidos') -and $res.interrompidos -gt 0) {
                $yl.Add("  interrompidos: $($res.interrompidos)")
            }
            $yl.Add('comandos: []')
            $txt = ($yl -join "`r`n")
        }
        else {
            $tl = [System.Collections.Generic.List[string]]::new()
            $tl.Add("versao = $($Model.versao)")
            $tl.Add("versao_icp = $(Format-IcpTomlString -Value $Model.versao_icp)")
            $tl.Add('formato = "toml"')
            $tl.Add("resultado = $(Format-IcpTomlString -Value $resStr)")
            $tl.Add("ms_total = $($Model.ms_total)")
            if ($Summary) { $tl.Add('completo = "arquivo"') }
            $tl.Add('truncado_teto = true')
            $tl.Add("comandos_omitidos = $Omitidos")
            $tl.Add('comandos = []')
            $tl.Add('')
            $tl.Add('[resumo]')
            $tl.Add("total = $($res.total)")
            $tl.Add("executados = $($res.executados)")
            $tl.Add("ok = $($res.ok)")
            $tl.Add("falharam = $($res.falharam)")
            $tl.Add("nao_executados = $($res.nao_executados)")
            if ($res.Contains('interrompidos') -and $res.interrompidos -gt 0) {
                $tl.Add("interrompidos = $($res.interrompidos)")
            }
            $txt = ($tl -join "`r`n")
        }

        if ($txt.Length -le $MaxFileChars -or $resStr.Length -le 8) {
            return $txt
        }
        $excesso = $txt.Length - $MaxFileChars
        $novoTam = [Math]::Max(3, $resStr.Length - $excesso - 1)
        $resStr = $resStr.Substring(0, $novoTam) + '…'
    }
    return $txt
}

function Format-IcpReportText {
    # Serializa o modelo v2 no formato escolhido, aplicando redução/teto estrito em -MaxFileChars.
    param(
        $Model,
        [ValidateSet('xml', 'json', 'markdown', 'yaml', 'toml')][string]$Format = 'xml',
        [switch]$Summary,
        [int]$MaxFileChars = 0
    )
    $texto = Invoke-IcpReportFormatter -Model $Model -Format $Format -Summary:$Summary
    $truncado = $false
    if ($MaxFileChars -gt 0 -and $texto.Length -gt $MaxFileChars) {
        $truncado = $true
        $reduzido = Limit-IcpReportModelOutput -Model $Model -MaxChars $MaxFileChars
        $texto = Invoke-IcpReportFormatter -Model $reduzido -Format $Format -Summary:$Summary
        if ($texto.Length -gt $MaxFileChars) {
            if ($Format -in 'json', 'yaml', 'toml') {
                foreach ($c in $reduzido.comandos) {
                    if ($c.saida.Count -gt 1 -or ($c.saida.Count -eq 1 -and $c.saida[0].Length -gt 64)) {
                        $c.saida = @('[teto de disco do icp atingido]')
                    }
                    if ($c.entrada.Length -gt 120) { $c.entrada = $c.entrada_resumo }
                }
                $texto = Invoke-IcpReportFormatter -Model $reduzido -Format $Format -Summary:$Summary
                if ($Format -eq 'json' -and $texto.Length -gt $MaxFileChars) {
                    $texto = Invoke-IcpReportFormatter -Model $reduzido -Format 'json' -Summary:$Summary -CompressJson
                }
                if ($texto.Length -gt $MaxFileChars) {
                    $todos = @($reduzido.comandos)
                    foreach ($c in $todos) {
                        $c.saida = @()
                        $c.entrada = $c.entrada_resumo
                    }
                    $bestTxt = $null
                    $low = 0
                    $high = $todos.Count
                    $useCompress = ($Format -eq 'json')
                    while ($low -le $high) {
                        $mid = [int][Math]::Floor(($low + $high) / 2)
                        $slice = if ($mid -gt 0) { @($todos[0..($mid - 1)]) } else { @() }
                        $cand = Copy-IcpReportModelClone -Model $reduzido -Comandos $slice -TruncadoTeto $true -ComandosOmitidos ($todos.Count - $mid)
                        $candTxt = Invoke-IcpReportFormatter -Model $cand -Format $Format -Summary:$Summary -CompressJson:$useCompress
                        if ($candTxt.Length -le $MaxFileChars) {
                            $bestTxt = $candTxt
                            $low = $mid + 1
                        }
                        else {
                            $high = $mid - 1
                        }
                    }
                    if ($null -ne $bestTxt) {
                        $texto = $bestTxt
                    }
                    else {
                        $texto = Format-IcpMinimalStructuredReport -Model $Model -Format $Format -Summary:$Summary -Omitidos $todos.Count -MaxFileChars $MaxFileChars
                    }
                }
            }
            elseif ($Format -eq 'markdown') {
                $marcador = "`r`n[teto de disco do icp atingido: relatório truncado em $MaxFileChars chars]`r`n"
                $corte = [Math]::Max(0, $MaxFileChars - $marcador.Length)
                $pref = $texto.Substring(0, $corte)
                $aplicado = $false
                for ($tent = 0; $tent -lt 3; $tent++) {
                    $aberta = Get-IcpOpenMarkdownFence -Text $pref
                    if (-not $aberta) {
                        $texto = $pref + $marcador
                        $aplicado = $true
                        break
                    }
                    $fecho = "`r`n$aberta`r`n"
                    $novoCorte = [Math]::Max(0, $MaxFileChars - $fecho.Length - $marcador.Length)
                    if ($novoCorte -eq $pref.Length) {
                        $texto = $pref + $fecho + $marcador
                        $aplicado = $true
                        break
                    }
                    $pref = $texto.Substring(0, $novoCorte)
                    $abertaDepois = Get-IcpOpenMarkdownFence -Text $pref
                    if ($abertaDepois.Length -le $aberta.Length) {
                        $fechoFinal = if ($abertaDepois) { "`r`n$abertaDepois`r`n" } else { '' }
                        $texto = $pref + $fechoFinal + $marcador
                        $aplicado = $true
                        break
                    }
                }
                if (-not $aplicado -or $texto.Length -gt $MaxFileChars) {
                    $corteFinal = [Math]::Max(0, $MaxFileChars - $marcador.Length)
                    $texto = $texto.Substring(0, $corteFinal) + $marcador
                }
            }
            else {
                $marcador = "`r`n[teto de disco do icp atingido: relatório truncado em $MaxFileChars chars]`r`n"
                $corte = [Math]::Max(0, $MaxFileChars - $marcador.Length)
                $texto = $texto.Substring(0, $corte) + $marcador
            }
        }
    }

    return [pscustomobject]@{
        Text      = $texto
        Truncated = $truncado
        CharCount = $texto.Length
        ByteCount = [System.Text.Encoding]::UTF8.GetByteCount($texto)
    }
}
