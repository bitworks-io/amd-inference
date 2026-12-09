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
# Seams and GetNewClosure(): CI runs this file as .\tests\match-tests.ps1 from its step script, not with -File, so the script's functions and
# variables are NOT global. A GetNewClosure() block sees only the LOCAL variables of the scope that created it (never a function): it is used only
# where a block must keep such a local ($ctx, $c, a copied function such as $writeResult), and every other seam is a plain block that resolves
# names when match calls it.
$degree=[string][char]0x00B0
$sha='03b74727a860a56338e042c4420bb3f04b2fec5734175f4cb9fa853daf52b7e8'

# ---- helpers: test string ----
function TestString($Version,$Build,$Id,$Sha,$Context,$Slots,$Rebar){& $module {param($V,$B,$I,$S,$C,$N,$R) Format-FastLlmMatchTestString -AppVersion $V -EngineBuild $B -ModelId $I -ModelSha256 $S -ContextSize $C -Slots $N -Rebar $R} $Version $Build $Id $Sha $Context $Slots $Rebar}
$goldenTest='fastllm:2026.12.1.1|b10698|qwen3.5-9b-q4-k-m~03b74727a860@16384x1|rebar-on'
Check ((TestString '2026.12.1.1' 'b10698' 'qwen3.5-9b-q4-k-m' $sha 16384 1 'on') -ceq $goldenTest) 'test string: golden string'
Check ((TestString $null 'b10698' 'qwen3.5-9b-q4-k-m' $sha 16384 1 'on') -ceq 'fastllm:unknown|b10698|qwen3.5-9b-q4-k-m~03b74727a860@16384x1|rebar-on') 'test string: a null version is unknown'
Check ((TestString '' 'b10698' 'qwen3.5-9b-q4-k-m' $sha 16384 1 'unknown') -ceq 'fastllm:unknown|b10698|qwen3.5-9b-q4-k-m~03b74727a860@16384x1|rebar-unknown') 'test string: an empty version is unknown, rebar unknown'
Check ((TestString '2026.12.1.1' '10698' 'qwen3.5-9b-q4-k-m' $sha 16384 1 'off') -ceq 'fastllm:2026.12.1.1|b10698|qwen3.5-9b-q4-k-m~03b74727a860@16384x1|rebar-off') 'test string: an engine build without the b gets one (never bb)'
Check ((TestString '2026.12.1.1' 'b10698' 'qwen3.5-9b-q4-k-m' $sha.ToUpperInvariant() 16384 1 'on') -ceq $goldenTest) 'test string: the hash is lowercased'
Check (Test-Throws { TestString '2026.12.1.1' 'b10698' 'qwen3.5-9b-q4-k-m' 'abc123' 16384 1 'on' }) 'test string: a short hash throws'
Check (Test-Throws { TestString '2026.12.1.1' 'b10698' 'qwen3.5-9b-q4-k-m' ('z'*64) 16384 1 'on' }) 'test string: a non-hex hash throws'

# ---- helpers: ReBAR mapping, on the real recorded heap dumps ----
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

# ---- helpers: summary ----
function Summary($Result){& $module {param($R) Get-FastLlmMatchSummary -Result $R} $Result}
# The real recorded result (tests/fixtures/match-benchmark-result.json, trimmed to the fields the summary reads). On that PC the driver
# cross-check, the PCIe root port and the optional telemetry probe did not resolve, so the line prints n/a for them.
function NewResult(){Read-FastLlmJson (Join-Path $PSScriptRoot 'fixtures/match-benchmark-result.json')}
$real=Summary (NewResult)
Check ($real.medianDecodeTokS -eq 43.87890929372439 -and $real.gpuMemoryCheck -ceq 'ok') 'summary (real result): the median of the 5 decode speeds of the 512-token entry; the spill state is ok'
Check ($null -eq $real.driver -and $null -eq $real.pcieCurrent -and $null -eq $real.pcieMax -and $null -eq $real.peakTempC) 'summary (real result): the not-filled driver, the unknown PCIe link and the unknown telemetry are null'
Check ($real.gpuName -ceq 'AMD Radeon RX 5700 XT' -and $real.vramMiB -eq 8176 -and $real.windowsBuild -ceq 'Microsoft Windows NT 10.0.26200.0') 'summary (real result): adapter name, VRAM and OS'
# The formatting paths: the real result plus blocks added HERE in the shapes src/FastLlm.Benchmark.ps1 writes (a filled driver, a captured PCIe
# link, captured telemetry with a hotspot decoy) and DECOY 1, an earlier 4096-token entry. None of these added values was recorded.
function NewFullResult(){
    $r=NewResult
    $decoy=[pscustomobject]@{promptTokens=4096;generation=[pscustomobject]@{count=5;median=99.9;minimum=99.0;maximum=100.5;p95=100.5;p95Caution=$true}}
    $r.summary=@($decoy,$r.summary[0])
    $r.recipeDriverEvidence=[pscustomobject]@{status='filled';reason=$null;source='setupapi-device-property+adlx-cross-check';value='26.11.2'}
    $link={[pscustomobject]@{width=16;speed='Gen4 16GT/s';generation=4;widthReason=$null;speedReason=$null}}
    $r.pciLinkEvidence=[pscustomobject]@{status='captured';reason=$null;provenance='setupapi-root-port-link';current=(& $link);max=(& $link)}
    $metric={param($Min,$Med,$Max) [pscustomobject]@{count=8;minimum=$Min;median=$Med;maximum=$Max;mean=$Med;unavailableCount=0}}
    $r.telemetry=[pscustomobject]@{status='captured';reason=$null;perSample=@(
        [pscustomobject]@{requestedPromptTokens=512;repetition=1;rowCount=8;metrics=[pscustomobject]@{gpuTemperatureC=(& $metric 66.0 70.0 72.0);gpuHotspotTemperatureC=(& $metric 80.0 85.0 99.0)}},
        [pscustomobject]@{requestedPromptTokens=512;repetition=2;rowCount=8;metrics=[pscustomobject]@{gpuTemperatureC=(& $metric 70.0 73.0 74.0);gpuHotspotTemperatureC=(& $metric 80.0 86.0 99.0)}})}
    return $r
}
$full=Summary (NewFullResult)
Check ($full.medianDecodeTokS -eq 43.87890929372439) 'summary: the median comes from the 512 entry (DECOY 1: an earlier 4096 entry with 99.9 is ignored)'
Check ($full.driver -ceq '26.11.2' -and $full.pcieCurrent -ceq '4.0 x16' -and $full.pcieMax -ceq '4.0 x16') 'summary: driver and PCIe link'
Check ($full.peakTempC -eq 74 -and $full.gpuMemoryCheck -ceq 'ok') 'summary: peak is the max of the GPU temperature maximums (the hotspot decoy of 99 is ignored); the spill state is ok'
$r=NewFullResult;$r.summary[1].generation.count=4
Check ($null -eq (Summary $r).medianDecodeTokS) 'summary: DECOY 2 the 512 entry with 4 generation samples gives a null median'
$r=NewFullResult;$r.summary=@($r.summary[0])
Check ($null -eq (Summary $r).medianDecodeTokS) 'summary: no 512 entry gives a null median'
$r=NewFullResult;$r.recipeDriverEvidence.status='not-filled';$r.recipeDriverEvidence.value=$null
Check ($null -eq (Summary $r).driver) 'summary: a driver that is not filled is null'
$r=NewFullResult;$r.pciLinkEvidence.current.widthReason='property-unavailable';$r.pciLinkEvidence.current.width=$null
$s=Summary $r
Check ($null -eq $s.pcieCurrent -and $s.pcieMax -ceq '4.0 x16') 'summary: a current link with a width reason is null; the max link is kept'
$r=NewFullResult;$r.pciLinkEvidence.current=$null
Check ($null -eq (Summary $r).pcieCurrent) 'summary: an absent link block is null'
$r=NewFullResult;$r.telemetry.status='unknown'
Check ($null -eq (Summary $r).peakTempC) 'summary: telemetry unknown gives a null peak'
$r=NewFullResult;$r.telemetry.status='partial'
Check ((Summary $r).peakTempC -eq 74) 'summary: partial telemetry still gives the peak'
$r=NewFullResult;$r.gpuMemoryCheck.state='spilled'
Check ((Summary $r).gpuMemoryCheck -ceq 'spilled') 'summary: the spill state is carried'

# ---- helpers: line ----
function Line($Summary,$Test,$Not){& $module {param($S,$T,$N) Format-FastLlmMatchLine -Summary $S -TestString $T -NotComparable $N} $Summary $Test $Not}
$goldenLine='FastLLM match 43.9 tok/s (median of 5) | '+$goldenTest+' | driver 26.11.2 | PCIe 4.0 x16 of 4.0 x16 | peak 74 '+$degree+'C'
Check ((Line $full $goldenTest @()) -ceq $goldenLine) 'line: the full line equals the pinned example, byte for byte'
Check ((Line $real $goldenTest @()) -ceq ('FastLLM match 43.9 tok/s (median of 5) | '+$goldenTest+' | driver n/a | PCIe n/a | peak n/a')) 'line (real result): 43.9 tok/s, and n/a for the driver, the PCIe link and the temperature'
$r=NewFullResult;$r.recipeDriverEvidence.status='not-filled';$r.pciLinkEvidence.current=$null;$r.telemetry.status='unknown'
Check ((Line (Summary $r) $goldenTest @()) -ceq ('FastLLM match 43.9 tok/s (median of 5) | '+$goldenTest+' | driver n/a | PCIe n/a | peak n/a')) 'line: missing driver, PCIe and temperature print n/a'
Check ((Line $full $goldenTest @('rebar')) -ceq ('NOT COMPARABLE: rebar unknown | '+$goldenLine)) 'line: -NotComparable rebar prefixes the line'
Check ((Line $full $goldenTest @('rebar','version')) -ceq ('NOT COMPARABLE: rebar unknown, version unknown | '+$goldenLine)) 'line: two unknown fields are both named'
Check ((& $module {$script:FastLlmMatchSpillText}) -ceq 'NOT COMPARABLE: the model did not fit in GPU memory. Close other apps using the GPU and try again.') 'text: the spill text is the approved wording'
Check ((& $module {$script:FastLlmMatchRebarOffText}) -ceq 'Resizable BAR is off on this PC. Turn it on in your BIOS for a comparable result.') 'text: the ReBAR-off text is the approved wording'

# ======================= the orchestrator through its seams =======================
$catalogPath=Join-Path $root 'config/catalog.json'
$temp=Join-Path ([IO.Path]::GetTempPath()) ('fast-llm-match-' + [Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temp)
$modelFile='Qwen3.5-9B-Q4_K_M.gguf'
function New-World([string]$Name){
    $install=Join-Path $temp $Name
    $app=Join-Path $temp ($Name + '-app')
    [void][IO.Directory]::CreateDirectory((Join-Path $install 'models'))
    [void][IO.Directory]::CreateDirectory($app)
    [IO.File]::WriteAllText((Join-Path $install ('models/' + $modelFile)),'model-bytes')
    return [pscustomobject]@{install=$install;app=$app}
}
# The bounded stop wait is shortened for the tests that hand match a child that never exits.
& $module { $script:FastLlmMatchStopWaitSeconds = 3 }
function Test-ActiveSeams { & $module { @($script:FastLlmMatchSeams.Keys).Count } }
function Invoke-Match($World,[hashtable]$Seams,[bool]$Allow=$true,[string]$OutputPath='',[string]$Catalog=$catalogPath,[int]$Timeout=20){
    & $module { param($S,$A) $script:FastLlmMatchSeams=$S;$script:FastLlmMatchAllowSeams=$A } $Seams $Allow
    try { return (& $module { param($R,$A,$C,$O,$T,$L) Invoke-FastLlmMatch -InstallRoot $R -AppRoot $A -CliPath $L -CatalogPath $C -OutputPath $O -LoadTimeoutSeconds $T } $World.install $World.app $Catalog $OutputPath $Timeout (Join-Path $World.app 'fast-llm.ps1')) }
    finally { & $module { $script:FastLlmMatchSeams=@{};$script:FastLlmMatchAllowSeams=$false } }
}
# The producer writes its result document to -OutputPath; the seams do the same, and match reads that file back.
function Write-Result([string]$Path,$Result){[IO.File]::WriteAllText($Path,($Result|ConvertTo-Json -Depth 16))}
function New-Seams([hashtable]$Ctx){
    $ctx=$Ctx
    $writeResult=${function:Write-Result}
    $s=@{}
    $s.IsAdmin={$false}.GetNewClosure()
    $s.GetStatus={param($r) [pscustomobject]@{phase='stopped';active=$false}}.GetNewClosure()
    $s.PortFree={param($p) $true}.GetNewClosure()
    $s.LlamaProcesses={@()}.GetNewClosure()
    $s.InstalledRelease={param($a) [pscustomobject]@{version='2026.12.1.1';channel='stable'}}.GetNewClosure()
    $s.EngineInstalled={param($r) $true}.GetNewClosure()
    $s.ConsentPresent={param($r) $true}.GetNewClosure()
    $s.Hardware={param($c,$r) [pscustomobject]@{adapters=@()}}.GetNewClosure()
    $s.Plan={param($h,$c,$r) [pscustomobject]@{backend='Vulkan';engineVersion='b10698';selectedAdapters=@([pscustomobject]@{device='Vulkan0';name='Example Radeon GPU';freeVramMiB=23000})}}.GetNewClosure()
    $s.HashFile={param($p,$h) $true}.GetNewClosure()
    $s.StartServer={param($r,$a,$f) $ctx.starts++;$ctx.active=$true;[pscustomobject]@{process=[pscustomobject]@{HasExited=$false}}}.GetNewClosure()
    $s.WaitReady={param($r,$h,$t,$since) [pscustomobject]@{outcome='ready';status=[pscustomobject]@{phase='ready';active=$true;spillCheck=[pscustomobject]@{state='ok'};recipe=[pscustomobject]@{adapters=@([pscustomobject]@{name='Example Radeon GPU'})}}}}.GetNewClosure()
    $s.StopServer={param($r,$h,$w) $ctx.stops++;$ctx.active=$false;$false}.GetNewClosure()
    $s.Benchmark={param($a) $ctx.benchArgs=$a;$res=Read-FastLlmJson (Join-Path $PSScriptRoot 'fixtures/match-benchmark-result.json');& $writeResult $a.OutputPath $res}.GetNewClosure()
    $s.RebarDetection={param($n) [pscustomobject]@{classification='rebar-on'}}.GetNewClosure()
    return $s
}
function New-Ctx { @{starts=0;stops=0;active=$false;benchArgs=$null} }
function Check-Started($Ctx,[string]$Name){
    Check ($Ctx.starts -eq 1 -and $Ctx.stops -eq 1 -and -not $Ctx.active) "$Name`: the child was started once, StopServer was called exactly once and the final status is inactive"
}
function Check-NotStarted($Ctx,$World,[string]$Name){
    Check ($Ctx.starts -eq 0 -and $Ctx.stops -eq 0) "$Name`: StartServer and StopServer were not called"
    Check (-not (Test-Path -LiteralPath (Join-Path $World.install 'match'))) "$Name`: no match folder was created"
}
$goldenSuccess='FastLLM match 43.9 tok/s (median of 5) | fastllm:2026.12.1.1|b10698|qwen3.5-9b-q4-k-m~03b74727a860@16384x1|rebar-on | driver n/a | PCIe n/a | peak n/a'

# ---- success, exit 0, the exact line ----
$w=New-World 'ok';$ctx=New-Ctx;$seams=New-Seams $ctx
$r=Invoke-Match $w $seams
Check ($r.exitCode -eq 0 -and $r.line -ceq $goldenSuccess -and @($r.extraLines).Count -eq 0) "success: exit 0 and the exact line (got $($r.exitCode): $($r.line); notes: $(@($r.document.notes) -join '; '))"
Check-Started $ctx 'success'
$ba=$ctx.benchArgs
Check ($ba.PromptTokens.Count -eq 1 -and $ba.PromptTokens[0] -eq 512 -and $ba.GenerationTokens -eq 128 -and $ba.Repetitions -eq 5 -and $ba.OutputPath -like '*benchmark.json') 'success: the benchmark gets 512/128/5 and an output path in the run folder'
$runDir=@(Get-ChildItem -LiteralPath (Join-Path $w.install 'match') -Directory)
Check ($runDir.Count -eq 1 -and $runDir[0].Name -match '^match-\d{8}T\d{6}Z$' -and (Test-Path -LiteralPath (Join-Path $runDir[0].FullName 'match.json')) -and (Test-Path -LiteralPath (Join-Path $runDir[0].FullName 'benchmark.json'))) 'success: match.json and benchmark.json are in <InstallRoot>\match\match-<UTC>\'
$doc=Read-FastLlmJson (Join-Path $runDir[0].FullName 'match.json')
Check ($doc.schema -ceq 'fastllm.match.v1' -and $doc.exitCode -eq 0 -and $doc.line -ceq $goldenSuccess -and $doc.testString -ceq 'fastllm:2026.12.1.1|b10698|qwen3.5-9b-q4-k-m~03b74727a860@16384x1|rebar-on' -and $doc.runFolder -ceq $runDir[0].Name) 'success: the match document carries the schema, the test string, the exit code and the run folder name'
Check (Test-Throws { & $module { param($p) Write-FastLlmMatchDocumentFile -Path $p -Text 'x' } (Join-Path $runDir[0].FullName 'match.json') }) 'the document writer never overwrites (CreateNew)'

# ---- -OutputPath: a new file gets the document; an existing file is refused untouched ----
$w=New-World 'outnew';$ctx=New-Ctx
$outFile=Join-Path $temp 'out-new.json'
$r=Invoke-Match $w (New-Seams $ctx) $true $outFile
Check ($r.exitCode -eq 0 -and (Test-Path -LiteralPath $outFile) -and (Read-FastLlmJson $outFile).exitCode -eq 0) '-OutputPath: a new file receives the match document'
$w=New-World 'outexist';$ctx=New-Ctx
$existing=Join-Path $temp 'out-existing.json'
[IO.File]::WriteAllText($existing,'keep-me')
$before=(Get-FileHash -LiteralPath $existing -Algorithm SHA256).Hash
$r=Invoke-Match $w (New-Seams $ctx) $true $existing
Check ($r.exitCode -eq 2 -and (Get-FileHash -LiteralPath $existing -Algorithm SHA256).Hash -ceq $before) '-OutputPath: an existing file is refused (exit 2) and stays byte-identical'
Check-NotStarted $ctx $w '-OutputPath existing'
$w=New-World 'outparent';$ctx=New-Ctx
$r=Invoke-Match $w (New-Seams $ctx) $true (Join-Path $temp 'no-such-folder/out.json')
Check ($r.exitCode -eq 2 -and -not (Test-Path -LiteralPath (Join-Path $temp 'no-such-folder'))) '-OutputPath: a missing parent folder refuses (exit 2) and creates nothing'
Check-NotStarted $ctx $w '-OutputPath missing parent'

# ---- each refusal: exit 2, nothing started, no match folder ----
function Test-Refusal([string]$Name,[scriptblock]$Mutate,[int]$ExpectedExit=2){
    $w=New-World ('refuse-' + $Name);$ctx=New-Ctx;$seams=New-Seams $ctx
    & $Mutate $seams $w
    $r=Invoke-Match $w $seams
    Check ($r.exitCode -eq $ExpectedExit) "refusal $Name`: exit $ExpectedExit"
    Check-NotStarted $ctx $w "refusal $Name"
}
Test-Refusal 'admin' { param($s,$w) $s.IsAdmin={$true} }
Test-Refusal 'status-active' { param($s,$w) $s.GetStatus={param($r) [pscustomobject]@{phase='ready';active=$true}} }
Test-Refusal 'port-in-use' { param($s,$w) $s.PortFree={param($p) $false} }
Test-Refusal 'llama-process' { param($s,$w) $s.LlamaProcesses={@([pscustomobject]@{Name='llama-server'})} }
Test-Refusal 'engine-missing' { param($s,$w) $s.EngineInstalled={param($r) $false} }
Test-Refusal 'model-missing' { param($s,$w) Remove-Item -LiteralPath (Join-Path $w.install ('models/' + $modelFile)) }
Test-Refusal 'consent-missing' { param($s,$w) $s.ConsentPresent={param($r) $false} }
Test-Refusal 'hash-mismatch' { param($s,$w) $s.HashFile={param($p,$h) $false} }
Test-Refusal 'wrong-backend' { param($s,$w) $s.Plan={param($h,$c,$r) [pscustomobject]@{backend='ROCm';engineVersion='b10698';selectedAdapters=@([pscustomobject]@{freeVramMiB=23000})}} }
Test-Refusal 'wrong-engine-version' { param($s,$w) $s.Plan={param($h,$c,$r) [pscustomobject]@{backend='Vulkan';engineVersion='b00001';selectedAdapters=@([pscustomobject]@{freeVramMiB=23000})}} }
Test-Refusal 'free-vram-below-requirement' { param($s,$w) $s.Plan={param($h,$c,$r) [pscustomobject]@{backend='Vulkan';engineVersion='b10698';selectedAdapters=@([pscustomobject]@{freeVramMiB=7299})}} } 3
$w=New-World 'refuse-vram-text';$ctx=New-Ctx;$seams=New-Seams $ctx
$seams.Plan={param($h,$c,$r) [pscustomobject]@{backend='Vulkan';engineVersion='b10698';selectedAdapters=@([pscustomobject]@{freeVramMiB=7299})}}
$r=Invoke-Match $w $seams
Check ($r.line -ceq (& $module {$script:FastLlmMatchSpillText})) 'free VRAM below the requirement prints the spill text'
Check ($r.exitCode -eq 3) 'one selected GPU below the requirement: exit 3'

# ---- exactly one selected GPU: the free-VRAM check is on that one adapter, never a sum ----
$w=New-World 'two-gpus';$ctx=New-Ctx;$seams=New-Seams $ctx
$seams.Plan={param($h,$c,$r) [pscustomobject]@{backend='Vulkan';engineVersion='b10698';selectedAdapters=@([pscustomobject]@{device='Vulkan0';name='Example Radeon GPU';freeVramMiB=23000},[pscustomobject]@{device='Vulkan1';name='Example Radeon GPU';freeVramMiB=23000})}}
$r=Invoke-Match $w $seams
Check ($r.exitCode -eq 3 -and $r.line -ceq 'NOT COMPARABLE: multiple GPUs selected. The pinned test runs on one GPU.') "two selected GPUs: exit 3 and the multiple-GPU line (got $($r.exitCode): $($r.line))"
Check ($r.line -ceq (& $module {$script:FastLlmMatchMultiGpuText})) 'two selected GPUs: the line is FastLlmMatchMultiGpuText'
Check-NotStarted $ctx $w 'two selected GPUs'
$w=New-World 'two-gpus-small';$ctx=New-Ctx;$seams=New-Seams $ctx
$seams.Plan={param($h,$c,$r) [pscustomobject]@{backend='Vulkan';engineVersion='b10698';selectedAdapters=@([pscustomobject]@{freeVramMiB=4000},[pscustomobject]@{freeVramMiB=4000})}}
$r=Invoke-Match $w $seams
Check ($r.exitCode -eq 3 -and $r.line -ceq (& $module {$script:FastLlmMatchMultiGpuText})) 'two small GPUs: the multiple-GPU line wins over the spill text (no sum, no per-adapter check)'
Check-NotStarted $ctx $w 'two small GPUs'
$w=New-World 'no-gpu';$ctx=New-Ctx;$seams=New-Seams $ctx
$seams.Plan={param($h,$c,$r) [pscustomobject]@{backend='Vulkan';engineVersion='b10698';selectedAdapters=@()}}
$r=Invoke-Match $w $seams
Check ($r.exitCode -eq 2 -and $r.line -ceq 'No GPU was selected for the pinned test. Nothing was started.') "no selected GPU: exit 2 and the no-GPU line (got $($r.exitCode): $($r.line))"
Check-NotStarted $ctx $w 'no selected GPU'
$w=New-World 'null-gpu';$ctx=New-Ctx;$seams=New-Seams $ctx
$seams.Plan={param($h,$c,$r) [pscustomobject]@{backend='Vulkan';engineVersion='b10698';selectedAdapters=@($null)}}
$r=Invoke-Match $w $seams
Check ($r.exitCode -eq 2 -and $r.line -ceq 'No GPU was selected for the pinned test. Nothing was started.') 'a null adapter entry counts as no selected GPU'
Check-NotStarted $ctx $w 'null adapter entry'
$w=New-World 'one-gpu-enough';$ctx=New-Ctx;$seams=New-Seams $ctx
$seams.Plan={param($h,$c,$r) [pscustomobject]@{backend='Vulkan';engineVersion='b10698';selectedAdapters=@([pscustomobject]@{device='Vulkan0';name='Example Radeon GPU';freeVramMiB=23000})}}
$r=Invoke-Match $w $seams
Check ($r.exitCode -eq 0 -and $r.line -ceq $goldenSuccess) 'one selected GPU with enough free VRAM: proceeds (exit 0, the exact line)'
Check-Started $ctx 'one selected GPU with enough free VRAM'
$w=New-World 'seams-no-allow';$ctx=New-Ctx
$r=Invoke-Match $w (New-Seams $ctx) $false
Check ($r.exitCode -eq 2 -and $ctx.starts -eq 0 -and (Test-ActiveSeams) -eq 0) 'seams set without the allow flag refuse with exit 2'
Check-NotStarted $ctx $w 'seams without allow'
# non-loopback host in a temp catalog copy
$badCatalog=Join-Path $temp 'catalog-nonloopback.json'
[IO.File]::WriteAllText($badCatalog,(([IO.File]::ReadAllText($catalogPath)) -replace '"serverHost":\s*"127\.0\.0\.1"','"serverHost": "0.0.0.0"'))
Check ((Read-FastLlmJson $badCatalog).hardwarePolicy.serverHost -ceq '0.0.0.0') 'the temp catalog copy has serverHost 0.0.0.0'
$w=New-World 'refuse-host';$ctx=New-Ctx
$r=Invoke-Match $w (New-Seams $ctx) $true '' $badCatalog
Check ($r.exitCode -eq 2) 'a non-loopback catalog serverHost refuses (exit 2)'
Check-NotStarted $ctx $w 'non-loopback host'

# ---- after the start: every exit path stops the child exactly once ----
function Test-Started([string]$Name,[scriptblock]$Mutate,[int]$ExpectedExit,[string]$LineLike=''){
    $w=New-World ('run-' + $Name);$ctx=New-Ctx;$seams=New-Seams $ctx
    & $Mutate $seams $ctx
    $r=Invoke-Match $w $seams
    Check ($r.exitCode -eq $ExpectedExit) "$Name`: exit $ExpectedExit (got $($r.exitCode): $($r.line))"
    if($LineLike){Check ($r.line -like $LineLike) "$Name`: the line matches $LineLike"}
    Check-Started $ctx $Name
    return $r
}
function Fresh-Status([string]$Code){ [pscustomobject]@{phase='failed';active=$false;failureCode=$Code;updatedAt=((Get-Date).ToUniversalTime().AddSeconds(5).ToString('o'))} }
$spillText=& $module {$script:FastLlmMatchSpillText}
$null=Test-Started 'partial-offload' { param($s,$c) $s.WaitReady={param($r,$h,$t,$since) [pscustomobject]@{outcome='failed';status=(Fresh-Status 'gpu-partial-offload')}} } 3
$null=Test-Started 'offload-evidence-missing' { param($s,$c) $s.WaitReady={param($r,$h,$t,$since) [pscustomobject]@{outcome='exited';status=(Fresh-Status 'gpu-offload-evidence-missing')}} } 3
$null=Test-Started 'needs-setup' { param($s,$c) $s.WaitReady={param($r,$h,$t,$since) [pscustomobject]@{outcome='failed';status=(Fresh-Status 'needs-setup-engine-missing')}} } 2
$null=Test-Started 'port-in-use-at-start' { param($s,$c) $s.WaitReady={param($r,$h,$t,$since) [pscustomobject]@{outcome='failed';status=(Fresh-Status 'port-in-use')}} } 2
$null=Test-Started 'other-failure-code' { param($s,$c) $s.WaitReady={param($r,$h,$t,$since) [pscustomobject]@{outcome='failed';status=(Fresh-Status 'startup-or-runtime-check-failed')}} } 1
$null=Test-Started 'exited-without-status' { param($s,$c) $s.WaitReady={param($r,$h,$t,$since) [pscustomobject]@{outcome='exited';status=$null}} } 1
$null=Test-Started 'wait-timeout' { param($s,$c) $s.WaitReady={param($r,$h,$t,$since) [pscustomobject]@{outcome='timeout';status=$null}} } 1
$null=Test-Started 'start-throws' { param($s,$c) $s.StartServer={param($r,$a,$f) $c.starts++;$c.active=$true;throw 'spawn failed'}.GetNewClosure() } 1
$ready=[pscustomobject]@{phase='ready';active=$true;recipe=[pscustomobject]@{adapters=@([pscustomobject]@{name='Example Radeon GPU'})}}
$r=Test-Started 'spill-spilled' { param($s,$c) $s.WaitReady={param($r,$h,$t,$since) $st=$ready.PSObject.Copy();$st|Add-Member spillCheck ([pscustomobject]@{state='spilled'});[pscustomobject]@{outcome='ready';status=$st}} } 3
Check ($r.line -ceq $spillText) 'spill spilled: prints the spill text'
$null=Test-Started 'spill-unknown' { param($s,$c) $s.WaitReady={param($r,$h,$t,$since) [pscustomobject]@{outcome='ready';status=$ready}} } 3
$null=Test-Started 'spill-block-unknown-state' { param($s,$c) $s.WaitReady={param($r,$h,$t,$since) $st=$ready.PSObject.Copy();$st|Add-Member spillCheck ([pscustomobject]@{state='unknown'});[pscustomobject]@{outcome='ready';status=$st}} } 3
function New-SpillFailure{ $e=New-Object InvalidOperationException('spilled');$e.Data['fastllmFailureReason']='gpu-memory-spill';$e }
$spillFailure=New-SpillFailure
$null=Test-Started 'benchmark-spill' { param($s,$c) $s.Benchmark={param($a) throw $spillFailure} } 3
$null=Test-Started 'benchmark-stray-output' { param($s,$c) $inner=$s.Benchmark;$s.Benchmark={param($a) 'stray text';42;& $inner $a}.GetNewClosure() } 0
$null=Test-Started 'benchmark-no-result-file' { param($s,$c) $s.Benchmark={param($a) $null} } 1
$null=Test-Started 'benchmark-other-failure' { param($s,$c) $s.Benchmark={param($a) throw 'boom'} } 1
$null=Test-Started 'benchmark-check-unknown' { param($s,$c) $s.Benchmark={param($a) $res=Read-FastLlmJson (Join-Path $PSScriptRoot 'fixtures/match-benchmark-result.json');$res.gpuMemoryCheck.state='unknown';Write-Result $a.OutputPath $res} } 3
$null=Test-Started 'no-median' { param($s,$c) $s.Benchmark={param($a) $res=Read-FastLlmJson (Join-Path $PSScriptRoot 'fixtures/match-benchmark-result.json');$res.summary[0].generation.count=4;Write-Result $a.OutputPath $res} } 1
$r=Test-Started 'rebar-unknown' { param($s,$c) $s.RebarDetection={param($n) [pscustomobject]@{classification='unknown'}} } 4
Check ($r.line -ceq 'NOT COMPARABLE: rebar unknown | FastLLM match 43.9 tok/s (median of 5) | fastllm:2026.12.1.1|b10698|qwen3.5-9b-q4-k-m~03b74727a860@16384x1|rebar-unknown | driver n/a | PCIe n/a | peak n/a') 'rebar unknown: the prefixed line'
$r=Test-Started 'rebar-probe-throws' { param($s,$c) $s.RebarDetection={param($n) throw 'probe'} } 4 'NOT COMPARABLE: rebar unknown | *'
$r=Test-Started 'version-unknown' { param($s,$c) $s.InstalledRelease={param($a) $null} } 4 'NOT COMPARABLE: version unknown | *'
Check ($r.line -like '*fastllm:unknown|b10698|*') 'version unknown: the test string says fastllm:unknown'
$r=Test-Started 'both-unknown' { param($s,$c) $s.InstalledRelease={param($a) $null};$s.RebarDetection={param($n) $null} } 4 'NOT COMPARABLE: rebar unknown, version unknown | *'
$r=Test-Started 'rebar-off' { param($s,$c) $s.RebarDetection={param($n) [pscustomobject]@{classification='rebar-off'}} } 0
Check (@($r.extraLines).Count -eq 1 -and $r.extraLines[0] -ceq (& $module {$script:FastLlmMatchRebarOffText}) -and $r.line -like '*|rebar-off | *') 'rebar off: exit 0, the second printed line is the ReBAR-off text'

# ---- review focus 3: a stale failed/interrupted status is not this run's result (real WaitReady) ----
function Set-Status($Install,$Doc){ & $module { param($R,$D) Write-FastLlmState -InstallRoot $R -State $D } $Install $Doc }
$setStatus=${function:Set-Status}
$w=New-World 'stale';$ctx=New-Ctx;$seams=New-Seams $ctx
$seams.Remove('GetStatus');$seams.Remove('WaitReady')
Set-Status $w.install ([ordered]@{schemaVersion=1;phase='failed';failureCode='gpu-partial-offload';updatedAt='2020-01-01T00:00:00.0000000Z'})
$seams.StartServer={param($r,$a,$f) $ctx.starts++;$ctx.active=$true;[pscustomobject]@{process=[pscustomobject]@{HasExited=$true}}}.GetNewClosure()
$r=Invoke-Match $w $seams
Check ($r.exitCode -eq 1) 'stale status: an old failed status (gpu-partial-offload) is not taken for this run; the early exit is exit 1, not 3'
Check-Started $ctx 'stale status'
Set-Status $w.install ([ordered]@{schemaVersion=1;phase='interrupted';updatedAt='2020-01-01T00:00:00.0000000Z'})
$w2=New-World 'stale2';$ctx=New-Ctx;$seams=New-Seams $ctx
$seams.Remove('GetStatus');$seams.Remove('WaitReady')
Set-Status $w2.install ([ordered]@{schemaVersion=1;phase='interrupted';updatedAt='2020-01-01T00:00:00.0000000Z'})
$seams.StartServer={param($r,$a,$f) $ctx.starts++;$ctx.active=$true;[pscustomobject]@{process=[pscustomobject]@{HasExited=$false}}}.GetNewClosure()
$r=Invoke-Match $w2 $seams $true '' $catalogPath 10
Check ($r.exitCode -eq 1 -and $ctx.stops -eq 1) 'stale status: an old interrupted status is not active, so match proceeds; it ends in the 10 s load timeout (exit 1) and stops the child'
# a fresh failure written by the child IS the result
$w3=New-World 'fresh';$ctx=New-Ctx;$seams=New-Seams $ctx
$seams.Remove('GetStatus');$seams.Remove('WaitReady')
$freshInstall=$w3.install
$seams.StartServer={param($r,$a,$f) $ctx.starts++;$ctx.active=$true;& $setStatus $freshInstall ([ordered]@{schemaVersion=1;phase='failed';failureCode='gpu-partial-offload';updatedAt=((Get-Date).ToUniversalTime().AddSeconds(2).ToString('o'))});[pscustomobject]@{process=[pscustomobject]@{HasExited=$true}}}.GetNewClosure()
$r=Invoke-Match $w3 $seams
Check ($r.exitCode -eq 3) 'fresh failed status with gpu-partial-offload: exit 3 through the real wait'
Check-Started $ctx 'fresh failed status'

# ---- the production version lookup (no InstalledRelease seam): RELEASE.json beside the scripts ----
$w=New-World 'release-ok';$ctx=New-Ctx;$seams=New-Seams $ctx;$seams.Remove('InstalledRelease')
[IO.File]::WriteAllText((Join-Path $w.app 'RELEASE.json'),'{"version":"2026.12.01.1","channel":"stable"}')
$r=Invoke-Match $w $seams
Check ($r.exitCode -eq 0 -and $r.line -ceq $goldenSuccess.Replace('fastllm:2026.12.1.1|','fastllm:2026.12.01.1|')) 'release: a valid RELEASE.json (read by the real lookup, no seam; the update code requires two-digit month and day) gives the version and exit 0'
[IO.File]::WriteAllText((Join-Path $w.app 'RELEASE.json'),'{"version":"2026.12.1.1"}')
$w=New-World 'release-short';$ctx=New-Ctx;$seams=New-Seams $ctx;$seams.Remove('InstalledRelease')
[IO.File]::WriteAllText((Join-Path $w.app 'RELEASE.json'),'{"version":"2026.12.1.1"}')
$r=Invoke-Match $w $seams
Check ($r.exitCode -eq 4) 'release: a version the update code would not accept (one-digit day) is unknown (exit 4)'
$w=New-World 'release-none';$ctx=New-Ctx;$seams=New-Seams $ctx;$seams.Remove('InstalledRelease')
$r=Invoke-Match $w $seams
Check ($r.exitCode -eq 4 -and $r.line -like 'NOT COMPARABLE: version unknown | *' -and $r.line -like '*fastllm:unknown|*') 'release: no RELEASE.json gives version unknown and exit 4'
$w=New-World 'release-bad';$ctx=New-Ctx;$seams=New-Seams $ctx;$seams.Remove('InstalledRelease')
[IO.File]::WriteAllText((Join-Path $w.app 'RELEASE.json'),'{"version":"not-a-version"}')
$r=Invoke-Match $w $seams
Check ($r.exitCode -eq 4 -and $r.line -like 'NOT COMPARABLE: version unknown | *') 'release: a malformed version gives version unknown and exit 4'

# ---- review focus 5: never touch another run's server (real wait and real stop) ----
$w=New-World 'foreign';$ctx=New-Ctx;$seams=New-Seams $ctx
$seams.Remove('GetStatus');$seams.Remove('WaitReady');$seams.Remove('StopServer')
$foreignInstall=$w.install
$foreignLock=$null
$seams.StartServer={param($r,$a,$f)
    $ctx.starts++;$ctx.active=$true
    # Another run takes the lock after match's pre-check, shows a ready status of its own, and match's own child exits at once.
    $ctx.foreignLock=& $module { param($R) Enter-FastLlmOperation $R } $foreignInstall
    & $setStatus $foreignInstall ([ordered]@{schemaVersion=1;runId=([Guid]::NewGuid().ToString('N'));phase='ready';updatedAt=((Get-Date).ToUniversalTime().AddSeconds(2).ToString('o'))})
    [pscustomobject]@{process=[pscustomobject]@{HasExited=$true}}}.GetNewClosure()
try { $r=Invoke-Match $w $seams }
finally { if($ctx.ContainsKey('foreignLock') -and $null -ne $ctx.foreignLock){$ctx.foreignLock.Dispose()} }
Check ($r.exitCode -eq 1) 'foreign run: a ready server whose child has already exited is not benchmarked (exit 1)'
Check (@(Get-ChildItem -LiteralPath (Join-Path $w.install 'state') -Filter 'stop-*' -Force -ErrorAction SilentlyContinue).Count -eq 0) 'foreign run: match never asked the other run to stop (no stop-<runId> file)'
$foreignDoc=Read-FastLlmJson (Join-Path (@(Get-ChildItem -LiteralPath (Join-Path $w.install 'match') -Directory)[0].FullName) 'match.json')
Check (@($foreignDoc.notes) -contains 'another run is active; it was not stopped') 'foreign run: the document notes that another run was left alone'

# ---- emitter and consumer agree on the not-comparable failure codes ----
$emitted=@()
foreach($log in @('load_tensors: Vulkan0 model buffer size = 100.00 MiB',"load_tensors: offloaded 39/41 layers to GPU`n")){
    try { & $module { param($T) ConvertFrom-FastLlmPlacementLog -Text $T -Devices @('Vulkan0') } $log | Out-Null } catch { $emitted+=[string]$_.Exception.Data['FastLlmFailureCode'] }
}
$consumed=@(& $module { $script:FastLlmMatchNotComparableFailureCodes })
Check ($emitted.Count -eq 2 -and (@($emitted | Sort-Object) -join ',') -ceq (@($consumed | Sort-Object) -join ',')) 'agreement: the failure codes ConvertFrom-FastLlmPlacementLog emits are exactly the codes match maps to exit 3'

# ---- no network ----
& $module { function script:Invoke-WebRequest { throw 'network used' }; function script:Invoke-RestMethod { throw 'network used' }; function script:Start-BitsTransfer { throw 'network used' } }
try {
    Check ((& $module { try { Invoke-WebRequest -Uri 'http://127.0.0.1:1/' } catch { 'threw' } }) -ceq 'threw') 'the network guards are in place in module scope'
    $w=New-World 'net-ok';$ctx=New-Ctx
    $r=Invoke-Match $w (New-Seams $ctx)
    Check ($r.exitCode -eq 0) 'no network: the success path completes with exit 0 while every web cmdlet throws'
    $w=New-World 'net-missing';$ctx=New-Ctx;$seams=New-Seams $ctx;Remove-Item -LiteralPath (Join-Path $w.install ('models/' + $modelFile))
    $r=Invoke-Match $w $seams
    Check ($r.exitCode -eq 2) 'no network: the model-missing refusal completes with exit 2 while every web cmdlet throws'
}
finally { & $module { Remove-Item -LiteralPath Function:\script:Invoke-WebRequest,Function:\script:Invoke-RestMethod,Function:\script:Start-BitsTransfer -ErrorAction SilentlyContinue } }

# ======================= end to end: no persistent change, and writes only in the allowed places =======================
# The child is the REAL supervisor against the mock llama-server (tests/helpers/match-mock-start.ps1); the real WaitReady and the real StopServer run.
# Only the benchmark, the hardware plan and the release lookup are canned, and for the success run the spill block of the status that match reads is
# set to ok in memory (the spill check cannot run on this host; the child's own status.json is not touched).
$helperPath=Join-Path $PSScriptRoot 'helpers/match-mock-start.ps1'
# The files the host runtime itself puts in a temp folder are not FastLLM's: the .NET debugger and diagnostic pipes (FIFOs on macOS and Linux, which
# must never be opened) and the Windows PowerShell script-policy probe. The temp-folder snapshot records names only (-NamesOnly), so nothing there is opened.
function Get-Snapshot([string]$Dir,[switch]$NamesOnly){
    $map=@{}
    if(Test-Path -LiteralPath $Dir){
        $base=(Get-Item -LiteralPath $Dir).FullName.TrimEnd([char]'\',[char]'/')
        foreach($f in @(Get-ChildItem -LiteralPath $Dir -Recurse -File -Force -ErrorAction SilentlyContinue)){
            if($f.Name -match '^(clr-debug-pipe|dotnet-diagnostic|CoreFxPipe_|__PSScriptPolicyTest_)'){continue}
            $rel=$f.FullName.Substring($base.Length+1).Replace('\','/')
            if($NamesOnly){$map[$rel]='present';continue}
            try{$map[$rel]=(Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash}catch{$map[$rel]='unreadable'}
        }
    }
    return $map
}
function Get-AppSnapshot([string]$Dir){
    $map=Get-Snapshot $Dir
    foreach($k in @($map.Keys)){if($k -match '^\.git(/|$)'){$map.Remove($k)}}
    return $map
}
function Get-SnapshotDiff($Before,$After){
    $changed=@();foreach($k in $After.Keys){if(-not $Before.ContainsKey($k) -or $Before[$k] -cne $After[$k]){$changed+=$k}}
    $removed=@();foreach($k in $Before.Keys){if(-not $After.ContainsKey($k)){$removed+=$k}}
    return [pscustomobject]@{changed=@($changed);removed=@($removed)}
}
$allowed=@('^state/status\.json$','^state/operation\.lock$','^state/logs/run-[^/]*\.jsonl$','^state/stop-','^state/benchmark\.lock$','^state/[^/]*-cache\.json$','^match/match-[^/]+/.+$')
function Test-Allowed([string]$Rel){foreach($pattern in $allowed){if($Rel -match $pattern){return $true}};return $false}
function Get-FreePort{$l=New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback,0);$l.Start();$p=$l.LocalEndpoint.Port;$l.Stop();$p}
function Test-PortClosed([int]$Port){$probe=New-Object Net.Sockets.TcpClient;try{$probe.Connect('127.0.0.1',$Port);return $false}catch{return $true}finally{$probe.Dispose()}}
# ---- match always passes the internal -NoReadyRecords switch, from ONE argument list ----
$childArgList=@(& $module { Get-FastLlmMatchChildArguments -CliPath 'CLI-PATH' -InstallRoot 'INSTALL' -ContextSize 16384 })
$fileAt=[Array]::IndexOf([string[]]$childArgList,'-File')
Check ($fileAt -ge 0 -and $childArgList[$fileAt+1] -ceq 'CLI-PATH' -and $childArgList[$fileAt+2] -ceq 'start') 'match child arguments: the child runs the given command-line script (-File <CliPath> start)'
$cliSourceText=[IO.File]::ReadAllText((Join-Path $root 'fast-llm.ps1'))
Check ($cliSourceText.Contains('Invoke-FastLlmMatch -InstallRoot $InstallRoot -AppRoot $PSScriptRoot -CliPath $PSCommandPath ')) 'fast-llm.ps1 match passes its own script path ($PSCommandPath) as the child start script'
Check (@($childArgList | Where-Object { $_ -ceq '-NoReadyRecords' }).Count -eq 1) 'match child arguments: -NoReadyRecords appears exactly once'
foreach($needed in @('start','-IgnoreUserSettings','-NoDownload','-VulkanBarMitigation','off','-Unattended')){ Check ($childArgList -ccontains $needed) "match child arguments: contain $needed" }
$matchSourceText=[IO.File]::ReadAllText((Join-Path $root 'src/FastLlm.Match.ps1'))
$startBody=[regex]::Match($matchSourceText,'(?s)function Start-FastLlmMatchServer \{.*?\r?\n\}\r?\n')
Check ($startBody.Success -and $startBody.Value.Contains('Get-FastLlmMatchChildArguments') -and -not $startBody.Value.Contains("'-IgnoreUserSettings'")) 'Start-FastLlmMatchServer builds its arguments only through Get-FastLlmMatchChildArguments (no second copy of the list)'
function Invoke-EndToEnd([string]$Name,[string]$Mode,[bool]$SpillOk,[int]$ExpectedExit){
    $module=$module;$helperPath=$helperPath   # locals, so the closures below keep them
    $w=New-World ('e2e-' + $Name);$ctx=New-Ctx;$seams=New-Seams $ctx
    [IO.File]::WriteAllText((Join-Path $w.install 'settings.json'),'{"schemaVersion":1,"serverPort":9191,"thinking":"off","kvContextProfile":"long","kvSlots":2}')
    [IO.File]::WriteAllBytes((Join-Path $w.install 'api-key.dat'),[byte[]](1,2,3,250,251,252))
    $scratch=Join-Path $temp ('scratch-' + $Name);[void][IO.Directory]::CreateDirectory($scratch)
    $port=Get-FreePort
    $installRoot=$w.install
    $seams.Remove('GetStatus');$seams.Remove('WaitReady');$seams.Remove('StopServer')
    $seams.StartServer={param($r,$a,$f)
        $ctx.starts++
        # The helper gets -NoReadyRecords only when the real child argument list carries it (match's own list is the single source).
        $childArgs=& $module { param($A,$R,$C) Get-FastLlmMatchChildArguments -CliPath $A -InstallRoot $R -ContextSize $C } $a $r 16384
        $noReady=[bool]($childArgs -ccontains '-NoReadyRecords')
        $h=& $module { param($IR,$F,$Port,$Mode,$Helper,$NoReady)
            Initialize-FastLlmProcessHost
            $child=New-Object Bitworks.FastLlm.ProcessHost
            $info=New-Object Diagnostics.ProcessStartInfo
            $info.FileName=(Get-Process -Id $PID).Path
            $helperArgs=@('-NoLogo','-NoProfile','-NonInteractive','-File',$Helper,'-InstallRoot',$IR,'-Port',([string]$Port),'-Mode',$Mode)
            if($NoReady){ $helperArgs+='-NoReadyRecords' }
            $info.Arguments=Join-FastLlmProcessArguments $helperArgs
            $child.Start($info)
            [pscustomobject]@{host=$child;process=$child.Process;outputPath=(Join-Path $F 'server.output.txt')}
        } $r $f $port $Mode $helperPath $noReady
        $ctx.handle=$h;$ctx.childPid=[int]$h.process.Id;$h}.GetNewClosure()
    $seams.WaitReady={param($r,$h,$t,$since,$pre)
        $res=& $module { param($R,$H,$T,$S,$P) Wait-FastLlmMatchReady -InstallRoot $R -Handle $H -TimeoutSeconds $T -Since $S -PreRunId $P } $r $h $t $since $pre
        if($SpillOk -and [string]$res.outcome -ceq 'ready'){ $res.status | Add-Member -NotePropertyName spillCheck -NotePropertyValue ([pscustomobject]@{state='ok'}) -Force }
        $res}.GetNewClosure()
    $savedTemp=@{};foreach($n in @('TMPDIR','TEMP','TMP')){$savedTemp[$n]=[Environment]::GetEnvironmentVariable($n);[Environment]::SetEnvironmentVariable($n,$scratch)}
    $installBefore=Get-Snapshot $installRoot;$scratchBefore=Get-Snapshot $scratch -NamesOnly;$appBefore=Get-Snapshot $w.app
    try { $r=Invoke-Match $w $seams $true '' $catalogPath 90 }
    finally { foreach($n in $savedTemp.Keys){[Environment]::SetEnvironmentVariable($n,$savedTemp[$n])} }
    $installAfter=Get-Snapshot $installRoot;$scratchAfter=Get-Snapshot $scratch -NamesOnly;$appAfter=Get-Snapshot $w.app
    Check ($r.exitCode -eq $ExpectedExit) "end to end $Name`: exit $ExpectedExit (got $($r.exitCode): $($r.line))"
    Check ($ctx.starts -eq 1 -and $null -ne $ctx.handle -and $null -eq (Get-Process -Id $ctx.childPid -ErrorAction SilentlyContinue)) "end to end $Name`: the child process is gone"
    Check (Test-PortClosed $port) "end to end $Name`: the mock server's port is closed (the mock server process is gone)"
    Check (-not [bool](& $module { param($R) (Get-FastLlmStatus -InstallRoot $R).active } $installRoot)) "end to end $Name`: the final status is inactive"
    Check ($installAfter['settings.json'] -ceq $installBefore['settings.json'] -and $installAfter['api-key.dat'] -ceq $installBefore['api-key.dat']) "end to end $Name`: settings.json and api-key.dat are byte-identical (no persistent change)"
    $diff=Get-SnapshotDiff $installBefore $installAfter
    $outside=@($diff.changed | Where-Object { -not (Test-Allowed $_) })
    Check ($outside.Count -eq 0) "end to end $Name`: every changed or new path under the install root is in the allow-list (outside: $($outside -join ', '))"
    Check ($diff.removed.Count -eq 0) "end to end $Name`: no pre-existing file was removed (removed: $($diff.removed -join ', '))"
    $scratchDiff=Get-SnapshotDiff $scratchBefore $scratchAfter
    Check ($scratchDiff.changed.Count -eq 0 -and $scratchDiff.removed.Count -eq 0) "end to end $Name`: nothing appeared in the temp folder (changed: $($scratchDiff.changed -join ', '))"
    Check (Test-Path -LiteralPath (Join-Path $installRoot 'state/status.json')) "end to end $Name`: the supervisor really ran (status.json exists)"
    $leftBehind=@($installAfter.Keys | Where-Object { $_ -match '^state/[^/]*\.last-ready\.json$' -or $_ -ceq 'state/selftest.json' -or $_ -match '^state/device-identity[^/]*\.json$' })
    Check ($leftBehind.Count -eq 0) "end to end $Name`: no last-ready, self-test or device identity record was left behind (found: $($leftBehind -join ', '))"
    $appDiff=Get-SnapshotDiff $appBefore $appAfter
    Check ($appDiff.changed.Count -eq 0 -and $appDiff.removed.Count -eq 0) "end to end $Name`: the app root is unchanged (changed: $($appDiff.changed -join ', '))"
    return $r
}
$r=Invoke-EndToEnd 'success' 'ok' $true 0
Check ($r.line -like 'FastLLM match 43.9 tok/s*') 'end to end success: the line is the canned benchmark line'
$r=Invoke-EndToEnd 'partial-offload' 'partial' $false 3
$e2eStatus=Read-FastLlmJson (Join-Path $temp 'e2e-partial-offload/state/status.json')
Check ([string]$e2eStatus.failureCode -ceq 'gpu-partial-offload') 'end to end partial offload: the real child recorded failureCode gpu-partial-offload in status.json'
$r=Invoke-EndToEnd 'spill-unknown' 'ok' $false 3

# ======================= the CLI action (a real child process, no seams) =======================
$pwshExe=(Get-Process -Id $PID).Path
$cliScript=Join-Path $root 'fast-llm.ps1'
# On Windows PowerShell 5.1 a native child's stderr line redirected with 2>&1 under $ErrorActionPreference='Stop' is a terminating
# NativeCommandError (the usage errors below write to stderr on purpose), so the preference is relaxed for the call only, as in
# preload-tests.ps1. pwsh 7 on the Mac never throws here, so this path is proven only by the Windows PowerShell CI job.
function Invoke-Cli([string[]]$Arguments){
    $previous=$ErrorActionPreference
    $ErrorActionPreference='Continue'
    try {
        $output=(& $pwshExe -NoLogo -NoProfile -NonInteractive -File $cliScript @Arguments 2>&1 | ForEach-Object { if($_ -is [Management.Automation.ErrorRecord]){ $_.ToString() } else { [string]$_ } } | Out-String)
        $code=$global:LASTEXITCODE
    } finally { $ErrorActionPreference=$previous }
    return [pscustomobject]@{exit=$code;out=$output}
}
# fast-llm.ps1 refuses every live action under an elevated Windows token before match runs (exit 1, "must run as a standard user"),
# and the hosted Windows runner is elevated. There the real child is asserted to refuse and to leave everything untouched; the match
# refusals behind that guard are checked in-process (the -OutputPath one above, the unseamed install-first one below), as in
# background-saved-serving-tests.ps1. The usage errors are checked before that guard, so they run the same everywhere. The child
# word-wraps its error text, so whitespace is collapsed before the refusal text is matched.
$cliElevated=$false
if($env:OS -eq 'Windows_NT'){ $cliElevated=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
if($cliElevated){ Write-Host 'INFO: cli child cases: elevated runner: the standard-user refusal is asserted; the match refusals are checked in-process' }
$cli=Invoke-Cli @('match','-InstallRoot',(Join-Path $temp 'cli-usage'),'-ContextSize','8192')
Check ($cli.exit -ne 0 -and $cli.out -match 'no tuning parameters' -and $cli.out -match 'ContextSize') 'cli: match -ContextSize is a usage error naming the parameter'
$cli=Invoke-Cli @('match','-InstallRoot',(Join-Path $temp 'cli-usage'),'-ModelId','x','-Profile','fast','-DryRun')
Check ($cli.exit -ne 0 -and $cli.out -match 'ModelId' -and $cli.out -match 'Profile' -and $cli.out -match 'DryRun') 'cli: match rejects -ModelId, -Profile and -DryRun together, naming each'
Check (-not (Test-Path -LiteralPath (Join-Path $temp 'cli-usage'))) 'cli: a usage error creates nothing'
$cliRoot=Join-Path $temp 'cli-existing'
[void][IO.Directory]::CreateDirectory($cliRoot)
$cliOut=Join-Path $temp 'cli-existing-out.json'
[IO.File]::WriteAllText($cliOut,'untouched')
$beforeOut=(Get-FileHash -LiteralPath $cliOut -Algorithm SHA256).Hash
$cli=Invoke-Cli @('match','-InstallRoot',$cliRoot,'-OutputPath',$cliOut)
if(-not $cliElevated){ Check ($cli.exit -eq 2 -and (Get-FileHash -LiteralPath $cliOut -Algorithm SHA256).Hash -ceq $beforeOut) 'cli: match -OutputPath <existing file> exits 2 and leaves the file untouched' }
else { Check ($cli.exit -eq 1 -and (($cli.out -replace '\s+',' ') -match 'must run as a standard user') -and (Get-FileHash -LiteralPath $cliOut -Algorithm SHA256).Hash -ceq $beforeOut) "cli (elevated runner): match -OutputPath <existing file> is refused by the standard-user guard (exit 1) and the file is untouched (got $($cli.exit): $($cli.out))" }
# End to end with no seams on an empty install root: refused, nothing created, nothing downloaded.
$cliEmpty=Join-Path $temp 'cli-empty'
[void][IO.Directory]::CreateDirectory($cliEmpty)
[IO.File]::WriteAllText((Join-Path $cliEmpty 'settings.json'),'{"schemaVersion":1,"serverPort":9191}')
$cliScratch=Join-Path $temp 'cli-scratch';[void][IO.Directory]::CreateDirectory($cliScratch)
$savedTemp=@{};foreach($n in @('TMPDIR','TEMP','TMP')){$savedTemp[$n]=[Environment]::GetEnvironmentVariable($n);[Environment]::SetEnvironmentVariable($n,$cliScratch)}
$rootBefore=Get-Snapshot $cliEmpty;$scratchBefore=Get-Snapshot $cliScratch -NamesOnly;$cliAppBefore=Get-AppSnapshot $root
try { $cli=Invoke-Cli @('match','-InstallRoot',$cliEmpty) }
finally { foreach($n in $savedTemp.Keys){[Environment]::SetEnvironmentVariable($n,$savedTemp[$n])} }
$rootAfter=Get-Snapshot $cliEmpty;$scratchAfter=Get-Snapshot $cliScratch -NamesOnly;$cliAppAfter=Get-AppSnapshot $root
if(-not $cliElevated){
    Check ($cli.exit -eq 2) "cli: match on an empty install root exits 2 (got $($cli.exit): $($cli.out))"
    if(Test-PortClosed 8080){ Check ($cli.out -match 'install first') 'cli: the refusal says to run install first' }
    else { Write-Host 'SKIP: the pinned port 8080 is in use on this machine, so the refusal is the port refusal' }
}
else { Check ($cli.exit -eq 1 -and (($cli.out -replace '\s+',' ') -match 'must run as a standard user')) "cli (elevated runner): match on an empty install root is refused by the standard-user guard (exit 1) (got $($cli.exit): $($cli.out))" }
Check (-not (Test-Path -LiteralPath (Join-Path $cliEmpty 'match')) -and -not (Test-Path -LiteralPath (Join-Path $cliEmpty 'models')) -and -not (Test-Path -LiteralPath (Join-Path $cliEmpty 'engines'))) 'cli: no match, models or engines folder appeared'
$cliDiff=Get-SnapshotDiff $rootBefore $rootAfter
Check ($cliDiff.changed.Count -eq 0 -and $cliDiff.removed.Count -eq 0 -and $rootAfter['settings.json'] -ceq $rootBefore['settings.json']) 'cli: the install root is byte-identical (settings.json included) after the refusal'
$cliScratchDiff=Get-SnapshotDiff $scratchBefore $scratchAfter
Check ($cliScratchDiff.changed.Count -eq 0 -and $cliScratchDiff.removed.Count -eq 0) 'cli: the temp folder is unchanged'
$cliAppDiff=Get-SnapshotDiff $cliAppBefore $cliAppAfter
Check ($cliAppDiff.changed.Count -eq 0 -and $cliAppDiff.removed.Count -eq 0) "cli: the app root (this checkout, .git aside) is unchanged after the refusal (changed: $($cliAppDiff.changed -join ', '))"
# In-process on a fresh empty install root with no seam but the elevation one (the command-line guard stands in for it): the real
# status, port, process, catalog and engine checks refuse with "install first" (exit 2) and create nothing. It runs on every host,
# so the unseamed refusal is also proven on the elevated Windows runner, where the command-line child stops at the guard.
$inEmpty=Join-Path $temp 'inproc-empty'
[void][IO.Directory]::CreateDirectory($inEmpty)
[IO.File]::WriteAllText((Join-Path $inEmpty 'settings.json'),'{"schemaVersion":1,"serverPort":9191}')
$inBefore=Get-Snapshot $inEmpty
$r=Invoke-Match ([pscustomobject]@{install=$inEmpty;app=$root}) @{IsAdmin={$false}}
$inAfter=Get-Snapshot $inEmpty
Check ($r.exitCode -eq 2) "in-process, no seam but elevation: match on an empty install root exits 2 (got $($r.exitCode): $($r.line))"
if(Test-PortClosed 8080){ Check ($r.line -match 'install first') "in-process, no seam but elevation: the refusal says to run install first (got: $($r.line))" }
else { Write-Host 'SKIP: the pinned port 8080 is in use on this machine, so the in-process refusal is the port refusal' }
Check (-not (Test-Path -LiteralPath (Join-Path $inEmpty 'match')) -and -not (Test-Path -LiteralPath (Join-Path $inEmpty 'models')) -and -not (Test-Path -LiteralPath (Join-Path $inEmpty 'engines'))) 'in-process, no seam but elevation: no match, models or engines folder appeared'
$inDiff=Get-SnapshotDiff $inBefore $inAfter
Check ($inDiff.changed.Count -eq 0 -and $inDiff.removed.Count -eq 0 -and $inAfter['settings.json'] -ceq $inBefore['settings.json']) 'in-process, no seam but elevation: the install root is byte-identical (settings.json included)'

Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
Write-Host "match-tests: $count checks passed"
