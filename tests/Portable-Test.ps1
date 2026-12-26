# Run after build-release.ps1. No installed apps, external network or admin rights needed.
[CmdletBinding()]
param([switch]$Manager)
$ErrorActionPreference = 'Stop'
$source = Split-Path $PSScriptRoot -Parent
$parent = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$leaf = 'Agent Proxy 测试 ' + [guid]::NewGuid().ToString('N')
$dir = Join-Path $parent $leaf
$runtime = Join-Path $dir 'runtime'
$line = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
$original = @{}
foreach ($name in 'CODEX_HOME','LOCALAPPDATA','ProgramFiles','REAGY_ANTIGRAVITY_GATEWAY_URL') {
    $original[$name] = [Environment]::GetEnvironmentVariable($name)
}
try {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory("$source\dist\Agent-Proxy-Windows.zip",$dir)
    if (Get-ChildItem -Path $dir -Recurse -File | Where-Object Name -Match '^(settings\.json|proxy-(url|port)\.txt|app-config\.json)|\.(log|npsx|bak)$') { throw 'Private data in ZIP' }
    foreach ($cmd in '环境配置.cmd','环境检测.cmd','Magpie-Proxy.cmd') {
        if ([IO.File]::ReadAllText("$dir\$cmd") -notmatch '%~dp0runtime\\') { throw "Broken path inside $cmd" }
    }
    if ($Manager) {
        & powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "$runtime\manager.ps1" -SelfTest
        if ($LASTEXITCODE) { throw 'Manager test failed' }
    }
    $env:CODEX_HOME = $dir
    $env:LOCALAPPDATA = $dir
    . "$runtime\agent-settings.ps1"
    . "$runtime\app-catalog.ps1"
    if ($AgentRoot -ne $dir -or $AgentApps.Count -ne 9) { throw 'Portable directory or app catalog' }
    . "$runtime\reagy-targets.ps1"
    function Get-IconHash([string]$Exe) {
        if (!(Export-ExecutableMainIcon $Exe "$dir\check.ico")) { throw "Missing icon: $Exe" }
        (Get-FileHash -LiteralPath "$dir\check.ico").Hash
    }
    $sync = "$runtime\sync-icons.ps1"
    $cli = "$dir\Agy-Proxy.exe"
    $gui = "$dir\Antigravity-Proxy.exe"
    $originalGui = Get-IconHash $gui
    Copy-Item -LiteralPath $gui -Destination "$dir\fixture.exe"
    $fixture = "$dir\Agent-Proxy.exe"
    $expected = Get-IconHash $fixture
    if ($expected -eq $originalGui) { throw 'Icon fixtures must differ' }
    $paths = @{AgyCli="$runtime\manager.ps1"; Antigravity=$fixture}
    & $sync -TargetPaths $paths -SkipIconRefresh -WarningAction Stop
    if ((Get-IconHash $cli) -ne $expected -or (Get-IconHash $gui) -ne $expected) { throw 'GUI or CLI fallback icon mismatch' }
    $before = (Get-FileHash -LiteralPath $cli).Hash
    & $sync -TargetPaths $paths -SkipIconRefresh -WarningAction Stop
    & $sync -TargetPaths @{} -SkipIconRefresh -WarningAction Stop
    if ((Get-FileHash -LiteralPath $cli).Hash -ne $before) { throw 'Recompiled unchanged or absent app' }
    $paths.AgyCli = "$dir\fixture.exe"
    $lock = [IO.File]::Open($cli,'Open','Read','Read')
    try {
        & $sync -TargetPaths $paths -SkipIconRefresh -WarningVariable blocked -WarningAction SilentlyContinue
        if (!$blocked -or (Get-FileHash -LiteralPath $cli).Hash -ne $before) { throw 'Locked launcher not preserved' }
    } finally { $lock.Dispose() }
    & $sync -TargetPaths $paths -SkipIconRefresh -WarningAction Stop
    if ((Get-IconHash $cli) -ne $originalGui -or (Get-IconHash $gui) -ne $expected) { throw 'CLI icon priority' }
    if ($Manager) {
        $discovery = "$runtime\reagy-targets.ps1"
        $saved = [IO.File]::ReadAllBytes($discovery)
        try {
            Add-Content -LiteralPath $discovery -Encoding ASCII -Value 'function Find-TargetExecutable($TargetName) { if ($TargetName -eq "AgyCli") { "$AgentRoot\Agent-Proxy.exe" } }'
            & powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "$runtime\manager.ps1" -SelfTest
            if ($LASTEXITCODE -or (Get-IconHash $cli) -ne $expected) { throw 'Manager did not auto-sync on detection' }
            & "$runtime\install-shortcut.ps1" -Target AgyCli -SyncIcons -OutputDir "$dir\links"
            $link = (New-Object -ComObject WScript.Shell).CreateShortcut("$dir\links\Antigravity CLI (Proxy).lnk")
            if ($link.IconLocation -ne "$cli,0") { throw 'Portable shortcut icon' }
        } finally { [IO.File]::WriteAllBytes($discovery,$saved) }
    }
    if (Get-ChildItem -LiteralPath $dir -Filter '.icons-*' -Force) { throw 'Stale icon workspace' }
    'PASS portable multi-size icon sync, CLI priority, fallback, repeated sync, locked launchers and cleanup'
    $default = Get-AgentSettings
    if ($default.usePair -or $default.restartPolicy -ne 'auto') { throw 'Defaults changed' }
    $s = Get-AgentSettings
    foreach ($bad in 0,17897,65536,12450,'7897') {
        $s.primary=$bad
        $rejected=$false
        try { Assert-AgentSettings $s } catch { $rejected=$true }
        if (!$rejected) { throw 'Invalid port accepted' }
    }
    $s.primary=12450
    $s.backup=7897
    if ((Get-RelayConfigText $s) -notmatch '(?s)port: 12450.*port: 7897') { throw 'Port swap' }
    $line.Start()
    $port = $line.LocalEndpoint.Port
    $s.primary = 1
    $s.backup = $port
    $s.usePair = $true
    $s.restartPolicy = 'ask'
    Save-AgentSettings $default
    Save-AgentSettings $s
    if ((Get-AgentSettings).backup -ne $port -or (Get-AgentSettings "$dir\settings.json.bak").primary -ne 7897) { throw 'Settings roundtrip' }
    $mock = "$dir\example.ps1"
    Set-Content -LiteralPath $mock -Encoding ASCII -Value @(
        'if ((Get-Location).Path -ne $PSScriptRoot) { exit 6 }',
        '[pscustomobject]@{port=([uri]$env:HTTP_PROXY).Port;ok=$true} | ConvertTo-Json -Compress',
        'exit 0'
    )
    $output = & "$dir\Codex-Proxy.exe" -ReagyWorkingDirectory "$dir\." -ReagyNoProbe -ReagyTargetPath $mock exec --json
    if ($LASTEXITCODE -or @($output).Count -ne 1 -or ($output | ConvertFrom-Json).port -ne $port) { throw "CLI stdout or fallback: $output" }
    Set-Content -LiteralPath "$dir\proxy-url.txt" -Value 'http://127.0.0.1:1' -Encoding ASCII
    $null = & "$dir\Codex-Proxy.exe" -ReagyNoProbe -ReagyDryRun -ReagyTargetPath $mock
    if ($LASTEXITCODE -ne 3) { throw 'Fixed endpoint was bypassed' }
    $output = & "$dir\Codex-Proxy.exe" -ReagyNoProbe -ReagyDryRun -ReagyPort $port -ReagyTargetPath "$dir\missing.exe"
    if ($LASTEXITCODE -ne 2 -or ($output -join ' ') -notmatch 'TargetPath not found') { throw 'CLI target error' }
    Remove-Item -LiteralPath "$dir\proxy-url.txt"
    'PASS portable CLI, JSON stdout, working directory, settings, fallback and fixed override'

    $links = "$dir\links"
    1..2 | ForEach-Object { & "$runtime\install-shortcut.ps1" -Target GeminiLogin -OutputDir $links }
    $ws = New-Object -ComObject WScript.Shell
    $link = "$links\Gemini Login (Proxy).lnk"
    $shortcut = $ws.CreateShortcut($link)
    if ($shortcut.TargetPath -ne "$dir\Gemini-Proxy.exe" -or $shortcut.Arguments -ne '-LoginBrowser') { throw 'Login target' }
    $shortcut.Arguments = '-NetDetour -LoginBrowser'
    $shortcut.Save()
    & "$runtime\install-shortcut.ps1" -All -Remove -OutputDir $links
    if (!(Test-Path -LiteralPath $link)) { throw 'Custom shortcut removed' }
    & "$runtime\install-shortcut.ps1" -Target GeminiLogin -OutputDir $links -Force
    & "$runtime\install-shortcut.ps1" -All -Remove -OutputDir $links
    if (Test-Path -LiteralPath $link) { throw 'Owned shortcut not removed' }
    'PASS shortcut creation, repetition, preservation and removal'

    $env:ProgramFiles=$dir
    $null = New-Item -ItemType Directory -Path "$dir\ProxiFyre","$dir\Google\Gemini"
    [IO.File]::WriteAllText("$dir\Google\Gemini\Gemini.exe",'fixture')
    function Get-Service { [pscustomobject]@{Status='Running';StartType='Automatic'} }
    function Start-Service { throw 'Unexpected service request' }
    function Start-Process { throw 'Unexpected process request' }
    $apps = @('Gemini.exe','GeminiConnector.exe','GeminiAppLauncher.exe','GeminiCrashpadHandler.exe')
    $gateway = @{appNames=@('Example.exe'); supportedProtocols=@('TCP','UDP'); socks5ProxyEndpoint='127.0.0.1:17897'}
    $gemini = @{appNames=$apps; supportedProtocols=@('TCP','UDP'); socks5ProxyEndpoint='127.0.0.1:17897'}
    foreach ($first in 'gateway','gemini') {
        $rules = if ($first -eq 'gateway') { @($gateway,$gemini) } else { @($gemini,$gateway) }
        [IO.File]::WriteAllText("$dir\ProxiFyre\app-config.json",(@{proxies=$rules} | ConvertTo-Json -Depth 8))
        & "$runtime\setup-gemini-proxifyre.ps1" -AutoStart
    }
    $gemini.enabled=$false
    if (Test-GeminiRules @{proxies=$rules}) { throw 'Disabled rule' }
    $gemini.enabled=$true
    $gemini.supportedProtocols=@('TCP')
    if (Test-GeminiRules @{proxies=$rules}) { throw 'Missing UDP' }
    foreach ($flag in '-Restart','-NoRestart') {
        $result = & "$runtime\launch-gemini.ps1" $flag -DryRun -MihomoPath $env:ComSpec 6>&1
        if ($LASTEXITCODE -ne 0 -or ($result -join ' ') -notmatch 'ProxiFyre') { throw "Wrong Gemini mode: $result" }
    }
    $null = & "$runtime\launch-gemini.ps1" -NetDetour -SystemProxy -DryRun 6>&1
    if ($LASTEXITCODE -ne 2) { throw 'Mixed modes' }
    'PASS Gemini mode selection, conflict handling and unordered rules'

    # Test preflight against stubs so neither a real target nor any process can be closed.
    Set-Content -LiteralPath "$runtime\process-manager.ps1" -Encoding ASCII -Value @(
        'function Get-TargetProcessTree { return @{Main=@(@{Id=1});Ids=@(1)} }',
        'function Stop-TargetTree { throw "Unexpected restart" }'
    )
    Set-Content -LiteralPath "$runtime\gui-launcher.ps1" -Encoding ASCII -Value 'function Start-GuiTarget { throw "Unexpected launch" }'
    Set-Content -LiteralPath "$runtime\sync-gateway-proxifyre.ps1" -Encoding ASCII -Value 'throw "Simulated gateway failure"'
    $env:REAGY_ANTIGRAVITY_GATEWAY_URL = 'http://localhost:9321/v1'
    $result = & "$runtime\launch-antigravity.ps1" -TargetPath "$dir\Gemini-Proxy.exe" -Restart -NoProbe -Port $port 6>&1
    if ($LASTEXITCODE -ne 5 -or ($result -join ' ') -notmatch 'Simulated gateway failure') { throw "Preflight: $result" }
    'PASS gateway failure prevents closing the previous instance'

    # Use only the disposable copy for a mock HTTP transport and a fake registry.
    Add-Content -LiteralPath "$runtime\reagy-targets.ps1" -Encoding ASCII -Value 'function Find-TargetExecutable { return }'
    Add-Content -LiteralPath "$runtime\proxy-resolver.ps1" -Encoding ASCII -Value 'function Test-HttpProxy { return $true }'
    Set-Content -LiteralPath "$dir\proxy-url.txt" -Value 'http://fixture:private-test@127.0.0.1:7897' -Encoding ASCII
    $diagnosis = & "$runtime\diagnostics.ps1" -AsObject
    if ($diagnosis.Report -notmatch 'config-file' -or $diagnosis.Report -match 'fixture|private-test|[a-z]:\\') { throw 'Diagnostic defaults or redaction' }
    'PASS HTTP diagnostic defaults and report redaction'

    Add-Content -LiteralPath "$runtime\reagy-targets.ps1" -Encoding ASCII -Value 'function Find-TargetExecutable($key) { if ($key -eq "CodexCli") { "codex.exe" } }'
    $fakeRoot = [pscustomobject]@{Keys=@{}}
    $fakeRoot | Add-Member ScriptMethod OpenSubKey { param($path) $this.Keys[$path] }
    $fakeRoot | Add-Member ScriptMethod DeleteSubKey { param($path,$fail) $this.Keys.Remove($path) }
    $fakeRoot | Add-Member ScriptMethod CreateSubKey {
        param($path)
        $key = [pscustomobject]@{Values=@{};Path=$path}
        $key | Add-Member ScriptMethod SetValue { param($k,$v) $this.Values[$k]=$v }
        $key | Add-Member ScriptMethod GetValue { param($k) $this.Values[$k] }
        $key | Add-Member ScriptMethod Dispose { }
        $key | Add-Member ScriptMethod CreateSubKey { param($name) $fakeRoot.CreateSubKey($this.Path+'\'+$name) }
        $this.Keys[$path]=$key
        $key
    }
    $menu = "$runtime\explorer-menu.ps1"
    $stub = [IO.File]::ReadAllText($menu).Replace('[Microsoft.Win32.Registry]::CurrentUser','$fakeRoot')
    if ($stub -match 'Registry\]::' -or $stub -notmatch '\$root = \$fakeRoot') { throw 'Registry was not isolated' }
    [IO.File]::WriteAllText($menu,$stub,[Text.UTF8Encoding]::new($true))
    if ((& $menu) -ne 1 -or $fakeRoot.Keys.Count -ne 2) { throw 'Menu creation' }
    $verbPath = 'Software\Classes\Directory\Background\shell\AgentProxy.CodexCli'
    if ($fakeRoot.Keys["$verbPath\command"].Values[''] -ne ('"{0}\Codex-Proxy.exe" -ReagyWorkingDirectory "%V\."' -f $dir)) { throw 'Menu command quoting' }
    $fakeRoot.Keys[$verbPath].Values.AgentProxyOwner = 'other folder'
    if ((& $menu -Remove) -ne 0) { throw 'Foreign verb removed' }
    $fakeRoot.Keys[$verbPath].Values.AgentProxyOwner = $dir
    if ((& $menu -Remove) -ne 1 -or $fakeRoot.Keys.Count) { throw 'Menu cleanup' }
    'PASS Explorer command, directory ownership and removal (simulated registry)'
} finally {
    $line.Stop()
    foreach ($name in $original.Keys) { [Environment]::SetEnvironmentVariable($name,$original[$name],'Process') }
    if ((Split-Path $dir -Parent) -eq $parent -and (Split-Path $dir -Leaf) -ceq $leaf -and (Test-Path -LiteralPath $dir)) {
        Remove-Item -LiteralPath $dir -Force -Recurse
    }
}
