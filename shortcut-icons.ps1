# Explorer and desktop utilities can cache an icon by path even after an EXE
# is replaced. Change the icon path only when its actual resource bytes change.
function Get-ShortcutIconDirectory {
    Join-Path $env:LOCALAPPDATA 'Agent-Proxy\icons'
}

function Get-LauncherShortcutIcon([string]$Exe) {
    $directory = Get-ShortcutIconDirectory
    $null = [IO.Directory]::CreateDirectory($directory)
    $tmp = Join-Path $directory ([guid]::NewGuid().ToString('N') + '.tmp')
    try {
        if (!(Export-ExecutableMainIcon $Exe $tmp)) { throw 'Cannot extract launcher icon.' }
        $hash = (Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash
        $icon = Join-Path $directory "$hash.ico"
        $written = $false
        if (![IO.File]::Exists($icon)) {
            try { [IO.File]::Move($tmp,$icon); $written = $true }
            catch [IO.IOException] { if (![IO.File]::Exists($icon)) { throw } }
        }
        if (!$written -and (Get-FileHash -LiteralPath $icon -Algorithm SHA256).Hash -ne $hash) {
            [IO.File]::Replace($tmp,$icon,"$tmp.bak")
            $written = $true
        }
        [pscustomobject]@{ Location = "$icon,0"; Written = $written }
    } finally {
        [IO.File]::Delete($tmp)
        [IO.File]::Delete("$tmp.bak")
    }
}

function Sync-LauncherShortcuts {
    param([string]$Directory, [string[]]$Launchers, [switch]$SkipIconRefresh)
    if (!$Directory -or ![IO.Directory]::Exists($Directory)) { return }
    $ws = New-Object -ComObject WScript.Shell
    $icons = @{}
    $managed = '^' + [regex]::Escape((Get-ShortcutIconDirectory)) + '\\[0-9a-f]{64}\.ico,0$'
    foreach ($file in Get-ChildItem -LiteralPath $Directory -Filter '*.lnk' -File) {
        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        try {
            $link = $ws.CreateShortcut($file.FullName)
            $exe = $link.TargetPath
            if ($exe -notin $Launchers -or ![IO.File]::Exists($exe)) { continue }
            $old = $link.IconLocation
            # Explorer defaults, previous launcher formats, and our own cache only.
            if ($old -notin @('',',0',"$exe,0","$exe,-32512") -and $old -notmatch $managed) { continue }
            if (!$icons.ContainsKey($exe)) { $icons[$exe] = Get-LauncherShortcutIcon $exe }
            $icon = $icons[$exe]
            if ($old -ne $icon.Location) {
                $link.IconLocation = $icon.Location
                $link.Save()
            } elseif (!$icon.Written) { continue }
            if (!$SkipIconRefresh) { [ReagyIconExtractor]::NotifyUpdated($file.FullName) }
        } catch {
            Write-Warning 'Could not sync a shortcut icon. Check desktop and icon cache permissions.'
        }
    }
}
