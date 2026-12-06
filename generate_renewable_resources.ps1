### Renewable resource generator (validated vibe script)

# Run the PowerShell generator with the path to the Victoria 3 `game` directory:

# ```powershell
# .\generate_renewable_resources.ps1 -GamePath 'F:\Program Files (x86)\Steam\steamapps\common\Victoria 3\game'
# ```

# It reads vanilla state and strategic region definitions. It writes `common\scripted_effects\ut_scripted_effects_renewable_resources.txt`; use `-OutputPath` to write elsewhere.
#
# Renewable potential uses progressive arable land tiers:
# - 0-10: 1 renewable potential per arable land
# - 11-100: 1 renewable potential per 2 arable land
# - Above 100: 1 renewable potential per 4 arable land
# The combined total is rounded down; zero amounts are omitted. For example, 100 arable land yields 55 potential.

# The generated file contains a renewable resources effect targeting `building_renewable_power_plant`. The generator does not activate the effect. It adds potential, so it should only be called once per game.

param(
    [string]$GamePath = 'F:\Program Files (x86)\Steam\steamapps\common\Victoria 3\game',

    [string]$OutputPath = (Join-Path $PSScriptRoot 'common\scripted_effects\ut_scripted_effects_renewable_resources.txt')
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Get-Blocks {
    param([string]$Text, [string]$Source)

    # Keep quoted strings intact and ignore braces and comment markers inside them.
    $tokens = [regex]::Matches($Text, '"(?:\\.|[^"\\])*"|#[^\r\n]*|[{}=]|[^\s{}=#]+')
    $depth = 0
    $name = $null
    $start = 0
    for ($i = 0; $i -lt $tokens.Count; $i++) {
        $token = $tokens[$i]
        if ($token.Value.StartsWith('#')) { continue }
        if ($depth -eq 0 -and $i + 2 -lt $tokens.Count -and
            $tokens[$i + 1].Value -eq '=' -and $tokens[$i + 2].Value -eq '{') {
            $name = $token.Value
            $start = $tokens[$i + 2].Index + 1
            $depth = 1
            $i += 2
        }
        elseif ($token.Value -eq '{') {
            $depth++
        }
        elseif ($token.Value -eq '}') {
            $depth--
            if ($depth -lt 0) { throw "Unexpected closing brace in $Source" }
            if ($depth -eq 0) {
                if ($null -eq $name) { throw "Unnamed block in $Source" }
                [pscustomobject]@{
                    Name = $name
                    Body = $Text.Substring($start, $token.Index - $start)
                }
                $name = $null
            }
        }
    }
    if ($depth -ne 0) { throw "Unclosed block in $Source" }
}

function Read-Blocks {
    param([string]$Directory)
    if (-not (Test-Path -LiteralPath $Directory -PathType Container)) {
        throw "Directory not found: $Directory"
    }
    $files = @(Get-ChildItem -LiteralPath $Directory -Filter '*.txt' -File | Sort-Object Name)
    if ($files.Count -eq 0) { throw "No text files found in $Directory" }
    foreach ($file in $files) {
        Get-Blocks ([IO.File]::ReadAllText($file.FullName)) $file.FullName
    }
}

$strategicRegions = @{}
$stateRegions = @{}
foreach ($region in (Read-Blocks (Join-Path $GamePath 'common\strategic_regions'))) {
    $stateBlocks = @(Get-Blocks $region.Body $region.Name | Where-Object Name -eq 'states')
    if ($stateBlocks.Count -eq 0) { continue }
    if ($stateBlocks.Count -ne 1 -or $strategicRegions.ContainsKey($region.Name)) {
        throw "Duplicate definition or states block for strategic region $($region.Name)"
    }
    $strategicRegions[$region.Name] = $true
    $body = [regex]::Replace($stateBlocks[0].Body, '(?m)#[^\r\n]*', '')
    foreach ($match in [regex]::Matches($body, '\bSTATE_[A-Za-z0-9_]+\b')) {
        $state = $match.Value
        if ($stateRegions.ContainsKey($state)) {
            throw "$state belongs to both $($stateRegions[$state]) and $($region.Name)"
        }
        $stateRegions[$state] = $region.Name
    }
}

$resources = @(
    @{ Kind = 'renewable'; Building = 'building_renewable_power_plant' }
)
$states = @{}
foreach ($state in (Read-Blocks (Join-Path $GamePath 'map_data\state_regions'))) {
    if ($states.ContainsKey($state.Name)) { throw "Duplicate state definition $($state.Name)" }
    $states[$state.Name] = $true
    $body = [regex]::Replace($state.Body, '(?m)#[^\r\n]*', '')
    $arable = [regex]::Matches($body, '(?m)^\s*arable_land\s*=\s*([^\s#{}]+)')
    if ($arable.Count -eq 0) { continue }
    if ($arable.Count -ne 1) { throw "Multiple arable_land values for $($state.Name)" }
    if ($arable[0].Groups[1].Value -notmatch '^\d+$') {
        throw "Invalid arable_land value for $($state.Name): $($arable[0].Groups[1].Value)"
    }
    if (-not $stateRegions.ContainsKey($state.Name)) { throw "No strategic region for $($state.Name)" }
    $land = [int]$arable[0].Groups[1].Value
    $amounts = @{
        renewable = [int][math]::Floor(
            [math]::Min($land, 10) +
            [math]::Min([math]::Max($land - 10, 0), 90) / 2 +
            [math]::Max($land - 100, 0) / 4
        )
    }
    $states[$state.Name] = $amounts
}

$output = [System.Collections.Generic.List[string]]::new()
$output.Add('# Generated by generate_renewable_resources.ps1; do not edit by hand.')
foreach ($resource in $resources) {
    $output.Add('')
    $output.Add("ut_utopia_spawn_$($resource.Kind)_resources_effect = {")
    foreach ($state in ($states.Keys | Sort-Object)) {
        if ($states[$state] -isnot [hashtable]) { continue }
        $amount = $states[$state][$resource.Kind]
        if ($amount -eq 0) { continue }
        $output.Add("`ts:$state = {")
        $output.Add("`t`tchange_resource_potential = {")
        $output.Add("`t`t`ttype = $($resource.Building)")
        $output.Add("`t`t`tamount = $amount")
        $output.Add("`t`t}")
        $output.Add("`t}")
    }
    $output.Add('}')
}

[IO.File]::WriteAllText($OutputPath, ($output -join "`r`n") + "`r`n", [Text.UTF8Encoding]::new($true))
Write-Host "Generated $OutputPath"
