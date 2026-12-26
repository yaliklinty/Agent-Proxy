[CmdletBinding()]
param([switch]$Rebuild)
$ErrorActionPreference = 'Stop'
if ($Rebuild) { & "$PSScriptRoot\build-launchers.ps1" -UseBundledIcons -SkipIconRefresh }
. "$PSScriptRoot\app-catalog.ps1"
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName System.IO.Compression
$dist = [IO.Directory]::CreateDirectory("$PSScriptRoot\dist").FullName
$id = [guid]::NewGuid().ToString('N')
$stage = [IO.Directory]::CreateDirectory("$dist\$id").FullName
$runtime = [IO.Directory]::CreateDirectory("$stage\runtime").FullName
$zip = "$dist\Agent-Proxy-Windows.zip"
$tmp = "$stage\package.tmp"
# A strict allowlist prevents packaging proxy overrides, gateway records, local profiles or logs.
$files = @('agent-settings','app-catalog','cli-launcher','diagnostics','enable-gemini-login-proxy',
    'explorer-menu','gateway-discovery','gateway-manager','gemini-relay-core','gui-launcher',
    'install-shortcut','launch-agy','launch-antigravity','launch-chatgpt','launch-claude-app',
    'launch-claude-code','launch-codex','launch-gemini','launch-gemini-netdetour','launch-gemini-relay',
    'launch-grok-app','launch-grokbuild','launch-magpie','launch-proxy','manager','process-manager',
    'proxy-resolver','reagy-args','reagy-targets','relay-process','setup-environment','setup-gateway-proxifyre',
    'setup-gemini-netdetour','setup-gemini-proxifyre','sync-gateway-proxifyre','sync-icons','shortcut-icons')
try {
    # Only the forwarding stubs are needed for on-device icon updates.
    $src = [IO.Directory]::CreateDirectory("$runtime\src\launchers").FullName
    foreach ($file in @('ProxyEntry.cs') + @($AgentApps.Values | ForEach-Object { $_.Entry + '.cs' })) {
        Copy-Item -LiteralPath "$PSScriptRoot\src\launchers\$file" -Destination $src
    }
    foreach ($name in $files) { Copy-Item -LiteralPath "$PSScriptRoot\$name.ps1" -Destination $runtime }
    foreach ($name in 'manager.xaml','gemini-relay.yaml','settings.example.json','README.md','README.en.md','LICENSE') {
        Copy-Item -LiteralPath "$PSScriptRoot\$name" -Destination $runtime
    }
    $null = [IO.Directory]::CreateDirectory("$runtime\bin")
    Copy-Item -LiteralPath "$PSScriptRoot\bin\reagy-spawn.exe" -Destination "$runtime\bin"
    foreach ($name in @('Agent-Proxy.exe','使用说明.txt','proxy-url.example.txt') + @($AgentApps.Values | ForEach-Object { $_.Entry })) {
        Copy-Item -LiteralPath "$PSScriptRoot\$name" -Destination $stage
    }
    foreach ($cmd in '环境检测.cmd','环境配置.cmd','Magpie-Proxy.cmd') {
        $body = [IO.File]::ReadAllText("$PSScriptRoot\$cmd").Replace('%~dp0','%~dp0runtime\')
        [IO.File]::WriteAllText("$stage\$cmd",$body,[Text.Encoding]::ASCII)
    }
    $out = "$dist\$id.zip"
    # Keep workstation timestamps out of the ZIP and make releases reproducible
    # across Windows checkouts with different Git line-ending settings.
    $paths = [string[]]@(Get-ChildItem -LiteralPath $stage -File -Recurse | ForEach-Object { $_.FullName.Substring($stage.Length + 1).Replace('\','/') })
    [Array]::Sort($paths,[StringComparer]::Ordinal)
    $archive = [IO.Compression.ZipFile]::Open($out,'Create')
    try {
        foreach ($relative in $paths) {
            $path = Join-Path $stage $relative
            $bytes = [IO.File]::ReadAllBytes($path)
            if ($relative -notlike '*.exe') {
                $text = [Text.Encoding]::UTF8.GetString($bytes).Replace("`r`n","`n")
                if ($relative -like '*.cmd') { $text = $text.Replace("`n","`r`n") }
                $bytes = [Text.Encoding]::UTF8.GetBytes($text)
            }
            $entry = $archive.CreateEntry($relative,[IO.Compression.CompressionLevel]::Optimal)
            $entry.LastWriteTime = [DateTimeOffset]::new(2000,1,1,0,0,0,[TimeSpan]::Zero)
            $stream = $entry.Open()
            try { $stream.Write($bytes,0,$bytes.Length) } finally { $stream.Dispose() }
        }
    } finally { $archive.Dispose() }
    if ([IO.File]::Exists($zip)) { [IO.File]::Replace($out,$zip,$tmp) }
    else { [IO.File]::Move($out,$zip) }
    Get-FileHash -LiteralPath $zip
} finally {
    if ((Split-Path $stage -Parent) -eq $dist -and (Split-Path $stage -Leaf) -ceq $id) {
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
}
