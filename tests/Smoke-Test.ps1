[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$nl = [Environment]::NewLine
$fakePaths = New-Object System.Collections.Generic.List[string]

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function Stop-FakeProcess {
    param([string]$Path)
    if (-not $Path) { return }
    Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
        Where-Object { $_.ExecutablePath -eq $Path } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

$portProbe = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
$portProbe.Start()
$port = $portProbe.LocalEndpoint.Port
$portProbe.Stop()

$stopFile = Join-Path $env:TEMP ('reagy-smoke-stop-' + [guid]::NewGuid().ToString('N'))
$proxyJob = Start-Job -ArgumentList $port, $stopFile -ScriptBlock {
    param($PortNumber, $StopFile)
    $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $PortNumber)
    $listener.Start()
    try {
        while (-not (Test-Path -LiteralPath $StopFile)) {
            if (-not $listener.Pending()) {
                Start-Sleep -Milliseconds 100
                continue
            }
            $client = $listener.AcceptTcpClient()
            try {
                $stream = $client.GetStream()
                $reader = New-Object System.IO.StreamReader($stream)
                $null = $reader.ReadLine()
                while ($true) {
                    $line = $reader.ReadLine()
                    if ($null -eq $line -or $line -eq '') { break }
                }
                $body = 'ok'
                $response = "HTTP/1.1 200 OK" + [char]13 + [char]10 + 'Content-Type: text/plain' + [char]13 + [char]10 + 'Content-Length: 2' + [char]13 + [char]10 + 'Connection: close' + [char]13 + [char]10 + [char]13 + [char]10 + $body
                $bytes = [System.Text.Encoding]::ASCII.GetBytes($response)
                $stream.Write($bytes, 0, $bytes.Length)
                $stream.Flush()
            } finally {
                $client.Close()
            }
        }
    } finally {
        $listener.Stop()
    }
}

Start-Sleep -Milliseconds 500
$proxyUrl = "http://127.0.0.1:$port"
$powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

try {
    $guiExe = Join-Path $root 'Antigravity-Proxy.exe'
    $output = & $guiExe -ProxyUrl $proxyUrl -ProbeUrl http://example.com/ -TargetPath $env:ComSpec -DryRun '--user-data-dir=C:/reagy-smoke' 2>&1
    $exitCode = $LASTEXITCODE
    $text = $output -join $nl
    Assert-True ($exitCode -eq 0) "GUI DryRun failed with exit code $exitCode. Output: $text"
    Assert-True ($text -match '\[dry-run\] target\s+= Antigravity \(Gui\)') 'GUI DryRun did not report the expected target.'
    Assert-True ($text -match '\[dry-run\] tree\s+= \d+ process\(es\)') 'GUI DryRun did not report the process tree size.'
    Assert-True ($text -match '--user-data-dir=C:/reagy-smoke') 'GUI entry .exe dropped a trailing target argument.'

    Write-Host 'PASS: proxy probe and GUI DryRun through Antigravity-Proxy.exe'
    Write-Host 'RUN: AgyCli target resolution and DryRun'

    $agyOutput = & (Join-Path $root 'Agy-Proxy.exe') -ReagyProxyUrl $proxyUrl -ReagyNoProbe -ReagyDryRun 2>&1
    $agyExit = $LASTEXITCODE
    $agyText = $agyOutput -join $nl
    Assert-True ($agyExit -eq 0) "AgyCli dry run failed with exit code $agyExit. Output: $agyText"
    Assert-True ($agyText -match '\[dry-run\] target\s+= AgyCli \(Cli\)') "AgyCli dry run did not report AgyCli (Cli). Output: $agyText"
    Assert-True ($agyText -match 'agy\.exe') "AgyCli dry run did not resolve agy.exe. Output: $agyText"

    Write-Host 'PASS: AgyCli target resolution and DryRun'
    Write-Host 'RUN: ChatGPT desktop target resolution and DryRun'

    $gptExe = Join-Path $root 'ChatGPT-Proxy.exe'
    $gptOutput = & $gptExe -ProxyUrl $proxyUrl -NoProbe -DryRun -TargetPath $env:ComSpec 2>&1
    $gptExit = $LASTEXITCODE
    $gptText = $gptOutput -join $nl
    Assert-True ($gptExit -eq 0) "ChatGPT-Proxy.exe dry run failed with exit code $gptExit. Output: $gptText"
    Assert-True ($gptText -match '\[dry-run\] target\s+= ChatGPT \(Gui\)') "ChatGPT-Proxy.exe did not report ChatGPT (Gui). Output: $gptText"
    Assert-True ($gptText -match '--proxy-server=') 'ChatGPT-Proxy.exe did not pass --proxy-server.'
    Assert-True ($gptText -match 'ELECTRON_GET_USE_PROXY') 'ChatGPT-Proxy.exe did not set ELECTRON_GET_USE_PROXY.'

    . (Join-Path $root 'reagy-targets.ps1')
    $detectedChatGpt = Find-TargetExecutable -TargetName 'ChatGPT'
    if ($detectedChatGpt) {
        $gptRealOut = & $gptExe -ProxyUrl $proxyUrl -NoProbe -DryRun 2>&1
        $gptRealExit = $LASTEXITCODE
        $gptRealText = $gptRealOut -join $nl
        Assert-True ($gptRealExit -eq 0) "ChatGPT-Proxy.exe auto-discovery dry run failed with exit code $gptRealExit. Output: $gptRealText"
        Assert-True ($gptRealText -match '\[dry-run\] target\s+= ChatGPT \(Gui\)') "ChatGPT-Proxy.exe auto-discovery did not report ChatGPT (Gui). Output: $gptRealText"
        Assert-True ($gptRealText -match '\[dry-run\] path\s+= .+(ChatGPT|chatgpt-desktop|Codex)\.exe') "ChatGPT-Proxy.exe did not resolve a ChatGPT executable. Output: $gptRealText"
    }

    Write-Host 'PASS: ChatGPT desktop target resolution and DryRun'
    Write-Host 'RUN: Gemini Windows system proxy handling'

    function Invoke-GeminiDryRun {
        param([int]$ProxyEnable, [string]$RequestedProxy = $proxyUrl)
        $geminiTestSystemProxy = 'http=127.0.0.1:1;https=' + $proxyUrl.Substring('http://'.Length)
        function Get-ItemProperty {
            [pscustomobject]@{
                ProxyEnable = $ProxyEnable
                ProxyServer = $geminiTestSystemProxy
                ProxyOverride = 'localhost;127.0.0.1'
            }
        }
        & (Join-Path $root 'launch-gemini.ps1') -SystemProxy -ProxyUrl $RequestedProxy -NoProbe -DryRun -TargetPath $env:ComSpec --test-argument 6>&1
    }

    $geminiText = (Invoke-GeminiDryRun -ProxyEnable 1) -join $nl
    Assert-True ($LASTEXITCODE -eq 0) "Gemini system proxy DryRun failed: $geminiText"
    Assert-True ($geminiText -match '\[dry-run\] target\s+= Gemini \(Gui\)') 'Gemini was not resolved as a GUI target.'
    Assert-True ($geminiText -match '\[system-proxy\]') 'Gemini did not select the system HTTPS proxy.'
    Assert-True ($geminiText -match '\[dry-run\] args\s+= --test-argument') 'Gemini lost its target argument.'
    Assert-True ($geminiText -notmatch '--proxy-server=|ELECTRON_GET_USE_PROXY') 'Gemini got an injected proxy setting.'
    $geminiDisabled = (Invoke-GeminiDryRun -ProxyEnable 0) -join $nl
    Assert-True ($LASTEXITCODE -eq 3 -and $geminiDisabled -match 'requires an existing Windows system proxy') 'Gemini accepted a process proxy while the system proxy was disabled.'
    $geminiMismatch = (Invoke-GeminiDryRun -ProxyEnable 1 -RequestedProxy 'http://127.0.0.1:1') -join $nl
    Assert-True ($LASTEXITCODE -eq 3 -and $geminiMismatch -match 'uses the Windows system proxy') "Gemini did not reject the mismatched endpoint as expected: $geminiMismatch"

    Write-Host 'PASS: Gemini Windows system proxy handling'
    Write-Host 'RUN: experimental GUI adapters (Claude App / Grok App)'

    foreach ($case in @(
        @{ Exe = 'Claude-App-Proxy.exe'; Target = 'ClaudeApp' },
        @{ Exe = 'Grok-App-Proxy.exe';   Target = 'GrokApp' }
    )) {
        $output = & (Join-Path $root $case.Exe) -ProxyUrl $proxyUrl -NoProbe -DryRun -TargetPath $env:ComSpec 2>&1
        $exitCode = $LASTEXITCODE
        $text = $output -join $nl
        Assert-True ($exitCode -eq 0) "$($case.Exe) dry run failed with exit code $exitCode. Output: $text"
        Assert-True ($text -match ("\[dry-run\] target\s+= " + $case.Target + " \(Gui\)")) "$($case.Exe) did not report the $($case.Target) GUI target."
        Assert-True ($text -match '--proxy-server=') "$($case.Exe) did not pass --proxy-server."
        Assert-True ($text -match 'ELECTRON_GET_USE_PROXY') "$($case.Exe) did not set ELECTRON_GET_USE_PROXY."
    }

    Write-Host 'PASS: experimental GUI adapters (Claude App / Grok App)'
    Write-Host 'RUN: legacy .cmd launchers (including Grok App / Claude App)'

    foreach ($cmdCase in @(
        @{ Cmd = 'Antigravity-Proxy.cmd'; Target = 'Antigravity'; Kind = 'Gui'; Prefix = '' },
        @{ Cmd = 'Agy-Proxy.cmd';         Target = 'AgyCli';      Kind = 'Cli'; Prefix = 'Reagy' },
        @{ Cmd = 'ChatGPT-Proxy.cmd';     Target = 'ChatGPT';     Kind = 'Gui'; Prefix = '' },
        @{ Cmd = 'Claude-App-Proxy.cmd';  Target = 'ClaudeApp';   Kind = 'Gui'; Prefix = '' },
        @{ Cmd = 'Grok-App-Proxy.cmd';    Target = 'GrokApp';     Kind = 'Gui'; Prefix = '' },
        @{ Cmd = 'Codex-Proxy.cmd';       Target = 'CodexCli';    Kind = 'Cli'; Prefix = 'Reagy' }
    )) {
        $cmdFile = Join-Path $root ('_cmd-legacy\' + $cmdCase.Cmd)
        Assert-True (Test-Path -LiteralPath $cmdFile -PathType Leaf) "Missing legacy cmd: $cmdFile"
        $cmdLine = '"{0}" -{1}ProxyUrl {2} -{1}NoProbe -{1}DryRun -{1}TargetPath "{3}" < NUL' -f $cmdFile, $cmdCase.Prefix, $proxyUrl, $env:ComSpec
        $output = & $env:ComSpec /d /c $cmdLine 2>&1
        $exitCode = $LASTEXITCODE
        $text = $output -join $nl
        Assert-True ($exitCode -eq 0) "$($cmdCase.Cmd) dry run failed with exit code $exitCode. Output: $text"
        Assert-True ($text -match ("\[dry-run\] target\s+= " + $cmdCase.Target + " \(" + $cmdCase.Kind + "\)")) "$($cmdCase.Cmd) did not report $($cmdCase.Target) ($($cmdCase.Kind)). Output: $text"
    }

    Write-Host 'PASS: legacy .cmd launchers'
    Write-Host 'RUN: CLI .exe working directory preservation'

    $savedLoc = Get-Location
    try {
        Set-Location -LiteralPath $env:TEMP
        $exe = Join-Path $root 'Codex-Proxy.exe'
        $exeLine = '"{0}" -ReagyProxyUrl {1} -ReagyNoProbe -ReagyDryRun -ReagyTargetPath "{2}" < NUL' -f $exe, $proxyUrl, $env:ComSpec
        $output = & $env:ComSpec /d /c $exeLine
        $exitCode = $LASTEXITCODE
        $text = $output -join $nl
        Assert-True ($exitCode -eq 0) "Codex-Proxy.exe workdir test failed with exit code $exitCode. Output: $text"
        $expectedWd = [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\')
        Assert-True ($text -match ('\[dry-run\] workdir\s+= ' + [regex]::Escape($expectedWd))) "Codex-Proxy.exe overwrote caller working directory. Output: $text"
    } finally {
        Set-Location -LiteralPath $savedLoc
    }

    Write-Host 'PASS: CLI .exe preserves caller working directory'
    Write-Host 'RUN: CLI environment and exit-code test'

    $cmdPath = Join-Path $env:TEMP ('reagy-smoke-' + [guid]::NewGuid().ToString('N') + '.cmd')
    @'
@echo off
echo REAGY_PROXY=%HTTPS_PROXY%
echo REAGY_NO_PROXY=%NO_PROXY%
exit /b 7
'@ | Set-Content -LiteralPath $cmdPath -Encoding ASCII

    $oldNoProxy = [Environment]::GetEnvironmentVariable('NO_PROXY', 'Process')
    [Environment]::SetEnvironmentVariable('NO_PROXY', '127.*,192.168.*,10.*,*.corp.local,<local>', 'Process')
    try {
        $output = & $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'launch-codex.ps1') -ReagyProxyUrl $proxyUrl -ReagyProbeUrl 'http://example.com/' -ReagyTargetPath $cmdPath
        $exitCode = $LASTEXITCODE
        $text = $output -join $nl
        Assert-True ($exitCode -eq 7) "CLI exit code was not propagated: expected 7, got $exitCode. Output: $text"
        Assert-True ($text -match [regex]::Escape("REAGY_PROXY=$proxyUrl")) 'CLI child did not inherit HTTPS_PROXY.'
        Assert-True ($text -match 'REAGY_NO_PROXY=.*localhost') 'CLI child did not inherit the merged NO_PROXY.'
        Assert-True ($text -match 'REAGY_NO_PROXY=.*127\.0\.0\.0/8') 'NO_PROXY did not normalize 127.* to 127.0.0.0/8.'
        Assert-True ($text -match 'REAGY_NO_PROXY=.*192\.168\.0\.0/16') 'NO_PROXY did not normalize 192.168.* to 192.168.0.0/16.'
        Assert-True ($text -match 'REAGY_NO_PROXY=.*10\.0\.0\.0/8') 'NO_PROXY did not normalize 10.* to 10.0.0.0/8.'
        Assert-True ($text -match 'REAGY_NO_PROXY=.*\.corp\.local') 'NO_PROXY did not normalize *.corp.local to .corp.local.'
        Assert-True ($text -notmatch '<local>') 'NO_PROXY leaked <local>.'
    } finally {
        [Environment]::SetEnvironmentVariable('NO_PROXY', $oldNoProxy, 'Process')
        Remove-Item -LiteralPath $cmdPath -Force -ErrorAction SilentlyContinue
    }

    Write-Host 'PASS: CLI environment injection and exit-code propagation'
    Write-Host 'RUN: argument forwarding tests (wrappers and .exe entries)'

    $scriptPath = Join-Path $env:TEMP ('reagy-smoke-args-' + [guid]::NewGuid().ToString('N') + '.ps1')
    @'
param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Args)
"PS_PROXY=$env:HTTPS_PROXY"
"PS_ARGS=$($Args -join '|')"
exit 9
'@ | Set-Content -LiteralPath $scriptPath -Encoding ASCII
    try {
        $cases = @(
            @{ Wrapper = 'launch-codex.ps1'; Arguments = @('--model', 'o3 mini'); Expected = '--model|o3 mini' },
            @{ Wrapper = 'launch-codex.ps1'; Arguments = @('--', 'model'); Expected = '--|model' },
            @{ Wrapper = 'launch-codex.ps1'; Arguments = @('exec', 'hello world'); Expected = 'exec|hello world' },
            @{ Wrapper = 'launch-claude-code.ps1'; Arguments = @('-p', 'hello world'); Expected = '-p|hello world' },
            @{ Wrapper = 'launch-codex.ps1'; Arguments = @('-ReagyTargetArgs', '--', 'model', 'o3'); Expected = '--|model|o3' },
            @{ Wrapper = 'launch-grokbuild.ps1'; Arguments = @('--model', 'grok-4.6'); Expected = '--model|grok-4.6' },
            @{ Wrapper = 'launch-grokbuild.ps1'; Arguments = @('-p', 'hello world'); Expected = '-p|hello world' }
        )
        foreach ($case in $cases) {
            $invokeArgs = @(
                '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $root $case.Wrapper),
                '-ReagyProxyUrl', $proxyUrl, '-ReagyProbeUrl', 'http://example.com/', '-ReagyTargetPath', $scriptPath
            )
            $invokeArgs += $case.Arguments
            $output = & $powershell @invokeArgs
            $exitCode = $LASTEXITCODE
            $text = $output -join $nl
            Assert-True ($exitCode -eq 9) "$($case.Wrapper) expected exit code 9, got $exitCode. Output: $text"
            Assert-True ($text -match [regex]::Escape("PS_ARGS=$($case.Expected)")) "$($case.Wrapper) did not preserve arguments. Output: $text"
        }

        # stdin from NUL: the entry .exe pauses on failure, which would block the test.
        $exe = Join-Path $root 'Codex-Proxy.exe'
        $exeLine = '"{0}" -ReagyProxyUrl {1} -ReagyProbeUrl http://example.com/ -ReagyTargetPath "{2}" --model "o3 mini" < NUL' -f $exe, $proxyUrl, $scriptPath
        $output = & $env:ComSpec /d /c $exeLine
        $exitCode = $LASTEXITCODE
        $text = $output -join $nl
        Assert-True ($exitCode -eq 9) "Codex-Proxy.exe expected exit code 9, got $exitCode. Output: $text"
        Assert-True ($text -match [regex]::Escape('PS_ARGS=--model|o3 mini')) 'Codex-Proxy.exe did not forward its argv.'
    } finally {
        Remove-Item -LiteralPath $scriptPath -Force -ErrorAction SilentlyContinue
    }

    Write-Host 'PASS: argument forwarding (flags, positionals, bare --, .exe argv)'
    Write-Host 'RUN: GrokBuild target resolution'

    $grok = Get-Command grok -ErrorAction SilentlyContinue
    if ($grok) {
        $output = & (Join-Path $root 'GrokBuild-Proxy.exe') -ReagyProxyUrl $proxyUrl -ReagyNoProbe -ReagyDryRun 2>&1
        $exitCode = $LASTEXITCODE
        $text = $output -join $nl
        Assert-True ($exitCode -eq 0) "GrokBuild dry run failed with exit code $exitCode. Output: $text"
        Assert-True ($text -match '\[dry-run\] target\s+= GrokBuild \(Cli\)') 'GrokBuild dry run did not report the GrokBuild target.'
        Assert-True ($text -match 'grok\.exe') 'GrokBuild dry run did not resolve grok.exe.'
        Write-Host 'PASS: GrokBuild target resolution (grok.exe on PATH)'
    } else {
        Write-Host 'SKIP: GrokBuild target resolution (grok.exe not on PATH)'
    }
    Write-Host 'RUN: ELECTRON_RUN_AS_NODE leak test'

    $fakeGui = Join-Path $env:TEMP ('reagy-smoke-gui-' + [guid]::NewGuid().ToString('N') + '.exe')
    Copy-Item $env:ComSpec $fakeGui -Force
    $fakePaths.Add($fakeGui)
    $dump = Join-Path $env:TEMP ('reagy-smoke-env-' + [guid]::NewGuid().ToString('N') + '.txt')
    try {
        $env:ELECTRON_RUN_AS_NODE = '1'
        try {
            $null = & $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'launch-antigravity.ps1') -ProxyUrl $proxyUrl -NoProbe -TargetPath $fakeGui /c ('(set HTTPS_PROXY & set NO_PROXY & set ELECTRON_RUN_AS_NODE) > ' + $dump) 2>&1
        } finally {
            Remove-Item Env:ELECTRON_RUN_AS_NODE -ErrorAction SilentlyContinue
        }
        Start-Sleep -Milliseconds 1200
        Assert-True (Test-Path $dump) 'GUI child did not write its environment to disk.'
        $envText = Get-Content -LiteralPath $dump -Raw
        Assert-True ($envText -notmatch '(?m)^ELECTRON_RUN_AS_NODE=') 'ELECTRON_RUN_AS_NODE leaked into the GUI child (Antigravity would run as Node and exit).'
        Assert-True ($envText -match ('(?m)^HTTPS_PROXY=' + [regex]::Escape($proxyUrl))) 'GUI child did not receive HTTPS_PROXY.'
        Assert-True ($envText -match '(?m)^NO_PROXY=.*localhost') 'GUI child did not receive NO_PROXY.'
    } finally {
        Remove-Item -LiteralPath $dump -Force -ErrorAction SilentlyContinue
        Stop-FakeProcess $fakeGui
        Remove-Item -LiteralPath $fakeGui -Force -ErrorAction SilentlyContinue
    }

    Write-Host 'PASS: ELECTRON_RUN_AS_NODE is cleared for the GUI child'
    Write-Host 'RUN: GUI same-proxy handoff, unproxied/diff-proxy auto-restart (.exe & .cmd), -Restart, and -NoRestart'

    $fakeGuiRunning = Join-Path $env:TEMP ('reagy-smoke-running-' + [guid]::NewGuid().ToString('N') + '.exe')
    Copy-Item $env:ComSpec $fakeGuiRunning -Force
    $fakePaths.Add($fakeGuiRunning)
    try {
        $procSame = Start-Process -FilePath $fakeGuiRunning -ArgumentList "--proxy-server=$proxyUrl", '/c', 'ping -n 20 127.0.0.1 >nul' -WindowStyle Hidden -PassThru
        Start-Sleep -Milliseconds 600
        $outSameHandoff = & $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'launch-antigravity.ps1') -ProxyUrl $proxyUrl -NoProbe -TargetPath $fakeGuiRunning /c 'exit 0' 2>&1
        $exitSameHandoff = $LASTEXITCODE
        $textSameHandoff = $outSameHandoff -join $nl
        Assert-True ($exitSameHandoff -eq 0) "Same-proxy default handoff expected exit 0, got $exitSameHandoff. Output: $textSameHandoff"
        Assert-True ($textSameHandoff -match 'handing off to existing instance') "Same-proxy default handoff did not log handoff message. Output: $textSameHandoff"
        Assert-True ($null -ne (Get-Process -Id $procSame.Id -ErrorAction SilentlyContinue)) "Same-proxy default handoff killed existing process $($procSame.Id)."

        $oldSamePid = $procSame.Id
        $outSameForceRestart = & $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'launch-antigravity.ps1') -ProxyUrl $proxyUrl -NoProbe -Restart -RestartTimeoutSec 1 -TargetPath $fakeGuiRunning /c 'exit 0' 2>&1
        $exitSameForceRestart = $LASTEXITCODE
        $textSameForceRestart = $outSameForceRestart -join $nl
        Assert-True ($exitSameForceRestart -eq 0) "Same-proxy -Restart expected exit 0, got $exitSameForceRestart. Output: $textSameForceRestart"
        Assert-True ($textSameForceRestart -match 'restarting its process tree') "Same-proxy -Restart did not log restart. Output: $textSameForceRestart"
        Assert-True ($null -eq (Get-Process -Id $oldSamePid -ErrorAction SilentlyContinue)) "Same-proxy -Restart left old process $oldSamePid running."

        $procSame2 = Start-Process -FilePath $fakeGuiRunning -ArgumentList "--proxy-server=$proxyUrl", '/c', 'ping -n 20 127.0.0.1 >nul' -WindowStyle Hidden -PassThru
        Start-Sleep -Milliseconds 600
        $diffListener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
        $diffListener.Start()
        try {
            $diffPort = $diffListener.LocalEndpoint.Port
            $outDiffNoRestart = & $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'launch-antigravity.ps1') -ProxyUrl "http://127.0.0.1:$diffPort" -NoProbe -NoRestart -TargetPath $fakeGuiRunning 2>&1
            $exitDiffNoRestart = $LASTEXITCODE
            $textDiffNoRestart = $outDiffNoRestart -join $nl
            Assert-True ($exitDiffNoRestart -eq 4) "Different-proxy -NoRestart check expected exit 4, got $exitDiffNoRestart. Output: $textDiffNoRestart"
            Assert-True ($textDiffNoRestart -match 'different proxy') "Different-proxy -NoRestart check did not report different proxy. Output: $textDiffNoRestart"

            $oldSamePid2 = $procSame2.Id
            $outDiffAuto = & $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'launch-antigravity.ps1') -ProxyUrl "http://127.0.0.1:$diffPort" -NoProbe -RestartTimeoutSec 1 -TargetPath $fakeGuiRunning /c 'exit 0' 2>&1
            $exitDiffAuto = $LASTEXITCODE
            $textDiffAuto = $outDiffAuto -join $nl
            Assert-True ($exitDiffAuto -eq 0) "Different-proxy auto-restart expected exit 0, got $exitDiffAuto. Output: $textDiffAuto"
            Assert-True ($textDiffAuto -match 'restarting its process tree') "Different-proxy auto-restart did not log restart. Output: $textDiffAuto"
            Assert-True ($null -eq (Get-Process -Id $oldSamePid2 -ErrorAction SilentlyContinue)) "Different-proxy auto-restart left old process $oldSamePid2 running."
        } finally {
            $diffListener.Stop()
        }

        Stop-FakeProcess $fakeGuiRunning
        Start-Sleep -Milliseconds 400

        $procDirect = Start-Process -FilePath $fakeGuiRunning -ArgumentList '/c', 'ping -n 20 127.0.0.1 >nul' -WindowStyle Hidden -PassThru
        Start-Sleep -Milliseconds 600
        $outDirectNoRestart = & $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'launch-antigravity.ps1') -ProxyUrl $proxyUrl -NoProbe -NoRestart -TargetPath $fakeGuiRunning 2>&1
        $exitDirectNoRestart = $LASTEXITCODE
        $textDirectNoRestart = $outDirectNoRestart -join $nl
        Assert-True ($exitDirectNoRestart -eq 4) "Direct-running -NoRestart check expected exit 4, got $exitDirectNoRestart. Output: $textDirectNoRestart"
        Assert-True ($textDirectNoRestart -match 'without --proxy-server') "Direct-running -NoRestart check did not report missing --proxy-server. Output: $textDirectNoRestart"

        $directPidExe = $procDirect.Id
        $exePath = Join-Path $root 'Antigravity-Proxy.exe'
        $exeAutoLine = '"{0}" -ProxyUrl {1} -NoProbe -RestartTimeoutSec 1 -TargetPath "{2}" /c "exit 0" < NUL' -f $exePath, $proxyUrl, $fakeGuiRunning
        $outExeAuto = & $env:ComSpec /d /c $exeAutoLine 2>&1
        $exitExeAuto = $LASTEXITCODE
        $textExeAuto = $outExeAuto -join $nl
        Assert-True ($exitExeAuto -eq 0) "Antigravity-Proxy.exe auto-restart expected exit 0, got $exitExeAuto. Output: $textExeAuto"
        Assert-True ($textExeAuto -match 'without --proxy-server; restarting its process tree') "Antigravity-Proxy.exe did not log auto-restart. Output: $textExeAuto"
        Assert-True ($null -eq (Get-Process -Id $directPidExe -ErrorAction SilentlyContinue)) "Antigravity-Proxy.exe auto-restart left old process $directPidExe running."

        $procDirect2 = Start-Process -FilePath $fakeGuiRunning -ArgumentList '/c', 'ping -n 20 127.0.0.1 >nul' -WindowStyle Hidden -PassThru
        Start-Sleep -Milliseconds 600
        $directPidCmd = $procDirect2.Id
        $cmdLegacyPath = Join-Path $root '_cmd-legacy\Antigravity-Proxy.cmd'
        $cmdAutoLine = '"{0}" -ProxyUrl {1} -NoProbe -RestartTimeoutSec 1 -TargetPath "{2}" /c "exit 0" < NUL' -f $cmdLegacyPath, $proxyUrl, $fakeGuiRunning
        $outCmdAuto = & $env:ComSpec /d /c $cmdAutoLine 2>&1
        $exitCmdAuto = $LASTEXITCODE
        $textCmdAuto = $outCmdAuto -join $nl
        Assert-True ($exitCmdAuto -eq 0) "Antigravity-Proxy.cmd auto-restart expected exit 0, got $exitCmdAuto. Output: $textCmdAuto"
        Assert-True ($textCmdAuto -match 'without --proxy-server; restarting its process tree') "Antigravity-Proxy.cmd did not log auto-restart. Output: $textCmdAuto"
        Assert-True ($null -eq (Get-Process -Id $directPidCmd -ErrorAction SilentlyContinue)) "Antigravity-Proxy.cmd auto-restart left old process $directPidCmd running."
    } finally {
        Stop-FakeProcess $fakeGuiRunning
        Remove-Item -LiteralPath $fakeGuiRunning -Force -ErrorAction SilentlyContinue
    }

    Write-Host 'PASS: GUI same-proxy handoff, unproxied/diff-proxy auto-restart (.exe & .cmd), -Restart, and -NoRestart'
    Write-Host 'RUN: invalid proxy rejection'

    $output = & $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'launch-codex.ps1') -ReagyProxyUrl 'http://127.0.0.1:1' -ReagyProbeUrl 'http://example.com/' -ReagyTargetPath $env:ComSpec
    $exitCode = $LASTEXITCODE
    Assert-True ($exitCode -eq 3) "Invalid proxy test expected exit code 3, got $exitCode. Output: $(($output -join $nl))"

    $output = & $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'launch-codex.ps1') -ReagyProxyUrl 'http://127.0.0.1:7897/badpath' -ReagyNoProbe -ReagyTargetPath $env:ComSpec -ReagyDryRun 2>&1
    $exitCode = $LASTEXITCODE
    Assert-True ($exitCode -eq 3) "Proxy URL with path test expected exit code 3, got $exitCode. Output: $(($output -join $nl))"

    Write-Host 'PASS: invalid proxy rejection'
    Write-Host 'RUN: target discovery, PE icon extraction, and -InstalledOnly shortcuts'

    . (Join-Path $root 'reagy-targets.ps1')
    $agExe = Find-TargetExecutable -TargetName 'Antigravity'
    if ($agExe) {
        $tmpIco = Join-Path $env:TEMP ('reagy-smoke-icon-' + [guid]::NewGuid().ToString('N') + '.ico')
        try {
            $extracted = Export-ExecutableMainIcon -ExecutablePath $agExe -OutputIcoPath $tmpIco
            Assert-True $extracted "Failed to extract embedded PE icon from $agExe"
            Assert-True ((Get-Item -LiteralPath $tmpIco).Length -gt 100) 'Extracted .ico is unexpectedly small.'
        } finally {
            Remove-Item -LiteralPath $tmpIco -Force -ErrorAction SilentlyContinue
        }
    }
    $cmdFakeIco = Join-Path $env:TEMP ('reagy-smoke-noico-' + [guid]::NewGuid().ToString('N') + '.ico')
    Assert-True (-not (Export-ExecutableMainIcon -ExecutablePath (Join-Path $root '_cmd-legacy\Antigravity-Proxy.cmd') -OutputIcoPath $cmdFakeIco)) 'Non-exe should not report embedded icon.'

    $shortcutTestDir = Join-Path $env:TEMP ('reagy-smoke-lnk-' + [guid]::NewGuid().ToString('N'))
    try {
        & $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'install-shortcut.ps1') -All -InstalledOnly -Force -OutputDir $shortcutTestDir | Out-Null
        Assert-True ($LASTEXITCODE -eq 0) "install-shortcut.ps1 -All -InstalledOnly failed with exit code $LASTEXITCODE"
        $createdLnks = @(Get-ChildItem -LiteralPath $shortcutTestDir -Filter '*.lnk' -ErrorAction SilentlyContinue)
        if ($agExe) {
            $agLnk = $createdLnks | Where-Object { $_.Name -eq 'Antigravity (Proxy).lnk' } | Select-Object -First 1
            Assert-True ($null -ne $agLnk) 'install-shortcut.ps1 -InstalledOnly did not create Antigravity (Proxy).lnk'
            $ws = New-Object -ComObject WScript.Shell
            $lnkObj = $ws.CreateShortcut($agLnk.FullName)
            $launcher = Join-Path $root 'Antigravity-Proxy.exe'
            Assert-True ($lnkObj.TargetPath -eq $launcher) 'Shortcut target mismatch'
            $probe = Join-Path $shortcutTestDir 'expected.ico'
            Assert-True (Export-ExecutableMainIcon $launcher $probe) 'Missing launcher icon'
            $hash = (Get-FileHash -LiteralPath $probe).Hash
            $cached = "$env:LOCALAPPDATA\Agent-Proxy\icons\$hash.ico"
            Assert-True ($lnkObj.IconLocation -eq "$cached,0" -and (Get-FileHash -LiteralPath $cached).Hash -eq $hash) 'Shortcut must use the current embedded launcher icon'
        }
        Assert-True ($null -eq ($createdLnks | Where-Object { $_.Name -eq 'Claude Code GUI (Proxy).lnk' -and -not (Find-TargetExecutable -TargetName 'ClaudeApp') })) 'Uninstalled ClaudeApp shortcut should have been skipped by -InstalledOnly.'
    } finally {
        Remove-Item -LiteralPath $shortcutTestDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    Write-Host 'PASS: target discovery, PE icon extraction, and -InstalledOnly shortcuts'
    Write-Host 'All smoke tests passed.'
} finally {
    New-Item -ItemType File -Path $stopFile -Force | Out-Null
    Wait-Job $proxyJob -Timeout 5 | Out-Null
    Remove-Job $proxyJob -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $stopFile -Force -ErrorAction SilentlyContinue
    foreach ($path in $fakePaths) { Stop-FakeProcess $path }
}
