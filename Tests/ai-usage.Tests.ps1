# Testes do ai-usage. Rode em processo filho limpo:
#   pwsh -NoProfile -NoLogo -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester <este arquivo>"

BeforeAll {
    $__mod = if ($env:AGENTTOOLS_TEST_MODULE) { $env:AGENTTOOLS_TEST_MODULE } else { Join-Path $PSScriptRoot '../AgentTools.psd1' }
    Import-Module $__mod -Force
    $env:AGENTTOOLS_ICP_LOGDIR = Join-Path $env:TEMP "aiu-tests-$([guid]::NewGuid().ToString('N'))"
    $env:AGENTTOOLS_ICP_NOSTATUS = '1'
    $script:SshAntes = $env:SSH_CONNECTION
    $env:SSH_CONNECTION = $null
    # Backend forçado para o Set-Clipboard mockado: os testes de -Clip valem em qualquer SO.
    $script:ClipAntes = $env:AGENTTOOLS_CLIPBOARD
    $env:AGENTTOOLS_CLIPBOARD = 'setclipboard'

    $global:AiuFixtureJson = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Fixtures/ai-usagebar.sample.json'))
    $global:AiuTesteClip = $null

    # Mocks de módulo válidos para o arquivo inteiro (como no icp.Tests.ps1).
    Mock Set-Clipboard -ModuleName AgentTools { $global:AiuTesteClip = $Value }
    Mock Write-Host -ModuleName AgentTools { }
}

AfterAll {
    if ($env:AGENTTOOLS_ICP_LOGDIR -and (Test-Path $env:AGENTTOOLS_ICP_LOGDIR)) {
        Remove-Item $env:AGENTTOOLS_ICP_LOGDIR -Recurse -Force -ErrorAction Ignore
    }
    $env:SSH_CONNECTION = $script:SshAntes
    $env:AGENTTOOLS_CLIPBOARD = $script:ClipAntes
    Remove-Variable AiuFixtureJson -Scope Global -ErrorAction Ignore
    Remove-Variable AiuTesteClip -Scope Global -ErrorAction Ignore
    Remove-Variable AiuMockJson -Scope Global -ErrorAction Ignore
    Remove-Variable AiuMockExit -Scope Global -ErrorAction Ignore
    Remove-Variable AiuMockErr -Scope Global -ErrorAction Ignore
}

Describe 'ai-usage' {
    Context 'Lazy loading e alias' {
        It 'carrega a ferramenta sob demanda: Test-AgentToolsToolLoaded fica falso no import e verdadeiro após a 1ª chamada' {
            InModuleScope AgentTools { Test-AgentToolsToolLoaded -Name 'ai-usage' | Should -BeFalse }
            # 1ª chamada: com executável inexistente, os arquivos internos são carregados e a coleta falha limpa.
            $errosLazy = $null
            $null = Get-AiUsage -Executable 'agente-fake-inexistente-xyz' -ErrorAction SilentlyContinue -ErrorVariable errosLazy
            $errosLazy.Count | Should -Be 1
            $errosLazy[0].FullyQualifiedErrorId | Should -Match 'AiUsageBarNotFound'
            InModuleScope AgentTools { Test-AgentToolsToolLoaded -Name 'ai-usage' | Should -BeTrue }
            # 2ª chamada: com mocks, a coleta usa a fixture e devolve o resumo.
            $global:AiuMockJson = $global:AiuFixtureJson
            Mock Resolve-AiUsageBarCommand -ModuleName AgentTools { 'ai-usagebar-mock.exe' }
            Mock Get-AiUsageBarPayload -ModuleName AgentTools {
                [pscustomobject]@{ ExitCode = 0; Stdout = $global:AiuMockJson; Stderr = '' }
            }
            Get-AiUsage | Should -Match 'cld'
        }

        It 'o alias aiu resolve para Get-AiUsage' {
            (Get-Alias aiu).Definition | Should -Be 'Get-AiUsage'
            (Get-Command aiu).ResolvedCommand.Name | Should -Be 'Get-AiUsage'
        }
    }

    Context 'Parsing da fixture sanitizada' {
        BeforeAll {
            InModuleScope AgentTools { Import-AgentToolsTool -Name 'ai-usage' }
        }

        It 'normaliza as 5 contas preservando a separação inequívoca, famílias Antigravity e sem sections' {
            InModuleScope AgentTools {
                $dados = $global:AiuFixtureJson | ConvertFrom-Json
                $norm = ConvertFrom-AiUsagePayload -Data $dados
                $norm.Count | Should -Be 5
                ($norm.Id -join ',') | Should -Be 'anthropic,openai,opencode-go,custom:antigravity_a,custom:antigravity_b'
                ($norm.ShortName -join ',') | Should -Be 'cld,codex,ocg,aga,agb'
                ($norm.DisplayName -join ',') | Should -Be 'Claude,OpenAI Codex,OpenCode Go,account-a@example.test,account-b@example.test'
                $totalMetricas = ($norm | ForEach-Object { @($_.Metrics).Count } | Measure-Object -Sum).Sum
                $totalMetricas | Should -Be 15
                foreach ($c in $norm) {
                    $c.PSObject.Properties['Sections'] | Should -BeNullOrEmpty
                }
                $aga = $norm | Where-Object Id -eq 'custom:antigravity_a'
                ($aga.Metrics.Window -join ',') | Should -Be 'Gem 5h,Gem 7d,C&G 5h,C&G 7d'
                $agb = $norm | Where-Object Id -eq 'custom:antigravity_b'
                ($agb.Metrics.Window -join ',') | Should -Be 'Gem 5h,Gem 7d,C&G 5h,C&G 7d'
            }
        }

        It 'extrai resets_in e pacing do detail quando presente (inclusive Resets in sem pacing)' {
            InModuleScope AgentTools {
                $dados = $global:AiuFixtureJson | ConvertFrom-Json
                $norm = ConvertFrom-AiUsagePayload -Data $dados
                $cld = $norm | Where-Object Id -eq 'anthropic'
                ($cld.Metrics.ResetsIn -join ',') | Should -Be '1h54m,3d2h'
                ($cld.Metrics.Pacing -join ',') | Should -Be 'under,under'
                ($cld.Metrics.PacingPoints -join ',') | Should -Be '55,112'
                ($cld.Metrics.ElapsedPercent -join ',') | Should -Be '61,9'
                $ocg = $norm | Where-Object Id -eq 'opencode-go'
                ($ocg.Metrics.ResetsIn -join ',') | Should -Be '4h59m,6d6h,6d8h'
                ($ocg.Metrics.Pacing -join ',') | Should -Be 'over,under,'
            }
        }

        It 'calcula resets_in de reset_at - fetched_at quando o detail vem vazio e preserva UTC sem fetched_at' {
            InModuleScope AgentTools {
                $dados = $global:AiuFixtureJson | ConvertFrom-Json
                $norm = ConvertFrom-AiUsagePayload -Data $dados
                $aga = $norm | Where-Object Id -eq 'custom:antigravity_a'
                ($aga.Metrics[0].ResetsIn) | Should -Be '4h59m'
                ($aga.Metrics[1].ResetsIn) | Should -Be '6d23h'
                ($aga.Metrics[0].ElapsedPercent) | Should -BeNullOrEmpty
                ($aga.Metrics[0].Pacing) | Should -BeNullOrEmpty
                $agb = $norm | Where-Object Id -eq 'custom:antigravity_b'
                ($agb.Metrics[1].ResetsIn) | Should -Be '2d3h'

                # DateTime UTC sem fetched_at não deve sofrer drift de fuso horário local.
                $futuroUtc = [DateTime]::SpecifyKind([DateTime]::UtcNow.AddHours(3).AddMinutes(15), [DateTimeKind]::Utc)
                $resSemFetched = Get-AiUsageResetsIn -ResetAt $futuroUtc -FetchedAt $null
                $resSemFetched | Should -Match '^3h1[45]m$'
            }
        }

        It 'normaliza janelas (inclusive Monthly sem window_secs -> mo), usado/restante e créditos de reset' {
            InModuleScope AgentTools {
                $dados = $global:AiuFixtureJson | ConvertFrom-Json
                $norm = ConvertFrom-AiUsagePayload -Data $dados
                $cld = $norm | Where-Object Id -eq 'anthropic'
                ($cld.Metrics.Window -join ',') | Should -Be '5h,7d'
                $cld.Metrics[0].Percent | Should -Be 6
                $cld.Metrics[0].Remaining | Should -Be 94
                $cld.Credits | Should -Be 2
                $codex = $norm | Where-Object Id -eq 'openai'
                $codex.Credits | Should -Be 1
                $ocg = $norm | Where-Object Id -eq 'opencode-go'
                ($ocg.Metrics.Window -join ',') | Should -Be '5h,7d,mo'
                $ocg.Credits | Should -Be 0
            }
        }
    }

    Context 'Formatos compactos abaixo de 1.000 caracteres' {
        BeforeAll {
            InModuleScope AgentTools { Import-AgentToolsTool -Name 'ai-usage' }
        }
        BeforeEach {
            $global:AiuMockJson = $global:AiuFixtureJson
            Mock Resolve-AiUsageBarCommand -ModuleName AgentTools { 'ai-usagebar-mock.exe' }
            Mock Get-AiUsageBarPayload -ModuleName AgentTools {
                [pscustomobject]@{ ExitCode = 0; Stdout = $global:AiuMockJson; Stderr = '' }
            }
        }

        It 'compact (padrão) sai com menos de 1.000 caracteres e com as 5 contas e famílias Antigravity' {
            $saida = Get-AiUsage
            $saida | Should -BeOfType [string]
            $saida.Length | Should -BeLessThan 1000
            foreach ($short in 'cld', 'codex', 'ocg', 'aga', 'agb') {
                $saida | Should -Match ([regex]::Escape($short))
            }
            $saida | Should -Match ([regex]::Escape('5h 6%/94% in:1h54m e:61% u55'))
            $saida | Should -Match ([regex]::Escape('Gem 5h 15%/85%'))
            $saida | Should -Match ([regex]::Escape('C&G 7d 21%/79%'))
            $saida | Should -Match 'rc:2'
            $saida | Should -Match 'rc:1'
        }

        It 'yaml sai com menos de 1.000 caracteres, conteúdo esperado e sem chaves duplicadas por conta' {
            $saida = Get-AiUsage -Format yaml
            $saida.Length | Should -BeLessThan 1000
            $saida | Should -Match '^-\s+id:\s+anthropic'
            foreach ($short in 'cld', 'codex', 'ocg', 'aga', 'agb') {
                $saida | Should -Match ([regex]::Escape("short: $short"))
            }
            $saida | Should -Match ([regex]::Escape("'5h': 6%/94%"))
            $saida | Should -Match ([regex]::Escape("'Gem 5h': 15%/85%"))
            $saida | Should -Match ([regex]::Escape("'C&G 7d': 21%/79%"))
            $saida | Should -Match 'rc: 2'
            # Verifica que nenhum bloco de conta possui chaves duplicadas em m:.
            foreach ($bloco in ($saida -split '(?m)^(?=- id:)')) {
                $chaves = @([regex]::Matches($bloco, '(?m)^    ([^:]+):') | ForEach-Object { $_.Groups[1].Value })
                $chaves.Count | Should -Be (@($chaves | Select-Object -Unique).Count)
            }
        }

        It 'md sai com menos de 1.000 caracteres, inclui rc e tabela esperada' {
            $saida = Get-AiUsage -Format md
            $saida.Length | Should -BeLessThan 1000
            ($saida -split '\r?\n')[0] | Should -Be '| conta | janela | uso | reset | ritmo |'
            $saida | Should -Match ([regex]::Escape('| cld rc:2 | 5h | 6%/94% | 1h54m | e:61% u55 |'))
            $saida | Should -Match ([regex]::Escape('| aga | Gem 5h |'))
            $saida | Should -Match ([regex]::Escape('| agb | C&G 7d |'))
            foreach ($short in 'cld', 'codex', 'ocg', 'aga', 'agb') {
                $saida | Should -Match ([regex]::Escape("| $short"))
            }
        }

        It 'json sai com menos de 1.000 caracteres, é válido, inclui restante (r) e preserva as 5 contas' {
            $saida = Get-AiUsage -Format json
            $saida.Length | Should -BeLessThan 1000
            $parsed = $saida | ConvertFrom-Json
            @($parsed).Count | Should -Be 5
            ($parsed.id -join ',') | Should -Be 'anthropic,openai,opencode-go,custom:antigravity_a,custom:antigravity_b'
            ($parsed.short -join ',') | Should -Be 'cld,codex,ocg,aga,agb'
            $cld = $parsed | Where-Object id -eq 'anthropic'
            @($cld.m).Count | Should -Be 2
            $cld.rc | Should -Be 2
            $cld.m[0].w | Should -Be '5h'
            $cld.m[0].p | Should -Be 6
            $cld.m[0].r | Should -Be 94
            $cld.m[0].i | Should -Be '1h54m'
            $cld.m[0].e | Should -Be 61
            $cld.m[0].s | Should -Be 'u55'
            $aga = $parsed | Where-Object id -eq 'custom:antigravity_a'
            ($aga.m.w -join ',') | Should -Be 'Gem 5h,Gem 7d,C&G 5h,C&G 7d'
        }
    }

    Context 'Filtro -Provider' {
        BeforeAll {
            InModuleScope AgentTools { Import-AgentToolsTool -Name 'ai-usage' }
        }
        BeforeEach {
            $global:AiuMockJson = $global:AiuFixtureJson
            Mock Resolve-AiUsageBarCommand -ModuleName AgentTools { 'ai-usagebar-mock.exe' }
            Mock Get-AiUsageBarPayload -ModuleName AgentTools {
                [pscustomobject]@{ ExitCode = 0; Stdout = $global:AiuMockJson; Stderr = '' }
            }
        }

        It 'filtra as duas contas Antigravity por brand e é case-insensitive' {
            $saida = Get-AiUsage -Provider 'ANTIGRAVITY'
            $saida | Should -Match 'aga'
            $saida | Should -Match 'agb'
            $saida | Should -Not -Match 'cld'
            $json = (Get-AiUsage -Provider 'antigravity' -Format json) | ConvertFrom-Json
            @($json).Count | Should -Be 2
        }

        It 'filtra por short_name e por display_name' {
            $aga = Get-AiUsage -Provider 'aga'
            $aga | Should -Match 'aga'
            $aga | Should -Not -Match 'agb'
            $disp = Get-AiUsage -Provider 'account-b'
            $disp | Should -Match 'agb'
            $disp | Should -Not -Match 'aga'
        }
    }

    Context '-Clip e regra SSH' {
        BeforeAll {
            InModuleScope AgentTools { Import-AgentToolsTool -Name 'ai-usage' }
        }
        BeforeEach {
            $global:AiuMockJson = $global:AiuFixtureJson
            Mock Resolve-AiUsageBarCommand -ModuleName AgentTools { 'ai-usagebar-mock.exe' }
            Mock Get-AiUsageBarPayload -ModuleName AgentTools {
                [pscustomobject]@{ ExitCode = 0; Stdout = $global:AiuMockJson; Stderr = '' }
            }
        }

        It 'sem SSH_CONNECTION, -Clip chama Set-Clipboard mockado e a saída segue no stdout' {
            $env:SSH_CONNECTION = $null
            $global:AiuTesteClip = $null
            $saida = Get-AiUsage -Clip
            $saida | Should -Not -BeNullOrEmpty
            $global:AiuTesteClip | Should -BeExactly $saida
            Should -Invoke Set-Clipboard -ModuleName AgentTools -Times 1 -Exactly -Scope It
        }

        It 'com SSH_CONNECTION preenchida, -Clip é ignorado e a saída vai apenas para o stdout' {
            $env:SSH_CONNECTION = '203.0.113.7 51234 198.51.100.9 22'
            $global:AiuTesteClip = $null
            $saida = Get-AiUsage -Clip
            $saida | Should -Not -BeNullOrEmpty
            $global:AiuTesteClip | Should -BeNullOrEmpty
            Should -Invoke Set-Clipboard -ModuleName AgentTools -Times 0 -Exactly -Scope It
        }

        It 'sem -Clip, Set-Clipboard nunca é chamado' {
            $env:SSH_CONNECTION = $null
            $global:AiuTesteClip = $null
            Get-AiUsage | Should -Not -BeNullOrEmpty
            Should -Invoke Set-Clipboard -ModuleName AgentTools -Times 0 -Exactly -Scope It
        }
    }

    Context 'Falhas limpas e contrato' {
        BeforeAll {
            InModuleScope AgentTools { Import-AgentToolsTool -Name 'ai-usage' }
        }
        It 'com ai-usagebar ausente, Write-Error limpo com AiUsageBarNotFound' {
            Mock Resolve-AiUsageBarCommand -ModuleName AgentTools { $null }
            $erros = $null
            $saida = Get-AiUsage -ErrorAction SilentlyContinue -ErrorVariable erros
            $saida | Should -BeNullOrEmpty
            $erros.Count | Should -Be 1
            $erros[0].FullyQualifiedErrorId | Should -Match 'AiUsageBarNotFound'
            $erros[0].Exception.Message | Should -Match 'ai-usagebar'
        }

        It 'com exit code diferente de 0, Write-Error limpo com AiUsageBarExecutionFailed e stderr mascarado' {
            Mock Resolve-AiUsageBarCommand -ModuleName AgentTools { 'ai-usagebar-mock.exe' }
            Mock Get-AiUsageBarPayload -ModuleName AgentTools {
                [pscustomobject]@{ ExitCode = 3; Stdout = ''; Stderr = ("falha auth user@example.test " + 'gh' + 'p_' + ('A' * 24)) }
            }
            $erros = $null
            $saida = Get-AiUsage -ErrorAction SilentlyContinue -ErrorVariable erros
            $saida | Should -BeNullOrEmpty
            $erros.Count | Should -Be 1
            $erros[0].FullyQualifiedErrorId | Should -Match 'AiUsageBarExecutionFailed'
            $erros[0].Exception.Message | Should -Match 'exit 3'
            $erros[0].Exception.Message | Should -Not -Match 'user@example\.test'
            $erros[0].Exception.Message | Should -Not -Match ('gh' + 'p_' + ('A' * 24))
        }

        It 'com JSON inválido, Write-Error limpo com AiUsageBarInvalidJson' {
            Mock Resolve-AiUsageBarCommand -ModuleName AgentTools { 'ai-usagebar-mock.exe' }
            Mock Get-AiUsageBarPayload -ModuleName AgentTools {
                [pscustomobject]@{ ExitCode = 0; Stdout = 'isso não é json {'; Stderr = '' }
            }
            $tudo = @(Get-AiUsage -ErrorAction Continue 2>&1)
            @($tudo | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) | Should -BeNullOrEmpty
            $erros = @($tudo | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
            $erros.Count | Should -Be 1
            $erros[0].FullyQualifiedErrorId | Should -Match 'AiUsageBarInvalidJson'
        }

        It 'mascara a mensagem da exceção do ConvertFrom-Json (fail-closed)' {
            Mock Resolve-AiUsageBarCommand -ModuleName AgentTools { 'ai-usagebar-mock.exe' }
            Mock Get-AiUsageBarPayload -ModuleName AgentTools {
                [pscustomobject]@{ ExitCode = 0; Stdout = '{}'; Stderr = '' }
            }
            Mock ConvertFrom-Json -ModuleName AgentTools { throw ('gh' + 'p_' + ('z' * 30) + ' falhou') }
            $tudo = @(Get-AiUsage -ErrorAction Continue 2>&1)
            $erro = @($tudo | Where-Object { $_.FullyQualifiedErrorId -match 'AiUsageBarInvalidJson' })
            $erro.Count | Should -Be 1
            $erro[0].Exception.Message | Should -Match '\[segredo ocultado: github\] falhou'
            $erro[0].Exception.Message | Should -Not -Match ('z' * 10)
        }

        It 'com -ErrorAction Stop, chaves que diferem só por maiúsculas geram um único erro' {
            Mock Resolve-AiUsageBarCommand -ModuleName AgentTools { 'ai-usagebar-mock.exe' }
            Mock Get-AiUsageBarPayload -ModuleName AgentTools {
                [pscustomobject]@{ ExitCode = 0; Stdout = '{"a":1,"A":2}'; Stderr = '' }
            }
            $mensagem = $null
            try { Get-AiUsage -ErrorAction Stop }
            catch { $mensagem = $_.Exception.Message }
            [regex]::Matches($mensagem, 'não é JSON válido').Count | Should -Be 1
        }

        It 'chave repetida descartada pelo ConvertFrom-Json não invalida o payload' {
            Mock Resolve-AiUsageBarCommand -ModuleName AgentTools { 'ai-usagebar-mock.exe' }
            Mock Get-AiUsageBarPayload -ModuleName AgentTools {
                $json = '{"schema_version":1,"metadata":{"a":1,"A":2},"metadata":{},"entries":[]}'
                [pscustomobject]@{ ExitCode = 0; Stdout = $json; Stderr = '' }
            }
            Get-AiUsage -ErrorAction Stop | Should -BeExactly '(nenhuma conta)'
        }

        It 'chaves que diferem só por maiúsculas não vazam em saída, -ErrorVariable nem $Error' {
            Mock Resolve-AiUsageBarCommand -ModuleName AgentTools { 'ai-usagebar-mock.exe' }
            $tokenFalso = 'gh' + 'p_' + ('z' * 30)
            $global:AiuMockJson = '{"' + $tokenFalso + 'a": 1, "' + $tokenFalso + 'A": 2}'
            Mock Get-AiUsageBarPayload -ModuleName AgentTools {
                [pscustomobject]@{ ExitCode = 0; Stdout = $global:AiuMockJson; Stderr = '' }
            }
            $global:Error.Clear()
            $capturados = $null
            $tudo = @(Get-AiUsage -ErrorAction Continue -ErrorVariable capturados 2>&1)
            @($tudo | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) | Should -BeNullOrEmpty
            $tudo[0].FullyQualifiedErrorId | Should -Match 'AiUsageBarInvalidJson'
            $registrado = (@($tudo) + @($capturados) + @($global:Error) | ForEach-Object { [string]$_ }) -join "`n"
            $registrado | Should -Not -Match ('z' * 10)
        }

        It 'com stdout vazio e exit 0, Write-Error limpo com AiUsageBarInvalidJson' {
            Mock Resolve-AiUsageBarCommand -ModuleName AgentTools { 'ai-usagebar-mock.exe' }
            Mock Get-AiUsageBarPayload -ModuleName AgentTools {
                [pscustomobject]@{ ExitCode = 0; Stdout = ''; Stderr = '' }
            }
            $erros = $null
            $saida = Get-AiUsage -ErrorAction SilentlyContinue -ErrorVariable erros
            $saida | Should -BeNullOrEmpty
            $erros.Count | Should -Be 1
            $erros[0].FullyQualifiedErrorId | Should -Match 'AiUsageBarInvalidJson'
        }

        It 'com payload fora do contrato (null, {}, schema_version=2), Write-Error limpo com AiUsageBarInvalidContract' {
            Mock Resolve-AiUsageBarCommand -ModuleName AgentTools { 'ai-usagebar-mock.exe' }
            foreach ($invalido in @('null', '{}', '{"schema_version":2,"entries":[]}')) {
                $global:AiuMockJson = $invalido
                Mock Get-AiUsageBarPayload -ModuleName AgentTools {
                    [pscustomobject]@{ ExitCode = 0; Stdout = $global:AiuMockJson; Stderr = '' }
                }
                $erros = $null
                $saida = Get-AiUsage -ErrorAction SilentlyContinue -ErrorVariable erros
                $saida | Should -BeNullOrEmpty
                $erros.Count | Should -Be 1
                $erros[0].FullyQualifiedErrorId | Should -Match 'AiUsageBarInvalidContract'
            }
        }
    }

    Context 'Captura nativa em UTF-8 (sem mock de Get-AiUsageBarPayload)' {
        It 'preserva pacing com símbolo · mesmo quando Console::OutputEncoding está em CP850' -Skip:(-not $IsWindows) {
            $tmpDir = Join-Path $env:TEMP ("aiu-cmd-test-" + [guid]::NewGuid().ToString('N'))
            $null = New-Item -ItemType Directory -Path $tmpDir -Force
            $jsonPath = Join-Path $tmpDir 'payload.json'
            $cmdPath = Join-Path $tmpDir 'fake-ai-usagebar.cmd'
            $payloadUtf8 = '{"schema_version":1,"entries":[{"id":"anthropic","brand":"anthropic","name":"anthropic","display_name":"Claude","short_name":"cld","plan":"Pro","status":"ready","stale":false,"error":null,"fetched_at":"2026-12-07T17:25:10Z","metrics":[{"label":"Session (5h)","percent":6,"detail":"Resets in 1h 54m · 61% elapsed · 55pts under","reset_at":"2026-12-07T19:20:00Z","window_secs":18000}]}]}'
            [System.IO.File]::WriteAllText($jsonPath, $payloadUtf8, [System.Text.UTF8Encoding]::new($false))
            [System.IO.File]::WriteAllText($cmdPath, "@echo off`r`ntype `"$jsonPath`"`r`n", [System.Text.Encoding]::ASCII)

            $encAntes = [Console]::OutputEncoding
            try {
                [System.Text.Encoding]::RegisterProvider([System.Text.CodePagesEncodingProvider]::Instance)
                [Console]::OutputEncoding = [System.Text.Encoding]::GetEncoding(850)
                $saida = Get-AiUsage -Executable $cmdPath
                $saida | Should -Match ([regex]::Escape('5h 6%/94% in:1h54m e:61% u55'))
            }
            finally {
                [Console]::OutputEncoding = $encAntes
                Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction Ignore
            }
        }
    }

    Context 'Entradas com problema (erro, stale, status, saneamento e percent nulo)' {
        BeforeAll {
            InModuleScope AgentTools { Import-AgentToolsTool -Name 'ai-usage' }
        }
        It 'sinaliza erro saneado (sem quebras de linha, pipes, segredos ou e-mails) sem abortar as demais contas' {
            $segredo = 'gh' + 'p_' + ('B' * 24)
            $global:AiuMockJson = "{`"schema_version`":1,`"entries`":[{`"id`":`"bom`",`"brand`":`"b`",`"name`":`"b`",`"display_name`":`"Bom`",`"short_name`":`"bom`",`"plan`":`"P`",`"status`":`"ready`",`"stale`":false,`"error`":null,`"fetched_at`":`"2026-12-07T17:25:10Z`",`"metrics`":[{`"label`":`"Session (5h)`",`"percent`":10,`"window_secs`":18000,`"reset_at`":`"2026-12-07T19:25:10Z`",`"detail`":`"Resets in 2h 0m · 40% elapsed · 10pts under`"}]},{`"id`":`"ruim`",`"brand`":`"r`",`"name`":`"r`",`"display_name`":`"Ruim`",`"short_name`":`"ruim`",`"plan`":`"P`",`"status`":`"ready`",`"stale`":false,`"error`":`"erro | linha1\nlinha2 user@example.test $segredo`",`"fetched_at`":`"2026-12-07T17:25:10Z`",`"metrics`":[]}]}"
            Mock Resolve-AiUsageBarCommand -ModuleName AgentTools { 'ai-usagebar-mock.exe' }
            Mock Get-AiUsageBarPayload -ModuleName AgentTools {
                [pscustomobject]@{ ExitCode = 0; Stdout = $global:AiuMockJson; Stderr = '' }
            }
            $compact = Get-AiUsage
            $compact | Should -Match ([regex]::Escape('bom P | 5h 10%/90% in:2h0m e:40% u10'))
            $compact | Should -Match ([regex]::Escape('ruim P [erro]'))
            ($compact -split "`n").Count | Should -Be 2
            $compact | Should -Not -Match 'user@example\.test'
            $compact | Should -Not -Match ([regex]::Escape($segredo))

            $md = Get-AiUsage -Format md
            $md | Should -Match ([regex]::Escape('\|'))
            $md | Should -Not -Match 'user@example\.test'

            $yaml = Get-AiUsage -Format yaml
            $yaml | Should -Not -Match 'user@example\.test'
            $yaml | Should -Not -Match ([regex]::Escape($segredo))
        }

        It 'escapa barra invertida no YAML com apenas duas barras e saneia plan e status' {
            $global:AiuMockJson = '{"schema_version":1,"entries":[{"id":"e1","brand":"e","name":"e","display_name":"E1","short_name":"e1","plan":"Pro\nuser@example.test","status":"bad\nstatus","stale":false,"error":"D:\\tmp\\x","fetched_at":"2026-12-07T17:25:10Z","metrics":[]}]}'
            Mock Resolve-AiUsageBarCommand -ModuleName AgentTools { 'ai-usagebar-mock.exe' }
            Mock Get-AiUsageBarPayload -ModuleName AgentTools {
                [pscustomobject]@{ ExitCode = 0; Stdout = $global:AiuMockJson; Stderr = '' }
            }
            $compact = Get-AiUsage
            ($compact -split "`n").Count | Should -Be 1
            $compact | Should -Not -Match 'user@example\.test'
            $yaml = Get-AiUsage -Format yaml
            $yaml | Should -Match ([regex]::Escape('msg: "D:\\tmp\\x"'))
            $yaml | Should -Not -Match ([regex]::Escape('D:\\\\tmp'))
            $yaml | Should -Not -Match 'user@example\.test'
        }

        It 'quando o executável falha ao iniciar (ex.: .exe corrompido), retorna AiUsageBarExecutionFailed limpo' {
            $tmpExe = Join-Path $env:TEMP ("aiu-bad-" + [guid]::NewGuid().ToString('N') + '.exe')
            try {
                [System.IO.File]::WriteAllText($tmpExe, 'not-a-valid-pe-binary', [System.Text.Encoding]::ASCII)
                $tudo = @(Get-AiUsage -Executable $tmpExe -ErrorAction Continue 2>&1)
                @($tudo | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) | Should -BeNullOrEmpty
                $erros = @($tudo | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
                $erros.Count | Should -Be 1
                $erros[0].FullyQualifiedErrorId | Should -Match 'AiUsageBarExecutionFailed'
            }
            finally {
                Remove-Item -LiteralPath $tmpExe -Force -ErrorAction Ignore
            }
        }

        It 'sinaliza stale preservando métricas no md, inclui conta ready vazia e trata percent nulo' {
            $global:AiuMockJson = '{"schema_version":1,"entries":[{"id":"a1","brand":"a","name":"a","display_name":"A1","short_name":"a1","plan":"P","status":"ready","stale":true,"error":null,"fetched_at":"2026-12-07T17:25:10Z","metrics":[{"label":"Session (5h)","percent":null,"window_secs":18000,"reset_at":"2026-12-07T19:25:10Z","detail":""}]},{"id":"a2","brand":"a","name":"a","display_name":"A2","short_name":"a2","plan":"P","status":"ready","stale":false,"error":null,"fetched_at":"2026-12-07T17:25:10Z","metrics":[]}]}'
            Mock Resolve-AiUsageBarCommand -ModuleName AgentTools { 'ai-usagebar-mock.exe' }
            Mock Get-AiUsageBarPayload -ModuleName AgentTools {
                [pscustomobject]@{ ExitCode = 0; Stdout = $global:AiuMockJson; Stderr = '' }
            }
            $compact = Get-AiUsage
            $compact | Should -Match ([regex]::Escape('a1 P [stale] | 5h ?%/?%'))
            $md = Get-AiUsage -Format md
            $md | Should -Match ([regex]::Escape('| a1 [stale] | 5h | ?%/?% |'))
            $md | Should -Match ([regex]::Escape('| a2 | - | - | - | - |'))
        }
    }

    Context 'Compatibilidade com icp' {
        BeforeAll {
            InModuleScope AgentTools { Import-AgentToolsTool -Name 'ai-usage' }
        }
        BeforeEach {
            $global:AiuMockJson = $global:AiuFixtureJson
            Mock Resolve-AiUsageBarCommand -ModuleName AgentTools { 'ai-usagebar-mock.exe' }
            Mock Get-AiUsageBarPayload -ModuleName AgentTools {
                [pscustomobject]@{ ExitCode = 0; Stdout = $global:AiuMockJson; Stderr = '' }
            }
        }

        It 'aiu entrega exatamente uma string limpa no pipeline' {
            $sai = @(aiu)
            $sai.Count | Should -Be 1
            $sai[0] | Should -BeOfType [string]
            $sai[0] | Should -Not -Match '[\r]'
        }

        It 'icp { aiu } captura o resumo completo no relatório, sem truncamento' {
            $env:SSH_CONNECTION = $null
            $global:AiuTesteClip = $null
            icp -NoStatus -Raw { aiu }
            $rel = [string]$global:AiuTesteClip
            $rel | Should -Match 'cld'
            $rel | Should -Match 'agb'
            $rel | Should -Match ([regex]::Escape('Gem 5h 15%/85%'))
            $rel | Should -Match ([regex]::Escape('C&G 7d 61%/39%'))
            $rel | Should -Match 'rc:2'
        }
    }

    Context 'Fixture sanitizada' {
        It 'existe, tem mais de 6.000 caracteres e não contém dados pessoais' {
            $caminho = Join-Path $PSScriptRoot 'Fixtures/ai-usagebar.sample.json'
            Test-Path -LiteralPath $caminho -PathType Leaf | Should -BeTrue
            $bruto = [IO.File]::ReadAllText($caminho)
            $bruto.Length | Should -BeGreaterThan 6000
            $bruto | Should -Match 'account-a@example\.test'
            $bruto | Should -Match 'account-b@example\.test'
            $bruto | Should -Not -Match 'C:\\Users'
            $bruto | Should -Not -Match '[A-Za-z]:\\'
            ($bruto -replace 'account-[ab]@example\.test', '') | Should -Not -Match '@'
        }
    }
}

Describe 'Issue 19 - regressões' {
    BeforeAll {
        Import-Module "$PSScriptRoot/../AgentTools.psd1" -Force
        InModuleScope AgentTools { Import-AgentToolsTool -Name 'ai-usage' }
    }
    It 'cita escalares ambíguos como strings' {
        InModuleScope AgentTools {
            foreach ($valor in @('true', 'FALSE', 'null', '123', '1.5', '1e3')) {
                ConvertTo-AiUsageYamlScalar $valor | Should -Be "'$valor'"
            }
            ConvertTo-AiUsageYamlScalar 'plano' | Should -Be 'plano'
        }
    }
    It 'preserva under, over e ahead no formato compacto' {
        InModuleScope AgentTools {
            foreach ($caso in @(@('under', 'u'), @('over', 'o'), @('ahead', 'a'))) {
                $metrica = ConvertFrom-AiUsageMetric -Metric ([pscustomobject]@{ detail = "Resets in 1h · 25% elapsed · 18pts $($caso[0])" })
                $metrica.ElapsedPercent | Should -Be 25
                Get-AiUsagePaceToken $metrica | Should -Be "$($caso[1])18"
            }
        }
    }
    It 'não expõe valor numérico inválido na exceção' {
        InModuleScope AgentTools {
            $d = [pscustomobject]@{ entries = @([pscustomobject]@{ reset_credits = [pscustomobject]@{ available = 'valor-sensivel' } }) }
            $resultado = ConvertFrom-AiUsagePayload $d -ErrorAction SilentlyContinue
            $resultado[0].Credits | Should -BeNullOrEmpty
            ConvertTo-AiUsageSafeInteger 42.5 | Should -Be 42
            ConvertTo-AiUsageSafeInteger 'valor-sensivel' | Should -BeNullOrEmpty
        }
    }
    It 'usa instalação local apenas para o nome padrão ausente do PATH' -Skip:(-not $IsWindows) {
        InModuleScope AgentTools {
            $anterior = $env:LOCALAPPDATA
            $env:LOCALAPPDATA = Join-Path $env:TEMP ([guid]::NewGuid().ToString('N'))
            try {
                $dir = Join-Path $env:LOCALAPPDATA 'Programs/ai-usagebar'
                $null = New-Item -ItemType Directory -Path $dir -Force
                $exe = Join-Path $dir 'ai-usagebar.exe'
                [IO.File]::WriteAllText($exe, '')
                Mock Get-Command { $null }
                Resolve-AiUsageBarCommand 'ai-usagebar' | Should -Be $exe
                Resolve-AiUsageBarCommand 'inexistente' | Should -BeNullOrEmpty
            } finally { Remove-Item -LiteralPath $env:LOCALAPPDATA -Recurse -Force; $env:LOCALAPPDATA = $anterior }
        }
    }
    It 'interrompe processo travado e retorna erro de timeout' -Skip:(-not $IsWindows) {
        $arquivo = Join-Path $env:TEMP ("aiu-timeout-" + [guid]::NewGuid().ToString('N') + '.cmd')
        try {
            [IO.File]::WriteAllText($arquivo, "@echo off`r`nping -n 10 127.0.0.1 >nul`r`n")
            { Get-AiUsage -Executable $arquivo -TimeoutSeconds 1 -ErrorAction Stop } | Should -Throw '*tempo limite*'
        } finally { Remove-Item -LiteralPath $arquivo -Force }
    }
}

Describe 'Issue 19 - regressões da revisão' {
    BeforeAll {
        Import-Module "$PSScriptRoot/../AgentTools.psd1" -Force
        InModuleScope AgentTools { Import-AgentToolsTool -Name 'ai-usage' }
    }
    It 'não inventa percentual para número inválido ou vazio' {
        InModuleScope AgentTools {
            foreach ($valor in @('segredo-numerico', '')) {
                $m = ConvertFrom-AiUsageMetric ([pscustomobject]@{ percent = $valor }) -ErrorAction SilentlyContinue
                $m.Percent | Should -BeNullOrEmpty
                $m.Remaining | Should -BeNullOrEmpty
            }
            (ConvertFrom-AiUsageMetric ([pscustomobject]@{ percent = 42.5 })).Percent | Should -Be 42
        }
    }
    It 'não registra data inválida no histórico de erros' {
        InModuleScope AgentTools {
            $antes = $Error.Count
            ConvertTo-AiUsageUtcOffset 'data-sensivel-invalida' | Should -BeNullOrEmpty
            $Error.Count | Should -Be $antes
        }
    }
    It 'fallback do Resolve-AiUsageBarCommand não registra erro silencioso em $Error (regressão Ignore vs SilentlyContinue)' {
        InModuleScope AgentTools {
            $anterior = $env:LOCALAPPDATA
            $pathAnterior = $env:PATH
            $base = Join-Path $env:TEMP ("aiu-fallback-" + [guid]::NewGuid().ToString('N'))
            try {
                $env:PATH = ''
                $env:LOCALAPPDATA = $base
                if ($IsWindows) {
                    $dir = Join-Path $base 'Programs/ai-usagebar'
                    $null = New-Item -ItemType Directory -Path $dir -Force
                    $exe = Join-Path $dir 'ai-usagebar.exe'
                    [IO.File]::WriteAllText($exe, '')
                }
                $global:Error.Clear()
                Resolve-AiUsageBarCommand 'executável-inexistente-aiu-testes' | Should -BeNullOrEmpty
                if ($IsWindows) { Resolve-AiUsageBarCommand 'ai-usagebar' | Should -BeExactly $exe }
                else { Resolve-AiUsageBarCommand 'ai-usagebar' | Should -BeNullOrEmpty }
                $global:Error.Count | Should -BeExactly 0
            }
            finally {
                $env:LOCALAPPDATA = $anterior
                $env:PATH = $pathAnterior
                if (Test-Path -LiteralPath $base) { Remove-Item -LiteralPath $base -Recurse -Force }
            }
        }
    }
    It 'limita também a leitura quando um descendente mantém o pipe aberto' -Skip:(-not $IsWindows) {
        $arquivo = Join-Path $env:TEMP ("aiu-pipe-" + [guid]::NewGuid().ToString('N') + '.cmd')
        try {
            [IO.File]::WriteAllText($arquivo, "@echo off`r`nstart /b ping -n 6 127.0.0.1`r`n")
            $inicio = [Diagnostics.Stopwatch]::StartNew()
            { Get-AiUsage -Executable $arquivo -TimeoutSeconds 1 -ErrorAction Stop } | Should -Throw '*tempo limite*'
            $inicio.Elapsed.TotalSeconds | Should -BeLessThan 4
        } finally { Remove-Item -LiteralPath $arquivo -Force }
    }
    It 'executa arquivo ps1 informado explicitamente' {
        $arquivo = Join-Path $env:TEMP ("aiu-script-" + [guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [IO.File]::WriteAllText($arquivo, "'{0}'" -f '{"schema_version":1,"entries":[]}')
            Get-AiUsage -Executable $arquivo | Should -Be '(nenhuma conta)'
        } finally { Remove-Item -LiteralPath $arquivo -Force }
    }
    It 'executa o cmd correto em diretório com vírgula' -Skip:(-not $IsWindows) {
        $base = Join-Path $env:TEMP ("aiu-pontuacao-" + [guid]::NewGuid().ToString('N'))
        try {
            $dir = Join-Path $base 'a,b'
            $null = New-Item -ItemType Directory -Path $dir -Force
            $arquivo = Join-Path $dir 'fake.cmd'
            [IO.File]::WriteAllText($arquivo, '@echo {"schema_version":1,"entries":[]}')
            Get-AiUsage -Executable $arquivo | Should -Be '(nenhuma conta)'
        } finally { Remove-Item -LiteralPath $base -Recurse -Force }
    }
    It 'recusa metacaracteres em caminho de script cmd' -Skip:(-not $IsWindows) {
        InModuleScope AgentTools {
            $r = Get-AiUsageBarPayload -CommandPath 'C:\temp\a&b.cmd' -TimeoutSeconds 1
            $r.ExitCode | Should -Be 1
            $r.Stderr | Should -Match 'caracteres não permitidos'
        }
    }
}
