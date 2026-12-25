function Initialize-ModelGateway {
    $syncFile = Join-Path $PSScriptRoot 'sync-gateway-proxifyre.ps1'
    $ports = @()
    $plan = $null
    $gatewayExe = $null
    try {
        . (Join-Path $PSScriptRoot 'gateway-discovery.ps1')
        . (Join-Path $PSScriptRoot 'relay-process.ps1')
        $selection = @{}
        if ($Target -eq 'CodexCli') { $selection = Get-GatewaySelection $TargetArgs }
        $selection.Harness = $Target
        $endpoints = @{}
        $ports = @(Get-HarnessGatewayPorts @selection -Endpoints $endpoints)
        if (!$ports.Count) { return }
        $plan = & $syncFile @selection
        if (!$plan) {
            if ($ports.Count -eq 1) {
                $endpoint = $endpoints[$ports[0]]
                $gatewayExe = Get-RegisteredGateway $endpoint $Target (Join-Path $env:ProgramFiles 'ProxiFyre\app-config.json')
            }
        }
    } catch {
        if ($ports.Count -or $pendingRestart) { throw }
        Write-Log "Gateway discovery skipped: $($_.Exception.Message)"
        return
    }
    if (!$gatewayExe -and !$plan) {
        if ($pendingRestart) { throw 'Local model gateway unavailable or unverified. Start it before restarting this app.' }
        Write-Log 'Local model gateway is not managed or unavailable. Check its listener and registration.'
        return
    }
    if ($gatewayExe -or $plan) {
        & (Join-Path $PSScriptRoot 'launch-gemini-relay.ps1') -RelayOnly -GenericProbe:($Target -notin @('ChatGPT','CodexCli'))
        if ($LASTEXITCODE -ne 0) { throw 'Model gateway relay failed.' }
        Start-GatewayProxyService
    }
    if ($gatewayExe) {
        Start-RegisteredGateway $gatewayExe $endpoint $Target
        $plan = & $syncFile @selection
        if (!$plan -or $gatewayExe -ne $plan.Listener -or $gatewayExe -notin $plan.Paths) { throw 'Could not verify the configured gateway.' }
    }
    if ($plan) {
        if ($plan.Changed) {
            Write-Log "Updating ProxiFyre gateway paths: $($plan.Paths -join ', ')"
            $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
            $syncArgs = '-NoProfile -ExecutionPolicy Bypass -File "' + $syncFile + '" -Apply'
            foreach ($key in $selection.Keys) { $syncArgs += " -$key " + $selection[$key] }
            $sync = Start-Process $ps -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ArgumentList $syncArgs
            if ($sync.ExitCode -ne 0 -or (& $syncFile @selection).Changed) { throw 'ProxiFyre gateway update failed. Check the service and Codex configuration.' }
        }
        try { Save-GatewayRegistration $plan }
        catch { Write-Log "Gateway auto-start registration skipped: $($_.Exception.Message)" }
    }
}
