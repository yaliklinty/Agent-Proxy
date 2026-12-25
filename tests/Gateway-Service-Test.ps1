$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\relay-process.ps1"
$script:starts = 0
$script:svc = [pscustomobject]@{ Status='Running'; StartType='Manual' }
$svc | Add-Member ScriptMethod WaitForStatus { param($state,$timeout) if ($this.Status -ne $state) { throw 'Unexpected state' } }
function Get-Service { $script:svc }
function Start-Sleep {}
function Start-Process {
    param($FilePath,$ArgumentList,$Verb,$WindowStyle,[switch]$Wait,[switch]$PassThru)
    if ($FilePath -ne "$env:SystemRoot\System32\sc.exe" -or $ArgumentList -ne 'start ProxiFyreService' -or $Verb -ne 'RunAs') { throw 'Unexpected command' }
    $script:starts++
    $script:svc.Status='Running'
    [pscustomobject]@{ExitCode=0}
}
Start-GatewayProxyService
if ($starts) { throw 'Restarted active service' }
$svc.Status='Stopped'
Start-GatewayProxyService
Start-GatewayProxyService
if ($starts -ne 1) { throw 'Expected one start' }
$svc.Status='Stopped'
$svc.StartType='Disabled'
try { Start-GatewayProxyService; throw 'Expected disabled service rejection' } catch { if ($_.Exception.Message -notlike '*is disabled*') { throw } }
if ($starts -ne 1) { throw 'Changed disabled service' }
'Gateway service tests passed'
