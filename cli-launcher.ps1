function Start-CliTarget {
    $backup = @{}
    foreach ($key in $environmentMap.Keys) {
        $backup[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
    }
    $oldErrorAction = $ErrorActionPreference
    try {
        foreach ($key in $environmentMap.Keys) {
            [Environment]::SetEnvironmentVariable($key, [string]$environmentMap[$key], 'Process')
        }
        $ErrorActionPreference = 'Continue'
        & $targetInfo.Path @TargetArgs
        $exitCode = if ($null -eq $LASTEXITCODE) { 0 } else { $LASTEXITCODE }
    } finally {
        $ErrorActionPreference = $oldErrorAction
        foreach ($key in $backup.Keys) {
            [Environment]::SetEnvironmentVariable($key, $backup[$key], 'Process')
        }
    }
    Write-Log "$Target exited with code $exitCode"
    exit $exitCode
}
