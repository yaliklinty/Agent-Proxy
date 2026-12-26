# Shared target discovery and Win32 PE icon extraction helpers for reagy.
# Pure ASCII + LF so Windows PowerShell 5.1 reads it identically regardless of locale.

$script:ReagyUninstallEntries = $null
$script:ReagyShortcutTargets = $null

function Get-ReagyUninstallEntries {
    if ($null -ne $script:ReagyUninstallEntries) { return $script:ReagyUninstallEntries }
    $list = New-Object System.Collections.Generic.List[psobject]
    $roots = @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($root in $roots) {
        try {
            foreach ($item in (Get-ItemProperty -Path $root -ErrorAction SilentlyContinue)) {
                $list.Add($item)
            }
        } catch { }
    }
    $script:ReagyUninstallEntries = $list.ToArray()
    return $script:ReagyUninstallEntries
}

function Clean-ReagyExecutablePath {
    param([string]$RawValue)
    if ([string]::IsNullOrWhiteSpace($RawValue)) { return $null }
    $v = $RawValue.Trim()
    if ($v.StartsWith('"')) {
        $end = $v.IndexOf('"', 1)
        if ($end -gt 1) { $v = $v.Substring(1, $end - 1) }
    } else {
        $v = $v -replace ',\s*-?\d+\s*$', ''
        if ($v -match '^(.+?\.exe)\s+') { $v = $Matches[1] }
    }
    $v = [Environment]::ExpandEnvironmentVariables($v).Trim().Trim('"')
    if (-not $v) { return $null }
    if ($v.IndexOfAny([IO.Path]::GetInvalidPathChars()) -ge 0) { return $null }
    return $v
}

function Get-SafeFileName {
    param([string]$PathValue)
    if ([string]::IsNullOrWhiteSpace($PathValue)) { return $null }
    try { return [IO.Path]::GetFileName($PathValue) } catch { return $null }
}

function Get-ReagyShortcutTargets {
    if ($null -ne $script:ReagyShortcutTargets) { return $script:ReagyShortcutTargets }
    $targets = New-Object System.Collections.Generic.List[string]
    $folders = @(
        [Environment]::GetFolderPath('Desktop'),
        [Environment]::GetFolderPath('CommonDesktopDirectory'),
        [Environment]::GetFolderPath('StartMenu'),
        [Environment]::GetFolderPath('CommonStartMenu')
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) } | Select-Object -Unique

    if ($folders.Count -gt 0) {
        $ws = $null
        try {
            $ws = New-Object -ComObject WScript.Shell
            foreach ($folder in $folders) {
                foreach ($lnk in (Get-ChildItem -LiteralPath $folder -Filter '*.lnk' -Recurse -ErrorAction SilentlyContinue)) {
                    try {
                        $t = ($ws.CreateShortcut($lnk.FullName)).TargetPath
                        if ($t -and ($t -notlike '*-Proxy.exe')) { $targets.Add($t) }
                    } catch { }
                }
            }
        } catch { }
    }
    $script:ReagyShortcutTargets = $targets.ToArray()
    return $script:ReagyShortcutTargets
}

function Find-ExecutableByName {
    param([string[]]$ExeNames)
    $candidates = New-Object System.Collections.Generic.List[string]

    foreach ($exeName in $ExeNames) {
        foreach ($regRoot in @(
            "HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths\$exeName",
            "HKLM:\Software\Microsoft\Windows\CurrentVersion\App Paths\$exeName"
        )) {
            try {
                $ap = Get-ItemProperty -LiteralPath $regRoot -ErrorAction SilentlyContinue
                if ($ap -and $ap.'(default)') {
                    $p = Clean-ReagyExecutablePath $ap.'(default)'
                    if ($p) { $candidates.Add($p) }
                }
            } catch { }
        }
    }

    foreach ($entry in (Get-ReagyUninstallEntries)) {
        $iconPath = Clean-ReagyExecutablePath $entry.DisplayIcon
        $iconName = Get-SafeFileName $iconPath
        $installLoc = Clean-ReagyExecutablePath $entry.InstallLocation
        foreach ($exeName in $ExeNames) {
            if ($iconName -and ($iconName -ieq $exeName)) {
                $candidates.Add($iconPath)
            }
            if ($installLoc) {
                try {
                    if (Test-Path -LiteralPath $installLoc -PathType Container) {
                        $candidates.Add((Join-Path $installLoc $exeName))
                    }
                } catch { }
            }
        }
    }

    foreach ($shortcutTarget in (Get-ReagyShortcutTargets)) {
        $cleanShortcut = Clean-ReagyExecutablePath $shortcutTarget
        $base = Get-SafeFileName $cleanShortcut
        if (-not $base) { continue }
        foreach ($exeName in $ExeNames) {
            if ($base -ieq $exeName) { $candidates.Add($cleanShortcut) }
        }
    }

    return ($candidates | Where-Object {
        if (-not $_) { return $false }
        try { return (Test-Path -LiteralPath $_ -PathType Leaf) } catch { return $false }
    } | Select-Object -First 1)
}

function Get-GeminiBuildPathPattern {
    param([string]$ExecutablePath)
    $buildDir = Split-Path -Parent $ExecutablePath
    if ((Split-Path -Leaf $ExecutablePath) -ieq 'Gemini.exe' -and
        (Split-Path -Leaf $buildDir) -match '^app-\d+(?:\.\d+){1,3}$') {
        $installDir = Split-Path -Parent $buildDir
        return '^' + [regex]::Escape($installDir) + '\\app-\d+(?:\.\d+){1,3}\\Gemini\.exe$'
    }
}

function Find-GeminiExecutable {
    # The root executable is an installer launcher. Target the versioned Electron
    # executable so proxy switches reach it and we can find the running app.
    $geminiExe = Join-Path $env:LOCALAPPDATA 'Google\Gemini\Gemini.exe'
    if (-not (Test-Path -LiteralPath $geminiExe -PathType Leaf)) {
        $geminiExe = Find-ExecutableByName -ExeNames @('Gemini.exe')
    }
    if (-not $geminiExe) { return }

    $installDir = Split-Path -Parent $geminiExe
    $build = Get-ChildItem -LiteralPath $installDir -Directory -Filter 'app-*' -ErrorAction SilentlyContinue |
        ForEach-Object {
            $version = $null
            if ([version]::TryParse($_.Name.Substring(4), [ref]$version)) {
                $exe = Join-Path $_.FullName 'Gemini.exe'
                if ((Test-Path -LiteralPath $exe -PathType Leaf) -and
                    (Test-Path -LiteralPath (Join-Path $_.FullName 'resources\app.asar') -PathType Leaf)) {
                    [pscustomobject]@{ Version = $version; Path = $exe }
                }
            }
        } | Sort-Object -Property Version -Descending | Select-Object -First 1
    if ($build) { return $build.Path }
    return $geminiExe
}

function Find-GuiExecutable {
    param([string]$TargetName = $Target)
    $programsDir = Join-Path $env:LOCALAPPDATA 'Programs'
    $pf86 = ${env:ProgramFiles(x86)}

    function Add-ProgramCandidates {
        param([string]$ExeName)
        if (-not (Test-Path -LiteralPath $programsDir)) { return @() }
        return @(Get-ChildItem -LiteralPath $programsDir -Filter $ExeName -Recurse -Depth 2 -ErrorAction SilentlyContinue |
            Select-Object -ExpandProperty FullName)
    }

    $candidates = @()
    $exeNames = @()
    switch ($TargetName) {
        'Gemini' { return (Find-GeminiExecutable) }
        'Antigravity' {
            $exeNames = @('Antigravity.exe')
            $candidates += @(
                (Join-Path $programsDir 'antigravity\Antigravity.exe'),
                (Join-Path $programsDir 'Antigravity\Antigravity.exe'),
                (Join-Path $env:ProgramFiles 'Antigravity\Antigravity.exe')
            )
            if ($pf86) { $candidates += (Join-Path $pf86 'Antigravity\Antigravity.exe') }
            $candidates += Add-ProgramCandidates 'Antigravity.exe'
        }
        'ClaudeApp' {
            $exeNames = @('Claude.exe', 'claude.exe')
            $candidates += @(
                (Join-Path $env:LOCALAPPDATA 'AnthropicClaude\claude.exe'),
                (Join-Path $programsDir 'Claude\Claude.exe'),
                (Join-Path $programsDir 'claude\Claude.exe'),
                (Join-Path $env:ProgramFiles 'Claude\Claude.exe'),
                (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\Claude.exe')
            )
            if ($pf86) { $candidates += (Join-Path $pf86 'Claude\Claude.exe') }
            $candidates += Add-ProgramCandidates 'Claude.exe'
            $candidates += Add-ProgramCandidates 'claude.exe'
        }
        'GrokApp' {
            $exeNames = @('Grok.exe')
            $candidates += @(
                (Join-Path $programsDir 'Grok\Grok.exe'),
                (Join-Path $programsDir 'grok\Grok.exe'),
                (Join-Path $env:ProgramFiles 'Grok\Grok.exe'),
                (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\Grok.exe')
            )
            if ($pf86) { $candidates += (Join-Path $pf86 'Grok\Grok.exe') }
            $candidates += Add-ProgramCandidates 'Grok.exe'
        }
        'ChatGPT' {
            $exeNames = @('ChatGPT.exe', 'chatgpt-desktop.exe', 'Codex.exe')
            # MSIX / Microsoft Store package (OpenAI.Codex hosts ChatGPT.exe; also check standalone OpenAI.ChatGPT-Desktop)
            $pkgRoots = New-Object System.Collections.Generic.List[string]
            if (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue) {
                foreach ($pkgName in @('OpenAI.Codex', 'OpenAI.ChatGPT-Desktop')) {
                    try {
                        foreach ($pkg in @(Get-AppxPackage -Name $pkgName -ErrorAction SilentlyContinue)) {
                            if ($pkg.InstallLocation) { $pkgRoots.Add($pkg.InstallLocation) }
                        }
                    } catch { }
                }
            }
            $pkgRegRoot = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\Repository\Packages'
            if (Test-Path -LiteralPath $pkgRegRoot -PathType Container) {
                try {
                    foreach ($sub in (Get-ChildItem -LiteralPath $pkgRegRoot -ErrorAction SilentlyContinue)) {
                        if ($sub.PSChildName -like 'OpenAI.Codex*' -or $sub.PSChildName -like 'OpenAI.ChatGPT*') {
                            $prop = Get-ItemProperty -LiteralPath $sub.PSPath -ErrorAction SilentlyContinue
                            if ($prop -and $prop.PackageRootFolder -and -not $pkgRoots.Contains($prop.PackageRootFolder)) {
                                $pkgRoots.Add($prop.PackageRootFolder)
                            }
                        }
                    }
                } catch { }
            }
            foreach ($root in $pkgRoots) {
                $candidates += @(
                    (Join-Path $root 'app\ChatGPT.exe'),
                    (Join-Path $root 'ChatGPT.exe'),
                    (Join-Path $root 'app\Codex.exe')
                )
            }
            $candidates += @(
                (Join-Path $programsDir 'ChatGPT\ChatGPT.exe'),
                (Join-Path $programsDir 'chatgpt\ChatGPT.exe'),
                (Join-Path $programsDir 'Codex\Codex.exe'),
                (Join-Path $programsDir 'codex\Codex.exe'),
                (Join-Path $env:ProgramFiles 'ChatGPT\ChatGPT.exe'),
                (Join-Path $env:ProgramFiles 'Codex\Codex.exe'),
                (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\ChatGPT.exe'),
                (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\chatgpt-desktop.exe'),
                (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\Codex.exe')
            )
            if ($pf86) {
                $candidates += (Join-Path $pf86 'ChatGPT\ChatGPT.exe')
                $candidates += (Join-Path $pf86 'Codex\Codex.exe')
            }
            $candidates += Add-ProgramCandidates 'ChatGPT.exe'
            $candidates += Add-ProgramCandidates 'Codex.exe'
        }
    }

    $hit = $candidates | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1
    if ($hit) { return $hit }
    return (Find-ExecutableByName -ExeNames $exeNames)
}

function Find-CliExecutable {
    param([string]$TargetName = $Target)
    $names = switch ($TargetName) {
        'AgyCli'    { @('agy', 'agy.exe') }
        'CodexCli'  { @('codex', 'codex.exe', 'codex.cmd') }
        'GrokBuild' { @('grok', 'grok.exe', 'grok.cmd') }
        default     { @('claude', 'claude.exe', 'claude.cmd') }
    }
    foreach ($name in $names) {
        $command = Get-Command $name -CommandType Application, ExternalScript -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($command) { return $command.Source }
    }

    $fallbacks = switch ($TargetName) {
        'AgyCli' {
            @(
                (Join-Path $env:LOCALAPPDATA 'agy\bin\agy.exe'),
                (Join-Path $env:USERPROFILE '.local\bin\agy.exe')
            )
        }
        'CodexCli' {
            @(
                (Join-Path $env:APPDATA 'npm\codex.cmd'),
                (Join-Path $env:APPDATA 'npm\codex.exe'),
                (Join-Path $env:LOCALAPPDATA 'pnpm\codex.cmd'),
                (Join-Path $env:USERPROFILE '.local\bin\codex.exe'),
                (Join-Path $env:USERPROFILE '.cargo\bin\codex.exe')
            )
        }
        'GrokBuild' {
            $arr = @()
            if ($env:GROK_BIN_DIR) { $arr += (Join-Path $env:GROK_BIN_DIR 'grok.exe') }
            $arr += @(
                (Join-Path $env:USERPROFILE '.grok\bin\grok.exe'),
                (Join-Path $env:APPDATA 'npm\grok.cmd'),
                (Join-Path $env:LOCALAPPDATA 'pnpm\grok.cmd'),
                (Join-Path $env:USERPROFILE '.cargo\bin\grok.exe')
            )
            $arr
        }
        default {
            @(
                (Join-Path $env:USERPROFILE '.local\bin\claude.exe'),
                (Join-Path $env:USERPROFILE '.claude\local\claude.exe'),
                (Join-Path $env:APPDATA 'npm\claude.cmd'),
                (Join-Path $env:APPDATA 'npm\claude.exe'),
                (Join-Path $env:LOCALAPPDATA 'pnpm\claude.cmd'),
                (Join-Path $env:LOCALAPPDATA 'Programs\claude\claude.exe')
            )
        }
    }
    $hit = $fallbacks | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1
    if ($hit) { return $hit }
    return (Find-ExecutableByName -ExeNames @($names | Where-Object { $_ -like '*.exe' }))
}

function Get-GuiLaunchExecutable {
    param(
        [Parameter(Mandatory = $true)][string]$TargetName,
        [Parameter(Mandatory = $true)][string]$ExecutablePath
    )
    if ($TargetName -eq 'ChatGPT' -and $ExecutablePath -match '\\WindowsApps\\') {
        $winAppsDir = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'
        $aliasCandidates = New-Object System.Collections.Generic.List[string]
        $aliasCandidates.Add((Join-Path $winAppsDir 'chatgpt-desktop.exe'))
        if (Test-Path -LiteralPath $winAppsDir -PathType Container) {
            try {
                foreach ($pkgDir in (Get-ChildItem -LiteralPath $winAppsDir -Directory -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -like 'OpenAI.Codex*' -or $_.Name -like 'OpenAI.ChatGPT*' })) {
                    $aliasCandidates.Add((Join-Path $pkgDir.FullName 'chatgpt-desktop.exe'))
                }
            } catch { }
        }
        $alias = $aliasCandidates | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1
        if ($alias) { return $alias }
    }
    return $ExecutablePath
}

function Test-ReagyGuiTarget {
    param([string]$TargetName)
    return ($TargetName -in @('Antigravity', 'ChatGPT', 'Gemini', 'ClaudeApp', 'GrokApp'))
}

function Find-TargetExecutable {
    param([Parameter(Mandatory = $true)][string]$TargetName)
    if (Test-ReagyGuiTarget $TargetName) {
        return (Find-GuiExecutable -TargetName $TargetName)
    }
    return (Find-CliExecutable -TargetName $TargetName)
}

function Initialize-ReagyIconExtractor {
    if ('ReagyIconExtractor' -as [type]) { return }
    $code = @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;

public static class ReagyIconExtractor
{
    private const uint LOAD_LIBRARY_AS_DATAFILE = 0x00000002;
    private const uint LOAD_LIBRARY_AS_IMAGE_RESOURCE = 0x00000020;
    private static readonly IntPtr RT_ICON = (IntPtr)3;
    private static readonly IntPtr RT_GROUP_ICON = (IntPtr)14;

    private delegate bool EnumResNameProc(IntPtr hModule, IntPtr lpszType, IntPtr lpszName, IntPtr lParam);

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern void SHChangeNotify(uint eventId, uint flags, string path, IntPtr unused);

    public static void NotifyUpdated(string path)
    {
        // SHCNE_UPDATEITEM, SHCNF_PATHW | SHCNF_FLUSHNOWAIT
        SHChangeNotify(0x2000, 0x2005, path, IntPtr.Zero);
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern uint ExtractIconEx(string lpszFile, int nIconIndex, IntPtr[] phiconLarge, IntPtr[] phiconSmall, uint nIcons);

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern IntPtr LoadLibraryEx(string lpFileName, IntPtr hFile, uint dwFlags);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool FreeLibrary(IntPtr hModule);

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool EnumResourceNames(IntPtr hModule, IntPtr lpszType, EnumResNameProc lpEnumFunc, IntPtr lParam);

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern IntPtr FindResource(IntPtr hModule, IntPtr lpName, IntPtr lpType);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr LoadResource(IntPtr hModule, IntPtr hResInfo);

    [DllImport("kernel32.dll")]
    private static extern IntPtr LockResource(IntPtr hResData);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern uint SizeofResource(IntPtr hModule, IntPtr hResInfo);

    public static bool HasEmbeddedIcon(string exePath)
    {
        if (string.IsNullOrEmpty(exePath) || !File.Exists(exePath)) { return false; }
        if (!exePath.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) { return false; }
        return ExtractIconEx(exePath, -1, null, null, 0) > 0;
    }

    public static bool ExtractMainIcon(string exePath, string outIcoPath)
    {
        if (!HasEmbeddedIcon(exePath)) { return false; }

        IntPtr hMod = LoadLibraryEx(exePath, IntPtr.Zero, LOAD_LIBRARY_AS_DATAFILE | LOAD_LIBRARY_AS_IMAGE_RESOURCE);
        if (hMod == IntPtr.Zero) { return false; }

        try
        {
            byte[] groupBytes = null;
            EnumResourceNames(hMod, RT_GROUP_ICON, (h, t, name, lParam) =>
            {
                IntPtr hGroupRes = FindResource(h, name, RT_GROUP_ICON);
                if (hGroupRes == IntPtr.Zero) { return true; }
                uint groupSize = SizeofResource(h, hGroupRes);
                IntPtr hGroupData = LoadResource(h, hGroupRes);
                if (hGroupData == IntPtr.Zero || groupSize < 6) { return true; }
                IntPtr pGroup = LockResource(hGroupData);
                if (pGroup == IntPtr.Zero) { return true; }

                groupBytes = new byte[groupSize];
                Marshal.Copy(pGroup, groupBytes, 0, (int)groupSize);
                return false;
            }, IntPtr.Zero);

            if (groupBytes == null || groupBytes.Length < 6) { return false; }

            ushort reserved = BitConverter.ToUInt16(groupBytes, 0);
            ushort type = BitConverter.ToUInt16(groupBytes, 2);
            ushort count = BitConverter.ToUInt16(groupBytes, 4);
            if (reserved != 0 || type != 1 || count == 0 || groupBytes.Length < 6 + count * 14) { return false; }

            var entries = new List<byte[]>();
            var images = new List<byte[]>();
            for (int i = 0; i < count; i++)
            {
                int off = 6 + i * 14;
                ushort nId = BitConverter.ToUInt16(groupBytes, off + 12);
                IntPtr hIconRes = FindResource(hMod, (IntPtr)nId, RT_ICON);
                if (hIconRes == IntPtr.Zero) { continue; }
                uint iconSize = SizeofResource(hMod, hIconRes);
                IntPtr hIconData = LoadResource(hMod, hIconRes);
                if (hIconData == IntPtr.Zero || iconSize == 0) { continue; }
                IntPtr pIcon = LockResource(hIconData);
                if (pIcon == IntPtr.Zero) { continue; }

                byte[] img = new byte[iconSize];
                Marshal.Copy(pIcon, img, 0, (int)iconSize);

                byte[] dirEntry = new byte[12];
                Array.Copy(groupBytes, off, dirEntry, 0, 12);
                entries.Add(dirEntry);
                images.Add(img);
            }

            if (entries.Count == 0) { return false; }

            using (var ms = new MemoryStream())
            using (var bw = new BinaryWriter(ms))
            {
                bw.Write((ushort)0);
                bw.Write((ushort)1);
                bw.Write((ushort)entries.Count);
                int dataOffset = 6 + entries.Count * 16;
                for (int i = 0; i < entries.Count; i++)
                {
                    bw.Write(entries[i]);
                    bw.Write((uint)dataOffset);
                    dataOffset += images[i].Length;
                }
                for (int i = 0; i < images.Count; i++)
                {
                    bw.Write(images[i]);
                }
                File.WriteAllBytes(outIcoPath, ms.ToArray());
            }
            return true;
        }
        finally
        {
            FreeLibrary(hMod);
        }
    }
}
'@
    Add-Type -TypeDefinition $code
}

function Export-ExecutableMainIcon {
    param(
        [Parameter(Mandatory = $true)][string]$ExecutablePath,
        [Parameter(Mandatory = $true)][string]$OutputIcoPath
    )
    Initialize-ReagyIconExtractor
    return [ReagyIconExtractor]::ExtractMainIcon($ExecutablePath, $OutputIcoPath)
}
