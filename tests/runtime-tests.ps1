#requires -Version 5.1
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2
$root=Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'src/FastLlm.psm1') -Force
$module=Get-Module FastLlm
$catalog=Join-Path $root 'config/catalog.json'
$hardware=Read-FastLlmJson (Join-Path $PSScriptRoot 'fixtures/rx-7900-xtx-24gb.json')
$count=0
. (Join-Path $PSScriptRoot 'helpers/module-log-tap.ps1')
function Check([bool]$Condition,[string]$Message) { if (-not $Condition) { throw "FAIL: $Message" }; $script:count++; Write-Host "PASS: $Message" }
function Get-RuntimeTestProcessEvidence([int]$ProcessId,[long]$ExpectedStartUtcTicks=0) {
    $evidence=[ordered]@{pid=$ProcessId; identityState='not-found'; alive=$false; startUtcTicks=$null; matchesExpectedStart=$false; inspectionError=$null}
    if($ProcessId -le 0){return [pscustomobject]$evidence}
    $observed=$null
    try {
        $observed=[Diagnostics.Process]::GetProcessById($ProcessId)
        $evidence.startUtcTicks=[long]$observed.StartTime.ToUniversalTime().Ticks
        $evidence.alive=-not $observed.HasExited
        $evidence.matchesExpectedStart=($ExpectedStartUtcTicks -gt 0 -and $evidence.startUtcTicks -eq $ExpectedStartUtcTicks)
        $evidence.identityState=if(-not $evidence.alive){'exited'}elseif($ExpectedStartUtcTicks -le 0){'alive-unbound'}elseif($evidence.matchesExpectedStart){'alive-same'}else{'alive-different'}
    } catch [ArgumentException] {
        # The process is already gone; keep the recorded identity for comparison.
    } catch {
        $evidence.identityState='inspection-failed'
        $evidence.inspectionError=$_.Exception.GetType().Name
    } finally {
        if($observed){$observed.Dispose()}
    }
    return [pscustomobject]$evidence
}
function Throws([scriptblock]$Action,[string]$Pattern) {
    $caught=$false;$observed='no exception'
    try { & $Action | Out-Null } catch {
        $caught=[bool]([string]$_.Exception.Message -match $Pattern)
        $observed=[regex]::Replace([string]$_.Exception.Message,'[\x00-\x1f\x7f]',' ')
        if($observed.Length -gt 240){$observed=$observed.Substring(0,240)}
    }
    if(-not $caught){throw "FAIL: rejects $Pattern (observed: $observed)"}
    Check $true "rejects $Pattern"
}
$explicit=Get-FastLlmPlan -Hardware $hardware -CatalogPath $catalog -ModelId 'qwen3.8-27b-ud-iq4-xs-4af51b35' -ContextSize 8192
Check ($explicit.model.id -eq 'qwen3.8-27b-ud-iq4-xs-4af51b35' -and $explicit.model.contextSize -eq 8192) 'explicit artifact/context survive resolution'
Check ($explicit.model.requiredFreeVramMiB -eq 17896) 'reduced context does not invent a lower fit threshold'
Throws { Get-FastLlmPlan -Hardware $hardware -CatalogPath $catalog -ModelId 'does-not-exist' } 'Unknown model'
Throws { Get-FastLlmPlan -Hardware $hardware -CatalogPath $catalog -ContextSize 256 } 'at least 512'
Throws { Get-FastLlmPlan -Hardware $hardware -CatalogPath $catalog -ModelId 'qwen3.8-27b-q8-0' } 'No other model'
Throws { Get-FastLlmPlan -Hardware $hardware -CatalogPath $catalog -ModelId 'qwen3.8-27b-ud-iq4-xs-4af51b35' -ContextSize 32768 } 'context exceeds'
Throws { Get-FastLlmPlan -Hardware $hardware -CatalogPath $catalog -ModelId 'qwen3.8-27b-ud-iq3-xxs' } 'experimental'
$before=Get-FastLlmPlan -Hardware $hardware -CatalogPath $catalog
$hardware.adapters[0].freeVramMiB-=100
$after=Get-FastLlmPlan -Hardware $hardware -CatalogPath $catalog
Check ($before.hardwareFingerprint -eq $after.hardwareFingerprint) 'free-memory fluctuation does not invalidate inventory identity'
Check ($before.capacity.largestFreeVramMiB -ne $after.capacity.largestFreeVramMiB) 'live budget is still refreshed'
$hardware.adapters[0].driverVersion='changed'
Check ((Get-FastLlmPlan -Hardware $hardware -CatalogPath $catalog).hardwareFingerprint -ne $after.hardwareFingerprint) 'driver changes invalidate the inventory key'
Throws { ConvertFrom-FastLlmPlacementLog -Text 'load_tensors: offloaded 40/41 layers to GPU' -Devices Vulkan0 } 'not report all'
Throws { ConvertFrom-FastLlmPlacementLog -Text "load_tensors: offloaded 41/41 layers to GPU`nload_tensors: Vulkan1 model buffer size = 100.00 MiB" -Devices Vulkan0 } 'do not match'
Throws { ConvertFrom-FastLlmPlacementLog -Text 'server ready' -Devices Vulkan0 } 'Missing'
Throws { ConvertFrom-FastLlmPlacementLog -Text "load_tensors: offloaded 41/41 layers to GPU`nload_tensors: Vulkan0 model buffer size = 0.00 MiB" -Devices Vulkan0 } 'positive'
Throws { ConvertFrom-FastLlmPlacementLog -Text "load_tensors: offloaded 41/41 layers to GPU`nload_tensors: offloaded 41/41 layers to GPU`nload_tensors: Vulkan0 model buffer size = 1200.00 MiB" -Devices Vulkan0 } 'ambiguous'
Throws { ConvertFrom-FastLlmPlacementLog -Text "load_tensors: offloaded 41/41 layers to GPU`nload_tensors: Vulkan0 model buffer size = 1200.00 MiB`nload_tensors: Vulkan0 model buffer size = 1300.00 MiB" -Devices Vulkan0 } 'Duplicate GPU model-buffer'
$modelPlacement=ConvertFrom-FastLlmPlacementLog -Text "load_tensors: offloaded 41/41 layers to GPU`nload_tensors: Vulkan0 model buffer size = 1200.00 MiB" -Devices Vulkan0
Check ($modelPlacement.modelBufferMiB.Count -eq 1 -and $modelPlacement.modelBufferMiB[0].device -eq 'Vulkan0' -and $modelPlacement.modelBufferMiB[0].sizeMiB -eq 1200) 'unique selected model-buffer size is retained as reported MiB'
$listText=(1..20 | ForEach-Object { "device-info Vulkan$_ $(1000+$_) $(500+$_) GPU number $_" }) -join "`n"
$useText=(1..20 | ForEach-Object { "using-device Vulkan$_ 0000:0$($_ % 8):00.0 $(400+$_) Adapter $_" }) -join "`n"
$entries=& $module {param($I,$U) ConvertFrom-FastLlmServerDeviceListEntries -DeviceInfoText $I -UsingDeviceText $U} $listText $useText
Check ($entries.deviceInfo.Count -eq 16 -and $entries.usingDevice.Count -eq 16) 'persisted server device-list entries are capped at 16 each'
Check ($entries.deviceInfo[0].name -ceq 'Vulkan1' -and $entries.deviceInfo[0].totalMiB -eq 1001 -and $entries.deviceInfo[0].freeMiB -eq 501 -and $entries.deviceInfo[0].description -ceq 'GPU number 1') 'device_info entries round-trip as fields'
Check ($entries.usingDevice[1].name -ceq 'Vulkan2' -and $entries.usingDevice[1].id -ceq '0000:02:00.0' -and $entries.usingDevice[1].freeMiB -eq 402 -and $entries.usingDevice[1].description -ceq 'Adapter 2') 'using-device entries round-trip as fields'
$unknownId=& $module {ConvertFrom-FastLlmServerDeviceListEntries -DeviceInfoText '' -UsingDeviceText "using-device Vulkan0 unknown 18000 AMD Radeon RX 7900 XT`n"}
Check ($unknownId.usingDevice.Count -eq 1 -and $unknownId.usingDevice[0].id -ceq 'unknown' -and $unknownId.deviceInfo.Count -eq 0) 'unknown device id and empty device_info text are kept as fields'
$odd=& $module {param($T) ConvertFrom-FastLlmServerDeviceListEntries -DeviceInfoText $T -UsingDeviceText ''} ("device-info Vulkan0 100 50 Odd " + [string][char]0x2122 + [string][char]7 + (' x' * 100))
Check ($odd.deviceInfo.Count -eq 1 -and $odd.deviceInfo[0].description -cmatch '^[\x20-\x7e]{1,128}$' -and $odd.deviceInfo[0].description.StartsWith('Odd ??')) 'persisted description stays printable ASCII and bounded'
$diag=& $module {param($T) ConvertFrom-FastLlmStartupDiagnostics -Text $T} "kv Vulkan0 256.00`ncompute Vulkan0 64.00`nflash-mode auto`nflash-resolved enabled"
Check ($diag.status -eq 'captured' -and $diag.kvBuffers[0].sizeMiB -eq 256 -and $diag.computeBuffers[0].sizeMiB -eq 64 -and $diag.reportedFlashAttentionMode -eq 'auto' -and $diag.reportedFlashAttentionResolved -eq $true -and -not $diag.physicalResidencyVerified) 'startup diagnostics retain only numeric buffers and explicit flash resolution'
Check ((& $module {ConvertFrom-FastLlmStartupDiagnostics -Text ''}).status -eq 'missing' -and (& $module {ConvertFrom-FastLlmStartupDiagnostics -Text 'kv Vulkan0 256.00' -Overflow $true}).status -eq 'overflow') 'missing and overflow diagnostics never become positive evidence'
Check ((& $module {ConvertFrom-FastLlmStartupDiagnostics -Text "kv Vulkan0 256.00`nkv Vulkan0 257.00"}).status -eq 'duplicate' -and (& $module {ConvertFrom-FastLlmStartupDiagnostics -Text 'kv Vulkan0 -4.00'}).status -eq 'invalid') 'duplicate and malformed startup diagnostics are rejected'
$invalidAfterGood=& $module {ConvertFrom-FastLlmStartupDiagnostics -Text "kv Vulkan0 256.00`ncompute Vulkan0 -4.00"}
Check ($invalidAfterGood.status -eq 'invalid' -and $invalidAfterGood.kvBuffers.Count -eq 0) 'invalid diagnostics do not leak earlier seemingly valid values'
$duplicateAfterGood=& $module {ConvertFrom-FastLlmStartupDiagnostics -Text "kv Vulkan0 256.00`nkv Vulkan0 257.00"}
Check ($duplicateAfterGood.status -eq 'duplicate' -and $duplicateAfterGood.kvBuffers.Count -eq 0) 'duplicate diagnostics do not publish a first-wins value'
$hugeNumeric='9'*512
$oversizedDiagnostic=& $module {param($N) ConvertFrom-FastLlmStartupDiagnostics -Text "kv Vulkan0 $N"} $hugeNumeric
Check ($oversizedDiagnostic.status -eq 'invalid' -and $oversizedDiagnostic.kvBuffers.Count -eq 0) 'oversized numeric diagnostics cannot throw or fail serving'
$contradictoryDiagnostic=& $module {ConvertFrom-FastLlmStartupDiagnostics -Text "kv Vulkan0 256.00`ncompute Vulkan0 64.00`nflash-mode disabled`nflash-resolved enabled"}
Check ($contradictoryDiagnostic.status -eq 'invalid' -and $contradictoryDiagnostic.kvBuffers.Count -eq 0 -and $null -eq $contradictoryDiagnostic.reportedFlashAttentionMode) 'contradictory explicit flash mode and resolution publish no evidence'
Check ($diag.allocationCoverage -match 'recurrent/state' -and -not $diag.physicalResidencyVerified) 'startup buffer observations cannot claim complete hybrid-model allocation coverage'
$runtimeSource=Get-Content -LiteralPath (Join-Path $root 'src/FastLlm.Runtime.ps1') -Raw
Check ($runtimeSource -match "(?s)\`$state\.phase='checking';\s*\`$state\.updatedAt=.*?Write-FastLlmState" -and $runtimeSource -match "(?s)\`$state\.phase='ready';\s*\`$state\.updatedAt=.*?Write-FastLlmState") 'checking and ready publishes refresh status timestamps'
Check ($runtimeSource -match "(?s)\`$hostProcess\.Start\(\`$info\).*?\`$state\.processIdentity\s*=.*?pid=\[int\]\`$hostProcess\.Process\.Id.*?startUtcTicks=\[long\]\`$hostProcess\.Process\.StartTime\.ToUniversalTime\(\)\.Ticks.*?Write-FastLlmState") 'supervisor publishes actual child PID and UTC start ticks immediately after spawn'
& $module { Initialize-FastLlmProcessHost }
Add-Type -Path (Join-Path $PSScriptRoot 'helpers/MockServer.cs')
Check ([FastLlmTests.MockServer]::IsSynchronousChatRequest('{"stream":false,"model":"test"}') -and
    [FastLlmTests.MockServer]::IsSynchronousChatRequest('{"model":"test", "stream" :  false }') -and
    [FastLlmTests.MockServer]::IsSynchronousChatRequest((@{model='test';stream=$false}|ConvertTo-Json -Compress)) -and
    -not [FastLlmTests.MockServer]::IsSynchronousChatRequest('{"stream":true}') -and
    -not [FastLlmTests.MockServer]::IsSynchronousChatRequest('{"stream":"false"}')) 'mock detects the synchronous JSON boolean across PowerShell whitespace'
Throws { [Bitworks.FastLlm.LoopbackHttp]::Request('http://localhost:1234', $null, 100, 100) } 'loopback'
Throws { [Bitworks.FastLlm.LoopbackHttp]::Request('https://example.com', $null, 100, 100) } 'loopback'

$temp=Join-Path ([IO.Path]::GetTempPath()) ('fast-llm-runtime-'+[Guid]::NewGuid().ToString('N'))
$lock=$null
$suitePassed=$false
try {
    $lock=Enter-FastLlmOperation $temp
    Throws { Enter-FastLlmOperation $temp } 'Another FastLLM'
    Write-FastLlmState -InstallRoot $temp -State @{runId=('a'*32);phase='ready'}
    Check ((Get-FastLlmStatus $temp).active) 'status observes the live lock'
    Request-FastLlmStop $temp
    Request-FastLlmStop $temp
    Check (Test-Path (Join-Path $temp ('state/stop-'+('a'*32)))) 'stop uses a run-scoped request, not PID termination'
    $lock.Dispose();$lock=$null
    Check ((Get-FastLlmStatus $temp).phase -eq 'interrupted') 'stale ready state is not reported as running'
    Throws { Request-FastLlmStop $temp } 'no supervised'
    $lock=Enter-FastLlmOperation $temp
    Write-FastLlmState -InstallRoot $temp -State @{runId=('b'*32);phase='preparing'}
    Throws { Request-FastLlmStop $temp } 'no supervised'
    $lock.Dispose();$lock=$null
    Check ((Get-FastLlmStatus $temp).phase -eq 'interrupted') 'interrupted preparation cannot look active'

    # Synthetic recovery records only test policy. The placeholder is not a runnable model.
    $recoveryRoot=Join-Path $temp 'recovery'
    $cached=Get-FastLlmPlan -Hardware $hardware -CatalogPath $catalog -InstallRoot $recoveryRoot -ModelId 'qwen3.5-9b-q4-k-m'
    New-Item -ItemType Directory -Path (Split-Path $cached.modelPath -Parent) -Force | Out-Null
    Set-Content -LiteralPath $cached.modelPath -Value 'not a model'
    & $module {param($M,$R) Write-FastLlmModelConsentReceipt -Model $M -InstallRoot $R -AcceptanceMode explicit-switch} $cached.model $recoveryRoot
    $record=@{kind='api-smoke-only';hardwareFingerprint=$cached.hardwareFingerprint;modelId=$cached.model.id;modelSha256=$cached.model.sha256;catalogSha256=(Get-FileHash $catalog -Algorithm SHA256).Hash.ToLowerInvariant()}
    $recordName=$cached.hardwareFingerprint+'.last-ready.json'
    Write-FastLlmState $recoveryRoot $record $recordName
    $options=@{Hardware=$hardware;CatalogPath=$catalog;InstallRoot=$recoveryRoot;Profile='balanced';FailedModelId='qwen3.8-27b-ud-q4-k-m-4af51b35'}
    $recovered=Get-FastLlmRecoveryPlan @options
    Check ($recovered.model.id -eq $cached.model.id) 'recovery chooses only the previous cached consented artifact'
    Check ($recovered.recipe.origin -ceq 'estimated' -and $recovered.recipe.label -ceq 'Estimated for your card' -and $recovered.recovered) 'a recovered plan is labelled estimated, never Chosen by you'
    Check (-not (Test-FastLlmFileHash -Path $recovered.modelPath -Sha256 $recovered.model.sha256)) 'recovery eligibility is not an integrity bypass; startup must still hash'
    Check ($null -eq (Get-FastLlmRecoveryPlan @options -RequestedModelId 'qwen3.8-27b-ud-q4-k-m-4af51b35')) 'explicit selection never falls back'
    $options.FailedModelId=$cached.model.id
    Check ($null -eq (Get-FastLlmRecoveryPlan @options)) 'recovery never loops onto the failing artifact'
    $options.FailedModelId='qwen3.8-27b-ud-q4-k-m-4af51b35'
    $record.catalogSha256='0'*64;Write-FastLlmState $recoveryRoot $record $recordName
    Check ($null -eq (Get-FastLlmRecoveryPlan @options)) 'catalog changes invalidate recovery history'
    $record.catalogSha256=(Get-FileHash $catalog -Algorithm SHA256).Hash.ToLowerInvariant()
    $record.modelSha256='0'*64;Write-FastLlmState $recoveryRoot $record $recordName
    Check ($null -eq (Get-FastLlmRecoveryPlan @options)) 'artifact digest changes invalidate recovery history'
    $record.modelSha256=$cached.model.sha256;Write-FastLlmState $recoveryRoot $record $recordName
    $hardware.adapters[0].driverVersion='newer'
    Check ($null -eq (Get-FastLlmRecoveryPlan @options)) 'changed driver/inventory cannot reuse recovery history'
    $hardware.adapters[0].driverVersion='changed'
    $consentPath=& $module {param($M,$R) Get-FastLlmModelConsentPath $M $R} $cached.model $recoveryRoot
    Remove-Item -LiteralPath $consentPath
    Check ($null -eq (Get-FastLlmRecoveryPlan @options)) 'missing consent cannot be inferred from recovery history'
    & $module {param($M,$R) Write-FastLlmModelConsentReceipt -Model $M -InstallRoot $R -AcceptanceMode explicit-switch} $cached.model $recoveryRoot
    Remove-Item -LiteralPath $cached.modelPath
    Check ($null -eq (Get-FastLlmRecoveryPlan @options)) 'recovery never downloads a missing artifact'

    $noOffloadFailure=$null
    try { & $module { ConvertFrom-FastLlmPlacementLog -Text 'load_tensors: Vulkan0 model buffer size = 100.00 MiB' -Devices @('Vulkan0') } | Out-Null } catch { $noOffloadFailure=$_.Exception }
    Check ($null -ne $noOffloadFailure -and $noOffloadFailure.Message -ceq 'Missing or ambiguous layer-offload evidence.' -and [string]$noOffloadFailure.Data['FastLlmFailureCode'] -ceq 'gpu-offload-evidence-missing') 'a log with no layer-offload line is typed gpu-offload-evidence-missing (message unchanged)'
    $partialLogFailure=$null
    try { & $module { ConvertFrom-FastLlmPlacementLog -Text "load_tensors: offloaded 30/33 layers to GPU`n" -Devices @('Vulkan0') } | Out-Null } catch { $partialLogFailure=$_.Exception }
    Check ($null -ne $partialLogFailure -and $partialLogFailure.Message -ceq 'The engine did not report all model layers on GPU.' -and [string]$partialLogFailure.Data['FastLlmFailureCode'] -ceq 'gpu-partial-offload') 'a log with 30/33 layers on GPU is typed gpu-partial-offload (message unchanged)'

    # Regression: a full-offload log still returns exactly the object origin/main's function returned (property names and order, values).
    $fullLog="load_tensors: offloaded 41/41 layers to GPU`nload_tensors:      Vulkan0 model buffer size =  1234.50 MiB`n"
    $fullPlacement=& $module { param($T) ConvertFrom-FastLlmPlacementLog -Text $T -Devices @('Vulkan0') } $fullLog
    Check ((@($fullPlacement.PSObject.Properties.Name) -join ',') -ceq 'reportedLayers,totalLayers,devices,modelBufferMiB,reportedAllLayers,physicalResidencyVerified') 'full offload: the placement object keeps exactly the same property names in the same order'
    Check ($fullPlacement.reportedLayers -eq 41 -and $fullPlacement.totalLayers -eq 41 -and @($fullPlacement.devices).Count -eq 1 -and $fullPlacement.devices[0] -ceq 'Vulkan0' -and @($fullPlacement.modelBufferMiB).Count -eq 1 -and $fullPlacement.modelBufferMiB[0].device -ceq 'Vulkan0' -and $fullPlacement.modelBufferMiB[0].sizeMiB -eq 1234.5 -and $fullPlacement.reportedAllLayers -eq $true -and $fullPlacement.physicalResidencyVerified -eq $false) 'full offload: the placement values are unchanged'
    Check ((@($fullPlacement.modelBufferMiB[0].PSObject.Properties.Name) -join ',') -ceq 'device,sizeMiB') 'full offload: the model-buffer entries keep their property names and order'
    foreach ($mode in @('partial','context','unstable','chat','sse','exit','timeout','duplicate','flood','diagduplicate','diagflood','ok')) {
        $listener=New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback,0)
        $listener.Start();$port=$listener.LocalEndpoint.Port;$listener.Stop()
        $runRoot=Join-Path $temp $mode
        $lock=Enter-FastLlmOperation $runRoot
        $diagnosticPath=Join-Path $runRoot 'mock-startup-diagnostic.txt'
        $plan=[pscustomobject]@{
            enginePath=(Get-Process -Id $PID).Path
            serverArguments=@('-NoLogo','-NoProfile','-File',(Join-Path $PSScriptRoot 'helpers/mock-server.ps1'),'-Port',"$port",'-Mode',$mode,'-DiagnosticPath',$diagnosticPath)
            endpoint="http://127.0.0.1:$port/v1"; selectedAdapters=@([pscustomobject]@{device='Vulkan0'})
            hardwareFingerprint='synthetic';engineVersion='test';model=[pscustomobject]@{id='test-model';contextSize=1024;sha256=('0'*64)}
        }
        if ($mode -in @('ok','flood','diagduplicate','diagflood')) {
            $plan | Add-Member -NotePropertyMembers @{catalogVersion='test';backend='Vulkan';splitMode='none';tensorSplit=$null;modelPath='test-model';requestedServerPort=[int]$port}
            $plan.model | Add-Member -NotePropertyMembers @{parallel=1;cacheTypeK='f16';cacheTypeV='f16'}
            $plan.serverArguments+=@('-Model','test-model')
            $savedEnvironment=@{}
            foreach($name in @('LLAMA_ARG_MODEL','GGML_TEST_OVERRIDE','VK_TEST_OVERRIDE','HIP_TEST_OVERRIDE','SMITHY_TEST_OVERRIDE','AIP_TEST_OVERRIDE','FASTLLM_TEST_EXPECT_ISOLATION')){
                $savedEnvironment[$name]=[Environment]::GetEnvironmentVariable($name)
                [Environment]::SetEnvironmentVariable($name,$(if($name -eq 'FASTLLM_TEST_EXPECT_ISOLATION'){'1'}else{'hostile-test-override'}))
            }
            # Stop from an independent client once the supervisor declares readiness.
            $stopper=New-Object Diagnostics.Process
            $stopper.StartInfo.FileName=(Get-Process -Id $PID).Path
            $stopCode="Import-Module '$($root.Replace("'","''"))/src/FastLlm.psm1'; for (`$i=0; `$i -lt 600; `$i++) { try { `$s=Get-FastLlmStatus '$($runRoot.Replace("'","''"))'; if (`$s.phase -eq 'ready') { if (-not `$s.processIdentity -or `$s.processIdentity.pid -le 0 -or `$s.processIdentity.startUtcTicks -le 0) { exit 2 }; `$child=[Diagnostics.Process]::GetProcessById([int]`$s.processIdentity.pid); try { if (`$child.StartTime.ToUniversalTime().Ticks -ne [long]`$s.processIdentity.startUtcTicks) { exit 3 } } finally { `$child.Dispose() }; Request-FastLlmStop '$($runRoot.Replace("'","''"))'; exit 0 } } catch {}; Start-Sleep -Milliseconds 200 }; exit 1"
            $stopper.StartInfo.Arguments='-NoLogo -NoProfile -OutputFormat Text -EncodedCommand '+[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($stopCode))
            $stopper.StartInfo.UseShellExecute=$false
            $stopper.Start()|Out-Null
            try {
                $result=& $module { param($P,$R,$C) Invoke-FastLlmSupervisedServer -Plan $P -InstallRoot $R -LoadTimeoutSeconds 90 -CatalogPath $C } $plan $runRoot $catalog
                Check ($result -eq 0) 'healthy supervised API reaches readiness then obeys stop'
                Check ($result -eq 0) 'native mock child observes empty config roots and stripped inherited overrides'
                Check ($stopper.WaitForExit(60000) -and $stopper.ExitCode -eq 0) 'independent stop client observed readiness'
                $status=Get-FastLlmStatus $runRoot
                Check ($status.canary.streaming -and $status.placement.reportedAllLayers) 'readiness evidence is retained without generated text'
                Check (-not $status.canary.semanticCorrectnessQualified -and -not $status.performanceQualified) 'synthetic smoke tests cannot certify physical correctness or speed'
                Check ($status.recipe.requestedArguments -contains '<verified-model>') 'runtime recipe redacts the verified model path'
                Check ($status.recipe.catalogSha256 -eq (Get-FileHash $catalog -Algorithm SHA256).Hash.ToLowerInvariant()) 'runtime recipe identifies the actual supplied catalog'
                Check ($status.processIdentity.pid -gt 0 -and $status.processIdentity.startUtcTicks -gt 0 -and $status.processIdentity.pid -ne $PID) 'run status retains the actual child identity without using it as a stop target'
                $expectedDiagnosticStatus=switch($mode){diagduplicate{'duplicate'};diagflood{'overflow'};default{'captured'}}
                Check ($status.startupDiagnostics.status -eq $expectedDiagnosticStatus -and -not $status.startupDiagnostics.physicalResidencyVerified) 'bounded startup-only diagnostic state persists without claiming residency'
                Check ($status.selectedDeviceCapture.likeLines -ge 0 -and $status.selectedDeviceCapture.malformedLines -ge 0 -and $status.selectedDeviceCapture.overflow -is [bool] -and $status.selectedDeviceCapture.diagnostics -notmatch 'Radeon|canary|private') 'bounded same-child selection counts persist without device descriptions or canary text'
                Check ($status.serverDeviceListCapture.deviceInfoLikeLines -ge 0 -and $status.serverDeviceListCapture.deviceInfoMalformedLines -ge 0 -and $status.serverDeviceListCapture.deviceInfoOverflow -is [bool] -and $status.serverDeviceListCapture.usingDeviceLikeLines -ge 0 -and $status.serverDeviceListCapture.usingDeviceMalformedLines -ge 0 -and $status.serverDeviceListCapture.usingDeviceOverflow -is [bool] -and $status.serverDeviceListCapture.diagnostics -match '^deviceInfo\(like=\d+' -and $status.serverDeviceListCapture.diagnostics -notmatch 'Radeon|canary|private') 'the server device-list capture is frozen before the canary and records counts and reason-only diagnostics'
                Check (@($status.serverDeviceListCapture.deviceInfo).Count -eq 1 -and $status.serverDeviceListCapture.deviceInfo[0].name -ceq 'Vulkan0' -and $status.serverDeviceListCapture.deviceInfo[0].totalMiB -eq 24560 -and $status.serverDeviceListCapture.deviceInfo[0].freeMiB -eq 20304 -and $status.serverDeviceListCapture.deviceInfo[0].description -ceq 'AMD Radeon RX 7900 XTX' -and @($status.serverDeviceListCapture.usingDevice).Count -le 2 -and ($mode -ne 'ok' -or (@($status.serverDeviceListCapture.usingDevice).Count -eq 1 -and $status.serverDeviceListCapture.usingDevice[0].name -ceq 'Vulkan0' -and $status.serverDeviceListCapture.usingDevice[0].id -ceq '0000:03:00.0' -and $status.serverDeviceListCapture.usingDevice[0].freeMiB -eq 20000 -and $status.serverDeviceListCapture.usingDevice[0].description -ceq 'AMD Radeon RX 7900 XTX'))) 'the parsed server device-list entries persist in status.json as fields only'
                if($mode -eq 'diagflood'){
                    Check (-not $status.selectedDeviceIdentity.identityVerified -and $status.selectedDeviceIdentity.failureReason -eq 'missing-or-extra-selected-device') 'missing selected-device log remains explicitly unverified without blocking Ready'
                }elseif($mode -eq 'diagduplicate'){
                    # The extra line is well formed but reports an unknown device id: it is its own reason, never verified and never mapped to an adapter.
                    Check (-not $status.selectedDeviceIdentity.identityVerified -and $status.selectedDeviceIdentity.failureReason -eq 'engine-reported-unknown-device-id') 'an engine-reported unknown device id remains explicitly unverified without blocking Ready'
                }else{
                    Check ($status.selectedDeviceIdentity.identityVerified -and $status.selectedDeviceIdentity.selectedDevices.Count -eq 1 -and $status.selectedDeviceIdentity.selectedDevices[0].pciBdf -eq '0000:03:00.0') 'same-child selected-device evidence persists for expected adapter'
                }
                Check (-not $status.selectedDeviceIdentity.physicalIdentityVerified -and -not $status.selectedDeviceIdentity.physicalResidencyVerified -and -not $status.selectedDeviceIdentity.operationPlacementVerified) 'same-child selection is not promoted to physical identity, residency, or operation evidence'
                if($mode -eq 'ok'){
                    # start-on-custom-port-ready: the plan asks for a non-default port; the health poll, API canary and self-test all used it (the mock listens on that port only).
                    Check ($port -ne 8080 -and [int]$plan.requestedServerPort -eq $port -and $plan.endpoint -ceq "http://127.0.0.1:$port/v1" -and $result -eq 0 -and $status.canary.streaming) 'start-on-custom-port-ready: a plan on a non-default port reaches ready, with the canary on that port'
                    Check ($status.startupDiagnostics.computeBuffers[0].sizeMiB -eq 64 -and $status.startupDiagnostics.requestedFlashAttention -eq 'auto') 'canary-time log lookalike is excluded and requested versus reported flash mode is explicit'
                    Check ((Get-Content -LiteralPath (Join-Path $runRoot 'state/status.json') -Raw) -notmatch 'private/untrusted-text|999\.00|canary-time text|0000:04:00\.0') 'untrusted startup text and canary-time lookalikes never enter persisted state'
                }
                Check ($status.placement.modelBufferMiB[0].sizeMiB -eq 1200) 'lifecycle retains the selected GPU model-buffer MiB'
                $history=Read-FastLlmJson (Join-Path $runRoot 'state/synthetic.last-ready.json')
                Check ($history.kind -eq 'api-smoke-only' -and $history.modelSha256 -eq $plan.model.sha256) 'recovery history is recorded only as exact-artifact API smoke evidence'
                if ($plan.PSObject.Properties['profile'] -and $plan.profile) { Check ($history.profile -ceq [string]$plan.profile) 'the Ready record also carries the profile (start at sign-in reads it)' }
            } catch {
                $marker='not-written'
                if (Test-Path -LiteralPath $diagnosticPath) {
                    try { $marker=[string](Get-Content -LiteralPath $diagnosticPath -Raw -ErrorAction Stop) } catch { $marker='unreadable' }
                }
                Write-Host ('Unexpected mock child state for ' + $mode + ': ' + $marker.Substring(0,[Math]::Min(500,$marker.Length)))
                throw
            } finally {
                foreach($name in $savedEnvironment.Keys){[Environment]::SetEnvironmentVariable($name,$savedEnvironment[$name])}
                if (-not $stopper.HasExited) { $stopper.Kill() };$stopper.Dispose()
            }
        } else {
            $pattern=switch($mode){partial{'not report all'};context{'Effective context'};unstable{'not repeatable'};chat{'no text'};sse{'completion marker'};exit{'before readiness'};timeout{'deadline'};duplicate{'ambiguous'}}
            Throws { & $module { param($P,$R,$T) Invoke-FastLlmSupervisedServer -Plan $P -InstallRoot $R -LoadTimeoutSeconds $T } $plan $runRoot $(if($mode -eq 'timeout'){2}else{90}) } $pattern
            Check ((Get-FastLlmStatus $runRoot).phase -eq 'failed') "$mode failure recorded"
            if($mode -eq 'partial'){
                $partialFailure=$null
                $partialRoot=Join-Path $temp 'partial-typed'
                $partialLock=Enter-FastLlmOperation $partialRoot
                try { & $module { param($P,$R,$T) Invoke-FastLlmSupervisedServer -Plan $P -InstallRoot $R -LoadTimeoutSeconds $T } $plan $partialRoot 90 | Out-Null } catch { $partialFailure=$_.Exception } finally { $partialLock.Dispose() }
                Check ($null -ne $partialFailure -and [string]$partialFailure.Data['FastLlmFailureCode'] -ceq 'gpu-partial-offload') 'a reduced-layer fit (partial offload) fails the supervised start with the typed gpu-partial-offload code'
            }
        }
        $probe=New-Object Net.Sockets.TcpClient
        try {
            $probe.Connect('127.0.0.1',$port)
            # This is failure-only evidence, not a grace period or a replacement
            # for the immediate strict listener assertion above.
            $diagnosticPath=Join-Path $runRoot 'post-stop-listener-diagnostic.json'
            try {
                $finalStatus=Get-FastLlmStatus $runRoot
                $recordedPid=0
                $recordedTicks=0L
                if($finalStatus.processIdentity){
                    $recordedPid=[int]$finalStatus.processIdentity.pid
                    $recordedTicks=[long]$finalStatus.processIdentity.startUtcTicks
                }
                $listenerOwners=@()
                $listenerQueryError=$null
                if($env:OS -eq 'Windows_NT'){
                    try {
                        if(-not ('Bitworks.FastLlm.WindowsGpuTelemetry' -as [type])){
                            Add-Type -Path (Join-Path $root 'src/WindowsGpuTelemetry.cs') -ErrorAction Stop
                        }
                        $listenerOwners=@([Bitworks.FastLlm.WindowsGpuTelemetry]::GetLoopbackListenerOwners($port) |
                            Select-Object -First 8 |
                            ForEach-Object { Get-RuntimeTestProcessEvidence -ProcessId ([int]$_) })
                    } catch {$listenerQueryError=$_.Exception.GetType().Name}
                }else{$listenerQueryError='not-windows'}
                $diagnostic=[ordered]@{
                    kind='runtime-post-stop-listener-diagnostic';mode=$mode;port=[int]$port
                    observedAtUtc=(Get-Date).ToUniversalTime().ToString('o')
                    finalPhase=[string]$finalStatus.phase
                    supervisedProcess=(Get-RuntimeTestProcessEvidence -ProcessId $recordedPid -ExpectedStartUtcTicks $recordedTicks)
                    recordedStartUtcTicks=$recordedTicks
                    listenerOwners=@($listenerOwners);listenerQueryError=$listenerQueryError
                }
                $diagnosticJson=$diagnostic|ConvertTo-Json -Depth 5 -Compress
                Write-Warning "Unexpected listener evidence: $diagnosticJson"
                [IO.File]::WriteAllText($diagnosticPath,$diagnosticJson,[Text.Encoding]::UTF8)
                Write-Warning "Unexpected listener diagnostic retained: $diagnosticPath"
            } catch {
                Write-Warning ('Unexpected listener diagnostic could not be completed: '+$_.Exception.GetType().Name)
            }
            throw 'Leaked child server remains listening.'
        } catch [Net.Sockets.SocketException] { Check $true "$mode child was terminated" } finally { $probe.Dispose() }
        $lock.Dispose();$lock=$null
    }

    # Per-slot runtime check: the API check takes the expected slot count and the per-slot context from the plan's serving profile. A plan without
    # a serving profile is checked exactly as before (one slot, the plan context), and its status and run log carry no new field.
    function Invoke-SlotCheckRun([string]$Label,[string]$MockMode,[int]$Total,$ServingProfile,[bool]$ExpectReady) {
        $slotListener=New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback,0)
        $slotListener.Start();$slotPort=$slotListener.LocalEndpoint.Port;$slotListener.Stop()
        $slotRoot=Join-Path $temp ('slot-check-'+$Label)
        $slotLock=Enter-FastLlmOperation $slotRoot
        $slotPlan=[pscustomobject]@{
            enginePath=(Get-Process -Id $PID).Path
            serverArguments=@('-NoLogo','-NoProfile','-File',(Join-Path $PSScriptRoot 'helpers/mock-server.ps1'),'-Port',"$slotPort",'-Mode',$MockMode,'-Model','test-model','-Context',"$Total")
            endpoint="http://127.0.0.1:$slotPort/v1"; selectedAdapters=@([pscustomobject]@{device='Vulkan0'})
            hardwareFingerprint='synthetic';engineVersion='test';model=[pscustomobject]@{id='test-model';contextSize=$Total;sha256=('0'*64);parallel=1;cacheTypeK='f16';cacheTypeV='f16'}
            catalogVersion='test';backend='Vulkan';splitMode='none';tensorSplit=$null;modelPath='test-model'
        }
        if($null -ne $ServingProfile){
            $slotPlan | Add-Member -NotePropertyName servingProfile -NotePropertyValue $ServingProfile
            $slotPlan.model.parallel=[int]$ServingProfile.slots
        }
        $slotStopper=$null
        if($ExpectReady){
            $slotStopper=New-Object Diagnostics.Process
            $slotStopper.StartInfo.FileName=(Get-Process -Id $PID).Path
            $slotStopCode="Import-Module '$($root.Replace("'","''"))/src/FastLlm.psm1'; for (`$i=0; `$i -lt 600; `$i++) { try { `$s=Get-FastLlmStatus '$($slotRoot.Replace("'","''"))'; if (`$s.phase -eq 'ready') { Request-FastLlmStop '$($slotRoot.Replace("'","''"))'; exit 0 } } catch {}; Start-Sleep -Milliseconds 200 }; exit 1"
            $slotStopper.StartInfo.Arguments='-NoLogo -NoProfile -OutputFormat Text -EncodedCommand '+[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($slotStopCode))
            $slotStopper.StartInfo.UseShellExecute=$false
            $slotStopper.Start()|Out-Null
        }
        $slotExit=$null;$slotFailure=$null
        try {
            try { $slotExit=& $module { param($P,$R,$C) Invoke-FastLlmSupervisedServer -Plan $P -InstallRoot $R -LoadTimeoutSeconds 90 -CatalogPath $C } $slotPlan $slotRoot $catalog }
            catch { $slotFailure=$_.Exception }
        } finally {
            if($slotStopper){ if(-not $slotStopper.HasExited){ $slotStopper.Kill() }; $slotStopper.Dispose() }
            $slotLock.Dispose()
        }
        $slotStart=$null
        $slotLogs=@(Get-ChildItem -LiteralPath (Join-Path $slotRoot 'state/logs') -Filter 'run-*.jsonl' -ErrorAction SilentlyContinue)
        if($slotLogs.Count -eq 1){ $slotStart=@([IO.File]::ReadAllLines($slotLogs[0].FullName) | Where-Object { $_ } | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { [string]$_.event -ceq 'start' })[0] }
        return [pscustomobject]@{exit=$slotExit;failure=$slotFailure;status=(Get-FastLlmStatus $slotRoot);start=$slotStart}
    }
    function New-SlotProfile([string]$Id,[int]$Slots,[int]$Total){ return [pscustomobject]@{id=$Id;slots=$Slots;contextTotal=$Total;contextPerSlot=[int]($Total/$Slots);requiredFreeVramMiB=1000;engineId='llama.cpp-test-vulkan';resultId='test-serving-profile-0001'} }
    $slotMismatch='Effective context/slots differ from the requested configuration.'
    $defaultRecipeFields='adapters,backend,cacheTypeK,cacheTypeV,catalogSha256,catalogVersion,configurationIsolation,contextSize,engineSha256,flashAttention,requestedArguments,slots,speculation,splitMode,tensorSplit'
    $defaultStartFields='backend,chatPage,contextSize,engineVersion,event,modelId,port,runId,selfTest,thinking,ts'

    $slotRun=Invoke-SlotCheckRun 'default' 'ok' 1024 $null $true
    Check ($null -eq $slotRun.failure -and $slotRun.exit -eq 0 -and [int]$slotRun.status.canary.effectiveContext -eq 1024) 'slot check default: a plan without a serving profile reaches ready against one slot at the plan context'
    Check ((@($slotRun.status.recipe.PSObject.Properties.Name | Sort-Object) -join ',') -ceq $defaultRecipeFields) 'slot check default: the status recipe has exactly its existing fields (no profile, no contextPerSlot)'
    Check (-not $slotRun.status.PSObject.Properties['servingProfile'] -and [int]$slotRun.status.recipe.contextSize -eq 1024 -and [int]$slotRun.status.recipe.slots -eq 1) 'slot check default: the status carries no serving profile and records one slot'
    Check ($null -ne $slotRun.start -and (@($slotRun.start.PSObject.Properties.Name | Sort-Object) -join ',') -ceq $defaultStartFields) 'slot check default: the run log start event has exactly its existing fields (no profile, no slots)'

    $slotRun=Invoke-SlotCheckRun 'default-server-has-two' 'slots2' 1024 $null $false
    Check ($null -ne $slotRun.failure -and [string]$slotRun.failure.Message -ceq $slotMismatch -and [string]$slotRun.failure.Data['FastLlmReason'] -ceq 'RuntimeCheckFailed') 'slot check default: a server with two slots fails a default plan with the existing error and reason'
    Check ([string]$slotRun.status.phase -ceq 'failed' -and [string]$slotRun.status.failureCode -ceq 'startup-or-runtime-check-failed') 'slot check default: the failure is recorded with the existing failure code'

    $slotRun=Invoke-SlotCheckRun 'two-slots' 'slots2' 2048 (New-SlotProfile 'long' 2 2048) $true
    Check ($null -eq $slotRun.failure -and $slotRun.exit -eq 0) "slot check: a 2-slot plan reaches ready when the server reports 2 slots and the per-slot context$(if($slotRun.failure){': '+$slotRun.failure.Message})"
    Check ([int]$slotRun.status.canary.effectiveContext -eq 1024) 'slot check: the API check records the per-slot context it verified'
    Check ([string]$slotRun.status.recipe.profile -ceq 'long' -and [int]$slotRun.status.recipe.contextPerSlot -eq 1024 -and [int]$slotRun.status.recipe.contextSize -eq 2048 -and [int]$slotRun.status.recipe.slots -eq 2) 'slot check: the status recipe adds profile and contextPerSlot; contextSize stays the total'
    Check ((@($slotRun.status.recipe.PSObject.Properties.Name | Sort-Object) -join ',') -ceq 'adapters,backend,cacheTypeK,cacheTypeV,catalogSha256,catalogVersion,configurationIsolation,contextPerSlot,contextSize,engineSha256,flashAttention,profile,requestedArguments,slots,speculation,splitMode,tensorSplit') 'slot check: profile and contextPerSlot are the only fields added to the status recipe'
    Check ($null -ne $slotRun.start -and [string]$slotRun.start.profile -ceq 'long' -and [int]$slotRun.start.slots -eq 2 -and [int]$slotRun.start.contextSize -eq 2048) 'slot check: the run log start event carries profile and slots'
    Check ((@($slotRun.start.PSObject.Properties.Name | Sort-Object) -join ',') -ceq 'backend,chatPage,contextSize,engineVersion,event,modelId,port,profile,runId,selfTest,slots,thinking,ts') 'slot check: profile and slots are the only fields added to the start event'

    $slotRun=Invoke-SlotCheckRun 'two-slots-server-has-one' 'ok' 2048 (New-SlotProfile 'long' 2 2048) $false
    Check ($null -ne $slotRun.failure -and [string]$slotRun.failure.Message -ceq $slotMismatch -and [string]$slotRun.failure.Data['FastLlmReason'] -ceq 'RuntimeCheckFailed') 'slot check: a 2-slot plan fails with the existing error when the server reports one slot'
    Check ([string]$slotRun.status.phase -ceq 'failed' -and [string]$slotRun.status.failureCode -ceq 'startup-or-runtime-check-failed') 'slot check: the one-slot failure is recorded with the existing failure code'

    $slotRun=Invoke-SlotCheckRun 'two-slots-total-per-slot' 'slots2-total' 2048 (New-SlotProfile 'long' 2 2048) $false
    Check ($null -ne $slotRun.failure -and [string]$slotRun.failure.Message -ceq $slotMismatch) 'slot check: a 2-slot plan fails with the existing error when a slot reports the total instead of total / slots'

    $slotRun=Invoke-SlotCheckRun 'default-profile-two-slots' 'slots2' 1024 (New-SlotProfile 'default' 2 1024) $true
    Check ($null -eq $slotRun.failure -and $slotRun.exit -eq 0 -and [string]$slotRun.status.recipe.profile -ceq 'default' -and [int]$slotRun.status.recipe.contextPerSlot -eq 512 -and [int]$slotRun.status.canary.effectiveContext -eq 512) 'slot check: the default profile with 2 slots is checked at total / 2 and recorded as profile default'

    $slotRun=Invoke-SlotCheckRun 'long-one-slot' 'ok' 2048 (New-SlotProfile 'long' 1 2048) $true
    Check ($null -eq $slotRun.failure -and $slotRun.exit -eq 0 -and [string]$slotRun.status.recipe.profile -ceq 'long' -and [int]$slotRun.status.recipe.contextPerSlot -eq 2048 -and [int]$slotRun.status.recipe.slots -eq 1) 'slot check: a long profile with one slot is checked at the total and recorded as profile long'

    # Post-load self-test inside a mock supervised start (a failed self-test must not announce ready): the verdict is in before ANY ready announcement
    # (status phase, Ready console line) and before the last-ready recovery record is rewritten. A hard fail keeps the previous record.
    $savedWriteState=& $module {(Get-Command Write-FastLlmState).ScriptBlock}
    try {
        foreach ($selfTestCase in @(@{mode='selftest-ok';context=1024;label='selftest-ok'},@{mode='ok';context=1024;label='ok'},@{mode='selftest-ok';context=600;label='small-context'},@{mode='selftest-ok';context=1024;label='below-expected';below=$true})) {
            $selfTestMode=$selfTestCase.mode
            $expectPass=($selfTestMode -ceq 'selftest-ok')
            $expectSkip=($selfTestCase.context -lt 648)
            $expectBelow=[bool]($selfTestCase.ContainsKey('below') -and $selfTestCase.below)
            $listener=New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback,0)
            $listener.Start();$port=$listener.LocalEndpoint.Port;$listener.Stop()
            $runRoot=Join-Path $temp ('selftest-case-'+$selfTestCase.label)
            $lock=Enter-FastLlmOperation $runRoot
            $plan=[pscustomobject]@{
                enginePath=(Get-Process -Id $PID).Path
                serverArguments=@('-NoLogo','-NoProfile','-File',(Join-Path $PSScriptRoot 'helpers/mock-server.ps1'),'-Port',"$port",'-Mode',$selfTestMode,'-Model','test-model','-Context',"$($selfTestCase.context)")
                endpoint="http://127.0.0.1:$port/v1"; selectedAdapters=@([pscustomobject]@{device='Vulkan0'})
                hardwareFingerprint='synthetic';engineVersion='test';model=[pscustomobject]@{id='test-model';contextSize=$selfTestCase.context;sha256=('0'*64)}
                catalogVersion='test';backend='Vulkan';splitMode='none';tensorSplit=$null;modelPath='test-model'
                recipe=[pscustomobject]@{id='r1';origin='bitworks';label='Measured by Bitworks on this card';evidenceUrl='https://bitworks.io/amd/results/x';expected=$null}
            }
            $plan.model | Add-Member -NotePropertyMembers @{parallel=1;cacheTypeK='f16';cacheTypeV='f16'}
            $lineageNote='Expected numbers were measured on the previous file revision 4ca72078; this revision is being verified.'
            if ($expectBelow) {
                # Expected numbers no run can reach make the verdict below-expected; the recipe says they were measured on the previous file revision.
                $plan.recipe.expected=[pscustomobject]@{generationTokS=1000000;promptTokS=1000000;contextTokens=1024;engineBuild='test';mitigation='off'}
                $plan.recipe | Add-Member -NotePropertyName measurementNote -NotePropertyValue $lineageNote
            }
            $priorRecord=[ordered]@{kind='api-smoke-only';hardwareFingerprint='synthetic';modelId='prior-model';modelSha256=('1'*64);catalogSha256=('2'*64)}
            Write-FastLlmState $runRoot $priorRecord 'synthetic.last-ready.json'
            $recordPath=Join-Path $runRoot 'state/synthetic.last-ready.json'
            $priorText=[IO.File]::ReadAllText($recordPath)
            $writeLog=New-Object 'Collections.Generic.List[string]'
            & $module {
                param($Log,$Original)
                $script:selfTestWriteLog=$Log;$script:selfTestOriginalWrite=$Original
                function script:Write-FastLlmState {
                    param([string]$InstallRoot,$State,[string]$FileName='status.json')
                    if ($FileName -ceq 'status.json') { $script:selfTestWriteLog.Add('status:'+[string]$State.phase) } else { $script:selfTestWriteLog.Add($FileName) }
                    & $script:selfTestOriginalWrite -InstallRoot $InstallRoot -State $State -FileName $FileName
                }
                # Console lines go into the same ordered log (a start that throws would otherwise lose its captured output).
                # A plain (non-advanced) function so any Write-Host argument form is accepted.
                function script:Write-Host { $script:selfTestWriteLog.Add('host:' + [string] $args[0]) }
            } $writeLog $savedWriteState
            $stopper=$null
            if ($expectPass -or $expectSkip) {
                $stopper=New-Object Diagnostics.Process
                $stopper.StartInfo.FileName=(Get-Process -Id $PID).Path
                $stopCode="Import-Module '$($root.Replace("'","''"))/src/FastLlm.psm1'; for (`$i=0; `$i -lt 600; `$i++) { try { `$s=Get-FastLlmStatus '$($runRoot.Replace("'","''"))'; if (`$s.phase -eq 'ready') { Request-FastLlmStop '$($runRoot.Replace("'","''"))'; exit 0 } } catch {}; Start-Sleep -Milliseconds 200 }; exit 1"
                $stopper.StartInfo.Arguments='-NoLogo -NoProfile -OutputFormat Text -EncodedCommand '+[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($stopCode))
                $stopper.StartInfo.UseShellExecute=$false
                $stopper.Start()|Out-Null
            }
            $exit=$null;$failure=$null;$console=@()
            try {
                try {
                    $out=@(& $module { param($P,$R,$C) Invoke-FastLlmSupervisedServer -Plan $P -InstallRoot $R -LoadTimeoutSeconds 90 -CatalogPath $C -SelfTest } $plan $runRoot $catalog 6>&1)
                    foreach ($item in $out) { if ($item -is [Management.Automation.InformationRecord]) { $console += [string]$item } elseif ($item -is [int]) { $exit = $item } }
                } catch { $failure=$_.Exception }
            } finally {
                & $module { param($Original) Set-Item -Path 'Function:script:Write-FastLlmState' -Value $Original; Remove-Item -Path 'Function:script:Write-Host' -ErrorAction SilentlyContinue } $savedWriteState
                if ($stopper) { if (-not $stopper.HasExited) { $stopper.Kill() }; $stopper.Dispose() }
            }
            # Diagnostics only: name the start's own failure before any check reads its files, so an unexpected throw is not hidden behind a missing selftest.json.
            if ($null -ne $failure) { Write-Host ("Self-test case $($selfTestCase.label): the start raised: " + [regex]::Replace([string]$failure.Message,'[\x00-\x1f\x7f]',' ')) }
            $log=@($writeLog)
            $iSelfTest=$log.IndexOf('selftest.json');$iReady=$log.IndexOf('status:ready');$iRecord=$log.IndexOf('synthetic.last-ready.json')
            $iSelfTestLine=-1;$iReadyLine=-1
            for ($k=0;$k -lt $log.Count;$k++) {
                if ($iSelfTestLine -lt 0 -and $log[$k] -like 'host:Self-test*') { $iSelfTestLine=$k }
                if ($iReadyLine -lt 0 -and $log[$k] -like 'host:Ready:*') { $iReadyLine=$k }
            }
            $finalStatus=Get-FastLlmStatus $runRoot
            Check ($finalStatus.planRecipe.id -ceq 'r1' -and $finalStatus.planRecipe.origin -ceq 'bitworks' -and $finalStatus.planRecipe.evidenceUrl -ceq 'https://bitworks.io/amd/results/x') "self-test case $($selfTestCase.label): the status records the running plan's recipe"
            Check ($finalStatus.engineExecutable -ceq $plan.enginePath -and $finalStatus.engineComponentId -ceq 'llama.cpp-test-vulkan') "self-test case $($selfTestCase.label): the status records the engine executable that runs and its engine component id"
            $selfTestFile=Read-FastLlmJson (Join-Path $runRoot 'state/selftest.json')
            if ($expectSkip) {
                Check ($null -eq $failure -and $exit -eq 0) 'self-test skip: a context too small for the workload does not fail the start'
                Check ($selfTestFile.result.status -ceq 'skipped' -and @($selfTestFile.result.reasons) -contains 'context-too-small') 'self-test skip: selftest.json records skipped with the reason context-too-small'
                Check ($iSelfTest -ge 0 -and $iReady -gt $iSelfTest -and $iRecord -gt $iReady -and $iReadyLine -gt $iSelfTestLine -and $iSelfTestLine -ge 0) 'self-test skip: the skip is recorded before ready and the Ready line follows it'
                Check (@($log | Where-Object { $_ -like 'host:Self-test skipped*' }).Count -eq 1) 'self-test skip: the console says the self-test was skipped'
            } elseif ($expectPass) {
                Check ($null -eq $failure -and $exit -eq 0) 'self-test pass: the supervised start completes and obeys stop'
                Check ($iSelfTest -ge 0 -and $iReady -gt $iSelfTest -and $iRecord -gt $iReady) 'self-test pass: the verdict is written before the ready status and the last-ready record'
                Check ($iSelfTestLine -ge 0 -and $iReadyLine -gt $iSelfTestLine -and $iReadyLine -gt $iSelfTest -and $iReady -lt $iReadyLine) 'self-test pass: the Ready line is printed after the self-test line and after the ready status'
                if ($expectBelow) {
                    Check ($selfTestFile.result.status -ceq 'below-expected' -and $selfTestFile.schemaVersion -eq 1) 'self-test below expected: selftest.json records the verdict'
                    Check (@($log | Where-Object { $_ -like 'host:Self-test: generation*below 70%*' }).Count -eq 1) 'self-test below expected: the console says the run is below expected'
                    Check (@($log | Where-Object { $_ -ceq ('host:' + $lineageNote) }).Count -eq 1) 'self-test below expected: the console repeats the previous-revision measurement note'
                    Check ([string]$finalStatus.measurementNote -ceq $lineageNote) 'self-test below expected: the persisted status file carries measurementNote'
                }
                else {
                    Check ($selfTestFile.result.status -ceq 'pass' -and $selfTestFile.schemaVersion -eq 1) 'self-test pass: selftest.json records the verdict'
                    Check (-not $finalStatus.PSObject.Properties['measurementNote'] -and @($log | Where-Object { $_ -like 'host:Expected numbers were measured*' }).Count -eq 0) 'self-test pass: no measurementNote in the status and none on the console'
                }
                $newRecord=Read-FastLlmJson $recordPath
                Check ($newRecord.modelId -ceq 'test-model') 'self-test pass: the last-ready record is rewritten for the model that passed'
            } else {
                Check ($null -ne $failure -and $failure.Data['FastLlmReason'] -ceq 'RuntimeCheckFailed' -and $failure.Message -match 'Self-test failed') 'self-test hard fail: the start raises RuntimeCheckFailed so recovery runs'
                Check ($iSelfTest -ge 0 -and $iReady -eq -1 -and $iRecord -eq -1) 'self-test hard fail: no ready status and no last-ready write ever happened'
                Check ($iReadyLine -eq -1 -and $iSelfTest -ge 0) 'self-test hard fail: the Ready line is never printed'
                Check ($finalStatus.phase -ceq 'failed' -and $selfTestFile.result.status -ceq 'fail') 'self-test hard fail: the run ends failed and the verdict is recorded'
                Check ([IO.File]::ReadAllText($recordPath) -ceq $priorText) 'self-test hard fail: the previous last-ready record survives byte for byte'
                Check ((Read-FastLlmJson $recordPath).modelId -cne $plan.model.id) 'self-test hard fail: recovery can still use the previous record (it does not name the failed model)'
            }
            $probe=New-Object Net.Sockets.TcpClient
            try {
                $probe.Connect('127.0.0.1',$port)
                throw 'Leaked self-test child server remains listening.'
            } catch [Net.Sockets.SocketException] { Check $true "self-test case $($selfTestCase.label) child was terminated" } finally { $probe.Dispose() }
            $lock.Dispose();$lock=$null
        }
    } finally {
        & $module { param($Original) Set-Item -Path 'Function:script:Write-FastLlmState' -Value $Original; Remove-Item -Path 'Function:script:Write-Host' -ErrorAction SilentlyContinue } $savedWriteState
    }


    # ================= -NoReadyRecords: the cross-run records (selftest.json, last-ready; the device identity record is in device-binding-tests) =================
    # Without the switch a start that reaches Ready writes selftest.json and the last-ready record. With it, neither is created and a seeded
    # copy of each stays byte-identical; status.json is still written.
    function Invoke-ReadyRecordsRun([string]$Label,[bool]$NoRecords,[bool]$Seed,[bool]$Identity=$false){
        $listener=New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback,0)
        $listener.Start();$port=$listener.LocalEndpoint.Port;$listener.Stop()
        $runRoot=Join-Path $temp ('ready-records-'+$Label)
        $lock=Enter-FastLlmOperation $runRoot
        $plan=[pscustomobject]@{
            enginePath=(Get-Process -Id $PID).Path
            serverArguments=@('-NoLogo','-NoProfile','-File',(Join-Path $PSScriptRoot 'helpers/mock-server.ps1'),'-Port',"$port",'-Mode','selftest-ok','-Model','test-model','-Context','1024')
            endpoint="http://127.0.0.1:$port/v1"; selectedAdapters=@([pscustomobject]@{device='Vulkan0'})
            hardwareFingerprint='synthetic';engineVersion='test';model=[pscustomobject]@{id='test-model';contextSize=1024;sha256=('0'*64)}
            catalogVersion='test';backend='Vulkan';splitMode='none';tensorSplit=$null;modelPath='test-model'
            recipe=[pscustomobject]@{id='r1';origin='bitworks';label='Measured by Bitworks on this card';evidenceUrl='https://bitworks.io/amd/results/x';expected=$null}
        }
        $plan.model | Add-Member -NotePropertyMembers @{parallel=1;cacheTypeK='f16';cacheTypeV='f16'}
        $stateDir=Join-Path $runRoot 'state'
        $selfTestPath=Join-Path $stateDir 'selftest.json'
        $readyPath=Join-Path $stateDir 'synthetic.last-ready.json'
        $identityPath=Join-Path $stateDir 'device-identity.json'
        $seedBytes=[Text.Encoding]::ASCII.GetBytes('{"seeded":"known bytes"}')
        if($Seed){
            [void][IO.Directory]::CreateDirectory($stateDir)
            [IO.File]::WriteAllBytes($selfTestPath,$seedBytes);[IO.File]::WriteAllBytes($readyPath,$seedBytes);[IO.File]::WriteAllBytes($identityPath,$seedBytes)
        }
        # The device binding is Windows-only; with -Identity a stub stands in for it and hands the supervisor a synthetic identity, so the REAL
        # identity record writer and the status update run on every host.
        $savedBinding=$null
        if($Identity){
            $savedBinding=& $module {(Get-Command Invoke-FastLlmDeviceBinding).ScriptBlock}
            & $module { function script:Invoke-FastLlmDeviceBinding { param($Plan,$InstallRoot,$BarDecision,$Mode)
                [pscustomobject]@{ record=[pscustomobject][ordered]@{mode=$Mode;status='bound'}; luid=$null; change=$null; lines=@()
                    identity=[pscustomobject]@{ fingerprint=('a'*64); adapters=@([pscustomobject]@{ name='Example Radeon GPU'; pciIds='1002:744c'; slotHash=('b'*64); driverVersion='32.0.1.1' }) } } } }
        }
        $stopper=New-Object Diagnostics.Process
        $stopper.StartInfo.FileName=(Get-Process -Id $PID).Path
        $stopCode="Import-Module '$($root.Replace("'","''"))/src/FastLlm.psm1'; for (`$i=0; `$i -lt 600; `$i++) { try { `$s=Get-FastLlmStatus '$($runRoot.Replace("'","''"))'; if (`$s.phase -eq 'ready') { Request-FastLlmStop '$($runRoot.Replace("'","''"))'; exit 0 } } catch {}; Start-Sleep -Milliseconds 200 }; exit 1"
        $stopper.StartInfo.Arguments='-NoLogo -NoProfile -OutputFormat Text -EncodedCommand '+[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($stopCode))
        $stopper.StartInfo.UseShellExecute=$false
        $stopper.Start()|Out-Null
        $exit=$null;$failure=$null
        try {
            try { $exit=& $module { param($P,$R,$C,$N,$X) Invoke-FastLlmSupervisedServer -Plan $P -InstallRoot $R -LoadTimeoutSeconds 90 -CatalogPath $C -SelfTest -NoReadyRecords:$N @X } $plan $runRoot $catalog $NoRecords $(if($Identity){@{DeviceBinding='record'}}else{@{}}) }
            catch { $failure=$_.Exception }
            [void]$stopper.WaitForExit(20000)
        } finally {
            if(-not $stopper.HasExited){$stopper.Kill()};$stopper.Dispose();$lock.Dispose()
            if($null -ne $savedBinding){ & $module { param($B) Set-Item -Path 'Function:script:Invoke-FastLlmDeviceBinding' -Value $B } $savedBinding }
        }
        $failureText='';if($null -ne $failure){$failureText=$failure.Message}
        return [pscustomobject]@{exit=$exit;failure=$failure;failureText=$failureText;selfTestPath=$selfTestPath;readyPath=$readyPath;identityPath=$identityPath;seedBytes=$seedBytes;status=(Get-FastLlmStatus $runRoot)}
    }
    $rrNormal=Invoke-ReadyRecordsRun 'normal' $false $true
    Check ($null -eq $rrNormal.failure -and $rrNormal.exit -eq 0) "ready records, switch absent: the start reaches Ready and stops cleanly ($($rrNormal.failureText))"
    $rrSelf=Read-FastLlmJson $rrNormal.selfTestPath;$rrReady=Read-FastLlmJson $rrNormal.readyPath
    Check ($rrSelf.schemaVersion -eq 1 -and $rrSelf.modelId -ceq 'test-model' -and $rrSelf.result.status -ceq 'pass') 'ready records, switch absent: selftest.json is written as today (replaces the seeded copy)'
    Check ($rrReady.kind -ceq 'api-smoke-only' -and $rrReady.modelId -ceq 'test-model' -and $rrReady.hardwareFingerprint -ceq 'synthetic') 'ready records, switch absent: the last-ready record is written as today (replaces the seeded copy)'
    $rrId=Invoke-ReadyRecordsRun 'identity-normal' $false $true $true
    $rrIdDoc=Read-FastLlmJson $rrId.identityPath
    Check ($null -eq $rrId.failure -and $rrIdDoc.schema -ceq 'fastllm.device-identity.v1' -and $rrIdDoc.identityFingerprint -ceq ('a'*64) -and $rrId.status.identityRecord -ceq 'recorded') 'ready records, switch absent: the device identity record is written as today (replaces the seeded copy) and status.json says recorded'
    $rrIdFresh=Invoke-ReadyRecordsRun 'identity-switch-fresh' $true $false $true
    Check ($null -eq $rrIdFresh.failure -and -not (Test-Path -LiteralPath $rrIdFresh.identityPath) -and $rrIdFresh.status.identityRecord -cne 'recorded') 'ready records, -NoReadyRecords: no device identity record is created and the status update for it is skipped'
    $rrIdSeeded=Invoke-ReadyRecordsRun 'identity-switch-seeded' $true $true $true
    Check ($null -eq $rrIdSeeded.failure -and [Convert]::ToBase64String([IO.File]::ReadAllBytes($rrIdSeeded.identityPath)) -ceq [Convert]::ToBase64String($rrIdSeeded.seedBytes)) 'ready records, -NoReadyRecords: a pre-existing device identity record is byte-identical afterwards'
    $rrFresh=Invoke-ReadyRecordsRun 'switch-fresh' $true $false
    Check ($null -eq $rrFresh.failure -and $rrFresh.exit -eq 0 -and $rrFresh.status.selfTest.status -ceq 'pass') "ready records, -NoReadyRecords: the start still reaches Ready and the self-test still runs ($($rrFresh.failureText))"
    Check (-not (Test-Path -LiteralPath $rrFresh.selfTestPath) -and -not (Test-Path -LiteralPath $rrFresh.readyPath)) 'ready records, -NoReadyRecords: neither selftest.json nor the last-ready record is created'
    Check (Test-Path -LiteralPath (Join-Path (Split-Path $rrFresh.selfTestPath -Parent) 'status.json')) 'ready records, -NoReadyRecords: status.json is still written'
    $rrSeeded=Invoke-ReadyRecordsRun 'switch-seeded' $true $true
    Check ($null -eq $rrSeeded.failure -and $rrSeeded.exit -eq 0) 'ready records, -NoReadyRecords with seeded records: the start completes'
    Check ([Convert]::ToBase64String([IO.File]::ReadAllBytes($rrSeeded.selfTestPath)) -ceq [Convert]::ToBase64String($rrSeeded.seedBytes)) 'ready records, -NoReadyRecords: a pre-existing selftest.json is byte-identical afterwards'
    Check ([Convert]::ToBase64String([IO.File]::ReadAllBytes($rrSeeded.readyPath)) -ceq [Convert]::ToBase64String($rrSeeded.seedBytes)) 'ready records, -NoReadyRecords: a pre-existing last-ready record is byte-identical afterwards'

    # ================= the settable port: plain occupied-port refusal =================
    $portCases=@{}
    function Get-FreeTestPort { $l=New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback,0);$l.Start();$p=$l.LocalEndpoint.Port;$l.Stop();return $p }
    function New-PortTestPlan([int]$PortNumber,[string]$Mode,[string]$DiagnosticFile){
        return [pscustomobject]@{
            enginePath=(Get-Process -Id $PID).Path
            serverArguments=@('-NoLogo','-NoProfile','-File',(Join-Path $PSScriptRoot 'helpers/mock-server.ps1'),'-Port',"$PortNumber",'-Mode',$Mode,'-DiagnosticPath',$DiagnosticFile)
            endpoint="http://127.0.0.1:$PortNumber/v1"; selectedAdapters=@([pscustomobject]@{device='Vulkan0'}); requestedServerPort=$PortNumber
            hardwareFingerprint='synthetic';engineVersion='test';model=[pscustomobject]@{id='test-model';contextSize=1024;sha256=('0'*64)}
        }
    }
    $busyPort=Get-FreeTestPort
    $busyRoot=Join-Path $temp 'busy-port'
    $busyLock=Enter-FastLlmOperation $busyRoot
    $busyListener=New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback,$busyPort)
    $busyListener.Server.ExclusiveAddressUse=$true;$busyListener.Start()
    $busyDiagnostic=Join-Path $busyRoot 'mock-startup-diagnostic.txt'
    $busyFailure=$null
    try { & $module { param($P,$R,$C) Invoke-FastLlmSupervisedServer -Plan $P -InstallRoot $R -LoadTimeoutSeconds 15 -CatalogPath $C | Out-Null } (New-PortTestPlan $busyPort 'ok' $busyDiagnostic) $busyRoot $catalog } catch { $busyFailure=$_.Exception } finally { $busyListener.Stop();$busyLock.Dispose() }
    function Get-ExpectedPortMessage([int]$PortNumber){ return "Port $PortNumber is already in use, so FastLLM did not start. If FastLLM is already running in the background, use Attach running. Otherwise close the program that uses port $PortNumber, or choose another port in FastLLM's settings." }
    $expectedBusyMessage=Get-ExpectedPortMessage $busyPort
    Check ($null -ne $busyFailure -and [string]$busyFailure.Data['FastLlmFailureCode'] -ceq 'port-in-use' -and [string]$busyFailure.Data['FastLlmReason'] -ceq 'PortInUse') 'occupied-port-plain-message: the failure is typed port-in-use'
    Check ($null -ne $busyFailure -and $busyFailure.Message.StartsWith("Port $busyPort is already in use") -and $busyFailure.Message -ceq $expectedBusyMessage) 'occupied-port-plain-message: the message is the plain refusal'
    Check (-not (Test-Path -LiteralPath $busyDiagnostic)) 'occupied-port-plain-message: nothing was spawned'
    # No second port: the failed-run state FastLLM wrote names the plan's one port and no process identity (nothing was spawned).
    # (A probe of a neighbouring port cannot prove this on a shared machine: any process may listen there.)
    $busyStatus=Get-FastLlmStatus $busyRoot
    $busyIdentity=$(if($busyStatus.PSObject.Properties['processIdentity']){$busyStatus.processIdentity}else{$null})
    Check ([string]$busyStatus.phase -ceq 'failed' -and [string]$busyStatus.failureCode -ceq 'port-in-use' -and [string]$busyStatus.endpoint -ceq "http://127.0.0.1:$busyPort/v1" -and ($null -eq $busyIdentity -or $null -eq $busyIdentity.pid -or [int]$busyIdentity.pid -le 0) -and -not (Test-Path -LiteralPath $busyDiagnostic)) 'occupied-port-plain-message: no second port was tried'
    Check ($null -ne $busyFailure -and $busyFailure.Message.Contains('Attach running')) 'occupied-port-names-background-run: the message names Attach running'

    # occupied-port-wildcard-listener (R2): a wildcard listener on the port refuses, although a trial bind of 127.0.0.1 alone would succeed.
    $wildPort=Get-FreeTestPort
    foreach($wildAddress in @([Net.IPAddress]::Any,[Net.IPAddress]::IPv6Any,[Net.IPAddress]::Loopback,[Net.IPAddress]::IPv6Loopback)){
        $wildFailure=$null
        $provider={ ,@((New-Object Net.IPEndPoint($wildAddress,$wildPort)),(New-Object Net.IPEndPoint([Net.IPAddress]::Loopback,1))) }.GetNewClosure()
        try { & $module { param($N,$P) Assert-FastLlmLoopbackPortFree -Port $N -ListenerProvider $P } $wildPort $provider } catch { $wildFailure=$_.Exception }
        Check ($null -ne $wildFailure -and [string]$wildFailure.Data['FastLlmFailureCode'] -ceq 'port-in-use' -and $wildFailure.Message.StartsWith("Port $wildPort is already in use")) "occupied-port-wildcard-listener: a listener on $($wildAddress.IPAddressToString) refuses (seam)"
    }
    $emptyFailure=$null
    try { & $module { param($N,$P) Assert-FastLlmLoopbackPortFree -Port $N -ListenerProvider $P } $wildPort { ,@((New-Object Net.IPEndPoint([Net.IPAddress]::Any,($wildPort+1)))) } } catch { $emptyFailure=$_.Exception }
    Check ($null -eq $emptyFailure) 'occupied-port-wildcard-listener: a listener on another port does not refuse'
    # The real listener table sees a wildcard listener; the trial bind may or may not (platform), so only the table can be relied on here.
    $realWildcard=New-Object Net.Sockets.TcpListener([Net.IPAddress]::Any,0);$realWildcard.Start();$realWildPort=$realWildcard.LocalEndpoint.Port
    $realWildFailure=$null
    try { & $module { param($N) Assert-FastLlmLoopbackPortFree -Port $N } $realWildPort } catch { $realWildFailure=$_.Exception } finally { $realWildcard.Stop() }
    Check ($null -ne $realWildFailure -and [string]$realWildFailure.Data['FastLlmFailureCode'] -ceq 'port-in-use') 'occupied-port-wildcard-listener: the real listener table refuses a 0.0.0.0 listener'
    $freshPort=Get-FreeTestPort
    $freeFailure=$null
    try { & $module { param($N) Assert-FastLlmLoopbackPortFree -Port $N } $freshPort } catch { $freeFailure=$_.Exception }
    Check ($null -eq $freeFailure) 'a free port passes both the table read and the trial bind'

    # occupied-port-table-error-fails-closed (R2)
    $tableFailure=$null
    try { & $module { param($N,$P) Assert-FastLlmLoopbackPortFree -Port $N -ListenerProvider $P } $freshPort { throw 'simulated listener table failure' } } catch { $tableFailure=$_.Exception }
    Check ($null -ne $tableFailure -and [string]$tableFailure.Data['FastLlmFailureCode'] -ceq 'port-in-use' -and [string]$tableFailure.Data['FastLlmReason'] -ceq 'PortInUse') 'occupied-port-table-error-fails-closed: a table read error refuses with port-in-use'

    # Test-FastLlmServerBindFailure matches llama-server's own bind error for this port only. It takes the process host (never its output
    # as a value: a command parameter can be recorded by PowerShell module logging) and reads the snapshot itself.
    function New-FakeOutputHost([string]$Output){ $fake=[pscustomobject]@{}; $fake | Add-Member -MemberType ScriptMethod -Name Snapshot -Value { return $Output }.GetNewClosure(); return $fake }
    $bindText="main: couldn't bind HTTP server socket, hostname: 127.0.0.1, port: 18181"
    Check (& $module { param($H) Test-FastLlmServerBindFailure -HostProcess $H -Port 18181 } (New-FakeOutputHost $bindText)) 'Test-FastLlmServerBindFailure: matches the bind error for the port'
    Check (-not (& $module { param($H) Test-FastLlmServerBindFailure -HostProcess $H -Port 1818 } (New-FakeOutputHost $bindText))) 'Test-FastLlmServerBindFailure: a port that is only a prefix does not match'
    Check (-not (& $module { param($H) Test-FastLlmServerBindFailure -HostProcess $H -Port 8080 } (New-FakeOutputHost $bindText))) 'Test-FastLlmServerBindFailure: another port does not match'
    Check (-not (& $module { param($H) Test-FastLlmServerBindFailure -HostProcess $H -Port 18181 } (New-FakeOutputHost 'load_tensors: offloaded 41/41 layers to GPU'))) 'Test-FastLlmServerBindFailure: ordinary startup text does not match'
    Check (-not (& $module { param($H) Test-FastLlmServerBindFailure -HostProcess $H -Port 18181 } (New-FakeOutputHost $null))) 'Test-FastLlmServerBindFailure: no output does not match'
    Check (-not (& $module { (Get-Command Test-FastLlmServerBindFailure).Parameters.ContainsKey('Text') })) 'Test-FastLlmServerBindFailure: has no -Text parameter (engine output is never a parameter value)'

    # server-bind-failure-mapped (R2): the child prints llama-server's bind error and exits 1 before /health.
    $bindPort=Get-FreeTestPort
    $bindRoot=Join-Path $temp 'bind-failure'
    $bindLock=Enter-FastLlmOperation $bindRoot
    $bindPlan=New-PortTestPlan $bindPort 'ok' (Join-Path $bindRoot 'unused.txt')
    $bindCode="[Console]::Error.WriteLine(`"srv    load_model: loading`"); [Console]::Error.WriteLine(`"couldn't bind HTTP server socket, hostname: 127.0.0.1, port: $bindPort`"); exit 1"
    $bindPlan.serverArguments=@('-NoLogo','-NoProfile','-EncodedCommand',[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($bindCode)))
    $bindFailure=$null
    try { & $module { param($P,$R,$C) Invoke-FastLlmSupervisedServer -Plan $P -InstallRoot $R -LoadTimeoutSeconds 15 -CatalogPath $C | Out-Null } $bindPlan $bindRoot $catalog } catch { $bindFailure=$_.Exception } finally { $bindLock.Dispose() }
    Check ($null -ne $bindFailure -and [string]$bindFailure.Data['FastLlmFailureCode'] -ceq 'port-in-use' -and [string]$bindFailure.Data['FastLlmReason'] -ceq 'PortInUse' -and $bindFailure.Message -ceq (Get-ExpectedPortMessage $bindPort)) 'server-bind-failure-mapped: the engine bind error becomes the plain port-in-use refusal'
    Check ($null -ne $bindFailure -and $bindFailure.Message -notlike '*exited before readiness*') 'server-bind-failure-mapped: not the generic early-exit text'

    # module-logging-engine-output: PowerShell module logging records every bound parameter value of a command call (event 4103; on macOS the
    # unified log of this process, on Windows a live capture of the PowerShell operational event log, tests/helpers/module-log-tap.ps1: a
    # subscription that keeps each event as it is written, so the size of that circular log cannot take anything out of the window). An
    # engine that prints a marker, then fails to bind, must leave the marker out of that log, and the verdict (the plain port-in-use refusal)
    # must not change. Two canaries, logged the same way before and after, mark the window; on Windows every record between them must also
    # have been delivered (a check of its own). Where the log cannot be read the check is skipped and says so (on Windows PowerShell 5.1 it must run).
    # The marker is random text made here: a marker written out in this file could be found in logged script text.
    $mlMarker='ENGOUT'+[Guid]::NewGuid().ToString('N')
    $mlCanaryOne='MODLOGCANARY1'+[Guid]::NewGuid().ToString('N')
    $mlCanaryTwo='MODLOGCANARY2'+[Guid]::NewGuid().ToString('N')
    $mlIsWindows=($PSVersionTable.PSVersion.Major -lt 6) -or ([bool](Test-Path Variable:IsWindows) -and [bool](Get-Variable -Name IsWindows -ValueOnly))
    $mlOnMac=[bool](Test-Path Variable:IsMacOS) -and [bool](Get-Variable -Name IsMacOS -ValueOnly)
    $mlKind='none'
    if($mlOnMac -and (Test-Path -LiteralPath '/usr/bin/log')){$mlKind='mac'}elseif($mlIsWindows){$mlKind='windows'}
    $mlCapture=Join-Path $temp 'module-log-capture.txt'
    $mlBegin=[DateTime]::UtcNow.AddSeconds(-1)
    $mlBeginLocal=[DateTime]::Now.AddSeconds(-1).ToString('yyyy-MM-dd HH:mm:ss')
    $mlEventLog='Microsoft-Windows-PowerShell/Operational'
    if($PSVersionTable.PSVersion.Major -ge 6){$mlEventLog='PowerShellCore/Operational'}
    $mlTap=$null
    $mlTapReport=$null
    $mlEvidence=@{ oneId=[long]-1; oneSnapshot=''; lastWait='' }
    function Read-ModuleLogText {
        if($mlKind -ceq 'mac'){
            try { & '/usr/bin/log' show --style compact --start $mlBeginLocal --predicate "processID == $PID" > $mlCapture 2> ($mlCapture+'.err'); return [IO.File]::ReadAllText($mlCapture) } catch { return '' }
        }
        if($mlKind -ceq 'windows'){
            # The live capture: the 4103 events of this process, kept as they were written.
            if($null -eq $mlTap){return ''}
            return $mlTap.Text()
        }
        return ''
    }
    function Wait-ModuleLogCanaryText([string]$Canary,[int]$Seconds) {
        $clock=[Diagnostics.Stopwatch]::StartNew()
        while($clock.Elapsed.TotalSeconds -lt $Seconds){
            # A module function with the canary as a plain [string] parameter, logged the way an engine line would be if it were bound.
            $null=& $module { param($R) Get-FastLlmApiKeyStoreState -InstallRoot $R } (Join-Path $temp $Canary)
            Start-Sleep -Milliseconds 400
            $waitText=Read-ModuleLogText
            $mlEvidence.lastWait=Get-ModuleLogFlags $waitText $mlCanaryOne $mlCanaryTwo
            if($waitText.IndexOf($Canary,[StringComparison]::Ordinal) -ge 0){return $true}
        }
        return $false
    }
    $mlPort=Get-FreeTestPort
    $mlRoot=Join-Path $temp 'bind-failure-logged'
    $mlPlan=New-PortTestPlan $mlPort 'ok' (Join-Path $mlRoot 'unused.txt')
    $mlCode="[Console]::Error.WriteLine(`"srv    load_model: loading $mlMarker a private prompt`"); [Console]::Error.WriteLine(`"couldn't bind HTTP server socket, hostname: 127.0.0.1, port: $mlPort`"); exit 1"
    $mlPlan.serverArguments=@('-NoLogo','-NoProfile','-EncodedCommand',[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($mlCode)))
    $mlModules=@($module)
    foreach($builtIn in @('Microsoft.PowerShell.Utility','Microsoft.PowerShell.Management')){ $mlModules+=@(Import-Module $builtIn -PassThru) }
    $mlSawOne=$false;$mlSawTwo=$false;$mlFailure=$null;$mlRan=$false;$mlText=''
    try {
        if($mlKind -cne 'none'){
            # The capture starts before logging is turned on, so compiling it and creating it log nothing.
            if($mlKind -ceq 'windows'){ $mlTap=Start-ModuleLogTap $mlEventLog $PID }
            foreach($m in $mlModules){ $m.LogPipelineExecutionDetails=$true }
            $mlSawOne=Wait-ModuleLogCanaryText $mlCanaryOne 30
            if($mlSawOne -and $mlKind -ceq 'windows'){ $mlEvidence.oneId=[long]$mlTap.FindRecord($mlCanaryOne); $mlEvidence.oneSnapshot=Get-ModuleLogSnapshot $mlEventLog }
        }
        if($mlSawOne){
            $mlLock=Enter-FastLlmOperation $mlRoot
            try { & $module { param($P,$R,$C) Invoke-FastLlmSupervisedServer -Plan $P -InstallRoot $R -LoadTimeoutSeconds 15 -CatalogPath $C | Out-Null } $mlPlan $mlRoot $catalog } catch { $mlFailure=$_.Exception } finally { $mlLock.Dispose() }
            $mlRan=$true
            $mlSawTwo=Wait-ModuleLogCanaryText $mlCanaryTwo 60
        }
    }
    finally {
        foreach($m in $mlModules){ $m.LogPipelineExecutionDetails=$false }
        if($mlKind -cne 'none'){ Start-Sleep -Milliseconds 500; $mlText=Read-ModuleLogText }
        # Canary two is in the capture when the wait saw it; delivery is in record order, so everything before it is in the text too.
        if($null -ne $mlTap){ $mlTapReport=Get-ModuleLogTapReport $mlTap $mlCanaryOne $mlCanaryTwo; Stop-ModuleLogTap $mlTap }
    }
    foreach($mlInfoLine in @(Get-ModuleLogEvidenceLines $mlKind $mlEventLog $PID $mlBegin $mlEvidence $mlText $mlCanaryOne $mlCanaryTwo $mlTapReport)){ Write-Host $mlInfoLine }
    if(-not $mlRan -or -not $mlSawTwo){
        $mlSkip="the module-logging check (engine output) did not run to the end on this host: log source '$mlKind', first canary seen: $mlSawOne, second canary seen: $mlSawTwo, live capture start error: '$($script:moduleLogTapStartError)'."
        Check (-not ($mlIsWindows -and $PSVersionTable.PSVersion.Major -lt 6)) "module-logging-engine-output: on Windows PowerShell 5.1 the check must run to the end, and $mlSkip"
        Write-Host "SKIP: module-logging-engine-output: $mlSkip"
    }
    else {
        Check ($null -ne $mlFailure -and [string]$mlFailure.Data['FastLlmFailureCode'] -ceq 'port-in-use' -and [string]$mlFailure.Data['FastLlmReason'] -ceq 'PortInUse' -and $mlFailure.Message -ceq (Get-ExpectedPortMessage $mlPort)) 'module-logging-engine-output: the bind-failure verdict is unchanged (the plain port-in-use refusal)'
        if($mlKind -ceq 'windows'){ Check (Test-ModuleLogTapComplete $mlTapReport) "module-logging-engine-output: the live capture lost nothing - no subscription error, and every record from canary one's to canary two's was delivered (records missing between them: $($mlTapReport.missing), subscription errors: $($mlTapReport.errors) $($mlTapReport.errorType))" }
        Check ($mlText.IndexOf($mlCanaryOne,[StringComparison]::Ordinal) -ge 0 -and $mlText.IndexOf($mlCanaryTwo,[StringComparison]::Ordinal) -ge 0) 'module-logging-engine-output: the log really recorded calls through the window (both canaries are in it)'
        Check ($mlText.IndexOf($mlMarker,[StringComparison]::Ordinal) -lt 0 -and $mlText.IndexOf('a private prompt',[StringComparison]::Ordinal) -lt 0) "module-logging-engine-output: no text the engine printed is in what PowerShell logged ($($mlText.Length) characters, source '$mlKind')"
    }

    # The start-time fallback launches a second server right after the first failed: the first one must be fully gone (child process, port, status file)
    # and the second run must carry the fallback and its own recipe into status.json and selftest.json. Same run root, same port, mock servers.
    $fallbackListener=New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback,0)
    $fallbackListener.Start();$fallbackPort=$fallbackListener.LocalEndpoint.Port;$fallbackListener.Stop()
    $fallbackRoot=Join-Path $temp 'fallback-sequence'
    $fallbackLock=Enter-FastLlmOperation $fallbackRoot
    try {
        function New-FallbackSequencePlan([string]$Mode,[string]$RecipeId) {
            $built=[pscustomobject]@{
                enginePath=(Get-Process -Id $PID).Path
                serverArguments=@('-NoLogo','-NoProfile','-File',(Join-Path $PSScriptRoot 'helpers/mock-server.ps1'),'-Port',"$fallbackPort",'-Mode',$Mode,'-Model','test-model','-Context','1024')
                endpoint="http://127.0.0.1:$fallbackPort/v1"; selectedAdapters=@([pscustomobject]@{device='Vulkan0'})
                hardwareFingerprint='synthetic';engineVersion='test';model=[pscustomobject]@{id='test-model';contextSize=1024;sha256=('0'*64)}
                catalogVersion='test';backend='Vulkan';splitMode='none';tensorSplit=$null;modelPath='test-model'
                recipe=[pscustomobject]@{id=$RecipeId;origin='bitworks';label='Measured by Bitworks on this card';evidenceUrl=$null;expected=$null}
            }
            $built.model | Add-Member -NotePropertyMembers @{parallel=1;cacheTypeK='f16';cacheTypeV='f16'}
            return $built
        }
        # A run that cannot even spawn (the port is occupied) is the typed port-in-use failure (reason PortInUse, no runtime reason): the start-time fallback never applies to it.
        $occupier=New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback,$fallbackPort)
        $occupier.Server.ExclusiveAddressUse=$true;$occupier.Start()
        $occupiedFailure=$null
        try { & $module { param($P,$R,$C) Invoke-FastLlmSupervisedServer -Plan $P -InstallRoot $R -LoadTimeoutSeconds 15 -CatalogPath $C | Out-Null } (New-FallbackSequencePlan 'ok' 'hip-recipe') $fallbackRoot $catalog } catch { $occupiedFailure=$_.Exception } finally { $occupier.Stop() }
        # Since the port refusal became typed (port-in-use / PortInUse), the reason PortInUse is what keeps it out of the start-time fallback (start-tests pins that).
        Check ($null -ne $occupiedFailure -and [string]$occupiedFailure.Data['FastLlmReason'] -ceq 'PortInUse' -and [string]$occupiedFailure.Data['FastLlmFailureCode'] -ceq 'port-in-use') 'an occupied port fails the supervised run before the spawn with the typed port-in-use failure (PortInUse keeps it from falling back)'
        Check (([IO.File]::ReadAllText((Join-Path $PSScriptRoot '../src/FastLlm.Runtime.ps1'))).Contains("if (`$reachedReady) { `$_.Exception.Data['FastLlmAfterReady']=`$true }")) 'a failure after the supervisor reached ready is tagged FastLlmAfterReady'
        # First run: the server loads, then the run fails (the child is alive when the failure is raised).
        $firstFailure=$null
        try { & $module { param($P,$R,$C) Invoke-FastLlmSupervisedServer -Plan $P -InstallRoot $R -LoadTimeoutSeconds 90 -CatalogPath $C } (New-FallbackSequencePlan 'unstable' 'hip-recipe') $fallbackRoot $catalog | Out-Null } catch { $firstFailure=$_.Exception }
        $firstStatus=Get-FastLlmStatus $fallbackRoot
        Check ($null -ne $firstFailure -and $firstStatus.phase -ceq 'failed' -and $firstStatus.processIdentity.pid -gt 0) 'fallback sequence: the first run fails with a recorded child'
        $firstChildAlive=$true
        try { $firstChild=Get-Process -Id ([int]$firstStatus.processIdentity.pid) -ErrorAction Stop; $firstChildAlive=(-not $firstChild.HasExited) -and ($firstChild.StartTime.ToUniversalTime().Ticks -eq [long]$firstStatus.processIdentity.startUtcTicks) } catch { $firstChildAlive=$false }
        Check (-not $firstChildAlive) 'fallback sequence: the first run''s server process is gone before the supervised start returns'
        $freeProbe=New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback,$fallbackPort)
        $portFree=$true
        try { $freeProbe.Server.ExclusiveAddressUse=$true; $freeProbe.Start() } catch { $portFree=$false } finally { try { $freeProbe.Stop() } catch { } }
        Check $portFree 'fallback sequence: the first run''s port is free again, so the second launch cannot collide with it'
        # Second run: the stand-in, carrying the fallback, with the self-test on.
        $secondPlan=New-FallbackSequencePlan 'selftest-ok' 'vulkan-recipe'
        $secondPlan | Add-Member -NotePropertyName fallback -NotePropertyValue ([pscustomobject]@{fromRecipe='hip-recipe';toRecipe='vulkan-recipe';toModelId='test-model';reason='hip-dll-missing';applied=$true})
        $secondStopper=New-Object Diagnostics.Process
        $secondStopper.StartInfo.FileName=(Get-Process -Id $PID).Path
        $secondStopCode="Import-Module '$($root.Replace("'","''"))/src/FastLlm.psm1'; for (`$i=0; `$i -lt 600; `$i++) { try { `$s=Get-FastLlmStatus '$($fallbackRoot.Replace("'","''"))'; if (`$s.phase -eq 'ready') { Request-FastLlmStop '$($fallbackRoot.Replace("'","''"))'; exit 0 } } catch {}; Start-Sleep -Milliseconds 200 }; exit 1"
        $secondStopper.StartInfo.Arguments='-NoLogo -NoProfile -OutputFormat Text -EncodedCommand '+[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($secondStopCode))
        $secondStopper.StartInfo.UseShellExecute=$false
        $secondStopper.Start()|Out-Null
        $secondFailure=$null;$secondExit=$null
        try { $secondExit=& $module { param($P,$R,$C) Invoke-FastLlmSupervisedServer -Plan $P -InstallRoot $R -LoadTimeoutSeconds 90 -CatalogPath $C -SelfTest } $secondPlan $fallbackRoot $catalog } catch { $secondFailure=$_.Exception }
        finally { if (-not $secondStopper.HasExited) { $secondStopper.Kill() }; $secondStopper.Dispose() }
        if ($null -ne $secondFailure) { Write-Host ('Fallback sequence: the second run raised: ' + [regex]::Replace([string]$secondFailure.Message,'[\x00-\x1f\x7f]',' ')) }
        $secondStatus=Get-FastLlmStatus $fallbackRoot
        Check ($null -eq $secondFailure -and $secondExit -eq 0) 'fallback sequence: the second run starts on the same port and run root, and obeys stop'
        Check ($secondStatus.fallback.fromRecipe -ceq 'hip-recipe' -and $secondStatus.fallback.toRecipe -ceq 'vulkan-recipe' -and $secondStatus.fallback.reason -ceq 'hip-dll-missing' -and $secondStatus.planRecipe.id -ceq 'vulkan-recipe') 'status.json after a fallback start contains fallback {fromRecipe, toRecipe, reason} and the recipe that ran'
        Check ($secondStatus.engine.backend -ceq 'vulkan' -and $secondStatus.engine.version -ceq 'test' -and $secondStatus.engine.componentId -ceq 'llama.cpp-test-vulkan' -and $secondStatus.engineVersion -ceq 'test') 'status.json records engine {backend, version, componentId} next to the existing engine fields'
        $fallbackSelfTest=Read-FastLlmJson (Join-Path $fallbackRoot 'state/selftest.json')
        Check ($fallbackSelfTest.recipeId -ceq 'vulkan-recipe') 'selftest.json after a fallback start names the recipe that ran (the Vulkan one)'
        # A start without a fallback records none.
        Check ($null -eq $firstStatus.PSObject.Properties['fallback']) 'a start without a fallback has no fallback field in status.json'
    } finally { $fallbackLock.Dispose() }

    # The failure text depends on how the HIP setup was chosen: an automatic choice is followed by the Vulkan setup, an explicit recipe is not.
    $autoHipPlan=[pscustomobject]@{backend='hip';engineComponentId='x';recipe=[pscustomobject]@{id='hip-recipe'}}
    $explicitHipPlan=[pscustomobject]@{backend='hip';engineComponentId='x';recipe=[pscustomobject]@{id='hip-recipe'};requestedRecipeId='hip-recipe'}
    $fellBackPlan=[pscustomobject]@{backend='hip';engineComponentId='x';recipe=[pscustomobject]@{id='hip-recipe'};fallback=[pscustomobject]@{applied=$true}}
    $wordingFor={ param($P) & $module { param($X) Get-FastLlmSelfTestFailureText -Reasons @('slow') -Plan $X } $P }
    Check ((& $wordingFor $autoHipPlan) -ceq 'Self-test failed (slow). The server was stopped; FastLLM tries the Vulkan setup instead.') 'an automatically chosen HIP setup''s self-test failure says the Vulkan setup is started instead'
    Check ((& $wordingFor $explicitHipPlan) -ceq 'Self-test failed (slow). The server was stopped; FastLLM does not switch to another setup on its own.') 'an explicit -Recipe HIP self-test failure still says FastLLM does not switch on its own'
    Check ((& $wordingFor $fellBackPlan) -ceq 'Self-test failed (slow). The server was stopped; FastLLM does not switch to another setup on its own.') 'a plan that already fell back never promises another fallback'
    foreach($wordingCase in @(@{label='hip-dll-blocked';exit=-1073740760},@{label='hip-dll-missing';exit=-1073741515})){
        $autoText=& $module { param($E) (New-FastLlmHipLaunchFailure -ComponentId 'eng-hip' -ExitCode $E -AutoSelected).Message } $wordingCase.exit
        $explicitText=& $module { param($E) (New-FastLlmHipLaunchFailure -ComponentId 'eng-hip' -ExitCode $E).Message } $wordingCase.exit
        Check ($autoText -like '*FastLLM tries the Vulkan setup instead.' -and $autoText -notlike '*does not switch to Vulkan on its own*' -and $explicitText -like '*FastLLM does not switch to Vulkan on its own.*') "$($wordingCase.label): the message for an automatic choice no longer says it does not switch; for an explicit recipe it still does"
    }

    $httpHost=New-Object Bitworks.FastLlm.ProcessHost
    try {
        $listener=New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback,0)
        $listener.Start();$port=$listener.LocalEndpoint.Port
        $conflictPlan=[pscustomobject]@{
            enginePath='must-not-execute';serverArguments=@();endpoint="http://127.0.0.1:$port/v1"
            hardwareFingerprint='synthetic';engineVersion='test';model=[pscustomobject]@{id='test';sha256=('0'*64)}
        }
        $caught=$false
        try { & $module { param($P,$R) Invoke-FastLlmSupervisedServer $P $R } $conflictPlan (Join-Path $temp 'conflict') }
        catch { $caught=$true }
        finally { $listener.Stop() }
        Check ($caught -and (Get-FastLlmStatus (Join-Path $temp 'conflict')).phase -eq 'failed') 'occupied port fails before spawning an engine'
        $info=New-Object Diagnostics.ProcessStartInfo
        $info.FileName=(Get-Process -Id $PID).Path
        $info.Arguments=& $module {param($A) Join-FastLlmProcessArguments $A} @('-NoLogo','-NoProfile','-File',(Join-Path $PSScriptRoot 'helpers/mock-server.ps1'),'-Port',"$port",'-Mode','ok')
        $httpHost.Start($info)
        $healthy=$false
        for($attempt=0;$attempt -lt 1200;$attempt++){
            try{$healthy=[Bitworks.FastLlm.LoopbackHttp]::Request("http://127.0.0.1:$port/health",$null,200,1000).Status -eq 200}catch{}
            if($healthy){break};Start-Sleep -Milliseconds 100
        }
        Check $healthy 'HTTP transport mock is ready'
        $abandoned=New-Object Net.Sockets.TcpClient
        $abandoned.Connect('127.0.0.1',$port)
        $abandoned.Client.LingerState=New-Object Net.Sockets.LingerOption($true,0)
        try {
            $request=[Text.Encoding]::ASCII.GetBytes("GET /health HTTP/1.1`r`nHost: 127.0.0.1`r`nConnection: close`r`n`r`n")
            $stream=$abandoned.GetStream()
            $stream.Write($request,0,$request.Length)
        } finally { $abandoned.Close() }
        $healthyAfterReset=$false
        for($attempt=0;$attempt -lt 100;$attempt++){
            try{$healthyAfterReset=[Bitworks.FastLlm.LoopbackHttp]::Request("http://127.0.0.1:$port/health",$null,200,1000).Status -eq 200}catch{}
            if($healthyAfterReset){break};Start-Sleep -Milliseconds 100
        }
        Check ($healthyAfterReset -and -not $httpHost.Process.HasExited) 'mock survives an abruptly reset health client'
        $soakState=[pscustomobject]@{runId='synthetic';active=$true;phase='ready';endpoint="http://127.0.0.1:$port/v1";modelId='test-model';recipe=[pscustomobject]@{contextSize=1024}}
        $soak=& $module {param($S) Invoke-FastLlmApiSoakCore -State $S -ReadState { $S } -MinimumCycles 2 -DurationSeconds 0} $soakState
        Check ($soak.completed -and $soak.completedCycles -eq 2) ('API soak exercises real HTTP without storing generated text' + $(if (-not $soak.completed) { " [failure=$($soak.failureCode) type=$($soak.failureType) cycles=$($soak.completedCycles) elapsed=$([int]$soak.elapsedSeconds)s]" }))
        $soak=& $module {param($S) Invoke-FastLlmApiSoakCore -State $S -ReadState { [pscustomobject]@{runId='other';phase='ready';active=$true} } -MinimumCycles 2 -DurationSeconds 0} $soakState
        Check (-not $soak.completed -and $soak.completedCycles -eq 0) 'API soak stops on a changed supervisor run'
        Check ([Bitworks.FastLlm.LoopbackHttp]::Request("http://127.0.0.1:$port/redirect",$null,1000,1000).Status -eq 302) 'HTTP client never follows a remote redirect'
        Throws { [Bitworks.FastLlm.LoopbackHttp]::Request("http://127.0.0.1:$port/oversize",$null,1000,1048576) } 'exceeds limit'
    } finally { $httpHost.Dispose() }

    # A separate child avoids a prior aborted oversized response changing this test.
    $stallHost=New-Object Bitworks.FastLlm.ProcessHost
    try {
        $stallHost.Start($info)
        $healthy=$false
        for($attempt=0;$attempt -lt 1200;$attempt++){
            try{$healthy=[Bitworks.FastLlm.LoopbackHttp]::Request("http://127.0.0.1:$port/health",$null,200,1000).Status -eq 200}catch{}
            if($healthy){break};Start-Sleep -Milliseconds 100
        }
        Check $healthy 'deadline transport mock is ready'
        $elapsed=[Diagnostics.Stopwatch]::StartNew();$caught=$false
        try { [Bitworks.FastLlm.LoopbackHttp]::Request("http://127.0.0.1:$port/stall",$null,200,1000) } catch { $caught=$true }
        Check ($caught -and $elapsed.Elapsed.TotalSeconds -lt 5) 'a stalled HTTP request is bounded by its whole-request deadline'
    } finally { $stallHost.Dispose() }
    # ================= the one child-environment builder, the HIP device list, and the typed HIP failures =================
    $envSandbox=[pscustomobject]@{appData='C:\sandbox\appdata';programData='C:\sandbox\programdata'}
    $inherited=@('PATH','HOME','HIP_VISIBLE_DEVICES','HSA_OVERRIDE_GFX_VERSION','ROCR_VISIBLE_DEVICES','ROCM_PATH','ROCBLAS_LAYER','GGML_VK_VISIBLE_DEVICES','LLAMA_ARG_PORT','VK_ICD_FILENAMES','HF_TOKEN','CUDA_VISIBLE_DEVICES','GPU_DEVICE_ORDINAL','HIPBLASLT_TENSILE_LIBPATH','AMD_LOG_LEVEL','GPU_MAX_HW_QUEUES','Hip_Path_Lower','USERPROFILE')
    $vulkanEnvPlan=[pscustomobject]@{backend='Vulkan';enginePath='C:\fl\engines\b10698\vulkan\llama-server.exe'}
    $hipEnvPlan=[pscustomobject]@{backend='hip';enginePath='C:\fl\components\engine\llama.cpp-hip-b11658\b11658\llama-server.exe';runtimeRoots=@('C:\fl\components\runtime\amd-rocm-gfx1100-10.0.0\10.0.0\bin')}
    $vulkanEnv=& $module { param($P,$S,$I) Get-FastLlmEngineEnvironment -Plan $P -Sandbox $S -InheritedNames $I -SystemRoot 'C:\Windows' } $vulkanEnvPlan $envSandbox $inherited
    Check (($vulkanEnv.set.Keys -join ',') -ceq 'APPDATA,PROGRAMDATA,PATH' -and $vulkanEnv.set['PATH'] -ceq 'C:\fl\engines\b10698\vulkan;C:\Windows\System32;C:\Windows' -and $vulkanEnv.set['APPDATA'] -ceq 'C:\sandbox\appdata' -and $vulkanEnv.set['PROGRAMDATA'] -ceq 'C:\sandbox\programdata') 'Vulkan environment is unchanged: APPDATA, PROGRAMDATA and PATH = engine dir;System32;SystemRoot, and no BAR variable by default'
    Check (($vulkanEnv.remove -join ',') -ceq 'HIP_VISIBLE_DEVICES,HSA_OVERRIDE_GFX_VERSION,ROCM_PATH,ROCBLAS_LAYER,GGML_VK_VISIBLE_DEVICES,LLAMA_ARG_PORT,VK_ICD_FILENAMES,HF_TOKEN,CUDA_VISIBLE_DEVICES,GPU_DEVICE_ORDINAL,Hip_Path_Lower') 'Vulkan scrub removes the same names as before plus the device-ordinal variables (ROCR_ names are not in the shared scrub list)'
    $inheritedWithKey=@($inherited)+@('LLAMA_API_KEY')
    $testKeyText='fl-'+('A'*43)
    $testKeyHolder=New-Object Security.SecureString; foreach($c in $testKeyText.ToCharArray()){$testKeyHolder.AppendChar($c)}; $testKeyHolder.MakeReadOnly()
    $vulkanKeyEnv=& $module { param($P,$S,$I,$K) Get-FastLlmEngineEnvironment -Plan $P -Sandbox $S -InheritedNames $I -SystemRoot 'C:\Windows' -ApiKeyHolder $K } $vulkanEnvPlan $envSandbox $inheritedWithKey $testKeyHolder
    Check ($vulkanKeyEnv.set['LLAMA_API_KEY'] -ceq $testKeyText -and @($vulkanKeyEnv.remove) -ccontains 'LLAMA_API_KEY') 'the environment builder adds the run key to the server child only after scrubbing an inherited LLAMA_API_KEY'
    $vulkanNoKeyEnv=& $module { param($P,$S,$I) Get-FastLlmEngineEnvironment -Plan $P -Sandbox $S -InheritedNames $I -SystemRoot 'C:\Windows' } $vulkanEnvPlan $envSandbox $inheritedWithKey
    Check (-not $vulkanNoKeyEnv.set.Contains('LLAMA_API_KEY') -and @($vulkanNoKeyEnv.remove) -ccontains 'LLAMA_API_KEY') 'without a key (the device probe and every default start) LLAMA_API_KEY is scrubbed and never set'
    $vulkanBarEnv=& $module { param($P,$S,$I) Get-FastLlmEngineEnvironment -Plan $P -Sandbox $S -InheritedNames $I -VulkanBarMitigation -SystemRoot 'C:\Windows' } $vulkanEnvPlan $envSandbox $inherited
    $barName=& $module { $script:FastLlmVulkanBarMitigationVariable }
    Check (($vulkanBarEnv.set.Keys -join ',') -ceq "APPDATA,PROGRAMDATA,PATH,$barName" -and $vulkanBarEnv.set[$barName] -ceq '1') 'Vulkan environment gets the BAR variable only when the mitigation is requested'
    $hipEnv=& $module { param($P,$S,$I) Get-FastLlmEngineEnvironment -Plan $P -Sandbox $S -InheritedNames $I -SystemRoot 'C:\Windows' } $hipEnvPlan $envSandbox $inherited
    Check ($hipEnv.set['PATH'] -ceq 'C:\fl\components\engine\llama.cpp-hip-b11658\b11658;C:\fl\components\runtime\amd-rocm-gfx1100-10.0.0\10.0.0\bin;C:\Windows\System32;C:\Windows') 'HIP PATH is exactly <engine dir>;<runtime roots>;System32;SystemRoot (the engine dir is the application directory, which Windows searches first, then System32 and the Windows directory, and PATH after those: PATH orders only its own entries)'
    Check (($hipEnv.set.Keys -join ',') -ceq 'APPDATA,PROGRAMDATA,PATH') 'HIP environment sets only APPDATA, PROGRAMDATA and PATH'
    $hipBarEnv=& $module { param($P,$S,$I) Get-FastLlmEngineEnvironment -Plan $P -Sandbox $S -InheritedNames $I -VulkanBarMitigation -SystemRoot 'C:\Windows' } $hipEnvPlan $envSandbox $inherited
    Check (-not $hipBarEnv.set.Contains($barName) -and ($hipBarEnv.set.Keys -join ',') -ceq 'APPDATA,PROGRAMDATA,PATH') 'a HIP plan never receives the BAR variable, even when the caller asks for it'
    Check (@($hipEnv.set.Keys | Where-Object { $_ -like 'HIP_*' -or $_ -like 'ROC*' -or $_ -like 'HSA_*' }).Count -eq 0) 'no HIP_, ROC or HSA_ variable is ever set for a HIP child'
    foreach($hipOnly in @('HIPBLASLT_TENSILE_LIBPATH','AMD_LOG_LEVEL','GPU_MAX_HW_QUEUES')) {
        Check (($hipEnv.remove -contains $hipOnly) -and -not ($vulkanEnv.remove -contains $hipOnly)) "the HIP child scrubs $hipOnly and the Vulkan child is left as it was"
    }
    $emptyRootThrew=$false;$emptyRootEnv=$null
    try { $emptyRootEnv=& $module { param($P,$S) Get-FastLlmEngineEnvironment -Plan $P -Sandbox $S -SystemRoot '' } $hipEnvPlan $envSandbox } catch { $emptyRootThrew=$true }
    Check ($emptyRootThrew -or ($null -ne $emptyRootEnv -and $emptyRootEnv.set.Contains('PATH') -and $emptyRootEnv.set['PATH'] -like '*System32*')) 'an empty SystemRoot never leaves the inherited PATH in place: PATH is rebuilt from the Windows directory or the build fails closed'
    $runtimeTextForRoot=[IO.File]::ReadAllText((Join-Path $root 'src/FastLlm.Runtime.ps1'))
    Check ($runtimeTextForRoot.Contains("[Environment]::GetFolderPath('Windows')") -and $runtimeTextForRoot.Contains('the engine search path cannot be built')) 'the empty-SystemRoot fallback asks Windows for its directory and otherwise throws'
    foreach($mustGo in @('HIP_VISIBLE_DEVICES','HSA_OVERRIDE_GFX_VERSION','ROCR_VISIBLE_DEVICES','ROCM_PATH','ROCBLAS_LAYER','GGML_VK_VISIBLE_DEVICES','LLAMA_ARG_PORT','HF_TOKEN','CUDA_VISIBLE_DEVICES','GPU_DEVICE_ORDINAL')) {
        Check ($hipEnv.remove -contains $mustGo) "the HIP child scrubs the inherited $mustGo"
    }
    Check (-not ($hipEnv.remove -contains 'PATH') -and -not ($hipEnv.remove -contains 'USERPROFILE')) 'the scrub does not remove variables outside its list'
    $twoRootsPlan=[pscustomobject]@{backend='hip';enginePath='C:\e\llama-server.exe';runtimeRoots=@('C:\r1\bin','C:\r2\bin')}
    $twoRootsEnv=& $module { param($P,$S) Get-FastLlmEngineEnvironment -Plan $P -Sandbox $S -SystemRoot 'D:\Win' } $twoRootsPlan $envSandbox
    Check ($twoRootsEnv.set['PATH'] -ceq 'C:\e;C:\r1\bin;C:\r2\bin;D:\Win\System32;D:\Win') 'several runtime roots keep their chain order between the engine dir and System32'
    # The builder is applied to a real ProcessStartInfo by the one wrapper that both the probe and the launch call.
    $startInfo=New-Object Diagnostics.ProcessStartInfo
    $startInfo.EnvironmentVariables['HIP_VISIBLE_DEVICES']='1';$startInfo.EnvironmentVariables['ROCR_VISIBLE_DEVICES']='1';$startInfo.EnvironmentVariables['GGML_VK_X']='1'
    & $module { param($I,$P,$S) Initialize-FastLlmEngineStartInfo -StartInfo $I -Plan $P -Sandbox $S -VulkanBarMitigation } $startInfo $hipEnvPlan $envSandbox
    Check (-not $startInfo.EnvironmentVariables.ContainsKey('HIP_VISIBLE_DEVICES') -and -not $startInfo.EnvironmentVariables.ContainsKey('ROCR_VISIBLE_DEVICES') -and -not $startInfo.EnvironmentVariables.ContainsKey('GGML_VK_X') -and -not $startInfo.EnvironmentVariables.ContainsKey($barName) -and $startInfo.EnvironmentVariables['APPDATA'] -ceq 'C:\sandbox\appdata') 'Initialize-FastLlmEngineStartInfo applies the scrub and the sets to a ProcessStartInfo (HIP, BAR requested and ignored)'
    $moduleText=[IO.File]::ReadAllText((Join-Path $root 'src/FastLlm.psm1'))
    $runtimeText=[IO.File]::ReadAllText((Join-Path $root 'src/FastLlm.Runtime.ps1'))
    Check ($moduleText.Contains('Initialize-FastLlmEngineStartInfo -StartInfo $startInfo -Plan $probePlan') -and $runtimeText.Contains('Initialize-FastLlmEngineStartInfo -StartInfo $info -Plan $Plan') -and -not $moduleText.Contains("EnvironmentVariables['PATH']") -and -not $moduleText.Contains("EnvironmentVariables['APPDATA']") -and -not $runtimeText.Contains('$info.EnvironmentVariables[''PATH'']')) 'the device probe and the server launch both build their environment through the one function (no second copy of the PATH or scrub code)'

    # The real b11658 device list on an RX 7900 XTX PC, parsed by the existing parser and matched by name and VRAM.
    $realList="Available devices:`r`n  ROCm0: AMD Radeon RX 7900 XTX (24560 MiB, 24411 MiB free)`r`n"
    $realDevices=@(ConvertFrom-LlamaDeviceList -Text $realList -Backend ROCm)
    Check ($realDevices.Count -eq 1 -and $realDevices[0].device -ceq 'ROCm0' -and $realDevices[0].name -ceq 'AMD Radeon RX 7900 XTX' -and $realDevices[0].vramMiB -eq 24560 -and $realDevices[0].freeVramMiB -eq 24411 -and $realDevices[0].isAmd -and -not $realDevices[0].isIntegrated) 'the real b11658 --list-devices line parses to ROCm0 with name, total and free VRAM'
    $realSelected=@(& $module { param($A,$D) Resolve-FastLlmHipSelectedAdapters -Adapters $A -Devices $D -ComponentId 'llama.cpp-hip-b11658' } @([pscustomobject]@{device='Vulkan0';name='AMD Radeon RX 7900 XTX';vramMiB=24560;freeVramMiB=23737}) $realDevices)
    Check ($realSelected.Count -eq 1 -and $realSelected[0].device -ceq 'ROCm0') 'the real device line matches the Vulkan-probed RX 7900 XTX'
    $twoCards=@(ConvertFrom-LlamaDeviceList -Text "Available devices:`n  ROCm0: AMD Radeon RX 7900 XTX (24560 MiB, 24411 MiB free)`n  ROCm1: AMD Radeon RX 7900 XTX (24560 MiB, 24411 MiB free)" -Backend ROCm)
    $twinCode=$null
    try { & $module { param($A,$D) Resolve-FastLlmHipSelectedAdapters -Adapters $A -Devices $D -ComponentId 'c' } @([pscustomobject]@{device='Vulkan0';name='AMD Radeon RX 7900 XTX';vramMiB=24560}) $twoCards | Out-Null } catch { $twinCode=$_.Exception.Data['FastLlmFailureCode'] }
    Check ($twoCards.Count -eq 2 -and $twinCode -ceq 'hip-device-ambiguous') 'two identical cards in a real-format list: hip-device-ambiguous'
    $mixed=@(ConvertFrom-LlamaDeviceList -Text "Available devices:`n  ROCm0: AMD Radeon(TM) Graphics (512 MiB, 400 MiB free)`n  ROCm1: AMD Radeon RX 7900 XTX (24560 MiB, 24411 MiB free)" -Backend ROCm)
    $mixedSelected=@(& $module { param($A,$D) Resolve-FastLlmHipSelectedAdapters -Adapters $A -Devices $D -ComponentId 'c' } @([pscustomobject]@{device='Vulkan0';name='AMD Radeon RX 7900 XTX';vramMiB=24560}) $mixed)
    Check ($mixed.Count -eq 2 -and $mixed[0].isIntegrated -and $mixedSelected[0].device -ceq 'ROCm1') 'an iGPU plus a dGPU in a real-format list: the dGPU is picked by name and VRAM'

    # Typed HIP launch failures (the supervisor and the probe both use this factory). The reason is never RuntimeCheckFailed: recovery would re-plan onto Vulkan.
    function Get-HipFailure($ExitCode,$NativeError) { & $module { param($E,$N) if ($null -ne $N) { New-FastLlmHipLaunchFailure -ComponentId 'llama.cpp-hip-b11658' -NativeErrorCode $N } else { New-FastLlmHipLaunchFailure -ComponentId 'llama.cpp-hip-b11658' -ExitCode $E } } $ExitCode $NativeError }
    $blockedExit=Get-HipFailure -1073740760 $null
    Check ($null -ne $blockedExit -and $blockedExit.Data['FastLlmFailureCode'] -ceq 'hip-dll-blocked' -and $blockedExit.Data['FastLlmReason'] -ceq 'HipDllFailed' -and $blockedExit.Message -like 'hip-dll-blocked:*' -and $blockedExit.Message -like "*llama.cpp-hip-b11658*" -and $blockedExit.Message -like '*server was stopped*' -and $blockedExit.Message -like '*Vulkan*') 'exit status 0xC0000428 (STATUS_INVALID_IMAGE_HASH) is hip-dll-blocked, naming the component, saying the server was stopped and pointing at the Vulkan setup'
    Check ($runtimeText.Contains("`$state.selectedDeviceIdentity = [ordered]@{ status = 'not-applicable'; reason = 'hip-lane' }") -and $runtimeText.Contains('if (-not $isHipPlan) { $state.selectedDeviceIdentity=ConvertFrom-FastLlmSelectedDeviceIdentity')) 'a HIP status records the selected-device identity as not applicable instead of a misleading Vulkan-name failure'
    foreach($nativeError in @(4551,1260,577)) {
        $blockedStart=Get-HipFailure $null $nativeError
        Check ($null -ne $blockedStart -and $blockedStart.Data['FastLlmFailureCode'] -ceq 'hip-dll-blocked') "Win32 error $nativeError from the process start is hip-dll-blocked"
    }
    $missingDll=Get-HipFailure -1073741515 $null
    Check ($null -ne $missingDll -and $missingDll.Data['FastLlmFailureCode'] -ceq 'hip-dll-missing' -and $missingDll.Data['FastLlmReason'] -ceq 'HipDllFailed' -and $missingDll.Message -like '*llama.cpp-hip-b11658*' -and $missingDll.Message -like '*Vulkan*') 'exit status 0xC0000135 (STATUS_DLL_NOT_FOUND) is hip-dll-missing, naming the component'
    foreach($ordinary in @(0,1,-1073741819,3,5)) { Check ($null -eq (Get-HipFailure $ordinary $null)) "exit status $ordinary is not a DLL failure" }
    Check ($null -eq (Get-HipFailure $null 5)) 'an unrelated Win32 error from the process start is not a DLL failure'
    Check ($runtimeText.Contains("New-FastLlmHipLaunchFailure -ComponentId `$hipComponentId -ExitCode ([int] `$hostProcess.Process.ExitCode)") -and $runtimeText.Contains("New-FastLlmHipLaunchFailure -ComponentId `$hipComponentId -NativeErrorCode") -and $moduleText.Contains('New-FastLlmHipLaunchFailure -ComponentId $ComponentId -ExitCode') -and $moduleText.Contains('New-FastLlmHipLaunchFailure -ComponentId $ComponentId -NativeErrorCode')) 'the supervisor (early exit and process start) and the device probe (exit and start) all use the typed factory'
    Check ($runtimeText -match "elseif \(\`$_\.Exception\.Data\['FastLlmReason'\] -ceq 'HipDllFailed'\)") 'the supervisor keeps the typed code and its non-recoverable reason out of the RuntimeCheckFailed branch'

    Check ($moduleText.Contains("if (`$_.Exception.Data['FastLlmFailureCode']) { throw }")) 'the HIP device probe rethrows its own typed failure instead of turning it into an empty device list'
    # The real probe against a stand-in engine (a batch file that exits with a chosen status; Windows only).
    if ($env:OS -eq 'Windows_NT') {
        function Invoke-StandInProbe([string]$Name,[int]$ExitCode,[switch]$Hip) {
            $probeDir=Join-Path $temp $Name
            New-Item -ItemType Directory -Path $probeDir -Force | Out-Null
            $standIn=Join-Path $probeDir 'llama-server.cmd'
            [IO.File]::WriteAllText($standIn,"@exit /b $ExitCode`r`n",(New-Object Text.ASCIIEncoding))
            $probeArguments=@{EnginePath=$standIn;Backend='ROCm';InstallRoot=$probeDir;TimeoutSeconds=20}
            if($Hip){$probeArguments.Hip=$true;$probeArguments.RuntimeRoots=@();$probeArguments.ComponentId='llama.cpp-hip-b11658'}
            $probeFailure=$null;$probeDevices=$null
            try { $probeDevices=@(Invoke-FastLlmDeviceProbe @probeArguments) } catch { $probeFailure=$_.Exception }
            return [pscustomobject]@{failure=$probeFailure;devices=$probeDevices}
        }
        $probeBlocked=Invoke-StandInProbe 'probe-blocked' -1073740760 -Hip
        Check ($null -ne $probeBlocked.failure -and $probeBlocked.failure.Data['FastLlmFailureCode'] -ceq 'hip-dll-blocked') 'the real HIP device probe turns an engine exit of 0xC0000428 into hip-dll-blocked, not an empty list'
        $probeMissing=Invoke-StandInProbe 'probe-missing' -1073741515 -Hip
        Check ($null -ne $probeMissing.failure -and $probeMissing.failure.Data['FastLlmFailureCode'] -ceq 'hip-dll-missing') 'the real HIP device probe turns an engine exit of 0xC0000135 into hip-dll-missing'
        $probeOrdinary=Invoke-StandInProbe 'probe-ordinary' 3 -Hip
        Check ($null -ne $probeOrdinary.failure -and $probeOrdinary.failure.Data['FastLlmFailureCode'] -ceq 'hip-backend-unavailable' -and $probeOrdinary.failure.Message -like '*status 3*') 'any other failing exit of the HIP probe is hip-backend-unavailable, not an empty device list'
        & $module { function script:Get-FastLlmSmartAppControlState { 'off' } }
        try {
            $noneDir=Join-Path $temp 'probe-none'
            New-Item -ItemType Directory -Path $noneDir -Force | Out-Null
            $noneEngine=Join-Path $noneDir 'llama-server.cmd'
            [IO.File]::WriteAllText($noneEngine,"@echo Available devices:`r`n@echo   (none)`r`n@exit /b 0`r`n",(New-Object Text.ASCIIEncoding))
            $noneFailure=$null;try { Invoke-FastLlmDeviceProbe -EnginePath $noneEngine -Backend ROCm -InstallRoot $noneDir -TimeoutSeconds 20 -Hip -RuntimeRoots @() -ComponentId 'llama.cpp-hip-b11658' | Out-Null } catch { $noneFailure=$_.Exception }
            Check ($null -ne $noneFailure -and $noneFailure.Data['FastLlmFailureCode'] -ceq 'hip-backend-unavailable') 'the real b11658 output of a HIP engine that cannot load its backend (exit 0, "(none)") is hip-backend-unavailable'
            $slowStarted=Get-Date
            $slowDir=Join-Path $temp 'probe-slow'
            New-Item -ItemType Directory -Path $slowDir -Force | Out-Null
            $slowEngine=Join-Path $slowDir 'llama-server.cmd'
            [IO.File]::WriteAllText($slowEngine,"@ping -n 8 127.0.0.1 >nul`r`n@exit /b 0`r`n",(New-Object Text.ASCIIEncoding))
            $slowFailure=$null;try { Invoke-FastLlmDeviceProbe -EnginePath $slowEngine -Backend ROCm -InstallRoot $slowDir -TimeoutSeconds 1 -Hip -RuntimeRoots @() -ComponentId 'llama.cpp-hip-b11658' | Out-Null } catch { $slowFailure=$_.Exception }
            Check ($null -ne $slowFailure -and $slowFailure.Data['FastLlmFailureCode'] -ceq 'hip-backend-unavailable' -and $slowFailure.Message -like '*in time*') 'a HIP probe that times out is hip-backend-unavailable'
            # The stand-in is a .cmd whose ping child outlives the probe's kill of cmd.exe (the real engine is one process) and holds the
            # folder; wait for that child so the cleanup can delete it. Bounded: the stand-in pings for about 7 s.
            $slowDeadline=[DateTime]::UtcNow.AddSeconds(20)
            while ([DateTime]::UtcNow -lt $slowDeadline -and @(Get-Process -Name ping -ErrorAction SilentlyContinue | Where-Object { try { $_.StartTime -gt $slowStarted } catch { $false } }).Count -gt 0) { Start-Sleep -Milliseconds 250 }
        } finally { & $module { Remove-Item -Path Function:script:Get-FastLlmSmartAppControlState -ErrorAction SilentlyContinue } }
        # A healthy HIP engine through the real probe: exactly the two lines b11658 prints, no child process left holding the folder.
        $healthyDir=Join-Path $temp 'probe-healthy'
        New-Item -ItemType Directory -Path $healthyDir -Force | Out-Null
        $healthyEngine=Join-Path $healthyDir 'llama-server.cmd'
        [IO.File]::WriteAllText($healthyEngine,"@echo Available devices:`r`n@echo   ROCm0: AMD Radeon RX 7900 XTX (24560 MiB, 24411 MiB free)`r`n@exit /b 0`r`n",(New-Object Text.ASCIIEncoding))
        $healthyDevices=@(Invoke-FastLlmDeviceProbe -EnginePath $healthyEngine -Backend ROCm -InstallRoot $healthyDir -TimeoutSeconds 20 -Hip -RuntimeRoots @() -ComponentId 'llama.cpp-hip-b11658')
        Check ($healthyDevices.Count -eq 1 -and $healthyDevices[0].device -ceq 'ROCm0' -and $healthyDevices[0].name -ceq 'AMD Radeon RX 7900 XTX' -and $healthyDevices[0].vramMiB -eq 24560 -and $healthyDevices[0].freeVramMiB -eq 24411) 'a healthy HIP engine through the real probe yields exactly one parsed ROCm0 device with its name and totals'
        $probeVulkan=Invoke-StandInProbe 'probe-vulkan' -1073740760
        Check ($null -eq $probeVulkan.failure -and $probeVulkan.devices.Count -eq 0) 'the non-HIP probe is unchanged: the same exit is an empty list, never a typed failure'
    }
    else { Write-Host 'SKIP: the stand-in engine probe needs a Windows child process' }

    # Call-site pin: the self-test failure is built through the helper at the call site, and the old inline text exists only inside the helper.
    Check ($runtimeText.Contains("-Code 'self-test-failed' -Message (Get-FastLlmSelfTestFailureText -Reasons @(`$selfTestResult.reasons) -Plan `$Plan)") -and ([regex]::Matches($runtimeText, [regex]::Escape('FastLLM tries the next cached setup.'))).Count -eq 1) 'the self-test failure at its call site uses the plan-aware helper (the old inline text is gone)'
    # The HIP backend-unavailable / SAC-evidenced block factory (the Smart App Control read is seamed).
    function Get-HipBackendFailure([string]$Sac,[string]$Cause,$ExitCode=$null) {
        & $module { param($S) function script:Get-FastLlmSmartAppControlState { $script:sacForTest }; $script:sacForTest=$S } $Sac
        try { & $module { param($C,$X) New-FastLlmHipBackendFailure -ComponentId 'llama.cpp-hip-b11658' -Cause $C -ExitCode $X } $Cause $ExitCode }
        finally { & $module { Remove-Item -Path Function:script:Get-FastLlmSmartAppControlState -ErrorAction SilentlyContinue } }
    }
    $sacOn=Get-HipBackendFailure 'enforced' 'no-device'
    Check ($sacOn.Data['FastLlmFailureCode'] -ceq 'hip-dll-blocked' -and $sacOn.Data['FastLlmReason'] -ceq 'HipDllFailed' -and $sacOn.Message -like '*Smart App Control*unsigned*' -and $sacOn.Message -like '*Vulkan*' -and $sacOn.Message -like '*llama.cpp-hip-b11658*') 'no ROCm device with Smart App Control enforcement on is hip-dll-blocked, saying the AMD runtime DLLs are unsigned'
    foreach($sac in @('off','unknown')) {
        $unavailable=Get-HipBackendFailure $sac 'no-device'
        Check ($unavailable.Data['FastLlmFailureCode'] -ceq 'hip-backend-unavailable' -and $unavailable.Data['FastLlmReason'] -cne 'RuntimeCheckFailed' -and $unavailable.Message -like '*Smart App Control or WDAC*' -and $unavailable.Message -like '*driver*' -and $unavailable.Message -like '*Reinstall*' -and $unavailable.Message -like '*Vulkan setup*' -and $unavailable.Message -like '*Nothing was started*') "no ROCm device with Smart App Control $sac is hip-backend-unavailable, naming the causes and the way out"
    }
    foreach($other in @(@{cause='timeout';text='*in time*'},@{cause='exit';text='*status 7*'},@{cause='start';text='*could not be started*'})) {
        $notBlocked=Get-HipBackendFailure 'enforced' $other.cause 7
        Check ($notBlocked.Data['FastLlmFailureCode'] -ceq 'hip-backend-unavailable' -and $notBlocked.Message -like $other.text) "a probe $($other.cause) stays hip-backend-unavailable even with Smart App Control enforced (no evidence of a block)"
    }
    Check ($runtimeText.Contains("HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy") -and $runtimeText.Contains('VerifiedAndReputablePolicyState') -and $runtimeText.Contains('-eq 1) { return ''enforced'' }')) 'the Smart App Control read is the read-only CI policy value, 1 meaning enforcement'
    Check (($moduleText.Contains('-Cause timeout')) -and $moduleText.Contains('-Cause no-device') -and $moduleText.Contains('if ($Hip -and @($probedDevices | Where-Object') -and $moduleText.Contains('-Cause exit') -and $moduleText.Contains('-Cause start')) 'the HIP probe maps a timeout, an empty device list, a failing exit and a failed start to the typed backend failure'
    # Plan-keyed no-recovery and the self-test text.
    $planKey={ param($P) & $module { param($X) Test-FastLlmPlanOnEngineComponent -Plan $X } $P }
    Check ((& $planKey ([pscustomobject]@{engineComponentId='x'})) -and (& $planKey ([pscustomobject]@{backend='hip'})) -and -not (& $planKey ([pscustomobject]@{backend='Vulkan'})) -and -not (& $planKey ([pscustomobject]@{backend='Vulkan';engineComponentId=$null}))) 'a plan runs on an engine component when it names one or its backend is hip'
    $textFor={ param($P) & $module { param($X) Get-FastLlmSelfTestFailureText -Reasons @('slow','bad') -Plan $X } $P }
    Check ((& $textFor ([pscustomobject]@{backend='Vulkan'})) -ceq 'Self-test failed (slow, bad). The server was stopped; FastLLM tries the next cached setup.') 'the self-test failure text for a Vulkan plan is unchanged (recovery can run)'
    Check ((& $textFor ([pscustomobject]@{backend='hip';engineComponentId='x'})) -ceq 'Self-test failed (slow, bad). The server was stopped; FastLLM does not switch to another setup on its own.') 'the self-test failure text for an engine component plan does not promise a recovery that cannot run'

    # Supervised start of a HIP plan against a stand-in engine that exits at once (Windows only: a real child process with a chosen exit status).
    if ($env:OS -eq 'Windows_NT') {
        & $module { Initialize-FastLlmProcessHost }
        function Invoke-HipEarlyExit([string]$Name,[int]$ExitCode,[string]$Binding='off') {
            $hipRun=Join-Path $temp $Name
            New-Item -ItemType Directory -Path $hipRun -Force | Out-Null
            $hipListener=New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback,0);$hipListener.Start();$hipPort=$hipListener.LocalEndpoint.Port;$hipListener.Stop()
            $hipPlan=[pscustomobject]@{enginePath=$env:ComSpec;serverArguments=@('/c','exit',"$ExitCode");endpoint="http://127.0.0.1:$hipPort/v1";backend='hip';engineComponentId='llama.cpp-hip-b11658';runtimeRoots=@()
                selectedAdapters=@([pscustomobject]@{device='ROCm0';name='AMD Radeon RX 7900 XTX';vramMiB=24560});hardwareFingerprint='synthetic';engineVersion='b11658';model=[pscustomobject]@{id='test-model';contextSize=1024;sha256=('0'*64)}}
            $hipLock=Enter-FastLlmOperation $hipRun
            $hipFailure=$null
            try {
                $hipOptions=@{Plan=$hipPlan;InstallRoot=$hipRun;LoadTimeoutSeconds=90}
                if($Binding -cne 'off'){$hipOptions.DeviceBinding=$Binding}
                try { & $module { param($O) Invoke-FastLlmSupervisedServer @O } $hipOptions | Out-Null } catch { $hipFailure=$_.Exception }
            } finally { $hipLock.Dispose() }
            return [pscustomobject]@{failure=$hipFailure;state=(Get-FastLlmStatus $hipRun)}
        }
        $blockedRun=Invoke-HipEarlyExit 'hip-blocked' -1073740760
        Check ($null -ne $blockedRun.failure -and $blockedRun.failure.Data['FastLlmFailureCode'] -ceq 'hip-dll-blocked' -and $blockedRun.failure.Data['FastLlmReason'] -ceq 'HipDllFailed' -and $blockedRun.state.phase -ceq 'failed' -and $blockedRun.state.failureCode -ceq 'hip-dll-blocked') 'a HIP server that exits with 0xC0000428 before readiness fails the start hip-dll-blocked (status failed, code recorded, never RuntimeCheckFailed)'
        $missingRun=Invoke-HipEarlyExit 'hip-missing' -1073741515
        Check ($null -ne $missingRun.failure -and $missingRun.failure.Data['FastLlmFailureCode'] -ceq 'hip-dll-missing' -and $missingRun.state.failureCode -ceq 'hip-dll-missing') 'a HIP server that exits with 0xC0000135 before readiness fails the start hip-dll-missing'
        $genericRun=Invoke-HipEarlyExit 'hip-generic' 3
        Check ($null -ne $genericRun.failure -and $genericRun.failure.Message -like '*exited before readiness*' -and $null -eq $genericRun.failure.Data['FastLlmFailureCode'] -and $genericRun.state.failureCode -ceq 'startup-or-runtime-check-failed') 'any other early exit of a HIP server keeps the generic failure'
        Check ($genericRun.state.engineComponentId -ceq 'llama.cpp-hip-b11658' -and $genericRun.state.engineExecutable -ceq $env:ComSpec -and $genericRun.state.vulkanMemoryPolicy.effective -ceq 'not-applicable' -and $genericRun.state.barGuidance.shown -eq $false -and $genericRun.state.processIdentity.pid -gt 0 -and $genericRun.state.selectedDeviceIdentity.status -ceq 'not-applicable' -and $genericRun.state.selectedDeviceIdentity.reason -ceq 'hip-lane') 'status.json records the HIP component and executable, a not-applicable Vulkan memory policy and no BAR guidance'
        $recordRun=Invoke-HipEarlyExit 'hip-record' 3 'record'
        Check ($recordRun.state.deviceBinding.status -ceq 'not-applicable' -and $recordRun.state.identityRecord -ceq 'not-applicable' -and $recordRun.state.failureCode -ceq 'startup-or-runtime-check-failed') '-DeviceBinding record on a HIP plan records not-applicable and captures no Vulkan identity'
        $enforceRun=Invoke-HipEarlyExit 'hip-enforce' 3 'enforce'
        Check ($null -ne $enforceRun.failure -and $enforceRun.failure.Data['FastLlmFailureCode'] -ceq 'device-binding-unsupported-backend' -and $enforceRun.failure.Data['FastLlmReason'] -ceq 'DeviceBindingFailed' -and $enforceRun.state.failureCode -ceq 'device-binding-unsupported-backend' -and $null -eq $enforceRun.state.processIdentity) '-DeviceBinding enforce on a HIP plan fails device-binding-unsupported-backend before any server process is spawned (positive control: the generic run recorded a pid)'
    }
    else { Write-Host 'SKIP: supervised HIP early-exit starts need a Windows child process' }

    # ---- idle stop (opt-in): the pure detector over /metrics, the poll wrapper and the post-Ready loop hook ----
    function Get-IdleMetrics($Prompt,$Predicted,$Processing=0,$Deferred=0,[string]$Newline="`n"){
        $lines=@('# HELP llamacpp:prompt_tokens_total Number of prompt tokens processed.','# TYPE llamacpp:prompt_tokens_total counter',"llamacpp:prompt_tokens_total $Prompt",
            '# HELP llamacpp:tokens_predicted_total Number of generation tokens processed.','# TYPE llamacpp:tokens_predicted_total counter',"llamacpp:tokens_predicted_total $Predicted",
            '# HELP llamacpp:requests_processing Number of requests processing.','# TYPE llamacpp:requests_processing gauge',"llamacpp:requests_processing $Processing",
            '# HELP llamacpp:requests_deferred Number of requests deferred.','# TYPE llamacpp:requests_deferred gauge',"llamacpp:requests_deferred $Deferred",
            'llamacpp:n_busy_slots_per_decode 1.5','llamacpp:prompt_seconds_total 3.25')
        return (($lines -join $Newline)+$Newline)
    }
    $idleMetricsParse=& $module { param($T) ConvertFrom-FastLlmIdleMetrics -Text $T } (Get-IdleMetrics 120 45 1 2)
    Check ($null -ne $idleMetricsParse -and $idleMetricsParse.promptTokens -eq 120 -and $idleMetricsParse.predictedTokens -eq 45 -and $idleMetricsParse.processing -eq 1 -and $idleMetricsParse.deferred -eq 2) 'idle-metrics: the four counters are read from HELP/TYPE-annotated text'
    $idleMetricsCrLf=& $module { param($T) ConvertFrom-FastLlmIdleMetrics -Text $T } (Get-IdleMetrics '12345.0' '6.78e+02' 0 0 "`r`n")
    Check ($null -ne $idleMetricsCrLf -and $idleMetricsCrLf.promptTokens -eq 12345 -and $idleMetricsCrLf.predictedTokens -eq 678) 'idle-metrics: CRLF line endings, decimal and exponent values are read'
    $idleMetricsBare=& $module { param($T) ConvertFrom-FastLlmIdleMetrics -Text $T } "llamacpp:prompt_tokens_total 1`nllamacpp:tokens_predicted_total 2`nllamacpp:requests_processing 0`nllamacpp:requests_deferred 0"
    Check ($null -ne $idleMetricsBare -and $idleMetricsBare.promptTokens -eq 1) 'idle-metrics: bare name-value lines with no comments and no final newline are read'
    $idleMetricsLabeled=& $module { param($T) ConvertFrom-FastLlmIdleMetrics -Text $T } "llamacpp:prompt_tokens_total{slot=`"0`"} 7`nllamacpp:tokens_predicted_total 2`nllamacpp:requests_processing 0`nllamacpp:requests_deferred 0`n"
    Check ($null -ne $idleMetricsLabeled -and $idleMetricsLabeled.promptTokens -eq 7) 'idle-metrics: a labelled sample is read'
    $unreadableIndex=0
    foreach($unreadable in @($null,'','   ','not metrics at all','llamacpp:prompt_tokens_total 1',"llamacpp:prompt_tokens_total abc`nllamacpp:tokens_predicted_total 2`nllamacpp:requests_processing 0`nllamacpp:requests_deferred 0","llamacpp:prompt_tokens_total NaN`nllamacpp:tokens_predicted_total 2`nllamacpp:requests_processing 0`nllamacpp:requests_deferred 0","llamacpp:prompt_tokens_total 1`nllamacpp:tokens_predicted_total 2`nllamacpp:requests_processing 0")){
        $unreadableIndex++
        Check ($null -eq (& $module { param($T) ConvertFrom-FastLlmIdleMetrics -Text $T } $unreadable)) "idle-metrics: unreadable text gives null (case $unreadableIndex)"
    }
    $idleT0=[DateTime]::new(2026,11,13,12,0,0,[DateTimeKind]::Utc)
    function Step-Idle($State,$Text,[double]$Seconds,[int]$Minutes){ return (& $module { param($S,$T,$N,$M) Step-FastLlmIdleDetector -State $S -MetricsText $T -Now $N -IdleMinutes $M } $State $Text $idleT0.AddSeconds($Seconds) $Minutes) }
    function New-IdleState { return (& $module { param($N) New-FastLlmIdleDetectorState -Now $N } $idleT0) }
    # idle: counters never move, a stop at N minutes (15 here), never before.
    $idleState=New-IdleState; $idleStopAt=$null; $idleEarly=$false
    for($t=30;$t -le 1200;$t+=30){
        $idleStep=Step-Idle $idleState (Get-IdleMetrics 100 50) $t 15; $idleState=$idleStep.state
        if($idleStep.shouldStop -and $null -eq $idleStopAt){$idleStopAt=$t}
        if($idleStep.shouldStop -and $t -lt 900){$idleEarly=$true}
    }
    Check ($null -ne $idleStopAt -and -not $idleEarly -and $idleStopAt -ge 900 -and $idleStopAt -le 960) "idle-detector: no activity stops at 15 minutes and not before (first stop at $idleStopAt s)"
    # the same for 30 and 60 minutes
    foreach($minutes in 30,60){
        $idleState=New-IdleState; $idleStopAt=$null
        for($t=30;$t -le (($minutes*60)+60);$t+=30){ $idleStep=Step-Idle $idleState (Get-IdleMetrics 9 9) $t $minutes; $idleState=$idleStep.state; if($idleStep.shouldStop -and $null -eq $idleStopAt){$idleStopAt=$t} }
        Check ($null -ne $idleStopAt -and $idleStopAt -ge $minutes*60 -and $idleStopAt -le ($minutes*60)+60) "idle-detector: $minutes minutes stops after $minutes minutes (at $idleStopAt s)"
    }
    # a minutes value of 0 never stops
    $idleState=New-IdleState; $idleNever=$false
    for($t=30;$t -le 7200;$t+=30){ $idleStep=Step-Idle $idleState (Get-IdleMetrics 1 1) $t 0; $idleState=$idleStep.state; if($idleStep.shouldStop){$idleNever=$true} }
    Check (-not $idleNever) 'idle-detector: 0 minutes (Never) never asks for a stop'
    # activity resets the clock: prompt tokens move at 10 minutes, so the stop moves to 25 minutes.
    $idleState=New-IdleState; $idleStopAt=$null
    for($t=30;$t -le 2400;$t+=30){
        $prompt=100; if($t -ge 600){$prompt=200}
        $idleStep=Step-Idle $idleState (Get-IdleMetrics $prompt 50) $t 15; $idleState=$idleStep.state
        if($idleStep.shouldStop -and $null -eq $idleStopAt){$idleStopAt=$t}
    }
    Check ($null -ne $idleStopAt -and $idleStopAt -ge 1500 -and $idleStopAt -le 1560) "idle-detector: a change in prompt tokens resets the clock (stop at $idleStopAt s, not 900 s)"
    $idleState=New-IdleState; $idleStopAt=$null
    for($t=30;$t -le 2400;$t+=30){
        $predicted=50; if($t -ge 600){$predicted=51}
        $idleStep=Step-Idle $idleState (Get-IdleMetrics 100 $predicted) $t 15; $idleState=$idleStep.state
        if($idleStep.shouldStop -and $null -eq $idleStopAt){$idleStopAt=$t}
    }
    Check ($null -ne $idleStopAt -and $idleStopAt -ge 1500 -and $idleStopAt -le 1560) 'idle-detector: a change in generated tokens resets the clock'
    # counters going backwards (the server restarted) are activity too.
    $idleState=New-IdleState
    $idleStep=Step-Idle $idleState (Get-IdleMetrics 500 500) 30 15; $idleState=$idleStep.state
    $idleStep=Step-Idle $idleState (Get-IdleMetrics 5 5) 60 15
    Check ($idleStep.activity -eq $true) 'idle-detector: a counter that went down counts as activity'
    # the request in flight is never cut off, even with the timer long past.
    foreach($busy in @(@{Processing=1;Deferred=0;Name='requests_processing'},@{Processing=0;Deferred=2;Name='requests_deferred'})){
        $idleState=New-IdleState
        for($t=30;$t -le 960;$t+=30){ $idleStep=Step-Idle $idleState (Get-IdleMetrics 100 50) $t 15; $idleState=$idleStep.state }
        Check ($idleStep.shouldStop -eq $true) ("idle-detector: precondition, the timer has elapsed before the $($busy.Name) poll")
        $idleBusyStep=Step-Idle $idleState (Get-IdleMetrics 100 50 $busy.Processing $busy.Deferred) 990 15
        Check ($idleBusyStep.shouldStop -eq $false -and $idleBusyStep.activity -eq $true) ("idle-detector: $($busy.Name) greater than 0 is never cut off, even with the idle timer elapsed")
        $idleAfter=Step-Idle $idleBusyStep.state (Get-IdleMetrics 100 50) 1020 15
        Check ($idleAfter.shouldStop -eq $false) ("idle-detector: after $($busy.Name) the clock starts again from zero")
    }
    # a read failure never stops and never advances the clock.
    $idleState=New-IdleState
    for($t=30;$t -le 600;$t+=30){ $idleStep=Step-Idle $idleState (Get-IdleMetrics 100 50) $t 15; $idleState=$idleStep.state }
    $idleSecondsBefore=[double]$idleState.idleSeconds
    $failedSteps=@()
    for($t=630;$t -le 4200;$t+=30){ $idleStep=Step-Idle $idleState $null $t 15; $idleState=$idleStep.state; $failedSteps+=$idleStep }
    Check (@($failedSteps | Where-Object { $_.shouldStop }).Count -eq 0 -and @($failedSteps | Where-Object { -not $_.readFailed }).Count -eq 0) 'idle-detector: an hour of failed reads never asks for a stop'
    Check ([double]$idleState.idleSeconds -eq $idleSecondsBefore) 'idle-detector: failed reads do not advance the idle clock'
    $idleStep=Step-Idle $idleState (Get-IdleMetrics 100 50) 4230 15
    Check ($idleStep.shouldStop -eq $false) 'idle-detector: the first good read after a long failure does not stop on the failed time'
    Check ([int]$failedSteps[-1].state.failedReads -eq $failedSteps.Count -and [int]$idleStep.state.failedReads -eq 0) 'idle-detector: failed reads in a row are counted and a good read clears the count'
    $idleState=New-IdleState
    $idleStep=Step-Idle $idleState 'llamacpp:prompt_tokens_total 1' 30 15
    Check ($idleStep.readFailed -eq $true -and $idleStep.shouldStop -eq $false) 'idle-detector: text without the four counters is a failed read'
    # a long gap between polls (the PC slept) adds a bounded amount of idle time.
    $idleState=New-IdleState
    $idleStep=Step-Idle $idleState (Get-IdleMetrics 1 1) 30 15; $idleState=$idleStep.state
    $idleStep=Step-Idle $idleState (Get-IdleMetrics 1 1) 36000 15
    Check ($idleStep.shouldStop -eq $false) 'idle-detector: a ten-hour gap between two polls does not stop the server by itself'
    # the poll wrapper: a throwing or non-200 fetch is a failed read, a good one steps the detector.
    $wrapper=& $module { param($N) $s=New-FastLlmIdleDetectorState -Now $N; Invoke-FastLlmIdleStopPoll -State $s -Fetch { throw 'connection refused' } -Now $N.AddSeconds(30) -IdleMinutes 15 } $idleT0
    Check ($wrapper.readFailed -eq $true -and $wrapper.shouldStop -eq $false) 'idle-poll: a fetch that throws is a failed read and never stops'
    $wrapperGood=& $module { param($N,$T) $s=New-FastLlmIdleDetectorState -Now $N; Invoke-FastLlmIdleStopPoll -State $s -Fetch { $T } -Now $N.AddSeconds(30) -IdleMinutes 15 } $idleT0 (Get-IdleMetrics 1 1)
    Check ($wrapperGood.readFailed -eq $false) 'idle-poll: a fetch that returns the text steps the detector'
    # the metrics fetch used by the loop is a loopback GET of /metrics with a short timeout and only a 200 body counts.
    $fetchSource=(& $module { (Get-Command Get-FastLlmIdleMetricsText).ScriptBlock.ToString() })
    Check ($fetchSource.Contains("-Path '/metrics'") -and $fetchSource -match 'TimeoutMs\s+250\b' -and $fetchSource.Contains('200') -and $fetchSource -notmatch '-Body\s+@') 'idle-fetch: GET /metrics through the loopback helper with a short timeout, 200 only'
    # the post-Ready loop: user stop first (250 ms cadence unchanged), the poll only when idle stop is on, the stop is the same exit path.
    $loopAt=$runtimeText.IndexOf('while (-not $hostProcess.Process.WaitForExit(250)) {')
    Check ($loopAt -gt 0 -and $runtimeText.IndexOf('WaitForExit(250)') -eq $runtimeText.LastIndexOf('WaitForExit(250)')) 'idle-loop: the post-Ready wait loop keeps its 250 ms WaitForExit and is the only one'
    $loopEnd=$runtimeText.IndexOf('$exitCode = $hostProcess.Process.ExitCode',$loopAt)
    $loopText=$runtimeText.Substring($loopAt,$loopEnd-$loopAt)
    $userStopAt=$loopText.IndexOf('Test-Path -LiteralPath $stopPath')
    $idlePollAt=$loopText.IndexOf('Invoke-FastLlmIdleStopPoll')
    Check ($userStopAt -ge 0 -and $idlePollAt -gt $userStopAt) 'idle-loop: the user stop file is checked before any idle poll'
    Check ($loopText.Contains("`$state.stopReason='user'") -and $loopText.Contains("`$state.stopReason='idle'")) 'idle-loop: a user stop records stopReason user and an idle stop records stopReason idle'
    Check ($loopText -match 'if \(\$IdleStopMinutes -gt 0') 'idle-loop: nothing is polled when idle stop is off'
    Check ($loopText -match 'shouldStop -and -not \(Test-Path -LiteralPath \$stopPath\)') 'idle-loop: a user Stop that arrives during a poll wins over the idle stop'
    Check ($loopText -match 'failedReads -eq 1' -and $loopText.Contains("-Event 'idle-check-failed'")) 'idle-loop: a run of failed reads is logged once, at its first failure, and never stops the server'
    Check ($loopText -match "\`$state\.phase\s*=\s*'stopped'" -and $loopText.Contains('return 0')) 'idle-loop: an idle stop ends through the same phase stopped and return 0 as a user stop'
    Check ($loopText.Contains('stoppedAtUtc') -and $loopText.Contains("-Event 'idle-stop'")) 'idle-loop: an idle stop writes stoppedAtUtc and the idle-stop run-log event'
    Check ($runtimeText -match '\[int\]\s*\$IdleStopMinutes\s*=\s*0' -and $runtimeText -match 'ValidateSet\(0,\s*15,\s*30,\s*60\)') 'idle-supervisor: Invoke-FastLlmSupervisedServer takes IdleStopMinutes, default 0, closed set'
    $startFunctionText=(& $module { (Get-Command Start-FastLlmServer).ScriptBlock.ToString() })
    Check ($startFunctionText -match 'ValidateSet\(0,\s*15,\s*30,\s*60\)\]\s*\[int\]\s*\$IdleStopMinutes\s*=\s*0' -and $startFunctionText.Contains('$supervisorOptions.IdleStopMinutes') -and $startFunctionText.Contains('$startAgain.IdleStopMinutes')) 'idle-start: Start-FastLlmServer defaults to 0, passes it on and keeps it for the stand-in start'
    # The bench path never opts in: no bench caller passes IdleStopMinutes, so a direct caller gets 0.
    # The Fluent window's Settings page (PR 3c) is the window's settings writer, as fast-llm-ui.ps1 is (which this src scan never covered): its one use is
    # the saved idle setting written by Set-FastLlmServingSettings, pinned just below, so it is not a bench caller.
    $benchSrcFiles=@(Get-ChildItem -LiteralPath (Join-Path $root 'src') -Filter '*.ps1')
    $benchIdleUsers=@($benchSrcFiles | Where-Object { ([IO.File]::ReadAllText($_.FullName)).Contains('IdleStopMinutes') })
    $benchCallers=@($benchIdleUsers | Where-Object { $_.Name -cnotin @('FastLlm.Runtime.ps1','FastLlm.ServingSettings.ps1','FastLlm.BackgroundHost.ps1','FastLlm.UiFluentSettings.ps1') })
    # CONTROL: the scan finds the four files that do name IdleStopMinutes, so "no other caller" is a real look, not an empty enumeration.
    Check ($benchSrcFiles.Count -ge 20 -and $benchIdleUsers.Count -eq 4 -and @($benchIdleUsers.Name | Where-Object { $_ -cin @('FastLlm.Runtime.ps1','FastLlm.ServingSettings.ps1','FastLlm.BackgroundHost.ps1','FastLlm.UiFluentSettings.ps1') }).Count -eq 4) 'idle-bench control: the scan sees the four files that name IdleStopMinutes (the runtime, the serving settings, the background host and the Fluent Settings page)'
    Check ($benchCallers.Count -eq 0) ('idle-bench: no lab, benchmark or diagnostic source passes IdleStopMinutes: ['+(($benchCallers | ForEach-Object Name) -join ',')+']')
    # Since this narrows a guarded rule, the value source is fixed too: IdleStopMinutes appears once, only as the Set-FastLlmServingSettings argument, and
    # its value is $savedIdle, assigned once from the held settings' idleStopMinutes ($values = ConvertFrom-FastLlmUiSettingsHeld -Held $held), never a literal.
    function Test-FluentIdleWriter([string]$Text){
        return ([regex]::Matches($Text,'IdleStopMinutes').Count -eq 1 -and
            [regex]::Matches($Text,'Set-FastLlmServingSettings [^\r\n]*-IdleStopMinutes \$savedIdle(\s|$)').Count -eq 1 -and
            [regex]::Matches($Text,'\$savedIdle\s*=').Count -eq 1 -and
            [regex]::Matches($Text,'\$savedIdle=\[int\]\$values\.idleStopMinutes\r?\n').Count -eq 1 -and
            [regex]::Matches($Text,'\$values = ConvertFrom-FastLlmUiSettingsHeld -Held \$held\r?\n').Count -eq 1)
    }
    $fluentSettingsText=[IO.File]::ReadAllText((Join-Path $root 'src/FastLlm.UiFluentSettings.ps1'))
    Check (Test-FluentIdleWriter $fluentSettingsText) 'idle-bench: the Fluent Settings page names IdleStopMinutes once, only as Set-FastLlmServingSettings -IdleStopMinutes $savedIdle, with $savedIdle taken once from the held settings'
    Check (-not (Test-FluentIdleWriter $fluentSettingsText.Replace('-IdleStopMinutes $savedIdle','-IdleStopMinutes 0'))) 'idle-bench self-check: a literal 0 passed for IdleStopMinutes is flagged'
    Check (-not (Test-FluentIdleWriter $fluentSettingsText.Replace('$savedIdle=[int]$values.idleStopMinutes','$savedIdle=[int]15'))) 'idle-bench self-check: $savedIdle taken from a literal is flagged'
    Check (-not (Test-FluentIdleWriter $fluentSettingsText.Replace('$values = ConvertFrom-FastLlmUiSettingsHeld -Held $held','$values = $script:uiSettings'))) 'idle-bench self-check: the values taken from another source are flagged'
    # no argument text: the idle stop never reaches the server arguments.
    Check (-not ($runtimeText -match "--sleep-idle-seconds") -and -not ((Get-Content -LiteralPath (Join-Path $root 'src/FastLlm.psm1') -Raw) -match '--sleep-idle-seconds')) 'idle-args: the engine sleep option is not used'
    $suitePassed=$true
} finally {
    if($lock){$lock.Dispose()}
    if($suitePassed){
        if(Test-Path $temp){Remove-Item -LiteralPath $temp -Recurse -Force}
    }else{
        Write-Warning "Runtime test scratch retained for failure diagnostics: $temp"
    }
}
Write-Host "$count runtime checks passed. Mock services are not Windows/AMD qualification."
