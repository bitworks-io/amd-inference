# "Match the bench": the pinned speed test on the user's own PC and the one copyable line it prints (fast-llm.ps1 match).
# This file holds the pure helpers (test string, ReBAR mapping, result summary, line format). The orchestrator is added below them.

$script:FastLlmMatchSpillText = 'NOT COMPARABLE: the model did not fit in GPU memory. Close other apps using the GPU and try again.'
$script:FastLlmMatchRebarOffText = 'Resizable BAR is off on this PC. Turn it on in your BIOS for a comparable result.'

# fastllm:<version|unknown>|b<engine build>|<model id>~<first 12 hex of the file sha256>@<context>x<slots>|rebar-<on|off|unknown>
function Format-FastLlmMatchTestString {
    [CmdletBinding()]
    param(
        [string] $AppVersion,
        [Parameter(Mandatory = $true)] [string] $EngineBuild,
        [Parameter(Mandatory = $true)] [string] $ModelId,
        [Parameter(Mandatory = $true)] [string] $ModelSha256,
        [Parameter(Mandatory = $true)] [int] $ContextSize,
        [Parameter(Mandatory = $true)] [int] $Slots,
        [Parameter(Mandatory = $true)] [ValidateSet('on', 'off', 'unknown')] [string] $Rebar
    )
    if ($ModelSha256 -notmatch '^[0-9a-fA-F]{64}$') { throw 'The model sha256 must be 64 hexadecimal characters.' }
    $version = 'unknown'
    if (-not [string]::IsNullOrWhiteSpace($AppVersion)) { $version = $AppVersion.Trim() }
    $build = $EngineBuild.Trim()
    if ($build.StartsWith('b', [StringComparison]::Ordinal)) { $build = $build.Substring(1) }
    $short = $ModelSha256.ToLowerInvariant().Substring(0, 12)
    $inv = [Globalization.CultureInfo]::InvariantCulture
    return ('fastllm:{0}|b{1}|{2}~{3}@{4}x{5}|rebar-{6}' -f $version, $build, $ModelId, $short, $ContextSize.ToString($inv), $Slots.ToString($inv), $Rebar)
}

# Only the exact (case-sensitive) classifications of the existing heap detector count; everything else is unknown.
function ConvertTo-FastLlmMatchRebar {
    [CmdletBinding()]
    param($Detection)
    if ($null -eq $Detection) { return 'unknown' }
    $property = $Detection.PSObject.Properties['classification']
    if ($null -eq $property) { return 'unknown' }
    $classification = [string] $property.Value
    if ($classification -ceq 'rebar-on') { return 'on' }
    if ($classification -ceq 'rebar-off') { return 'off' }
    return 'unknown'
}

# "<generation>.0 x<width>" from one pciLinkEvidence link block (generation and width are integers, see src/WindowsPciLink.cs), else $null.
function Format-FastLlmMatchPcieLink {
    param($Link)
    if ($null -eq $Link) { return $null }
    if ($null -ne (Get-FastLlmBenchmarkProperty $Link 'widthReason') -or $null -ne (Get-FastLlmBenchmarkProperty $Link 'speedReason')) { return $null }
    $generation = Get-FastLlmBenchmarkProperty $Link 'generation'
    $width = Get-FastLlmBenchmarkProperty $Link 'width'
    if ($null -eq $generation -or $null -eq $width) { return $null }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    return ('{0}.0 x{1}' -f ([int] $generation).ToString($inv), ([int] $width).ToString($inv))
}

function Get-FastLlmMatchSummary {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)] $Result)
    $median = $null
    foreach ($entry in @(Get-FastLlmBenchmarkProperty $Result 'summary')) {
        if ($null -eq $entry) { continue }
        $prompt = Get-FastLlmBenchmarkProperty $entry 'promptTokens'
        $generation = Get-FastLlmBenchmarkProperty $entry 'generation'
        if ($null -eq $prompt -or $null -eq $generation) { continue }
        if ([int] $prompt -ne 512) { continue }
        $samples = Get-FastLlmBenchmarkProperty $generation 'count'
        $value = Get-FastLlmBenchmarkProperty $generation 'median'
        if ($null -ne $samples -and [int] $samples -eq 5 -and $null -ne $value) { $median = [double] $value }
        break
    }
    $driver = $null
    $driverEvidence = Get-FastLlmBenchmarkProperty $Result 'recipeDriverEvidence'
    if ([string] (Get-FastLlmBenchmarkProperty $driverEvidence 'status') -ceq 'filled' -and -not [string]::IsNullOrWhiteSpace([string] (Get-FastLlmBenchmarkProperty $driverEvidence 'value'))) { $driver = [string] (Get-FastLlmBenchmarkProperty $driverEvidence 'value') }
    $pciEvidence = Get-FastLlmBenchmarkProperty $Result 'pciLinkEvidence'
    $gpuName = $null; $vramMiB = $null
    $recipe = Get-FastLlmBenchmarkProperty $Result 'recipe'
    $adapters = @(Get-FastLlmBenchmarkProperty $recipe 'adapters' | Where-Object { $null -ne $_ })
    if ($adapters.Count -gt 0) {
        $name = Get-FastLlmBenchmarkProperty $adapters[0] 'name'
        if ($null -ne $name) { $gpuName = [string] $name }
        $vram = Get-FastLlmBenchmarkProperty $adapters[0] 'vramMiB'
        if ($null -ne $vram) { $vramMiB = [int64] $vram }
    }
    $windowsBuild = $null
    $os = Get-FastLlmBenchmarkProperty $Result 'os'
    if ($null -ne $os) { $windowsBuild = [string] $os }
    $peak = $null
    $telemetry = Get-FastLlmBenchmarkProperty $Result 'telemetry'
    if ([string] (Get-FastLlmBenchmarkProperty $telemetry 'status') -in @('captured', 'partial')) {
        foreach ($window in @(Get-FastLlmBenchmarkProperty $telemetry 'perSample')) {
            $metrics = Get-FastLlmBenchmarkProperty $window 'metrics'
            $maximum = Get-FastLlmBenchmarkProperty (Get-FastLlmBenchmarkProperty $metrics 'gpuTemperatureC') 'maximum'
            if ($null -ne $maximum -and ($null -eq $peak -or [double] $maximum -gt $peak)) { $peak = [double] $maximum }
        }
    }
    $spill = 'unknown'
    $check = Get-FastLlmBenchmarkProperty $Result 'gpuMemoryCheck'
    $state = Get-FastLlmBenchmarkProperty $check 'state'
    if ($null -ne $state) { $spill = [string] $state }
    return [pscustomobject]@{
        medianDecodeTokS = $median
        driver = $driver
        pcieCurrent = (Format-FastLlmMatchPcieLink (Get-FastLlmBenchmarkProperty $pciEvidence 'current'))
        pcieMax = (Format-FastLlmMatchPcieLink (Get-FastLlmBenchmarkProperty $pciEvidence 'max'))
        gpuName = $gpuName
        vramMiB = $vramMiB
        windowsBuild = $windowsBuild
        peakTempC = $peak
        gpuMemoryCheck = $spill
    }
}

# The one copyable line. A missing field prints n/a. A non-empty -NotComparable names the unknown fields in a prefix.
function Format-FastLlmMatchLine {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)] $Summary,
        [Parameter(Mandatory = $true)] [string] $TestString,
        [string[]] $NotComparable = @()
    )
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $speed = 'n/a'
    if ($null -ne $Summary.medianDecodeTokS) { $speed = ([double] $Summary.medianDecodeTokS).ToString('0.0', $inv) }
    $driver = 'n/a'
    if (-not [string]::IsNullOrWhiteSpace([string] $Summary.driver)) { $driver = [string] $Summary.driver }
    $pcie = 'n/a'
    if ($null -ne $Summary.pcieCurrent -and $null -ne $Summary.pcieMax) { $pcie = ('{0} of {1}' -f $Summary.pcieCurrent, $Summary.pcieMax) }
    $peak = 'n/a'
    if ($null -ne $Summary.peakTempC) { $peak = ('{0} {1}C' -f ([Math]::Round([double] $Summary.peakTempC, 0, [MidpointRounding]::AwayFromZero)).ToString('0', $inv), [char] 0x00B0) }
    $line = ('FastLLM match {0} tok/s (median of 5) | {1} | driver {2} | PCIe {3} | peak {4}' -f $speed, $TestString, $driver, $pcie, $peak)
    $fields = @($NotComparable | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($fields.Count -gt 0) { $line = ('NOT COMPARABLE: {0} | {1}' -f (($fields | ForEach-Object { $_ + ' unknown' }) -join ', '), $line) }
    return $line
}
