. "$PSScriptRoot\..\gui-launcher.ps1"
$ErrorActionPreference = 'Stop'
$file = Join-Path (Split-Path $PSScriptRoot) 'launch-proxy.ps1'
$errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($file,[ref]$null,[ref]$errors)
if ($errors) { throw $errors[0] }
foreach ($fn in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]}, $false)) {
    . ([scriptblock]::Create($fn.Extent.Text))
}
function Test-IsGuiTarget { return $true }
$Target = 'ChatGPT'
$info = @{Path='C:\Program Files\WindowsApps\OpenAI.Codex_1\app\ChatGPT.exe';LaunchPath='C:\Users\Test\AppData\Local\Microsoft\WindowsApps\chatgpt-desktop.exe'}
$proxy = @{SafeUrl='http://127.0.0.1:7897'}
$flag = ' --proxy-server=' + $proxy.SafeUrl
$main = @{CommandLine='"' + $info.Path + '"' + $flag}
$old = @{CommandLine='"' + $info.LaunchPath + '"' + $flag}
$child = @{CommandLine='ChatGPT.exe --type=renderer'}
$click = @{CommandLine='ChatGPT.exe type=click'}
if ((Get-ChatGPTLaunchConflict @{Main=@($old,$child)} $proxy $info) -notlike 'Legacy*') { throw 'Legacy alias missed' }
if ((Get-ChatGPTLaunchConflict @{Main=@($main,$click)} $proxy $info) -notlike 'Mixed*') { throw 'Mixed launch missed' }
if (Get-ChatGPTLaunchConflict @{Main=@($main,$child)} $proxy $info) { throw 'Renderer counted as main' }
Initialize-DetachedLauncher
Write-Host 'PASS ChatGPT activation checks'
