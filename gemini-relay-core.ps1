# Called under the relay startup mutex, only when the port is free.
# Keep Clash Verge's process name and executable out of the relay lifecycle.
function Install-GeminiRelayCore {
    param([Parameter(Mandatory)][string]$Source, [Parameter(Mandatory)][string]$Destination)
    $hash = (Get-FileHash -LiteralPath $Source -Algorithm SHA256 -ErrorAction Stop).Hash
    if ((Test-Path -LiteralPath $Destination -PathType Leaf) -and
        (Get-FileHash -LiteralPath $Destination -Algorithm SHA256 -ErrorAction Stop).Hash -eq $hash) {
        return
    }
    Copy-Item -LiteralPath $Source -Destination $Destination -Force -ErrorAction Stop
    if ((Get-FileHash -LiteralPath $Destination -Algorithm SHA256 -ErrorAction Stop).Hash -ne $hash) {
        throw 'Gemini relay core verification failed.'
    }
}

function Find-Mihomo {
    $running = Get-Process -Name 'verge-mihomo','verge-mihomo-alpha' -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and (Test-Path -LiteralPath $_.Path -PathType Leaf) } | Select-Object -First 1
    if ($running) { return $running.Path }
    $clash = Find-ExecutableByName -ExeNames @('clash-verge.exe')
    if ($clash) {
        $exe = Join-Path (Split-Path -Parent $clash) 'verge-mihomo.exe'
        if (Test-Path -LiteralPath $exe -PathType Leaf) { return $exe }
    }
}
