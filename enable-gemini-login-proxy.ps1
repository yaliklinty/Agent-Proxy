[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$installDir = Join-Path $env:LOCALAPPDATA 'Google\Gemini'
if (-not (Test-Path -LiteralPath $installDir -PathType Container)) {
    throw 'Gemini for Windows must be installed before enabling its login proxy resolver.'
}
$configDir = Join-Path $installDir 'Config'
$path = Join-Path $configDir 'sys_preferences.json'
$exists = Test-Path -LiteralPath $path -PathType Leaf

$preferences = [pscustomobject]@{}
if ($exists) {
    $current = [IO.File]::ReadAllText($path)
    if (-not $current.TrimStart().StartsWith('{')) { throw "Expected a JSON object in $path" }
    $preferences = ConvertFrom-Json -InputObject $current
    if ($preferences.EnableProxyResolver -is [bool] -and $preferences.EnableProxyResolver) {
        Write-Host 'Gemini native login proxy resolver is already enabled.'
        return
    }
}

$preferences | Add-Member -NotePropertyName 'EnableProxyResolver' -NotePropertyValue $true -Force
$content = $preferences | ConvertTo-Json -Depth 100
$null = New-Item -ItemType Directory -Path $configDir -Force
$tempPath = Join-Path $configDir ('sys_preferences.' + [guid]::NewGuid().ToString('N') + '.tmp')
try {
    [IO.File]::WriteAllText($tempPath, $content + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
    if ($exists) {
        if ([IO.File]::ReadAllText($path) -cne $current) { throw "Gemini preferences changed while updating $path. Run this script again." }
        [IO.File]::Replace($tempPath, $path, [NullString]::Value)
    } else {
        [IO.File]::Move($tempPath, $path)
    }
} finally {
    Remove-Item -LiteralPath $tempPath -Force -ErrorAction SilentlyContinue
}

Write-Host 'Enabled the Gemini native login proxy resolver. Fully restart Gemini to apply it.'
