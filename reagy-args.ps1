# Argument splitter shared by the wrapper scripts.
#
# Why not param(): PowerShell binds positional arguments to the first free
# declared parameter (a target argument like "exec" or "/c" ends up in -Port and
# fails type conversion) and rejects a bare '--' before the script body runs.
# The wrappers therefore have no param() block and split $args here instead:
# -Reagy* / launcher switches are translated, everything else is forwarded to
# the target program verbatim.

function Convert-ReagyArgs {
    param(
        [string[]]$Arguments,
        [hashtable]$ValueSwitches,
        [hashtable]$FlagSwitches
    )

    $forward = @{}
    $target = New-Object System.Collections.Generic.List[string]

    $i = 0
    while ($i -lt $Arguments.Count) {
        $token = [string]$Arguments[$i]
        if ($token -ieq '-ReagyTargetArgs') {
            # Everything after -ReagyTargetArgs belongs to the target, verbatim.
            for ($j = $i + 1; $j -lt $Arguments.Count; $j++) { $target.Add([string]$Arguments[$j]) }
            break
        }
        if ($ValueSwitches.ContainsKey($token)) {
            if ($i + 1 -ge $Arguments.Count) {
                Write-Host "ERROR: $token needs a value."
                exit 2
            }
            $forward[$ValueSwitches[$token]] = [string]$Arguments[$i + 1]
            $i += 2
            continue
        }
        if ($FlagSwitches.ContainsKey($token)) {
            $forward[$FlagSwitches[$token]] = [switch]$true
            $i += 1
            continue
        }
        $target.Add($token)
        $i += 1
    }

    return @{ Forward = $forward; TargetArgs = $target.ToArray() }
}
