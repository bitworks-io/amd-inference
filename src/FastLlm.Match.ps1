# "Match the bench": the pinned speed test on the user's own PC and the one copyable line it prints (fast-llm.ps1 match).
# This file holds the pure helpers (test string, ReBAR mapping, result summary, line format). The orchestrator is added below them.

$script:FastLlmMatchSpillText = 'NOT COMPARABLE: the model did not fit in GPU memory. Close other apps using the GPU and try again.'
$script:FastLlmMatchRebarOffText = 'Resizable BAR is off on this PC. Turn it on in your BIOS for a comparable result.'
$script:FastLlmMatchMultiGpuText = 'NOT COMPARABLE: multiple GPUs selected. The pinned test runs on one GPU.'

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

# ---- the orchestrator ----

# The pinned test: one model, one context, one benchmark shape. The hash, the slot count and the free-VRAM requirement come from config/catalog.json.
$script:FastLlmMatchModelId = 'qwen3.5-9b-q4-k-m'
$script:FastLlmMatchPromptTokens = 512
$script:FastLlmMatchGenerationTokens = 128
$script:FastLlmMatchRepetitions = 5
$script:FastLlmMatchStopWaitSeconds = 60
# The start failure codes that match reports as not comparable (exit 3). They are the codes ConvertFrom-FastLlmPlacementLog attaches
# to a reduced-layer fit; a test keeps the two lists in agreement.
$script:FastLlmMatchNotComparableFailureCodes = @('gpu-partial-offload', 'gpu-offload-evidence-missing')

# Test seams (the benchmark's pattern): keys IsAdmin, GetStatus, PortFree, LlamaProcesses, InstalledRelease, EngineInstalled, ConsentPresent,
# Hardware, Plan, HashFile, StartServer, WaitReady, StopServer, Benchmark, RebarDetection, Now. Any seam set without the allow flag refuses.
$script:FastLlmMatchSeams = @{}
$script:FastLlmMatchAllowSeams = $false
$script:FastLlmMatchStopNote = $null

function Get-FastLlmMatchSeam {
    param([string] $Name)
    if ($script:FastLlmMatchSeams.ContainsKey($Name)) { return $script:FastLlmMatchSeams[$Name] }
    return $null
}

function New-FastLlmMatchResult {
    param([int] $ExitCode, [string] $Line, $Document = $null, [string[]] $ExtraLines = @())
    return [pscustomobject]@{ exitCode = $ExitCode; line = $Line; document = $Document; extraLines = @($ExtraLines) }
}

function Test-FastLlmMatchElevated {
    if ($env:OS -ne 'Windows_NT') { return $false }
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return [bool] $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# A status belongs to this run when it carries a runId other than the one that was there before the start, or (without that) was written at or after
# $Since. An older failed or interrupted document is never taken for this run's result.
function Test-FastLlmMatchStatusFresh {
    param($Status, [DateTime] $Since, [string] $PreRunId = '')
    if ($null -eq $Status) { return $false }
    $runId = [string] (Get-FastLlmBenchmarkProperty $Status 'runId')
    if ($runId -and $runId -cne $PreRunId) { return $true }
    $updated = Get-FastLlmBenchmarkProperty $Status 'updatedAt'
    if ($null -eq $updated) { return $false }
    $parsed = [DateTime]::MinValue
    if ($updated -is [DateTime]) { $parsed = $updated.ToUniversalTime() }
    elseif (-not [DateTime]::TryParse([string] $updated, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal -bor [Globalization.DateTimeStyles]::AssumeUniversal, [ref] $parsed)) { return $false }
    return ($parsed -ge $Since.ToUniversalTime().AddSeconds(-1))
}

# The installed version, from RELEASE.json beside the scripts (the same file and version form the update code reads; that code is not part of the
# module, so it is not called here). $null when there is no readable, well-formed release record.
function Read-FastLlmMatchRelease {
    param([string] $AppRoot)
    try {
        $path = Join-Path $AppRoot 'RELEASE.json'
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
        $document = Read-FastLlmJson -Path $path -MaxBytes 65536
        $version = [string] (Get-FastLlmBenchmarkProperty $document 'version')
        if ($version -cnotmatch '^\d{4}\.\d{2}\.\d{2}\.[1-9]\d{0,3}$') { return $null }
        return [pscustomobject]@{ version = $version }
    }
    catch { return $null }
}

# The child "start" argument list: the one copy. -CliPath is the command-line script the user ran (fast-llm.ps1 passes its own $PSCommandPath),
# so the child runs that same file and the module names no script path. -NoReadyRecords keeps the test model out of the user's last-ready,
# device-identity and self-test records.
function Get-FastLlmMatchChildArguments {
    param([string] $CliPath, [string] $InstallRoot, [int] $ContextSize)
    return [string[]] @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $CliPath,
        'start', '-InstallRoot', $InstallRoot, '-ModelId', $script:FastLlmMatchModelId, '-ContextSize', ([string] $ContextSize), '-IgnoreUserSettings', '-NoDownload', '-VulkanBarMitigation', 'off', '-Unattended', '-NoReadyRecords')
}

# Production StartServer: the SAME host executable runs a child "fast-llm.ps1 start" with fixed per-run arguments, in a kill-on-close job.
# Its output (one combined stream) is kept in memory by the process host and written to the run folder when the server is stopped.
function Start-FastLlmMatchServer {
    param([string] $InstallRoot, [string] $CliPath, [string] $RunFolder, [int] $ContextSize)
    Initialize-FastLlmProcessHost
    $child = New-Object Bitworks.FastLlm.ProcessHost
    try {
        $info = New-Object Diagnostics.ProcessStartInfo
        $info.FileName = (Get-Process -Id $PID).Path
        $info.Arguments = Join-FastLlmProcessArguments (Get-FastLlmMatchChildArguments -CliPath $CliPath -InstallRoot $InstallRoot -ContextSize $ContextSize)
        $child.Start($info)
    }
    catch { $child.Dispose(); throw }
    return [pscustomobject]@{ host = $child; process = $child.Process; outputPath = (Join-Path $RunFolder 'server.output.txt') }
}

# Polls the status every 500 ms. Returns { outcome = ready | failed | exited | timeout; status }. A failed or interrupted status that this
# child did not write (older than the start) is never taken for its result.
function Wait-FastLlmMatchReady {
    param([string] $InstallRoot, $Handle, [int] $TimeoutSeconds, [DateTime] $Since, [string] $PreRunId = '')
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $status = $null
    while ($true) {
        $exited = $false
        if ($null -ne $Handle -and $null -ne (Get-FastLlmBenchmarkProperty $Handle 'process')) { $exited = [bool] $Handle.process.HasExited }
        try { $status = Get-FastLlmStatus -InstallRoot $InstallRoot } catch { $status = $null }
        if ($null -ne $status) {
            $fresh = Test-FastLlmMatchStatusFresh -Status $status -Since $Since -PreRunId $PreRunId
            # Ready counts only while this match's own child is alive: a ready server whose child has exited is somebody else's.
            if ($fresh -and -not $exited -and [bool] $status.active -and [string] $status.phase -ceq 'ready') { return [pscustomobject]@{ outcome = 'ready'; status = $status } }
            # A failed status is final only once the child has exited or released the operation lock: the supervisor writes the failed document with a
            # generic code first and the command line's own catch then rewrites it with the typed failure code, both while the lock is held.
            if ($fresh -and [string] $status.phase -ceq 'failed' -and ($exited -or -not [bool] $status.active)) { return [pscustomobject]@{ outcome = 'failed'; status = $status } }
        }
        if ($exited) { return [pscustomobject]@{ outcome = 'exited'; status = $status } }
        if ($watch.Elapsed.TotalSeconds -ge $TimeoutSeconds) { return [pscustomobject]@{ outcome = 'timeout'; status = $status } }
        Start-Sleep -Milliseconds 500
    }
}

# Stops the child: asks the owning supervisor to stop, waits (bounded) for the child process to exit AND the status to be inactive, and
# otherwise disposes the child host (kill-on-close kills the tree). Returns $true when it had to force it.
function Stop-FastLlmMatchServer {
    param([string] $InstallRoot, $Handle, [int] $WaitSeconds)
    $forced = $false
    $script:FastLlmMatchStopNote = $null
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        $exited = $true
        if ($null -ne $Handle -and $null -ne (Get-FastLlmBenchmarkProperty $Handle 'process')) { $exited = [bool] $Handle.process.HasExited }
        $active = $false
        try { $active = [bool] (Get-FastLlmStatus -InstallRoot $InstallRoot).active } catch { $active = $true }
        if ($exited -and -not $active) { break }
        # The child is gone but a run is still active: that run is not ours (another start took the lock). It is left alone.
        if ($exited -and $active) { $script:FastLlmMatchStopNote = 'another run is active; it was not stopped'; break }
        if ($watch.Elapsed.TotalSeconds -ge $WaitSeconds) { $forced = $true; break }
        if ($active) { try { Request-FastLlmStop -InstallRoot $InstallRoot 6>$null } catch { $null = $_ } }
        Start-Sleep -Milliseconds 500
    }
    if ($null -ne $Handle) {
        $outputPath = [string] (Get-FastLlmBenchmarkProperty $Handle 'outputPath')
        $childHost = Get-FastLlmBenchmarkProperty $Handle 'host'
        if ($null -ne $childHost) {
            if ($outputPath) {
                try { [IO.File]::WriteAllText($outputPath, [string] $childHost.Snapshot(), (New-Object Text.UTF8Encoding($false))) } catch { $null = $_ }
            }
            try { $childHost.Dispose() } catch { $null = $_ }
        }
    }
    return $forced
}

function Write-FastLlmMatchDocumentFile {
    param([string] $Path, [string] $Text)
    $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes($Text)
    $stream = [IO.File]::Open($Path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try { $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Dispose() }
}

function Invoke-FastLlmMatch {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)] [string] $InstallRoot,
        [Parameter(Mandatory = $true)] [string] $AppRoot,
        # The command-line script the child start runs (fast-llm.ps1 passes its own $PSCommandPath).
        [Parameter(Mandatory = $true)] [string] $CliPath,
        [Parameter(Mandatory = $true)] [string] $CatalogPath,
        [string] $OutputPath,
        [ValidateRange(10, 1800)] [int] $LoadTimeoutSeconds = 300
    )
    $notes = New-Object 'System.Collections.Generic.List[string]'
    $outcome = $null
    $summary = $null
    $testString = $null
    $runFolder = $null
    $handle = $null
    $started = $false
    $preRunId = ''
    $stopForced = $false
    $rebarState = 'unknown'
    $rebarOffLine = @()
    $outputFull = $null
    $refuse = { param($Code, $Text) New-FastLlmMatchResult -ExitCode $Code -Line $Text }
    try {
        # ---- 1. refusals: exit 2, nothing started, no run folder ----
        if (@($script:FastLlmMatchSeams.Keys).Count -gt 0 -and -not $script:FastLlmMatchAllowSeams) {
            $outcome = & $refuse 2 'Match test seams are active; refusing to produce a result.'
        }
        if ($null -eq $outcome) {
            $seam = Get-FastLlmMatchSeam 'IsAdmin'
            if ($seam) { $elevated = [bool] (& $seam) } else { $elevated = Test-FastLlmMatchElevated }
            if ($elevated) { $outcome = & $refuse 2 'Run match as a standard user, not as an administrator.' }
        }
        if ($null -eq $outcome -and -not [string]::IsNullOrWhiteSpace($OutputPath)) {
            $outputFull = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
            if (Test-Path -LiteralPath $outputFull) { $outcome = & $refuse 2 'The -OutputPath file already exists; choose a new file. Nothing was started.' }
            else {
                $outputParent = [IO.Path]::GetDirectoryName($outputFull)
                if ([string]::IsNullOrEmpty($outputParent) -or -not (Test-Path -LiteralPath $outputParent -PathType Container)) { $outcome = & $refuse 2 'The folder for -OutputPath does not exist; create it first. Nothing was started.' }
            }
        }
        $catalogRaw = $null
        if ($null -eq $outcome) {
            $catalogRaw = Read-FastLlmJson -Path $CatalogPath
            $policy = Get-FastLlmBenchmarkProperty $catalogRaw 'hardwarePolicy'
            if ([string] (Get-FastLlmBenchmarkProperty $policy 'serverHost') -cne '127.0.0.1') { $outcome = & $refuse 2 'The catalog server host is not 127.0.0.1; match only runs on the loopback address.' }
        }
        if ($null -eq $outcome) {
            $seam = Get-FastLlmMatchSeam 'GetStatus'
            if ($seam) { $status0 = & $seam $InstallRoot } else { $status0 = Get-FastLlmStatus -InstallRoot $InstallRoot }
            $preRunId = [string] (Get-FastLlmBenchmarkProperty $status0 'runId')
            if ($null -ne $status0 -and [bool] (Get-FastLlmBenchmarkProperty $status0 'active')) { $outcome = & $refuse 2 'A FastLLM server or operation is already running. Stop it first; match starts its own server.' }
        }
        $catalog = $null
        if ($null -eq $outcome) {
            $catalog = Get-FastLlmCatalog -CatalogPath $CatalogPath
            $port = [int] $catalog.hardwarePolicy.serverPort
            $seam = Get-FastLlmMatchSeam 'PortFree'
            if ($seam) { $portFree = [bool] (& $seam $port) }
            else { $portFree = $true; try { Assert-FastLlmLoopbackPortFree -Port $port } catch { $portFree = $false } }
            if (-not $portFree) { $outcome = & $refuse 2 "Port $port is in use. Stop whatever is using it; match starts its own server on that port." }
        }
        if ($null -eq $outcome) {
            $seam = Get-FastLlmMatchSeam 'LlamaProcesses'
            if ($seam) { $llama = @(& $seam) } else { $llama = @(Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue) }
            if ($llama.Count -gt 0) { $outcome = & $refuse 2 'A llama-server process is already running. Close it first; match starts its own server.' }
        }
        $model = $null
        if ($null -eq $outcome) {
            $model = @($catalog.models | Where-Object { [string] $_.id -ceq $script:FastLlmMatchModelId })
            if ($model.Count -ne 1) { $outcome = & $refuse 2 'The pinned model is not in the catalog.' } else { $model = $model[0] }
        }
        $vulkanAsset = $null
        if ($null -eq $outcome) {
            $vulkanAsset = $catalog.engine.assets.vulkan
            $seam = Get-FastLlmMatchSeam 'EngineInstalled'
            if ($seam) { $engineReady = [bool] (& $seam $InstallRoot) }
            else { $engineReady = [bool] ([bool] $vulkanAsset.enabled -and (Test-FastLlmEngineInstallation -InstallRoot $InstallRoot -EngineVersion ([string] $catalog.engine.version) -BackendKey 'vulkan' -Asset $vulkanAsset)) }
            if (-not $engineReady) { $outcome = & $refuse 2 'The verified engine is not installed. Run install first.' }
        }
        $modelPath = $null
        if ($null -eq $outcome) {
            $modelPath = Join-Path (Join-FastLlmContainedPath -Root $InstallRoot -Child 'models' -Label 'Models root') ([string] $model.file)
            if (-not (Test-Path -LiteralPath $modelPath -PathType Leaf)) { $outcome = & $refuse 2 'The model is not installed. Run install first.' }
        }
        if ($null -eq $outcome) {
            $seam = Get-FastLlmMatchSeam 'ConsentPresent'
            if ($seam) { $consent = [bool] (& $seam $InstallRoot) } else { $consent = [bool] (Test-FastLlmModelConsentReceipt -Model $model -InstallRoot $InstallRoot) }
            if (-not $consent) { $outcome = & $refuse 2 'The model has no license-consent receipt. Run install first.' }
        }
        if ($null -eq $outcome) {
            $seam = Get-FastLlmMatchSeam 'HashFile'
            if ($seam) { $hashOk = [bool] (& $seam $modelPath ([string] $model.sha256)) } else { $hashOk = [bool] (Test-FastLlmFileHash -Path $modelPath -Sha256 ([string] $model.sha256)) }
            if (-not $hashOk) { $outcome = & $refuse 2 'The installed model does not match its pinned hash. Run install first.' }
        }
        # The engine build and the test string are fixed by the catalog.
        $contextSize = 0; $slots = 0; $engineBuild = $null; $plan = $null
        if ($null -eq $outcome) {
            $contextSize = [int] $model.contextSize
            $slots = [int] $model.parallel
            $engineBuild = [string] $catalog.engine.version
            # ---- 2. plan check (the hardware probe runs only now, after the process refusal) ----
            $seam = Get-FastLlmMatchSeam 'Hardware'
            if ($seam) { $hardware = & $seam $CatalogPath $InstallRoot } else { $hardware = Get-FastLlmHardware -CatalogPath $CatalogPath -InstallRoot $InstallRoot }
            $seam = Get-FastLlmMatchSeam 'Plan'
            if ($seam) { $plan = & $seam $hardware $CatalogPath $InstallRoot }
            else { $plan = Get-FastLlmPlan -Hardware $hardware -CatalogPath $CatalogPath -InstallRoot $InstallRoot -ModelId $script:FastLlmMatchModelId -ContextSize $contextSize }
            if ([string] $plan.backend -ine 'vulkan' -or [string] $plan.engineVersion -cne $engineBuild) {
                $outcome = & $refuse 2 'The selected engine is not the pinned Vulkan engine. Run install first.'
            }
        }
        if ($null -eq $outcome) {
            # The pinned test runs on exactly one GPU; the free-VRAM check is on that one adapter (never a sum over several).
            $selected = @($plan.selectedAdapters | Where-Object { $null -ne $_ })
            if ($selected.Count -eq 0) { $outcome = & $refuse 2 'No GPU was selected for the pinned test. Nothing was started.' }
            elseif ($selected.Count -gt 1) { $outcome = & $refuse 3 $script:FastLlmMatchMultiGpuText }
            elseif ([int64] $selected[0].freeVramMiB -lt [int64] $model.requiredFreeVramMiB) { $outcome = & $refuse 3 $script:FastLlmMatchSpillText }
        }

        # ---- run folder, then the child server ----
        if ($null -eq $outcome) {
            $seam = Get-FastLlmMatchSeam 'Now'
            if ($seam) { $now = [DateTime] (& $seam) } else { $now = (Get-Date).ToUniversalTime() }
            $matchRoot = Join-FastLlmContainedPath -Root $InstallRoot -Child 'match' -Label 'Match root'
            $runFolder = Join-Path $matchRoot ('match-' + $now.ToUniversalTime().ToString('yyyyMMdd\THHmmss\Z', [Globalization.CultureInfo]::InvariantCulture))
            if (Test-Path -LiteralPath $runFolder) { throw 'The match run folder already exists.' }
            [void][IO.Directory]::CreateDirectory($runFolder)
            $startedAt = $now.ToUniversalTime()
            $started = $true
            $seam = Get-FastLlmMatchSeam 'StartServer'
            if ($seam) { $handle = & $seam $InstallRoot $CliPath $runFolder }
            else { $handle = Start-FastLlmMatchServer -InstallRoot $InstallRoot -CliPath $CliPath -RunFolder $runFolder -ContextSize $contextSize }
            $seam = Get-FastLlmMatchSeam 'WaitReady'
            if ($seam) { $waited = & $seam $InstallRoot $handle $LoadTimeoutSeconds $startedAt $preRunId }
            else { $waited = Wait-FastLlmMatchReady -InstallRoot $InstallRoot -Handle $handle -TimeoutSeconds $LoadTimeoutSeconds -Since $startedAt -PreRunId $preRunId }
            $readyStatus = $waited.status
            if ([string] $waited.outcome -ceq 'timeout') { $outcome = & $refuse 1 "The server did not become ready within $LoadTimeoutSeconds seconds. Nothing was measured." }
            elseif ([string] $waited.outcome -cne 'ready') {
                $code = ''
                if (Test-FastLlmMatchStatusFresh -Status $readyStatus -Since $startedAt -PreRunId $preRunId) { $code = [string] (Get-FastLlmBenchmarkProperty $readyStatus 'failureCode') }
                if ($code -cin $script:FastLlmMatchNotComparableFailureCodes) { $outcome = & $refuse 3 $script:FastLlmMatchSpillText }
                elseif ($code -clike 'needs-setup-*' -or $code -ceq 'port-in-use') { $outcome = & $refuse 2 "The server could not start ($code). Run install first, or free the port." }
                elseif ($code) { $outcome = & $refuse 1 "The server did not start ($code). Nothing was measured." }
                else { $outcome = & $refuse 1 'The server stopped before it was ready. Nothing was measured.' }
            }
        }
        # ---- 4. the spill check at ready ----
        if ($null -eq $outcome) {
            $verdict = Get-FastLlmSpillCheckVerdict -Status $readyStatus
            if ($verdict -cne 'ok') {
                $notes.Add("spill check at ready: $verdict")
                $outcome = & $refuse 3 $script:FastLlmMatchSpillText
            }
        }
        # ---- 5. the benchmark ----
        $benchResult = $null
        if ($null -eq $outcome) {
            $benchPath = Join-Path $runFolder 'benchmark.json'
            $benchArguments = @{ InstallRoot = $InstallRoot; OutputPath = $benchPath; PromptTokens = @($script:FastLlmMatchPromptTokens); GenerationTokens = $script:FastLlmMatchGenerationTokens; Repetitions = $script:FastLlmMatchRepetitions }
            $seam = Get-FastLlmMatchSeam 'Benchmark'
            try {
                if ($seam) { & $seam $benchArguments | Out-Null }
                else {
                    # The installed, verified ADLX probe is used when there is one, as tools/benchmark.ps1 does; nothing is downloaded.
                    try {
                        $adlxProbe = Get-FastLlmInstalledToolComponent -Id 'bitworks-adlx-probe' -InstallRoot $InstallRoot -ComponentsPath (Join-Path (Split-Path -Parent $CatalogPath) 'components.json') -ExecutableName 'adlx-identity-vram.exe'
                        if ($adlxProbe) { $benchArguments['AdlxExecutablePath'] = $adlxProbe.path; $benchArguments['AdlxExecutableSha256'] = $adlxProbe.sha256; $benchArguments['AdlxOptional'] = $true }
                    } catch { $null = $_ }
                    Invoke-FastLlmBenchmark @benchArguments | Out-Null
                }
                # The summary reads the document the producer wrote (never the live return value, which a stray pipeline object could turn into an array).
                if (Test-Path -LiteralPath $benchPath -PathType Leaf) { $benchResult = Read-FastLlmJson -Path $benchPath }
                else { throw 'The benchmark wrote no result file.' }
            }
            catch {
                $reason = [string] $_.Exception.Data['fastllmFailureReason']
                if ($reason -ceq 'gpu-memory-spill') { $notes.Add('benchmark: gpu-memory-spill'); $outcome = & $refuse 3 $script:FastLlmMatchSpillText }
                else { $notes.Add('benchmark failed' + $(if ($reason) { ': ' + $reason } else { '' })); $outcome = & $refuse 1 'The benchmark did not finish. Nothing comparable was measured.' }
            }
        }
        if ($null -eq $outcome) {
            $summary = Get-FastLlmMatchSummary -Result $benchResult
            if ([string] $summary.gpuMemoryCheck -cne 'ok') { $notes.Add('gpuMemoryCheck: ' + [string] $summary.gpuMemoryCheck); $outcome = & $refuse 3 $script:FastLlmMatchSpillText }
        }
        # ---- 6. ReBAR ----
        if ($null -eq $outcome) {
            $detection = $null
            try {
                $names = @()
                $statusRecipe = Get-FastLlmBenchmarkProperty $readyStatus 'recipe'
                foreach ($recipeAdapter in @(Get-FastLlmBenchmarkProperty $statusRecipe 'adapters')) { if ($null -ne $recipeAdapter) { $names += [string] (Get-FastLlmBenchmarkProperty $recipeAdapter 'name') } }
                if ($names.Count -eq 0) { foreach ($selected in @($plan.selectedAdapters)) { $names += [string] $selected.name } }
                $seam = Get-FastLlmMatchSeam 'RebarDetection'
                if ($seam) { $detection = & $seam $names } else { $detection = Get-FastLlmVulkanRebarDetection -AdapterNames $names }
            } catch { $detection = $null; $notes.Add('rebar probe failed') }
            $rebarState = ConvertTo-FastLlmMatchRebar -Detection $detection
        }
    }
    catch {
        $notes.Add('failure: ' + [regex]::Replace([string] $_.Exception.Message, '[\x00-\x1f\x7f]', ' '))
        $outcome = New-FastLlmMatchResult -ExitCode 1 -Line ('Match failed: ' + [regex]::Replace([string] $_.Exception.Message, '[\x00-\x1f\x7f]', ' '))
    }
    finally {
        # ---- 7. whenever the child was started, stop it and wait for it ----
        if ($started) {
            try {
                $seam = Get-FastLlmMatchSeam 'StopServer'
                if ($seam) { $stopForced = [bool] (& $seam $InstallRoot $handle $script:FastLlmMatchStopWaitSeconds) }
                else { $stopForced = Stop-FastLlmMatchServer -InstallRoot $InstallRoot -Handle $handle -WaitSeconds $script:FastLlmMatchStopWaitSeconds }
            } catch { $notes.Add('stop failed'); $stopForced = $true }
            if ($stopForced) { $notes.Add('stopForced') }
            if ($script:FastLlmMatchStopNote) { $notes.Add([string] $script:FastLlmMatchStopNote); $script:FastLlmMatchStopNote = $null }
        }
    }

    # ---- 8. the verdict ----
    if ($null -eq $outcome) {
        try {
            $unknownFields = @()
            $versionValue = $null
            $seam = Get-FastLlmMatchSeam 'InstalledRelease'
            if ($seam) { $release = & $seam $AppRoot } else { $release = Read-FastLlmMatchRelease -AppRoot $AppRoot }
            if ($null -ne $release) { $versionValue = [string] (Get-FastLlmBenchmarkProperty $release 'version') }
            if ([string]::IsNullOrWhiteSpace($versionValue)) { $versionValue = $null }
            if ($rebarState -ceq 'unknown') { $unknownFields += 'rebar' }
            if ($null -eq $versionValue) { $unknownFields += 'version' }
            $testString = Format-FastLlmMatchTestString -AppVersion $versionValue -EngineBuild $engineBuild -ModelId $script:FastLlmMatchModelId -ModelSha256 ([string] $model.sha256) -ContextSize $contextSize -Slots $slots -Rebar $rebarState
            if ($null -eq $summary.medianDecodeTokS) { $notes.Add('no 512-token median of 5'); $outcome = New-FastLlmMatchResult -ExitCode 1 -Line 'The benchmark result has no median of 5 decode speeds. Nothing comparable was measured.' }
            else {
                $line = Format-FastLlmMatchLine -Summary $summary -TestString $testString -NotComparable $unknownFields
                $exit = 0
                if ($unknownFields.Count -gt 0) { $exit = 4 }
                if ($rebarState -ceq 'off') { $rebarOffLine = @($script:FastLlmMatchRebarOffText) }
                $outcome = New-FastLlmMatchResult -ExitCode $exit -Line $line -ExtraLines $rebarOffLine
            }
        }
        catch {
            $notes.Add('failure: ' + [regex]::Replace([string] $_.Exception.Message, '[\x00-\x1f\x7f]', ' '))
            $outcome = New-FastLlmMatchResult -ExitCode 1 -Line ('Match failed: ' + [regex]::Replace([string] $_.Exception.Message, '[\x00-\x1f\x7f]', ' '))
        }
    }
    $document = [ordered]@{
        schema = 'fastllm.match.v1'
        testString = $testString
        summary = $summary
        exitCode = [int] $outcome.exitCode
        line = [string] $outcome.line
        extraLines = @($outcome.extraLines)
        notes = @($notes.ToArray())
        stopForced = [bool] $stopForced
        runFolder = $(if ($runFolder) { [IO.Path]::GetFileName($runFolder) } else { $null })
    }
    $outcome.document = [pscustomobject]$document
    if ($runFolder -and (Test-Path -LiteralPath $runFolder -PathType Container)) {
        try {
            $text = $outcome.document | ConvertTo-Json -Depth 6
            Write-FastLlmMatchDocumentFile -Path (Join-Path $runFolder 'match.json') -Text $text
            if ($outputFull) { Write-FastLlmMatchDocumentFile -Path $outputFull -Text $text }
        } catch { $null = $_ }
    }
    return $outcome
}
