#requires -Version 5.1
# Mock-only tests for `fast-llm.ps1 match` (the "match the bench" speed test): pure helpers, the orchestrator through its seams,
# and the CLI action. No GPU, no network, no administrator rights.
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2
$root=Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'src/FastLlm.psm1') -Force
$module=Get-Module FastLlm
$count=0
function Check([bool]$Condition,[string]$Message){if(-not $Condition){throw "FAIL: $Message"};$script:count++;Write-Host "PASS: $Message"}
function Test-Throws([scriptblock]$Action){try{& $Action | Out-Null;return $false}catch{return $true}}
$degree=[string][char]0x00B0
$sha='03b74727a860a56338e042c4420bb3f04b2fec5734175f4cb9fa853daf52b7e8'

# ---- Task 2: test string ----
function TestString($Version,$Build,$Id,$Sha,$Context,$Slots,$Rebar){& $module {param($V,$B,$I,$S,$C,$N,$R) Format-FastLlmMatchTestString -AppVersion $V -EngineBuild $B -ModelId $I -ModelSha256 $S -ContextSize $C -Slots $N -Rebar $R} $Version $Build $Id $Sha $Context $Slots $Rebar}
$goldenTest='fastllm:2026.12.1.1|b10698|qwen3.5-9b-q4-k-m~03b74727a860@16384x1|rebar-on'
Check ((TestString '2026.12.1.1' 'b10698' 'qwen3.5-9b-q4-k-m' $sha 16384 1 'on') -ceq $goldenTest) 'test string: golden string'
Check ((TestString $null 'b10698' 'qwen3.5-9b-q4-k-m' $sha 16384 1 'on') -ceq 'fastllm:unknown|b10698|qwen3.5-9b-q4-k-m~03b74727a860@16384x1|rebar-on') 'test string: a null version is unknown'
Check ((TestString '' 'b10698' 'qwen3.5-9b-q4-k-m' $sha 16384 1 'unknown') -ceq 'fastllm:unknown|b10698|qwen3.5-9b-q4-k-m~03b74727a860@16384x1|rebar-unknown') 'test string: an empty version is unknown, rebar unknown'
Check ((TestString '2026.12.1.1' '10698' 'qwen3.5-9b-q4-k-m' $sha 16384 1 'off') -ceq 'fastllm:2026.12.1.1|b10698|qwen3.5-9b-q4-k-m~03b74727a860@16384x1|rebar-off') 'test string: an engine build without the b gets one (never bb)'
Check ((TestString '2026.12.1.1' 'b10698' 'qwen3.5-9b-q4-k-m' $sha.ToUpperInvariant() 16384 1 'on') -ceq $goldenTest) 'test string: the hash is lowercased'
Check (Test-Throws { TestString '2026.12.1.1' 'b10698' 'qwen3.5-9b-q4-k-m' 'abc123' 16384 1 'on' }) 'test string: a short hash throws'
Check (Test-Throws { TestString '2026.12.1.1' 'b10698' 'qwen3.5-9b-q4-k-m' ('z'*64) 16384 1 'on' }) 'test string: a non-hex hash throws'

# ---- Task 2: ReBAR mapping, on the real recorded heap dumps ----
function Rebar($Detection){& $module {param($D) ConvertTo-FastLlmMatchRebar -Detection $D} $Detection}
function State($Report,$Names){& $module {param($R,$N) Get-FastLlmVulkanRebarState -Report $R -AdapterNames $N} $Report $Names}
$xtHost=Read-FastLlmJson (Join-Path $PSScriptRoot 'fixtures/vulkan-heaps-xt-rebar-on.json')
$xtxHost=Read-FastLlmJson (Join-Path $PSScriptRoot 'fixtures/vulkan-heaps-xtx-rebar-off.json')
Check ((Rebar (State $xtHost @())) -ceq 'on') 'rebar: the real XT dump maps to on'
Check ((Rebar (State $xtxHost @())) -ceq 'off') 'rebar: the real XTX dump maps to off'
$two=$xtxHost | ConvertTo-Json -Depth 12 | ConvertFrom-Json
$second=$xtHost.devices[0] | ConvertTo-Json | ConvertFrom-Json;$second.index=1
$two.devices=@($two.devices[0],$second)
$sampleOne=$xtHost.budgetSamples[0].vulkan[0] | ConvertTo-Json -Depth 8 | ConvertFrom-Json;$sampleOne.index=1
$two.budgetSamples[0].vulkan=@($two.budgetSamples[0].vulkan[0],$sampleOne)
Check ((Rebar (State $two @('Some Other Card'))) -ceq 'unknown') 'rebar: a two-device report with an unmatched name maps to unknown'
Check ((Rebar $null) -ceq 'unknown') 'rebar: null maps to unknown'
Check ((Rebar ([pscustomobject]@{classification='Rebar-On'})) -ceq 'unknown') 'rebar: DECOY a differently cased classification is unknown (ordinal compare)'
Check ((Rebar ([pscustomobject]@{classification='rebar-on'})) -ceq 'on' -and (Rebar ([pscustomobject]@{classification='rebar-off'})) -ceq 'off' -and (Rebar ([pscustomobject]@{reason='x'})) -ceq 'unknown') 'rebar: the exact classifications map; a detection without one is unknown'

# ---- Task 2: summary ----
function Summary($Result){& $module {param($R) Get-FastLlmMatchSummary -Result $R} $Result}
function NewResult(){Read-FastLlmJson (Join-Path $PSScriptRoot 'fixtures/match-benchmark-result.TEMP-constructed.json')}
$full=Summary (NewResult)
Check ($full.medianDecodeTokS -eq 41.3) 'summary: the median comes from the 512 entry (DECOY 1: an earlier 4096 entry with 99.9 is ignored)'
Check ($full.driver -ceq '26.11.2' -and $full.pcieCurrent -ceq '4.0 x16' -and $full.pcieMax -ceq '4.0 x16') 'summary: driver and PCIe link'
Check ($full.gpuName -ceq 'Example Radeon GPU' -and $full.vramMiB -eq 24560 -and $full.windowsBuild -ceq 'Microsoft Windows NT 10.0.26100.0') 'summary: adapter name, VRAM and OS'
Check ($full.peakTempC -eq 74 -and $full.gpuMemoryCheck -ceq 'ok') 'summary: peak is the max of the GPU temperature maximums (the hotspot decoy of 99 is ignored); the spill state is ok'
$r=NewResult;$r.summary[1].generation.count=4
Check ($null -eq (Summary $r).medianDecodeTokS) 'summary: DECOY 2 the 512 entry with 4 generation samples gives a null median'
$r=NewResult;$r.summary=@($r.summary[0])
Check ($null -eq (Summary $r).medianDecodeTokS) 'summary: no 512 entry gives a null median'
$r=NewResult;$r.recipeDriverEvidence.status='not-filled';$r.recipeDriverEvidence.value=$null
Check ($null -eq (Summary $r).driver) 'summary: a driver that is not filled is null'
$r=NewResult;$r.pciLinkEvidence.current.widthReason='property-unavailable';$r.pciLinkEvidence.current.width=$null
$s=Summary $r
Check ($null -eq $s.pcieCurrent -and $s.pcieMax -ceq '4.0 x16') 'summary: a current link with a width reason is null; the max link is kept'
$r=NewResult;$r.pciLinkEvidence.current=$null
Check ($null -eq (Summary $r).pcieCurrent) 'summary: an absent link block is null'
$r=NewResult;$r.telemetry.status='unknown'
Check ($null -eq (Summary $r).peakTempC) 'summary: telemetry unknown gives a null peak'
$r=NewResult;$r.telemetry.status='partial'
Check ((Summary $r).peakTempC -eq 74) 'summary: partial telemetry still gives the peak'
$r=NewResult;$r.gpuMemoryCheck.state='spilled'
Check ((Summary $r).gpuMemoryCheck -ceq 'spilled') 'summary: the spill state is carried'

# ---- Task 2: line ----
function Line($Summary,$Test,$Not){& $module {param($S,$T,$N) Format-FastLlmMatchLine -Summary $S -TestString $T -NotComparable $N} $Summary $Test $Not}
$goldenLine='FastLLM match 41.3 tok/s (median of 5) | '+$goldenTest+' | driver 26.11.2 | PCIe 4.0 x16 of 4.0 x16 | peak 74 '+$degree+'C'
Check ((Line $full $goldenTest @()) -ceq $goldenLine) 'line: the full line equals the spec example, byte for byte'
$r=NewResult;$r.recipeDriverEvidence.status='not-filled';$r.pciLinkEvidence.current=$null;$r.telemetry.status='unknown'
Check ((Line (Summary $r) $goldenTest @()) -ceq ('FastLLM match 41.3 tok/s (median of 5) | '+$goldenTest+' | driver n/a | PCIe n/a | peak n/a')) 'line: missing driver, PCIe and temperature print n/a'
Check ((Line $full $goldenTest @('rebar')) -ceq ('NOT COMPARABLE: rebar unknown | '+$goldenLine)) 'line: -NotComparable rebar prefixes the line'
Check ((Line $full $goldenTest @('rebar','version')) -ceq ('NOT COMPARABLE: rebar unknown, version unknown | '+$goldenLine)) 'line: two unknown fields are both named'
Check ((& $module {$script:FastLlmMatchSpillText}) -ceq 'NOT COMPARABLE: the model did not fit in GPU memory. Close other apps using the GPU and try again.') 'text: the spill text is the spec wording'
Check ((& $module {$script:FastLlmMatchRebarOffText}) -ceq 'Resizable BAR is off on this PC. Turn it on in your BIOS for a comparable result.') 'text: the ReBAR-off text is the spec wording'

Write-Host "match-tests: $count checks passed"
