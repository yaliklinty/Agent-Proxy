[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$MihomoPath,
    [Parameter(Mandatory)][string]$NetDetourProfile,
    [switch]$DryRun,
    [switch]$LoginBrowser,
    [string[]]$TargetArgs = @()
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'reagy-targets.ps1')
. (Join-Path $PSScriptRoot 'gemini-relay-core.ps1')

try {
    foreach ($name in @('ndetourd', 'ndtwfp')) {
        $service = Get-Service -Name $name -ErrorAction SilentlyContinue
        if (-not $service -or $service.Status -ne 'Running') { throw "NetDetour service or WFP driver is stopped: $name" }
    }

    $geminiPath = Find-TargetExecutable -TargetName Gemini
    if (-not $geminiPath) { throw 'Gemini for Windows was not found.' }
    $profile = [xml](Get-Content -LiteralPath $NetDetourProfile -Raw)
    $rule = @($profile.NPSX.rules.rule | Where-Object { $_.name -eq 'Gemini TCP' -and $_.isDisabled -ne 'true' })
    if ($rule.Count -ne 1 -or $geminiPath -notin @($rule[0].programs.program.value)) {
        throw 'The NetDetour rule needs to be updated for this Gemini installation.'
    }
    & (Join-Path $PSScriptRoot 'launch-gemini-relay.ps1') @PSBoundParameters
    exit $LASTEXITCODE
} catch {
    Write-Host "ERROR: $($_.Exception.Message)"
    exit 5
}
