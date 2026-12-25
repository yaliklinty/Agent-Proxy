[CmdletBinding()]
param([switch]$Remove)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\agent-settings.ps1"
. "$PSScriptRoot\app-catalog.ps1"
. "$PSScriptRoot\reagy-targets.ps1"

# Give each installation its own entries. Never take over a different install's verb.
$base = 'Software\Classes\Directory\Background\shell'
$count = 0
foreach ($key in $AgentApps.Keys) {
    $app = $AgentApps[$key]
    if (!$app.Cli) { continue }
    $exe = Join-Path $AgentRoot $app.Entry
    $path = "$base\AgentProxy.$key"
    $root = [Microsoft.Win32.Registry]::CurrentUser
    $verb = $root.OpenSubKey($path)
    if ($verb) {
        try {
            if ($verb.GetValue('AgentProxyOwner') -ne $AgentRoot) {
                if ($Remove) { continue }
                throw "Menu entry belongs to another installation: $key"
            }
        } finally { $verb.Dispose() }
    }
    if ($Remove) {
        if (!$verb) { continue }
        $root.DeleteSubKey("$path\command",$false)
        $root.DeleteSubKey($path,$false)
    } else {
        if (!(Find-TargetExecutable $key) -or !(Test-Path -LiteralPath $exe -PathType Leaf)) { continue }
        $verb = $root.CreateSubKey($path)
        try {
            $verb.SetValue('AgentProxyOwner',$AgentRoot)
            $verb.SetValue('',"Agent-Proxy  ·  $($app.Label)")
            $verb.SetValue('Icon',('"{0}",0' -f $exe))
            $command = $verb.CreateSubKey('command')
            try { $command.SetValue('',('"{0}" -ReagyWorkingDirectory "%V\."' -f $exe)) }
            finally { $command.Dispose() }
        } finally { $verb.Dispose() }
    }
    $count++
}
$count
