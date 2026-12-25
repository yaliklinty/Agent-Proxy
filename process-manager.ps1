function Get-ProcessParentMap {
    # System.Diagnostics.Process has no ParentProcessId (not on Windows PowerShell
    # 5.1, not on .NET 10), so a Process-based tree walk silently sees zero children
    # and -Restart leaves child processes such as language_server.exe running.
    # Win32_Process is the only reliable parent source on both runtimes.
    $map = @{}
    try {
        foreach ($cim in Get-CimInstance -ClassName Win32_Process -Property ProcessId, ParentProcessId, CommandLine -ErrorAction Stop) {
            $map[[int]$cim.ProcessId] = @{
                ParentProcessId = [int]$cim.ParentProcessId
                CommandLine     = [string]$cim.CommandLine
            }
        }
    } catch { }
    return $map
}

function Get-TargetProcessTree {
    param([string]$ExecutablePath)
    $targetPath = [IO.Path]::GetFullPath($ExecutablePath)
    $geminiBuildPattern = if ($Target -eq 'Gemini') { Get-GeminiBuildPathPattern $targetPath }
    $procInfoMap = Get-ProcessParentMap
    $all = @(Get-Process -ErrorAction SilentlyContinue | ForEach-Object {
        $path = $null
        try { $path = $_.Path } catch { }
        $id = [int]$_.Id
        $info = if ($procInfoMap.ContainsKey($id)) { $procInfoMap[$id] } else { $null }
        [pscustomobject]@{
            Id = $id
            ParentProcessId = $(if ($info) { $info.ParentProcessId } else { 0 })
            CommandLine = $(if ($info) { $info.CommandLine } else { '' })
            Path = $path
            ProcessName = $_.ProcessName
            Ref = $_
        }
    })

    $main = @($all | Where-Object {
        $_.Path -and ([IO.Path]::GetFullPath($_.Path) -ieq $targetPath -or
            ($geminiBuildPattern -and $_.Path -match $geminiBuildPattern))
    })
    if ($main.Count -eq 0) { return @{ Main = @(); Processes = @(); Ids = @() } }

    $ids = New-Object 'System.Collections.Generic.HashSet[int]'
    $queue = New-Object 'System.Collections.Generic.Queue[int]'
    foreach ($process in $main) { [void]$ids.Add($process.Id); $queue.Enqueue($process.Id) }
    while ($queue.Count -gt 0) {
        $parentId = $queue.Dequeue()
        foreach ($child in ($all | Where-Object { $_.ParentProcessId -eq $parentId })) {
            if ($ids.Add($child.Id)) { $queue.Enqueue($child.Id) }
        }
    }
    $processes = @($all | Where-Object { $ids.Contains($_.Id) })
    return @{ Main = $main; Processes = $processes; Ids = @($ids) }
}

function Stop-TargetTree {
    param(
        [string]$ExecutablePath,
        [int]$TimeoutSec = 10
    )
    $tree = Get-TargetProcessTree $ExecutablePath
    if ($tree.Main.Count -eq 0) { return }

    $initial = @()
    foreach ($process in $tree.Processes) {
        $startTime = $null
        try { $startTime = $process.Ref.StartTime } catch { }
        $initial += @{ Id = $process.Id; StartTime = $startTime }
    }

    Write-Log "Restart requested: closing $($tree.Main.Count) $Target process(es) and $($tree.Processes.Count) process(es) in their tree."
    foreach ($process in $tree.Main) {
        try {
            if ($process.Ref.MainWindowHandle -ne 0) { [void]$process.Ref.CloseMainWindow() }
        } catch { }
    }

    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    do {
        Start-Sleep -Milliseconds 250
        $tree = Get-TargetProcessTree $ExecutablePath
    } while ($tree.Main.Count -gt 0 -and (Get-Date) -lt $deadline)

    $remaining = New-Object System.Collections.Generic.List[int]
    foreach ($id in $tree.Ids) {
        if (-not $remaining.Contains($id)) { $remaining.Add($id) }
    }
    if ($remaining.Count -eq 0) {
        Start-Sleep -Milliseconds 400
    }
    foreach ($entry in $initial) {
        if ($remaining.Contains($entry.Id)) { continue }
        $proc = Get-Process -Id $entry.Id -ErrorAction SilentlyContinue
        if (-not $proc) { continue }
        $sameStart = $true
        if ($null -ne $entry.StartTime) {
            try { $sameStart = ($proc.StartTime -eq $entry.StartTime) } catch { $sameStart = $false }
        }
        if ($sameStart) { $remaining.Add($entry.Id) }
    }

    if ($remaining.Count -gt 0) {
        Write-Log 'Graceful close timed out; forcing only the remaining target process tree to stop.'
        foreach ($pidToStop in $remaining) {
            try { Stop-Process -Id $pidToStop -Force -ErrorAction Stop } catch { }
        }
        Start-Sleep -Seconds 2
    }
}
