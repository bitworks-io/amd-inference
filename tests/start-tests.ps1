#requires -Version 5.1
# Exercise the actual start function with narrowly replaced native/acquisition boundaries.
# No fixture input is added to an executing production action; no engine is launched here.
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2
$root=Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'src/FastLlm.psm1') -Force
$module=Get-Module FastLlm
$catalogPath=Join-Path $root 'config/catalog.json'
$temp=Join-Path ([IO.Path]::GetTempPath()) ('fast-llm-start-test-'+[Guid]::NewGuid().ToString('N'))
$count=0
function Check([bool]$Condition,[string]$Message){if(-not $Condition){throw "FAIL: $Message"};$script:count++;Write-Host "PASS: $Message"}
$saved=@{}
try {
    $hardware=Read-FastLlmJson (Join-Path $PSScriptRoot 'fixtures/rx-7900-xtx-24gb.json')
    $engineFolder=Join-Path $temp 'engines/b10698/vulkan'
    New-Item -ItemType Directory -Path $engineFolder -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $engineFolder 'llama-server.exe') -Value 'not executable'
    $hardware.enginePath=Get-FastLlmEngineExecutable -InstallRoot $temp -EngineVersion b10698 -BackendKey vulkan -EntryPoint llama-server.exe
    $plan=Get-FastLlmPlan -Hardware $hardware -CatalogPath $catalogPath -InstallRoot $temp -ModelId qwen3.8-27b-ud-iq4-xs-4af51b35 -ContextSize 8192
    New-Item -ItemType Directory -Path (Split-Path $plan.modelPath -Parent) -Force | Out-Null
    Set-Content -LiteralPath $plan.modelPath -Value 'synthetic-placeholder'
    $fresh=$plan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $fresh.selectedAdapters[0].device='Vulkan1'
    $deviceArgument=[Array]::IndexOf($fresh.serverArguments,'--device')+1
    $fresh.serverArguments[$deviceArgument]='Vulkan1'
    $state=@{events=(New-Object 'Collections.Generic.List[string]');fresh=$fresh;hardware=$hardware;hash=$true;consent=$true;observed=$null;requestedModel=$null;requestedContext=0;supervisorBound=$null;supervisorPolicy=$null;supervisorCanary=$false;supervisorBinding=$null;componentOk=$true;engineChecks=0;failComponent='';componentCalls=(New-Object 'Collections.Generic.List[string]');fallbackPlan=$null;fallbackArgs=$null;planBound=(New-Object 'Collections.Generic.List[string]');replanPort=-1;replanParams=$null;supervisorFailures=(New-Object 'Collections.Generic.Queue[object]');supervisorPlans=(New-Object 'Collections.Generic.List[object]');supervisorKeys=(New-Object 'Collections.Generic.List[string]')}
    $names=@('Assert-FastLlmWindowsPrerequisites','Test-FastLlmEngineInstallation','Test-FastLlmComponentInstallation','Install-FastLlmComponent','Test-FastLlmFileHash','Test-FastLlmModelConsentReceipt','Get-FastLlmHardware','Get-FastLlmPlan','Invoke-FastLlmSupervisedServer')
    foreach($name in $names){$saved[$name]=& $module {param($N) (Get-Command $N).ScriptBlock} $name}
    & $module {
        param($S)
        $script:startTestState=$S
        function script:Assert-FastLlmWindowsPrerequisites { }
        function script:Test-FastLlmEngineInstallation { $script:startTestState.engineChecks++;return $true }
        function script:Test-FastLlmComponentInstallation { param($InstallRoot,$Component,$Depth) $script:startTestState.events.Add('component-check');$script:startTestState.componentCalls.Add(([string]$Component.id)+':'+[string]$Depth);if([string]$Component.id -ceq $script:startTestState.failComponent){return $false};return $script:startTestState.componentOk }
        function script:Install-FastLlmComponent { param($ComponentsPath,$ComponentId,$InstallRoot) $script:startTestState.events.Add('INSTALL-COMPONENT');return $null }
        function script:Test-FastLlmFileHash { $script:startTestState.events.Add('hash');return $script:startTestState.hash }
        function script:Test-FastLlmModelConsentReceipt { return $script:startTestState.consent }
        function script:Get-FastLlmHardware { $script:startTestState.events.Add('reprobe');if($script:startTestState.ContainsKey('probeFailAt') -and @($script:startTestState.events | Where-Object { $_ -ceq 'reprobe' }).Count -eq $script:startTestState.probeFailAt){throw 'simulated probe failure'};return $script:startTestState.hardware }
        function script:Get-FastLlmPlan {
            param($Hardware,$CatalogPath,$Profile,$InstallRoot,$ModelId,$ContextSize,[switch]$AllowExperimentalModel,$RecipesPath,$GpuVariantsPath,$RecipeId,[switch]$Recovered,[switch]$ResolveFallback,$FallbackFromRecipe,$FallbackReason,[int]$ServerPort=0,[string]$Thinking='auto',[string]$ChatPage='off',[string]$KvContextProfile='default',[int]$KvSlots=1,$KvProfilesPath)
            $script:startTestState.replanPort=$ServerPort;$script:startTestState.replanParams=@{};foreach($k in $PSBoundParameters.Keys){$script:startTestState.replanParams[$k]=$PSBoundParameters[$k]};$script:startTestState.requestedModel=$ModelId;$script:startTestState.requestedContext=$ContextSize
            $script:startTestState.planBound.Add((@($PSBoundParameters.Keys | Sort-Object) -join ','))
            if($FallbackFromRecipe){$script:startTestState.fallbackArgs=@($FallbackFromRecipe,$FallbackReason);if($script:startTestState.ContainsKey('planFailsOnFallback') -and $script:startTestState.planFailsOnFallback){throw 'simulated stand-in planning failure'};if($script:startTestState.fallbackPlan){return $script:startTestState.fallbackPlan}}
            return $script:startTestState.fresh
        }
        function script:Invoke-FastLlmSupervisedServer {
            param($Plan,$InstallRoot,$LoadTimeoutSeconds,$CatalogPath,[string]$VulkanBarMitigation,[switch]$ThroughputCanary,[string]$DeviceBinding,[switch]$SelfTest,$ApiKeyHolder)
            $script:startTestState.supervisorBound=@($PSBoundParameters.Keys | Sort-Object);$script:startTestState.supervisorBinding=$DeviceBinding
            # The key each supervised run was given: 'none' when the parameter was not passed, else the key's public id (never the key).
            $script:startTestState.supervisorKeys.Add($(if($PSBoundParameters.ContainsKey('ApiKeyHolder')){[string](Get-FastLlmApiKeyId -ApiKeyHolder $ApiKeyHolder)}else{'none'}))
            if($script:startTestState.ContainsKey('beforeSupervisorFailure') -and $script:startTestState.beforeSupervisorFailure){& $script:startTestState.beforeSupervisorFailure}
            $script:startTestState.supervisorPolicy=$VulkanBarMitigation;$script:startTestState.supervisorCanary=[bool]$ThroughputCanary
            $script:startTestState.events.Add('supervisor');$script:startTestState.observed=$Plan;$script:startTestState.supervisorPlans.Add($Plan)
            if($script:startTestState.supervisorFailures.Count -gt 0){$queuedFailure=$script:startTestState.supervisorFailures.Dequeue();if($queuedFailure){throw $queuedFailure}}
            return 0
        }
    } $state
    $result=Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp
    Check ($result -eq 0 -and ($state.events -join ',') -eq 'hash,reprobe,supervisor') 'startup hashes, re-probes, then delegates to the supervisor in order'
    Check ($state.requestedModel -eq $plan.model.id -and $state.requestedContext -eq 8192) 'post-hash replanning preserves the explicit artifact and context'
    Check ($state.observed.selectedAdapters[0].device -eq 'Vulkan1' -and $state.observed.serverArguments[$deviceArgument] -eq 'Vulkan1') 'same-artifact launch uses the latest device arguments'

    # Vulkan memory policy / canary wiring: defaults leave the supervisor call exactly as it was.
    Check (($state.supervisorBound -join ',') -eq 'CatalogPath,InstallRoot,LoadTimeoutSeconds,Plan') 'a default start passes the supervisor exactly the pre-existing parameters (mitigation and canary stay off)'
    Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp -VulkanBarMitigation on | Out-Null
    Check ($state.supervisorBound -contains 'VulkanBarMitigation' -and $state.supervisorPolicy -eq 'on' -and -not $state.supervisorCanary) 'an explicit on reaches the supervisor and nothing else changes'
    Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp -VulkanBarMitigation auto -ThroughputCanary | Out-Null
    Check ($state.supervisorPolicy -eq 'auto' -and $state.supervisorCanary) 'an explicit auto and the canary flag reach the supervisor'
    Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp -VulkanBarMitigation off | Out-Null
    Check (($state.supervisorBound -join ',') -eq 'CatalogPath,InstallRoot,LoadTimeoutSeconds,Plan') 'an explicit off is the same call as the default'
    # Per-start device binding: reaches the supervisor only when not off; off is the very same supervisor call as the default.
    Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp -DeviceBinding off | Out-Null
    Check (($state.supervisorBound -join ',') -eq 'CatalogPath,InstallRoot,LoadTimeoutSeconds,Plan' -and [string]::IsNullOrEmpty([string]$state.supervisorBinding)) 'an explicit -DeviceBinding off is exactly the default supervisor call (no DeviceBinding parameter passed)'
    Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp -DeviceBinding record | Out-Null
    Check (($state.supervisorBound -join ',') -eq 'CatalogPath,DeviceBinding,InstallRoot,LoadTimeoutSeconds,Plan' -and $state.supervisorBinding -ceq 'record' -and -not $state.supervisorCanary) '-DeviceBinding record reaches the supervisor and nothing else changes'
    Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp -VulkanBarMitigation auto -DeviceBinding record | Out-Null
    Check ($state.supervisorPolicy -eq 'auto' -and $state.supervisorBinding -ceq 'record') 'the BAR policy and the device binding travel together'
    Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp -DeviceBinding enforce | Out-Null
    Check (($state.supervisorBound -join ',') -eq 'CatalogPath,DeviceBinding,InstallRoot,LoadTimeoutSeconds,Plan' -and $state.supervisorBinding -ceq 'enforce' -and -not $state.supervisorCanary) '-DeviceBinding enforce reaches the supervisor and nothing else changes'
    $state.events.Clear();$bogusRejected=$false
    try { Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp -DeviceBinding bogus | Out-Null } catch { $bogusRejected=$true }
    Check ($bogusRejected -and $state.events.Count -eq 0) 'an unknown -DeviceBinding value fails before any hashing or launch'
    & $module { $script:FastLlmVulkanBarMitigationPolicy = 'auto' }
    try {
        Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null
        Check ($state.supervisorPolicy -eq 'auto') 'the module-level policy is honoured when no start parameter is given'
        Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp -VulkanBarMitigation off | Out-Null
        Check ($null -eq $state.supervisorPolicy -or $state.supervisorPolicy -eq '') 'an explicit start parameter overrides the module-level policy'
        & $module { $script:FastLlmVulkanBarMitigationPolicy = 'bogus' }
        $caught=$false;$state.events.Clear()
        try{Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null}catch{$caught=$_.Exception.Message -match 'Unknown Vulkan Resizable BAR mitigation'}
        Check ($caught -and $state.events.Count -eq 0) 'an invalid module-level policy fails before any hashing or launch'
    } finally { & $module { $script:FastLlmVulkanBarMitigationPolicy = 'off' } }
    $state.events.Clear()

    # replan-keeps-port: a forced re-plan through the start loop keeps the requested port; a default plan re-plans exactly as before.
    $state.events.Clear();$state.planBound.Clear();$state.replanPort=-1
    Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null
    Check ($state.replanPort -eq 0 -and ($state.planBound[0] -split ',') -notcontains 'ServerPort') 'replan-keeps-port: a default plan re-plans without a ServerPort parameter'
    $portPlan=$plan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $portPlan | Add-Member -NotePropertyName requestedServerPort -NotePropertyValue 18181 -Force
    $state.events.Clear();$state.planBound.Clear();$state.replanPort=-1
    Start-FastLlmServer -Plan $portPlan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null
    Check ($state.replanPort -eq 18181 -and $state.replanParams.ContainsKey('ServerPort') -and [int]$state.replanParams['ServerPort'] -eq 18181) 'replan-keeps-port: the forced re-plan is asked for 18181'

    # replan-keeps-thinking: a forced re-plan keeps Off; a default (or old) plan re-plans without a Thinking parameter.
    Check (-not $state.replanParams.ContainsKey('Thinking')) 'replan-keeps-thinking: a default plan re-plans without a Thinking parameter'
    $thinkPlan=$plan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $thinkPlan | Add-Member -NotePropertyName requestedThinking -NotePropertyValue 'off' -Force
    $state.events.Clear();$state.planBound.Clear();$state.replanParams=@{}
    Start-FastLlmServer -Plan $thinkPlan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null
    Check ($state.replanParams.ContainsKey('Thinking') -and [string]$state.replanParams['Thinking'] -ceq 'off') 'replan-keeps-thinking: the forced re-plan is asked for off'
    $autoThinkPlan=$plan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $autoThinkPlan | Add-Member -NotePropertyName requestedThinking -NotePropertyValue 'auto' -Force
    $state.events.Clear();$state.planBound.Clear();$state.replanParams=@{}
    Start-FastLlmServer -Plan $autoThinkPlan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null
    Check (-not $state.replanParams.ContainsKey('Thinking')) 'replan-keeps-thinking: an auto plan re-plans without a Thinking parameter'

    # replan-keeps-chatpage: a forced re-plan keeps On; a default (or old) plan re-plans without a ChatPage parameter.
    Check (-not $state.replanParams.ContainsKey('ChatPage')) 'replan-keeps-chatpage: a default plan re-plans without a ChatPage parameter'
    $chatPlan=$plan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $chatPlan | Add-Member -NotePropertyName requestedChatPage -NotePropertyValue 'on' -Force
    $state.events.Clear();$state.planBound.Clear();$state.replanParams=@{}
    Start-FastLlmServer -Plan $chatPlan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null
    Check ($state.replanParams.ContainsKey('ChatPage') -and [string]$state.replanParams['ChatPage'] -ceq 'on') 'replan-keeps-chatpage: the forced re-plan is asked for on'
    $offChatPlan=$plan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $offChatPlan | Add-Member -NotePropertyName requestedChatPage -NotePropertyValue 'off' -Force
    $state.events.Clear();$state.planBound.Clear();$state.replanParams=@{}
    Start-FastLlmServer -Plan $offChatPlan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null
    Check (-not $state.replanParams.ContainsKey('ChatPage')) 'replan-keeps-chatpage: an off plan re-plans without a ChatPage parameter'

    # replan-keeps-serving-profile: a forced re-plan keeps the context profile and the slots; a default (or old) plan re-plans without them.
    Check (-not $state.replanParams.ContainsKey('KvContextProfile') -and -not $state.replanParams.ContainsKey('KvSlots') -and -not $state.replanParams.ContainsKey('KvProfilesPath')) 'replan-keeps-serving-profile: a plan without a serving profile re-plans without ContextProfile, Slots or KvProfilesPath'
    $profilePlan=$plan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $profilePlan | Add-Member -NotePropertyName servingProfile -NotePropertyValue ([pscustomobject]@{id='long';slots=2;contextTotal=65536;contextPerSlot=32768;requiredFreeVramMiB=21500;engineId='llama.cpp-b10698-vulkan';resultId='test-serving-profile-0001'}) -Force
    $state.events.Clear();$state.planBound.Clear();$state.replanParams=@{}
    Start-FastLlmServer -Plan $profilePlan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null
    Check ($state.replanParams.ContainsKey('KvContextProfile') -and [string]$state.replanParams['KvContextProfile'] -ceq 'long' -and $state.replanParams.ContainsKey('KvSlots') -and [int]$state.replanParams['KvSlots'] -eq 2) 'replan-keeps-serving-profile: the forced re-plan is asked for long and 2 slots'
    Check ($state.replanParams.ContainsKey('KvProfilesPath') -and [string]$state.replanParams['KvProfilesPath'] -ceq (Join-Path (Split-Path -Parent $catalogPath) 'serving-profiles.json')) 'replan-keeps-serving-profile: the re-plan reads the profile file that sits next to the catalog'
    $slotsPlan=$plan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $slotsPlan | Add-Member -NotePropertyName servingProfile -NotePropertyValue ([pscustomobject]@{id='default';slots=2;contextTotal=32768;contextPerSlot=16384;requiredFreeVramMiB=20500;engineId='llama.cpp-b10698-vulkan';resultId='test-serving-profile-0002'}) -Force
    $state.events.Clear();$state.planBound.Clear();$state.replanParams=@{}
    Start-FastLlmServer -Plan $slotsPlan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null
    Check (-not $state.replanParams.ContainsKey('KvContextProfile') -and $state.replanParams.ContainsKey('KvSlots') -and [int]$state.replanParams['KvSlots'] -eq 2 -and $state.replanParams.ContainsKey('KvProfilesPath')) 'replan-keeps-serving-profile: 2 slots on the default profile re-plans with Slots only'
    $longOnePlan=$plan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $longOnePlan | Add-Member -NotePropertyName servingProfile -NotePropertyValue ([pscustomobject]@{id='long';slots=1;contextTotal=65536;contextPerSlot=65536;requiredFreeVramMiB=21500;engineId='llama.cpp-b10698-vulkan';resultId='test-serving-profile-0001'}) -Force
    $state.events.Clear();$state.planBound.Clear();$state.replanParams=@{}
    Start-FastLlmServer -Plan $longOnePlan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null
    Check ($state.replanParams.ContainsKey('KvContextProfile') -and [string]$state.replanParams['KvContextProfile'] -ceq 'long' -and -not $state.replanParams.ContainsKey('KvSlots')) 'replan-keeps-serving-profile: long with one slot re-plans with ContextProfile only'
    # A serving profile block that is not one of the closed values is never forwarded as an option: the start is refused before any launch.
    $oddPlan=$plan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $oddPlan | Add-Member -NotePropertyName servingProfile -NotePropertyValue ([pscustomobject]@{id='longer';slots=8}) -Force
    $state.events.Clear();$state.planBound.Clear();$state.replanParams=@{};$oddFailure=$null
    try{Start-FastLlmServer -Plan $oddPlan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null}catch{$oddFailure=$_.Exception}
    Check ($null -ne $oddFailure -and [string]$oddFailure.Message -like 'serving-profile-invalid:*' -and ($state.events -notcontains 'supervisor')) 'replan-keeps-serving-profile: a plan whose serving profile is not default|long with 1|2 slots is refused, and nothing is launched'
    $state.events.Clear();$state.planBound.Clear();$state.replanParams=@{}

    # replan-from-4gb-plan-json: the BASE plan JSON has no requested* fields; it re-plans with no exception and keeps today's arguments.
    $basePlanJson=Get-Content -LiteralPath (Join-Path $root 'tests/fixtures/plan-json-base.json') -Raw | ConvertFrom-Json
    Check (-not $basePlanJson.PSObject.Properties['requestedServerPort']) 'replan-from-4gb-plan-json: the fixture carries no requestedServerPort'
    # Only the two host paths are pointed at this test's scratch install; every other property is the BASE plan's.
    $basePlanJson.enginePath=$plan.enginePath;$basePlanJson.modelPath=$plan.modelPath
    $savedFresh=$state.fresh
    $state.fresh=($basePlanJson | ConvertTo-Json -Depth 12 | ConvertFrom-Json)
    $state.events.Clear();$state.planBound.Clear();$state.replanPort=-1;$state.supervisorPlans.Clear();$baseFailure=$null
    try{Start-FastLlmServer -Plan $basePlanJson -CatalogPath $catalogPath -InstallRoot $temp | Out-Null}catch{$baseFailure=$_.Exception}
    # What the re-plan was actually asked for: no ServerPort key (or 0), and the start completed.
    $replanAsked=$state.replanParams
    Check ($null -ne $replanAsked -and (-not $replanAsked.ContainsKey('ServerPort') -or [int]$replanAsked['ServerPort'] -eq 0)) 'replan-from-4gb-plan-json: the re-plan call carries no ServerPort (or 0)'
    Check ($null -eq $baseFailure -and $state.supervisorPlans.Count -eq 1 -and $state.replanPort -eq 0) 'replan-from-4gb-plan-json: the start path completes with no exception'
    # Drive the REAL planner with exactly the parameters the re-plan call carried, and compare its arguments with the BASE JSON's.
    $realPlanParams=@{};foreach($k in $replanAsked.Keys){$realPlanParams[$k]=$replanAsked[$k]}
    $realPlanned=& $module { param($F,$P) & $F @P } $saved['Get-FastLlmPlan'] $realPlanParams
    # The planner derives paths through GetFullPath, which on Windows PowerShell 5.1 (.NET Framework) expands an 8.3 short TEMP
    # (a RUNNER~1-style folder) to its long form: both spellings of the install root are the same root.
    $installSpellings=@($temp,[IO.Path]::GetFullPath($temp))
    $normalizeInstall={param($Text) $t=[string]$Text;foreach($spelling in $installSpellings){foreach($v in @($spelling,$spelling.Replace('\','/'),$spelling.Replace('/','\'))){if($v){$t=$t.Replace($v,'<install-root>')}}};$t.Replace('\','/')}
    $realArgs=@($realPlanned.serverArguments | ForEach-Object { & $normalizeInstall $_ })
    $baseArgs=@($basePlanJson.serverArguments | ForEach-Object { & $normalizeInstall $_ })
    Check ($realArgs.Count -eq $baseArgs.Count -and ($realArgs -join "`n") -ceq ($baseArgs -join "`n")) 'replan-from-4gb-plan-json: the real planner, called as the re-plan calls it, yields the BASE plan arguments'
    $state.fresh=$savedFresh
    $state.events.Clear();$state.planBound.Clear()

    # CLI: -IgnoreUserSettings and the port validation (plan only; no engine, no network).
    $cliRoot=Join-Path $temp 'cli-install'
    New-Item -ItemType Directory -Path $cliRoot -Force | Out-Null
    $pwshPath=(Get-Process -Id $PID).Path
    # Windows PowerShell 5.1 turns a native child's redirected stderr line into a terminating error under ErrorActionPreference Stop,
    # so the child runs under Continue (as Invoke-CliRefusal in components-tests does) and its exit code and text are judged instead.
    function Invoke-StartTestCli([string[]]$Arguments){
        $previousPreference=$ErrorActionPreference
        $ErrorActionPreference='Continue'
        try{$text=@(& $pwshPath -NoLogo -NoProfile -File (Join-Path $root 'fast-llm.ps1') @Arguments 2>&1 | ForEach-Object { [string]$_ });$exitCode=$LASTEXITCODE}
        finally{$ErrorActionPreference=$previousPreference}
        return [pscustomobject]@{exit=$exitCode;text=($text -join "`n")}
    }
    $fixture=Join-Path $PSScriptRoot 'fixtures/rx-7900-xtx-24gb.json'
    $cliChildrenElevated=$false
    if($env:OS -eq 'Windows_NT'){ $cliChildrenElevated=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
    if($cliChildrenElevated){ Write-Host 'SKIP: settings and saved-settings plan CLI child cases (fast-llm.ps1 refuses a live operation under an elevated token; they run as a standard user in the bench native gate)' }
    else {
        $setPort=Invoke-StartTestCli @('settings','-Port','18181','-InstallRoot',$cliRoot)
        Check ($setPort.exit -eq 0 -and $setPort.text -like '*serverPort: 18181*') 'cli: settings -Port writes the port and prints serverPort'
        $planSaved=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-InstallRoot',$cliRoot)
        $planIgnored=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-IgnoreUserSettings','-InstallRoot',$cliRoot)
        $savedArgs=@(($planSaved.text | ConvertFrom-Json).serverArguments);$ignoredArgs=@(($planIgnored.text | ConvertFrom-Json).serverArguments)
        Check ($savedArgs[[Array]::IndexOf($savedArgs,'--port')+1] -ceq '18181') 'cli-ignore-user-settings: without the switch the saved port 18181 is planned'
        Check ($ignoredArgs[[Array]::IndexOf($ignoredArgs,'--port')+1] -ceq '8080') 'cli-ignore-user-settings: with the switch the plan says --port 8080'
        $planExplicit=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-IgnoreUserSettings','-ServerPort','19191','-InstallRoot',$cliRoot)
        $explicitArgs=@(($planExplicit.text | ConvertFrom-Json).serverArguments)
        Check ($explicitArgs[[Array]::IndexOf($explicitArgs,'--port')+1] -ceq '19191') 'cli-ignore-user-settings: an explicit -ServerPort still wins'
        $settingsJson=Invoke-StartTestCli @('settings','-AsJson','-InstallRoot',$cliRoot)
        $settingsObject=$settingsJson.text | ConvertFrom-Json
        Check ($settingsObject.serverPort -eq 18181 -and $settingsObject.thinking -ceq 'auto' -and $settingsObject.chatPage -ceq 'off' -and $settingsObject.componentLicenses.mode -ceq 'ask') 'cli: settings -AsJson shows componentLicenses, serverPort, thinking and chatPage'
        $setThinking=Invoke-StartTestCli @('settings','-Thinking','off','-InstallRoot',$cliRoot)
        Check ($setThinking.exit -eq 0 -and $setThinking.text -like '*thinking: off*') 'cli: settings -Thinking off writes the value and prints thinking: off'
        Check ((($setThinking.text -replace '\r','') -split "`n") -contains 'thinking: off') 'cli: the settings text has a thinking: line of its own'
        Check (((Invoke-StartTestCli @('settings','-AsJson','-InstallRoot',$cliRoot)).text | ConvertFrom-Json).thinking -ceq 'off') 'cli: settings -AsJson reflects the stored thinking value'
        $planThinkSaved=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-InstallRoot',$cliRoot)
        $thinkSavedArgs=@(($planThinkSaved.text | ConvertFrom-Json).serverArguments)
        Check ($thinkSavedArgs[$thinkSavedArgs.Count-2] -ceq '--reasoning' -and $thinkSavedArgs[$thinkSavedArgs.Count-1] -ceq 'off') 'cli: the saved Off setting ends the plan arguments with --reasoning off'
        $planThinkIgnored=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-IgnoreUserSettings','-InstallRoot',$cliRoot)
        Check (@((($planThinkIgnored.text | ConvertFrom-Json).serverArguments) | Where-Object { $_ -ceq '--reasoning' }).Count -eq 0) 'cli: -IgnoreUserSettings plans no --reasoning argument'
        $planThinkParam=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-IgnoreUserSettings','-Thinking','off','-InstallRoot',$cliRoot)
        Check (((($planThinkParam.text | ConvertFrom-Json).serverArguments)[-1]) -ceq 'off') 'cli: an explicit -Thinking off applies even with -IgnoreUserSettings'
        $badThinking=Invoke-StartTestCli @('settings','-Thinking','on','-InstallRoot',$cliRoot)
        Check ($badThinking.exit -ne 0) 'cli: settings -Thinking on is refused'
        $null=Invoke-StartTestCli @('settings','-Thinking','auto','-InstallRoot',$cliRoot)
        Check (((Invoke-StartTestCli @('settings','-AsJson','-InstallRoot',$cliRoot)).text | ConvertFrom-Json).thinking -ceq 'auto') 'cli: settings -Thinking auto returns to auto'
        # chatpage CLI: saved, ignored, explicit and invalid; the text line; case normalisation (carried items 1 and 2).
        $setChat=Invoke-StartTestCli @('settings','-ChatPage','on','-InstallRoot',$cliRoot)
        Check ($setChat.exit -eq 0 -and ((($setChat.text -replace '\r','') -split "`n") -contains 'chatPage: on')) 'cli: settings -ChatPage on writes the value and prints a chatPage: line of its own'
        Check (((Invoke-StartTestCli @('settings','-AsJson','-InstallRoot',$cliRoot)).text | ConvertFrom-Json).chatPage -ceq 'on') 'cli: settings -AsJson reflects the stored chatPage value'
        $planChatSaved=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-InstallRoot',$cliRoot)
        $chatSavedJson=$planChatSaved.text | ConvertFrom-Json
        Check (@($chatSavedJson.serverArguments | Where-Object { $_ -ceq '--no-ui' }).Count -eq 0 -and @($chatSavedJson.serverArguments) -ccontains '--no-agent' -and $chatSavedJson.requestedChatPage -ceq 'on') 'cli: the saved On setting plans without --no-ui and keeps --no-agent'
        $planChatIgnored=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-IgnoreUserSettings','-InstallRoot',$cliRoot)
        $chatIgnoredJson=$planChatIgnored.text | ConvertFrom-Json
        Check (@($chatIgnoredJson.serverArguments) -ccontains '--no-ui' -and $chatIgnoredJson.requestedChatPage -ceq 'off') 'cli: -IgnoreUserSettings plans with --no-ui'
        $planChatOff=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-ChatPage','off','-InstallRoot',$cliRoot)
        Check (@(($planChatOff.text | ConvertFrom-Json).serverArguments) -ccontains '--no-ui') 'cli: an explicit -ChatPage off wins over the saved On'
        $null=Invoke-StartTestCli @('settings','-ChatPage','off','-InstallRoot',$cliRoot)
        $planChatParam=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-IgnoreUserSettings','-ChatPage','on','-InstallRoot',$cliRoot)
        Check (@(($planChatParam.text | ConvertFrom-Json).serverArguments | Where-Object { $_ -ceq '--no-ui' }).Count -eq 0) 'cli: an explicit -ChatPage on applies even with -IgnoreUserSettings'
        $badChat=Invoke-StartTestCli @('settings','-ChatPage','auto','-InstallRoot',$cliRoot)
        Check ($badChat.exit -ne 0) 'cli: settings -ChatPage auto is refused'
        # Case: the CLI lower-cases after binding, so ON and OFF give the setting instead of an error.
        $upperChat=Invoke-StartTestCli @('settings','-ChatPage','ON','-InstallRoot',$cliRoot)
        Check ($upperChat.exit -eq 0 -and $upperChat.text -like '*chatPage: on*') 'cli-case: settings -ChatPage ON saves on'
        $upperThinking=Invoke-StartTestCli @('settings','-Thinking','OFF','-InstallRoot',$cliRoot)
        Check ($upperThinking.exit -eq 0 -and $upperThinking.text -like '*thinking: off*') 'cli-case: settings -Thinking OFF saves off'
        $upperPlan=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-IgnoreUserSettings','-Thinking','OFF','-ChatPage','ON','-InstallRoot',$cliRoot)
        $upperJson=$upperPlan.text | ConvertFrom-Json
        Check ($upperPlan.exit -eq 0 -and $upperJson.requestedThinking -ceq 'off' -and $upperJson.requestedChatPage -ceq 'on') 'cli-case: plan -Thinking OFF -ChatPage ON applies both'
        $null=Invoke-StartTestCli @('settings','-ChatPage','off','-Thinking','auto','-InstallRoot',$cliRoot)
        Check (((Invoke-StartTestCli @('settings','-AsJson','-InstallRoot',$cliRoot)).text | ConvertFrom-Json).chatPage -ceq 'off') 'cli: settings -ChatPage off returns to off'
        $badPort=Invoke-StartTestCli @('settings','-Port','80','-InstallRoot',$cliRoot)
        Check ($badPort.exit -ne 0 -and $badPort.text -like '*serving-settings-invalid-port*') 'cli-port-validation: settings -Port 80 exits non-zero with serving-settings-invalid-port'
        $fractionPort=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-ServerPort','18181.5','-InstallRoot',$cliRoot)
        Check ($fractionPort.exit -ne 0 -and $fractionPort.text -like '*serving-settings-invalid-port*') 'cli-port-validation: -ServerPort 18181.5 is refused, not rounded'
        $stillSaved=Invoke-StartTestCli @('settings','-AsJson','-InstallRoot',$cliRoot)
        Check ((($stillSaved.text | ConvertFrom-Json).serverPort) -eq 18181) 'cli-port-validation: a refused port leaves the saved value unchanged'
    }
    # Idle stop on the CLI: saved by settings, a per-run override that is never saved, closed set, and no change to the server arguments.
    if(-not $cliChildrenElevated){
        $null=Invoke-StartTestCli @('settings','-IdleStopMinutes','0','-InstallRoot',$cliRoot)
        $planNoIdle=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-InstallRoot',$cliRoot)
        $setIdle=Invoke-StartTestCli @('settings','-IdleStopMinutes','30','-InstallRoot',$cliRoot)
        Check ($setIdle.exit -eq 0 -and ((($setIdle.text -replace '\r','') -split "`n") -contains 'idleStopMinutes: 30')) 'idle-cli: settings -IdleStopMinutes 30 writes the value and prints idleStopMinutes: 30'
        $idleJson=(Invoke-StartTestCli @('settings','-AsJson','-InstallRoot',$cliRoot)).text | ConvertFrom-Json
        Check ($idleJson.idleStopMinutes -eq 30 -and ((Get-Content -LiteralPath (Join-Path $cliRoot 'settings.json') -Raw | ConvertFrom-Json).idleStopMinutes -eq 30)) 'idle-cli: settings -AsJson and settings.json carry idleStopMinutes 30'
        $planIdleSaved=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-InstallRoot',$cliRoot)
        $planIdleParam=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-IdleStopMinutes','60','-InstallRoot',$cliRoot)
        $planIdleNever=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-IdleStopMinutes','0','-InstallRoot',$cliRoot)
        Check ($planNoIdle.exit -eq 0 -and $planIdleSaved.exit -eq 0 -and $planIdleParam.exit -eq 0 -and $planIdleNever.exit -eq 0) 'idle-cli: plan with the idle stop saved, per run and 0 all succeed'
        Check ($planIdleSaved.text -ceq $planNoIdle.text -and $planIdleParam.text -ceq $planNoIdle.text -and $planIdleNever.text -ceq $planNoIdle.text) 'idle-golden: the whole plan, server arguments included, is byte-identical with the idle stop off, saved at 30 and given as 60'
        $idleArgsOff=@(($planNoIdle.text | ConvertFrom-Json).serverArguments);$idleArgsOn=@(($planIdleParam.text | ConvertFrom-Json).serverArguments)
        Check ($idleArgsOff.Count -gt 0 -and $idleArgsOff.Count -eq $idleArgsOn.Count -and ($idleArgsOff -join "`n") -ceq ($idleArgsOn -join "`n") -and ($idleArgsOn -ccontains '--metrics') -and -not ($idleArgsOn -match 'idle|sleep')) 'idle-golden: the server arguments are the same with the idle stop on, --metrics is among them, no idle or sleep option is added'
        $stillThirty=(Invoke-StartTestCli @('settings','-AsJson','-InstallRoot',$cliRoot)).text | ConvertFrom-Json
        Check ($stillThirty.idleStopMinutes -eq 30) 'idle-cli: a per-run -IdleStopMinutes on plan is not written to settings.json'
        foreach($badIdle in @('45','10','auto','-15','15.5','')){
            $badIdleRun=Invoke-StartTestCli @('settings','-IdleStopMinutes',$badIdle,'-InstallRoot',$cliRoot)
            Check ($badIdleRun.exit -ne 0) "idle-cli: settings -IdleStopMinutes '$badIdle' is refused"
        }
        $badIdlePlan=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-IdleStopMinutes','45','-InstallRoot',$cliRoot)
        Check ($badIdlePlan.exit -ne 0 -and $badIdlePlan.text -like '*serving-settings-invalid-idle-stop*') 'idle-cli: plan -IdleStopMinutes 45 is refused with serving-settings-invalid-idle-stop'
        $badIdleSave=Invoke-StartTestCli @('settings','-IdleStopMinutes','45','-InstallRoot',$cliRoot)
        Check ($badIdleSave.text -like '*serving-settings-invalid-idle-stop*' -and ((Invoke-StartTestCli @('settings','-AsJson','-InstallRoot',$cliRoot)).text | ConvertFrom-Json).idleStopMinutes -eq 30) 'idle-cli: a refused value leaves the saved value unchanged'
        $wrongAction=Invoke-StartTestCli @('status','-IdleStopMinutes','30','-InstallRoot',$cliRoot)
        Check ($wrongAction.exit -ne 0 -and $wrongAction.text -like '*-IdleStopMinutes is supported only by plan, install, start and settings*') 'idle-cli: -IdleStopMinutes on another action is refused'
        $null=Invoke-StartTestCli @('settings','-IdleStopMinutes','0','-InstallRoot',$cliRoot)
        Check (-not ((Get-Content -LiteralPath (Join-Path $cliRoot 'settings.json') -Raw | ConvertFrom-Json).PSObject.Properties.Name -contains 'idleStopMinutes')) 'idle-cli: settings -IdleStopMinutes 0 removes the key'
    }
    # Context profile and slots on the CLI: saved by settings, a per-run override that is never saved, closed sets, refused without a measured row
    # (this release ships none) and ignored with -IgnoreUserSettings (the bench path).
    if(-not $cliChildrenElevated){
        $profileRoot=Join-Path $temp 'cli-serving-profile'
        New-Item -ItemType Directory -Path $profileRoot -Force | Out-Null
        $planPlain=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-InstallRoot',$profileRoot)
        $planDefaults=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-KvContextProfile','default','-KvSlots','1','-InstallRoot',$profileRoot)
        Check ($planPlain.exit -eq 0 -and $planDefaults.exit -eq 0 -and $planDefaults.text -ceq $planPlain.text) 'serving-profile-cli: plan -KvContextProfile default -KvSlots 1 is byte-identical to a plan without them'
        Check (-not (($planPlain.text | ConvertFrom-Json).PSObject.Properties.Name -contains 'servingProfile')) 'serving-profile-cli: a default plan has no servingProfile field'
        $planLong=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-KvContextProfile','long','-InstallRoot',$profileRoot)
        Check ($planLong.exit -ne 0 -and $planLong.text -like '*Not measured for this model and engine.*') 'serving-profile-cli: plan -KvContextProfile long is refused with the plain reason (no measured row ships)'
        $planTwo=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-KvSlots','2','-InstallRoot',$profileRoot)
        Check ($planTwo.exit -ne 0 -and $planTwo.text -like '*Not measured for this model and engine.*') 'serving-profile-cli: plan -KvSlots 2 is refused with the plain reason'
        $setProfile=Invoke-StartTestCli @('settings','-KvContextProfile','long','-KvSlots','2','-InstallRoot',$profileRoot)
        $setLines=(($setProfile.text -replace '\r','') -split "`n")
        Check ($setProfile.exit -eq 0 -and ($setLines -contains 'contextProfile: long') -and ($setLines -contains 'slots: 2')) 'serving-profile-cli: settings -KvContextProfile long -KvSlots 2 writes both and prints them'
        $profileJson=(Invoke-StartTestCli @('settings','-AsJson','-InstallRoot',$profileRoot)).text | ConvertFrom-Json
        $profileStored=Get-Content -LiteralPath (Join-Path $profileRoot 'settings.json') -Raw | ConvertFrom-Json
        Check ($profileJson.contextProfile -ceq 'long' -and $profileJson.slots -eq 2 -and $profileStored.contextProfile -ceq 'long' -and $profileStored.slots -eq 2) 'serving-profile-cli: settings -AsJson and settings.json carry contextProfile long and slots 2'
        $planSavedProfile=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-InstallRoot',$profileRoot)
        Check ($planSavedProfile.exit -ne 0 -and $planSavedProfile.text -like '*Not measured for this model and engine.*') 'serving-profile-cli: the saved options apply to plan (and are refused without a row)'
        $planBench=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-IgnoreUserSettings','-InstallRoot',$profileRoot)
        Check ($planBench.exit -eq 0 -and $planBench.text -ceq $planPlain.text) 'serving-profile-cli: with -IgnoreUserSettings both saved options are ignored and the plan is byte-identical to the default plan'
        $planOverride=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-KvContextProfile','default','-KvSlots','1','-InstallRoot',$profileRoot)
        Check ($planOverride.exit -eq 0 -and $planOverride.text -ceq $planPlain.text) 'serving-profile-cli: explicit default values win over the saved options for this run'
        $stillLong=(Invoke-StartTestCli @('settings','-AsJson','-InstallRoot',$profileRoot)).text | ConvertFrom-Json
        Check ($stillLong.contextProfile -ceq 'long' -and $stillLong.slots -eq 2) 'serving-profile-cli: a per-run value on plan is not written to settings.json'
        $badSlots=Invoke-StartTestCli @('settings','-KvSlots','3','-InstallRoot',$profileRoot)
        Check ($badSlots.exit -ne 0 -and $badSlots.text -like '*serving-settings-invalid-slots*') 'serving-profile-cli: settings -KvSlots 3 is refused with serving-settings-invalid-slots'
        $badSlotsPlan=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-KvSlots','1.5','-IgnoreUserSettings','-InstallRoot',$profileRoot)
        Check ($badSlotsPlan.exit -ne 0 -and $badSlotsPlan.text -like '*serving-settings-invalid-slots*') 'serving-profile-cli: plan -KvSlots 1.5 is refused, not rounded'
        $badProfile=Invoke-StartTestCli @('settings','-KvContextProfile','short','-InstallRoot',$profileRoot)
        Check ($badProfile.exit -ne 0 -and ((Invoke-StartTestCli @('settings','-AsJson','-InstallRoot',$profileRoot)).text | ConvertFrom-Json).contextProfile -ceq 'long') 'serving-profile-cli: settings -KvContextProfile short is refused and leaves the saved value unchanged'
        $wrongProfileAction=Invoke-StartTestCli @('status','-KvContextProfile','long','-InstallRoot',$profileRoot)
        Check ($wrongProfileAction.exit -ne 0 -and $wrongProfileAction.text -like '*-KvContextProfile is supported only by plan, install, start and settings*') 'serving-profile-cli: -KvContextProfile on another action is refused'
        $wrongSlotsAction=Invoke-StartTestCli @('status','-KvSlots','2','-InstallRoot',$profileRoot)
        Check ($wrongSlotsAction.exit -ne 0 -and $wrongSlotsAction.text -like '*-KvSlots is supported only by plan, install, start and settings*') 'serving-profile-cli: -KvSlots on another action is refused'
        $null=Invoke-StartTestCli @('settings','-KvContextProfile','default','-KvSlots','1','-InstallRoot',$profileRoot)
        $upperProfile=Invoke-StartTestCli @('settings','-KvContextProfile','LONG','-InstallRoot',$profileRoot)
        Check ($upperProfile.exit -eq 0 -and (Get-Content -LiteralPath (Join-Path $profileRoot 'settings.json') -Raw | ConvertFrom-Json).contextProfile -ceq 'long') 'serving-profile-cli: settings -KvContextProfile LONG stores long'
        $null=Invoke-StartTestCli @('settings','-KvContextProfile','default','-InstallRoot',$profileRoot)
        # The file may now be an empty object, so the names are enumerated one by one (no member access on an empty list).
        $clearedNames=@((Get-Content -LiteralPath (Join-Path $profileRoot 'settings.json') -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $_.Name })
        Check (-not ($clearedNames -contains 'contextProfile') -and -not ($clearedNames -contains 'slots')) 'serving-profile-cli: the default values remove both keys'
        $settingsDefault=(Invoke-StartTestCli @('settings','-AsJson','-InstallRoot',$profileRoot)).text | ConvertFrom-Json
        Check ($settingsDefault.contextProfile -ceq 'default' -and $settingsDefault.slots -eq 1) 'serving-profile-cli: settings -AsJson shows default and 1 when nothing is saved'
        # The vision option (-Vision off|on): plan and start only, never saved. Every vision start is refused (nothing here ships a measured row).
        $visionOff=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-Vision','off','-InstallRoot',$profileRoot,'-IgnoreUserSettings')
        $visionNone=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-InstallRoot',$profileRoot,'-IgnoreUserSettings')
        Check ($visionOff.exit -eq 0 -and $visionOff.text -ceq $visionNone.text -and -not (($visionOff.text | ConvertFrom-Json).PSObject.Properties.Name -contains 'vision') -and (($visionOff.text | ConvertFrom-Json).serverArguments -ccontains '--no-mmproj')) 'vision-cli: plan -Vision off is byte-identical to a plan without it and keeps --no-mmproj'
        $visionOn=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-Vision','on','-InstallRoot',$profileRoot,'-IgnoreUserSettings')
        Check ($visionOn.exit -ne 0 -and $visionOn.text -like '*vision-not-measured*' -and $visionOn.text -like '*Nothing was started*') 'vision-cli: plan -Vision on is refused with vision-not-measured (no measured vision row ships)'
        $visionOnLong=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-Vision','on','-KvContextProfile','long','-InstallRoot',$profileRoot,'-IgnoreUserSettings')
        Check ($visionOnLong.exit -ne 0 -and $visionOnLong.text -like '*vision-not-measured*') 'vision-cli: plan -Vision on with a context profile is refused the same way'
        $visionWrongAction=Invoke-StartTestCli @('status','-Vision','on','-InstallRoot',$profileRoot)
        Check ($visionWrongAction.exit -ne 0 -and $visionWrongAction.text -like '*-Vision is supported only by plan and start*') 'vision-cli: -Vision on another action is refused'
        $visionSettings=Invoke-StartTestCli @('settings','-Vision','on','-InstallRoot',$profileRoot)
        Check ($visionSettings.exit -ne 0 -and $visionSettings.text -like '*-Vision is supported only by plan and start*') 'vision-cli: settings -Vision is refused: there is no saved vision setting'
        $visionInstall=Invoke-StartTestCli @('install','-Vision','on','-InstallRoot',$profileRoot)
        Check ($visionInstall.exit -ne 0 -and $visionInstall.text -like '*-Vision is supported only by plan and start*') 'vision-cli: install -Vision is refused'
        $visionBad=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-Vision','maybe','-InstallRoot',$profileRoot)
        Check ($visionBad.exit -ne 0) 'vision-cli: -Vision maybe is refused (a closed set)'
        Check (-not (Test-Path -LiteralPath (Join-Path $profileRoot 'settings.json') -PathType Leaf) -or -not ((Get-Content -LiteralPath (Join-Path $profileRoot 'settings.json') -Raw) -match 'vision')) 'vision-cli: nothing about vision is ever written to settings.json'
        # The speculation option (-Speculation off|ngram|mtp): plan and start only, never saved, default off. Nothing here ships a measured row.
        $specOff=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-Speculation','off','-InstallRoot',$profileRoot,'-IgnoreUserSettings')
        Check ($specOff.exit -eq 0 -and $specOff.text -ceq $visionNone.text -and -not (($specOff.text | ConvertFrom-Json).PSObject.Properties.Name -contains 'speculation') -and (($specOff.text | ConvertFrom-Json).serverArguments -join ' ').Contains('--spec-type none')) 'speculation-cli: plan -Speculation off is byte-identical to a plan without it and keeps --spec-type none'
        foreach($specMode in @('ngram','mtp')){
            $specOn=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-Speculation',$specMode,'-KvContextProfile','long','-InstallRoot',$profileRoot,'-IgnoreUserSettings')
            Check ($specOn.exit -ne 0 -and $specOn.text -like '*speculation-not-measured*' -and $specOn.text -like '*Nothing was started*') "speculation-cli: plan -Speculation $specMode is refused with speculation-not-measured (no measured row ships)"
        }
        $specPrefix=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-Sp','ngram','-InstallRoot',$profileRoot,'-IgnoreUserSettings')
        Check ($specPrefix.exit -ne 0 -and $specPrefix.text -like '*speculation-not-measured*') 'speculation-cli: -Sp binds -Speculation'
        foreach($specAction in @('status','settings','install','stop')){
            $specWrong=Invoke-StartTestCli @($specAction,'-Speculation','ngram','-InstallRoot',$profileRoot)
            Check ($specWrong.exit -ne 0 -and $specWrong.text -like '*-Speculation is supported only by plan and start*') "speculation-cli: $specAction -Speculation is refused: there is no saved speculation setting"
        }
        $specBad=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-Speculation','draft-simple','-InstallRoot',$profileRoot)
        Check ($specBad.exit -ne 0) 'speculation-cli: -Speculation draft-simple is refused (a closed set: off|ngram|mtp)'
        Check (-not (Test-Path -LiteralPath (Join-Path $profileRoot 'settings.json') -PathType Leaf) -or -not ((Get-Content -LiteralPath (Join-Path $profileRoot 'settings.json') -Raw) -match 'peculation')) 'speculation-cli: nothing about speculation is ever written to settings.json'
        $specSource=Get-Content -LiteralPath (Join-Path $root 'fast-llm.ps1') -Raw
        Check ($specSource.Contains("-IgnoreUserSettings") -and -not [regex]::IsMatch($specSource,'(?i)resolvedServing\.speculation|servingOptions\.speculation|\$settings\.speculation')) 'speculation-cli: no saved or resolved setting feeds the option, so -IgnoreUserSettings and the background starts keep none'
    }
    # A malformed settings.json is said out loud by a live start, and only there. The decision is a pure function, tested in-process;
    # a real 'start' child is never run by a mock suite (it would take the lock, write status and probe hardware).
    . (Join-Path $root 'src/FastLlm.ServingSettings.ps1')
    $malCliRoot=Join-Path $temp 'cli-malformed'
    New-Item -ItemType Directory -Path $malCliRoot -Force | Out-Null
    Check ($null -eq (Get-FastLlmServingSettingsWarning -InstallRoot $malCliRoot)) 'cli-malformed-settings: an absent settings.json gives no warning'
    [IO.File]::WriteAllText((Join-Path $malCliRoot 'settings.json'),'{not json')
    Check ((Get-FastLlmServingSettingsWarning -InstallRoot $malCliRoot) -ceq 'settings.json is not valid JSON, so FastLLM is using the default settings. Fix or delete the file to change settings.') 'cli-malformed-settings: a malformed settings.json gives the defaults-are-used warning'
    [IO.File]::WriteAllText((Join-Path $malCliRoot 'settings.json'),'{"serverPort":18181}')
    Check ($null -eq (Get-FastLlmServingSettingsWarning -InstallRoot $malCliRoot)) 'cli-malformed-settings: a valid settings.json gives no warning'
    [IO.File]::WriteAllText((Join-Path $malCliRoot 'settings.json'),'{not json')
    $liveStartSource=[IO.File]::ReadAllText((Join-Path $root 'fast-llm.ps1'))
    Check ($liveStartSource.Contains("if (`$effectiveAction -eq 'start' -and -not `$DryRun -and -not `$AsJson -and -not `$IgnoreUserSettings) {") -and $liveStartSource.Contains('$servingWarning = Get-FastLlmServingSettingsWarning -InstallRoot $InstallRoot') -and $liveStartSource.Contains('Write-Warning $servingWarning')) 'cli-malformed-settings: fast-llm.ps1 warns through Get-FastLlmServingSettingsWarning on a live start only (not dry run, JSON or ignored settings)'
    $malPlan=Invoke-StartTestCli @('plan','-HardwareFile',$fixture,'-AsJson','-InstallRoot',$malCliRoot)
    Check ($malPlan.text -notlike '*not valid JSON*' -and $null -ne ($malPlan.text | ConvertFrom-Json)) 'cli-malformed-settings: plan -AsJson stays clean JSON'

    foreach($property in @('modelPath','backend','catalogVersion')){
        $original=$fresh.$property;$fresh.$property='changed';$state.events.Clear();$reason=$null
        try{Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null}catch{$reason=$_.Exception.Data['FastLlmReason']}
        Check ($reason -eq 'PlanChanged' -and -not $state.events.Contains('supervisor')) "$property changes cannot reach native launch"
        $fresh.$property=$original
    }
    foreach($property in @('sha256','upstreamRevision','upstreamLicenseSha256','artifactLicense')){
        $original=$fresh.model.$property;$fresh.model.$property='changed';$state.events.Clear();$reason=$null
        try{Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null}catch{$reason=$_.Exception.Data['FastLlmReason']}
        Check ($reason -eq 'PlanChanged' -and -not $state.events.Contains('supervisor')) "changed model $property cannot reach native launch"
        $fresh.model.$property=$original
    }
    # A measured (recipe-origin) plan whose start re-plan lost the card identity or the recipe must re-plan, never run as estimated.
    $savedRecipe=$plan.recipe;$savedFreshRecipe=$fresh.recipe
    $plan.recipe=[pscustomobject]@{id='r1';origin='bitworks';label='Measured by Bitworks on this card'}
    $fresh.recipe=[pscustomobject]@{id=$null;origin='estimated';label='Estimated for your card'}
    $state.events.Clear();$reason=$null;$message=''
    try{Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null}catch{$reason=$_.Exception.Data['FastLlmReason'];$message=$_.Exception.Message}
    Check ($reason -eq 'PlanChanged' -and -not $state.events.Contains('supervisor') -and $message -like "*measured recipe 'r1'*estimated*") 'a recipe plan that re-plans as estimated raises PlanChanged with the reason and never launches'
    $fresh.recipe=[pscustomobject]@{id='r2';origin='bitworks';label='Measured by Bitworks on this card'}
    $state.events.Clear();$reason=$null;$message=''
    try{Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null}catch{$reason=$_.Exception.Data['FastLlmReason'];$message=$_.Exception.Message}
    Check ($reason -eq 'PlanChanged' -and -not $state.events.Contains('supervisor') -and $message -like "*'r1'*'r2'*") 'a recipe plan that re-plans to another recipe raises PlanChanged'
    $fresh.recipe=[pscustomobject]@{id='r1';origin='bitworks';label='Measured by Bitworks on this card'}
    $state.events.Clear();$reason=$null
    try{Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null}catch{$reason=$_.Exception.Data['FastLlmReason']}
    Check ($null -eq $reason -and $state.events.Contains('supervisor')) 'a recipe plan that re-plans to the same recipe launches'
    $plan.recipe=[pscustomobject]@{id=$null;origin='estimated';label='Estimated for your card'}
    $fresh.recipe=[pscustomobject]@{id=$null;origin='estimated';label='Estimated for your card'}
    $state.events.Clear();$reason=$null
    try{Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null}catch{$reason=$_.Exception.Data['FastLlmReason']}
    Check ($null -eq $reason -and $state.events.Contains('supervisor')) 'an estimated plan that re-plans as estimated is unaffected'
    $plan.recipe=$savedRecipe;$fresh.recipe=$savedFreshRecipe;$state.events.Clear()

    $state.hash=$false;$state.events.Clear();$reason=$null
    try{Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null}catch{$reason=$_.Exception.Data['FastLlmReason']}
    Check ($reason -eq 'ModelNeedsProvisioning' -and ($state.events -join ',') -eq 'hash') 'integrity failure stops before probe or launch'
    $state.hash=$true;$state.consent=$false;$state.events.Clear();$caught=$false
    try{Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null}catch{$caught=$_.Exception.Message -match 'consent'}
    Check ($caught -and -not $state.events.Contains('supervisor')) 'missing consent cannot reach native launch'
    $state.consent=$true

    # Engine component plans: the verified component executable is what runs; a missing component is a typed failure, with no install and no fallback.
    $shippedComponents=@(Get-FastLlmComponents -ComponentsPath (Join-Path $root 'config/components.json'))
    $componentEntry=@($shippedComponents | Where-Object { [string]$_.id -ceq 'llama.cpp-b10698-vulkan' })[0]
    $componentExe=& $module { param($R,$L) Join-FastLlmContainedPath -Root $R -Child $L -Label 'Engine component executable path' } (Get-FastLlmComponentRoot -InstallRoot $temp -Component $componentEntry) ([string]$componentEntry.entryPoint)
    $componentPlan=$plan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $componentPlan.enginePath=$componentExe
    $componentPlan | Add-Member -NotePropertyName engineComponentId -NotePropertyValue 'llama.cpp-b10698-vulkan'
    $freshComponent=$componentPlan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $savedFresh=$state.fresh;$state.fresh=$freshComponent
    $state.componentOk=$false;$state.events.Clear();$code=$null;$message=''
    try{Start-FastLlmServer -Plan $componentPlan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null}catch{$code=$_.Exception.Data['FastLlmFailureCode'];$message=$_.Exception.Message}
    Check ($code -ceq 'needs-setup-component-missing' -and $message -like '*llama.cpp-b10698-vulkan*' -and ($state.events -join ',') -ceq 'component-check') 'a component plan whose component is not installed fails typed, naming it, before any hashing, probe, install or launch'
    $state.componentOk=$true;$state.events.Clear();$state.observed=$null
    $result=Start-FastLlmServer -Plan $componentPlan -CatalogPath $catalogPath -InstallRoot $temp
    Check ($result -eq 0 -and $state.events.Contains('supervisor') -and -not $state.events.Contains('INSTALL-COMPONENT') -and $state.observed.enginePath -ceq $componentExe) 'a component plan with an installed component launches on the component executable, with no install call'
    $wrongExe=$componentPlan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $wrongExe.enginePath=$plan.enginePath
    $state.events.Clear();$caught=$false
    try{Start-FastLlmServer -Plan $wrongExe -CatalogPath $catalogPath -InstallRoot $temp | Out-Null}catch{$caught=$_.Exception.Message -match 'does not match the verified installed engine'}
    Check ($caught -and -not $state.events.Contains('supervisor')) 'a component plan that points at the built-in engine instead is refused before launch'
    $state.fresh=$savedFresh;$state.componentOk=$true;$state.events.Clear()

    # ---- a HIP component plan. Start order: no built-in engine check and no catalog asset check; every component in the chain verified (Full), the first
    # failure named; the resolved backend must equal the plan backend; device binding enforce is refused before anything runs. ----
    $hipEngineEntry=@($shippedComponents | Where-Object { [string]$_.id -ceq 'llama.cpp-hip-b11658' })[0]
    $hipExe=& $module { param($R,$L) Join-FastLlmContainedPath -Root $R -Child $L -Label 'Engine component executable path' } (Get-FastLlmComponentRoot -InstallRoot $temp -Component $hipEngineEntry) ([string]$hipEngineEntry.entryPoint)
    $hipPlan=$plan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $hipPlan.enginePath=$hipExe;$hipPlan.backend='hip'
    $hipPlan | Add-Member -NotePropertyName engineComponentId -NotePropertyValue 'llama.cpp-hip-b11658'
    $hipPlan | Add-Member -NotePropertyName runtimeRoots -NotePropertyValue @('C:\rt\bin')
    $freshHip=$hipPlan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $state.fresh=$freshHip;$state.componentOk=$true;$state.failComponent='';$state.events.Clear();$state.componentCalls.Clear();$state.observed=$null;$engineChecksBefore=$state.engineChecks
    $result=Start-FastLlmServer -Plan $hipPlan -CatalogPath $catalogPath -InstallRoot $temp
    Check ($result -eq 0 -and $state.events.Contains('supervisor') -and $state.observed.backend -ceq 'hip' -and $state.observed.enginePath -ceq $hipExe) 'a HIP component plan launches on the component executable with backend hip, although the catalog rocm asset is disabled'
    Check ($state.engineChecks -eq $engineChecksBefore) 'the verification inside Start-FastLlmServer for a HIP component plan never runs the built-in engine installation check (the hardware probe of the re-plan is separate)'
    Check (($state.componentCalls -join ',') -ceq 'amd-rocm-gfx1100-10.0.0:Full,llama.cpp-hip-b11658:Full') 'a HIP start verifies the runtime and then the engine, each at Depth Full'
    $state.fresh=$savedFresh;$state.events.Clear();$state.componentCalls.Clear();$engineChecksBefore=$state.engineChecks
    Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null
    Check ($state.engineChecks -eq $engineChecksBefore + 1) 'positive control: a built-in (non-component) plan still runs the built-in engine installation check exactly once'
    foreach($missingCase in @(@{id='amd-rocm-gfx1100-10.0.0';expected='amd-rocm-gfx1100-10.0.0'},@{id='llama.cpp-hip-b11658';expected='llama.cpp-hip-b11658'})){
        $state.fresh=$freshHip;$state.failComponent=$missingCase.id;$state.events.Clear();$state.componentCalls.Clear();$engineChecksBefore=$state.engineChecks;$code=$null;$message='';$named=$null;$unavailableNamed=$null
        try{Start-FastLlmServer -Plan $hipPlan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null}catch{$code=$_.Exception.Data['FastLlmFailureCode'];$message=$_.Exception.Message;$named=$_.Exception.Data['FastLlmComponentId'];$unavailableNamed=$_.Exception.Data['FastLlmUnavailableComponentId']}
        Check ($code -ceq 'needs-setup-component-missing' -and $named -ceq 'llama.cpp-hip-b11658' -and $unavailableNamed -ceq $missingCase.expected -and $message -like "*'$($missingCase.expected)'*" -and -not $state.events.Contains('supervisor') -and -not $state.events.Contains('hash') -and -not $state.events.Contains('INSTALL-COMPONENT') -and $state.engineChecks -eq $engineChecksBefore) "a HIP start whose $($missingCase.id) fails its check is needs-setup-component-missing naming it (the install target stays the engine), before any hash, install, probe or launch"
    }
    $state.failComponent='amd-rocm-gfx1100-10.0.0';$state.componentCalls.Clear()
    try{Start-FastLlmServer -Plan $hipPlan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null}catch{}
    Check (($state.componentCalls -join ',') -ceq 'amd-rocm-gfx1100-10.0.0:Full') 'the chain stops at the first failing component (the runtime), so the engine is not reported as the cause'
    $state.failComponent=''
    # Backend mismatch: the plan backend must equal the resolved engine component's backend, in both directions.
    foreach($mismatch in @(@{label='a Vulkan plan on the HIP engine component';backend='Vulkan';component='llama.cpp-hip-b11658'},@{label='a hip plan on the Vulkan engine component';backend='hip';component='llama.cpp-b10698-vulkan'})){
        $mismatchPlan=$componentPlan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
        $mismatchPlan.backend=$mismatch.backend;$mismatchPlan.engineComponentId=$mismatch.component
        $mismatchEntry=@($shippedComponents | Where-Object { [string]$_.id -ceq $mismatch.component })[0]
        $mismatchPlan.enginePath=& $module { param($R,$L) Join-FastLlmContainedPath -Root $R -Child $L -Label 'Engine component executable path' } (Get-FastLlmComponentRoot -InstallRoot $temp -Component $mismatchEntry) ([string]$mismatchEntry.entryPoint)
        $state.fresh=$mismatchPlan;$state.events.Clear();$code=$null
        try{Start-FastLlmServer -Plan $mismatchPlan -CatalogPath $catalogPath -InstallRoot $temp | Out-Null}catch{$code=$_.Exception.Data['FastLlmFailureCode']}
        Check ($code -ceq 'recipe-engine-backend-mismatch' -and -not $state.events.Contains('supervisor') -and -not $state.events.Contains('hash')) "$($mismatch.label) is refused as recipe-engine-backend-mismatch before any hash or launch"
    }
    # A hip plan with no engine component is not a thing: it stays refused (and never reaches the catalog rocm asset).
    $bareHip=$plan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $bareHip.backend='hip';$state.fresh=$bareHip;$state.events.Clear();$caught=$false
    try{Start-FastLlmServer -Plan $bareHip -CatalogPath $catalogPath -InstallRoot $temp | Out-Null}catch{$caught=$_.Exception.Message -match "unknown backend 'hip'"}
    Check ($caught -and -not $state.events.Contains('supervisor')) 'a hip plan without an engine component is refused'
    # Device binding is Vulkan-only: enforce is refused before any check, record and off are not.
    $state.fresh=$freshHip;$state.events.Clear();$state.componentCalls.Clear();$engineChecksBefore=$state.engineChecks;$code=$null;$reason=$null;$message=''
    try{Start-FastLlmServer -Plan $hipPlan -CatalogPath $catalogPath -InstallRoot $temp -DeviceBinding enforce | Out-Null}catch{$code=$_.Exception.Data['FastLlmFailureCode'];$reason=$_.Exception.Data['FastLlmReason'];$message=$_.Exception.Message}
    Check ($code -ceq 'device-binding-unsupported-backend' -and $reason -ceq 'DeviceBindingFailed' -and $message -like 'device-binding-unsupported-backend:*' -and $state.events.Count -eq 0 -and $state.componentCalls.Count -eq 0 -and $state.engineChecks -eq $engineChecksBefore) '-DeviceBinding enforce on a HIP plan is device-binding-unsupported-backend (never recovered), before any verification or launch'
    foreach($allowed in @('record','off')){
        $state.events.Clear();$state.observed=$null;$state.supervisorBinding=$null
        $allowedResult=Start-FastLlmServer -Plan $hipPlan -CatalogPath $catalogPath -InstallRoot $temp -DeviceBinding $allowed
        Check ($allowedResult -eq 0 -and $state.events.Contains('supervisor')) "-DeviceBinding $allowed on a HIP plan still starts"
    }
    $state.fresh=$savedFresh;$state.componentOk=$true;$state.failComponent='';$state.events.Clear()

    # ================= the start-time fallback (Start-FastLlmServer): an automatically chosen HIP setup that fails to start is replaced, once and visibly, by the Vulkan setup =================
    function New-FallbackTestFailure([string]$Code,[string]$Reason){
        $failure=New-Object InvalidOperationException('simulated start failure '+$Code)
        if($Code){$failure.Data['FastLlmFailureCode']=$Code}
        if($Reason){$failure.Data['FastLlmReason']=$Reason}
        return $failure
    }
    $autoHip=$hipPlan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $autoHip | Add-Member -NotePropertyName recipe -NotePropertyValue ([pscustomobject]@{id='hip-recipe';origin='bitworks';label='Measured by Bitworks'}) -Force
    $vulkanStandIn=$plan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $vulkanStandIn | Add-Member -NotePropertyName recipe -NotePropertyValue ([pscustomobject]@{id='vulkan-recipe';origin='bitworks';label='Measured by Bitworks'}) -Force
    $vulkanStandIn | Add-Member -NotePropertyName fallback -NotePropertyValue ([pscustomobject]@{fromRecipe='hip-recipe';toRecipe='vulkan-recipe';toModelId=[string]$plan.model.id;reason='start-failed';applied=$true}) -Force
    $state.fallbackPlan=$vulkanStandIn
    $fallbackHost=New-Object 'Collections.Generic.List[string]'
    function Invoke-FallbackStart($StartPlan,$Fresh,$Failures){
        $state.fresh=$Fresh;$state.events.Clear();$state.supervisorPlans.Clear();$state.supervisorFailures.Clear();$state.fallbackArgs=$null;$state.planBound.Clear();$state.componentOk=$true;$state.failComponent='';$fallbackHost.Clear()
        foreach($queued in $Failures){$state.supervisorFailures.Enqueue($queued)}
        $outcome=[pscustomobject]@{failure=$null;result=$null}
        # Write-Host output is captured through the information stream so the console line can be asserted.
        try{$outcome.result=Start-FastLlmServer -Plan $StartPlan -CatalogPath $catalogPath -InstallRoot $temp 6>&1 | ForEach-Object { if($_ -is [Management.Automation.InformationRecord]){$fallbackHost.Add([string]$_.MessageData)}else{$_} }}catch{$outcome.failure=$_.Exception}
        return $outcome
    }
    # The pending form is refused before anything runs; the supervisor is never reached.
    $pendingPlan=$autoHip | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $pendingPlan.enginePath=$null;$pendingPlan.serverArguments=@()
    $pendingPlan | Add-Member -NotePropertyName setup -NotePropertyValue ([pscustomobject]@{pendingComponents=@([pscustomobject]@{id='amd-rocm-gfx1100-10.0.0';name='AMD ROCm runtime';kind='runtime';version='10.0.0';sourceHosts=@('repo.radeon.com');redirectHosts=@();downloadBytes=1;licenseLinks=@();consent='accept';unverified=$false})}) -Force
    $pendingOutcome=Invoke-FallbackStart $pendingPlan $pendingPlan @()
    Check ($null -ne $pendingOutcome.failure -and $pendingOutcome.failure.Data['FastLlmFailureCode'] -ceq 'needs-setup-component-missing' -and $pendingOutcome.failure.Data['FastLlmUnavailableComponentId'] -ceq 'amd-rocm-gfx1100-10.0.0' -and -not $state.events.Contains('supervisor') -and -not $state.events.Contains('hash') -and -not $state.events.Contains('reprobe')) 'a pending plan (components not installed, no engine path) is refused needs-setup-component-missing; the supervisor is never called'
    # Each failure of the first run gives exactly one second run, on the Vulkan stand-in, and the console line names the reason.
    foreach($fallbackCase in @(
            @{label='hip-dll-missing';code='hip-dll-missing';reason='HipDllFailed';expect='hip-dll-missing'},
            @{label='hip-dll-blocked';code='hip-dll-blocked';reason='HipDllFailed';expect='hip-dll-blocked'},
            @{label='an untyped self-test failure';code='';reason='RuntimeCheckFailed';expect='start-failed'})){
        $vulkanStandIn.fallback.reason=$fallbackCase.expect
        $outcome=Invoke-FallbackStart $autoHip $autoHip @((New-FallbackTestFailure $fallbackCase.code $fallbackCase.reason))
        $secondPlan=$null;if($state.supervisorPlans.Count -ge 2){$secondPlan=$state.supervisorPlans[1]}
        Check ($null -eq $outcome.failure -and $outcome.result -eq 0 -and $state.supervisorPlans.Count -eq 2 -and $null -ne $secondPlan -and $secondPlan.recipe.id -ceq 'vulkan-recipe' -and $secondPlan.fallback.applied -and $secondPlan.fallback.fromRecipe -ceq 'hip-recipe' -and $secondPlan.fallback.reason -ceq $fallbackCase.expect) "$($fallbackCase.label): exactly one second supervised run, on the Vulkan stand-in stamped with the reason $($fallbackCase.expect)"
        Check ($state.fallbackArgs[0] -ceq 'hip-recipe' -and $state.fallbackArgs[1] -ceq $fallbackCase.expect) "$($fallbackCase.label): the stand-in is planned with -FallbackFromRecipe hip-recipe and the reason $($fallbackCase.expect)"
        Check (@($fallbackHost | Where-Object { $_ -like "*$($fallbackCase.expect)*Started the Vulkan setup instead*" }).Count -eq 1) "$($fallbackCase.label): the console line names the reason and says the Vulkan setup was started instead"
    }
    # The stand-in is verified like any other start (engine, model, hash, consent) before it launches, and the first run's HIP checks ran first.
    $vulkanStandIn.fallback.reason='start-failed'
    $outcome=Invoke-FallbackStart $autoHip $autoHip @((New-FallbackTestFailure '' 'RuntimeCheckFailed'))
    Check (@($state.events | Where-Object { $_ -ceq 'hash' }).Count -eq 2 -and @($state.events | Where-Object { $_ -ceq 'reprobe' }).Count -eq 3 -and ($state.events -join ',') -ceq 'component-check,component-check,hash,reprobe,supervisor,reprobe,hash,reprobe,supervisor') 'the stand-in is planned from a fresh probe and goes through the full pre-launch checks again (model hash, re-probe) before its own launch'
    # Once only: a failing second run propagates and there is no third run.
    $outcome=Invoke-FallbackStart $autoHip $autoHip @((New-FallbackTestFailure 'hip-dll-missing' 'HipDllFailed'),(New-FallbackTestFailure 'self-test-failed' 'RuntimeCheckFailed'))
    Check ($null -ne $outcome.failure -and $outcome.failure.Data['FastLlmFailureCode'] -ceq 'self-test-failed' -and $state.supervisorPlans.Count -eq 2) 'fallback happens once: the second run''s failure propagates and there is no third run'
    # Failures that are not about the HIP setup never fall back.
    foreach($noFallbackReason in @('DeviceBindingFailed','PlanChanged','ModelNeedsProvisioning','PortInUse')){
        $outcome=Invoke-FallbackStart $autoHip $autoHip @((New-FallbackTestFailure $(if($noFallbackReason -ceq 'PortInUse'){'port-in-use'}else{''}) $noFallbackReason))
        Check ($null -ne $outcome.failure -and $outcome.failure.Data['FastLlmReason'] -ceq $noFallbackReason -and $state.supervisorPlans.Count -eq 1 -and $null -eq $state.fallbackArgs) "a $noFallbackReason failure does not fall back"
    }
    # An explicit recipe never falls back, and neither does a plain Vulkan plan.
    $explicitHip=$autoHip | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $explicitHip | Add-Member -NotePropertyName requestedRecipeId -NotePropertyValue 'hip-recipe' -Force
    $outcome=Invoke-FallbackStart $explicitHip $explicitHip @((New-FallbackTestFailure 'hip-dll-missing' 'HipDllFailed'))
    Check ($null -ne $outcome.failure -and $outcome.failure.Data['FastLlmFailureCode'] -ceq 'hip-dll-missing' -and $state.supervisorPlans.Count -eq 1 -and $null -eq $state.fallbackArgs) 'an explicit -RecipeId HIP plan (requestedRecipeId set) never falls back'
    $outcome=Invoke-FallbackStart $plan $savedFresh @((New-FallbackTestFailure '' 'RuntimeCheckFailed'))
    Check ($null -ne $outcome.failure -and $state.supervisorPlans.Count -eq 1 -and $null -eq $state.fallbackArgs) 'a plain Vulkan plan never falls back'
    # A crash after the server was ready, and a failure before the spawn that is not about HIP (an occupied port), are not start failures of the HIP setup.
    $afterReadyFailure=New-FallbackTestFailure '' 'RuntimeCheckFailed'
    $afterReadyFailure.Data['FastLlmAfterReady']=$true
    $outcome=Invoke-FallbackStart $autoHip $autoHip @($afterReadyFailure)
    Check ($null -ne $outcome.failure -and $state.supervisorPlans.Count -eq 1 -and $null -eq $state.fallbackArgs) 'a failure after the server was ready never falls back (the fallback is a start-time mechanism)'
    $outcome=Invoke-FallbackStart $autoHip $autoHip @((New-FallbackTestFailure '' ''))
    Check ($null -ne $outcome.failure -and $state.supervisorPlans.Count -eq 1 -and $null -eq $state.fallbackArgs) 'an untyped failure before the spawn (the port is occupied) does not fall back'
    # The stand-in's own failure ends the attempt: tagged, with the first code, so the CLI never re-plans onto the HIP setup.
    $outcome=Invoke-FallbackStart $autoHip $autoHip @((New-FallbackTestFailure 'hip-dll-missing' 'HipDllFailed'),(New-FallbackTestFailure '' 'PlanChanged'))
    Check ($null -ne $outcome.failure -and $outcome.failure.Data['FastLlmReason'] -ceq 'PlanChanged' -and $outcome.failure.Data['FastLlmFallbackAttempted'] -eq $true -and $outcome.failure.Data['FastLlmFallbackFirstCode'] -ceq 'hip-dll-missing' -and $state.supervisorPlans.Count -eq 2) 'a PlanChanged from the stand-in start is tagged FastLlmFallbackAttempted with the first HIP code; exactly one HIP run and one stand-in run happened'
    # The stand-in cannot be planned: the first failure is what the user sees, with no false "started" line.
    & $module { $script:startTestState.planFailsOnFallback=$true }
    $outcome=Invoke-FallbackStart $autoHip $autoHip @((New-FallbackTestFailure 'hip-dll-missing' 'HipDllFailed'))
    & $module { $script:startTestState.planFailsOnFallback=$false }
    Check ($null -ne $outcome.failure -and $outcome.failure.Data['FastLlmFailureCode'] -ceq 'hip-dll-missing' -and $outcome.failure.Data['FastLlmFallbackAttempted'] -eq $true -and $state.supervisorPlans.Count -eq 1 -and @($fallbackHost | Where-Object { $_ -like '*Started the Vulkan setup instead*' }).Count -eq 0) 'when the stand-in cannot be planned the first HIP failure propagates and no "started Vulkan" line was printed'
    # The probe for the stand-in fails: the failure is tagged and the first HIP code is kept.
    $state.probeFailAt=2
    $outcome=Invoke-FallbackStart $autoHip $autoHip @((New-FallbackTestFailure 'hip-dll-missing' 'HipDllFailed'))
    $state.Remove('probeFailAt')
    Check ($null -ne $outcome.failure -and $outcome.failure.Data['FastLlmFailureCode'] -ceq 'hip-dll-missing' -and $outcome.failure.Data['FastLlmFallbackAttempted'] -eq $true -and $state.supervisorPlans.Count -eq 1) 'a hardware probe failure while planning the stand-in is tagged and keeps the first HIP failure'
    # The stand-in model is not installed: a typed failure names it and the install command.
    $missingModelPlan=$vulkanStandIn | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $missingModelPlan.modelPath=Join-Path $temp 'models/not-there.gguf'
    $state.fallbackPlan=$missingModelPlan
    $outcome=Invoke-FallbackStart $autoHip $autoHip @((New-FallbackTestFailure 'hip-dll-missing' 'HipDllFailed'))
    Check ($null -ne $outcome.failure -and $outcome.failure.Data['FastLlmFailureCode'] -ceq 'fallback-model-not-installed' -and $outcome.failure.Message -like "*$([string]$plan.model.id)*" -and $outcome.failure.Message -like '*fast-llm.ps1 install*' -and $outcome.failure.Data['FastLlmFallbackAttempted'] -eq $true -and $state.supervisorPlans.Count -eq 1) 'a missing stand-in model is the typed failure fallback-model-not-installed, naming the model and the install command'
    $state.fallbackPlan=$vulkanStandIn
    $outcome=Invoke-FallbackStart $autoHip $autoHip @((New-FallbackTestFailure 'hip-dll-blocked' 'HipDllFailed'))
    Check (@($fallbackHost | Where-Object { $_ -like '*hip-dll-blocked*simulated start failure hip-dll-blocked*Started the Vulkan setup instead*' }).Count -eq 1) 'the console line keeps the first HIP failure message and code'
    # A fallback plan re-plans to the same recipe: the internal re-plan receives the fallback parameters, the recipe is unchanged and the supervisor sees the fallback.
    $state.fresh=$vulkanStandIn
    $outcome=Invoke-FallbackStart $vulkanStandIn $vulkanStandIn @()
    Check ($null -eq $outcome.failure -and $state.fallbackArgs[0] -ceq 'hip-recipe' -and $state.supervisorPlans.Count -eq 1 -and $state.supervisorPlans[0].recipe.id -ceq 'vulkan-recipe' -and $state.supervisorPlans[0].fallback.applied) 'a fallback plan re-plans to the same recipe (the re-plan gets -FallbackFromRecipe and -FallbackReason, no PlanChanged) and reaches the supervisor with its fallback'
    $outcome=Invoke-FallbackStart $plan $savedFresh @()
    Check ($null -eq $outcome.failure -and $null -eq $state.fallbackArgs -and ($state.planBound[0] -split ',') -notcontains 'FallbackFromRecipe' -and ($state.planBound[0] -split ',') -notcontains 'FallbackReason') 'a plan without a fallback keeps the re-plan parameter set it always had'
    # A stand-in whose recipe stops applying at start is refused like any other changed recipe.
    $changedStandIn=$vulkanStandIn | ConvertTo-Json -Depth 12 | ConvertFrom-Json
    $changedStandIn.recipe.id='another-recipe'
    $state.fallbackPlan=$changedStandIn
    $outcome=Invoke-FallbackStart $vulkanStandIn $changedStandIn @()
    Check ($null -ne $outcome.failure -and $outcome.failure.Data['FastLlmReason'] -ceq 'PlanChanged' -and $state.supervisorPlans.Count -eq 0) 'a stand-in replaced by another recipe at start is PlanChanged, not launched'
    $state.fallbackPlan=$null
    $state.fresh=$savedFresh;$state.supervisorFailures.Clear();$state.events.Clear()

    # ================= the API key in Start-FastLlmServer: fail closed, and the same key for the stand-in start =================
    # A fake protector and a generated marker key (never a real key). The mocked supervisor records which key each run was given.
    $keyProtector=@{
        Protect={ param([byte[]]$Bytes) $out=New-Object 'System.Collections.Generic.List[byte]';$out.AddRange([byte[]](0x46,0x4B,0x31));foreach($b in $Bytes){$out.Add([byte]($b -bxor 0x5A))};return ,($out.ToArray()) }
        Unprotect={ param([byte[]]$Bytes) if($Bytes.Length -lt 4 -or $Bytes[0] -ne 0x46 -or $Bytes[1] -ne 0x4B -or $Bytes[2] -ne 0x31){throw 'fake protector: not protected data'};$out=New-Object 'System.Collections.Generic.List[byte]';for($i=3;$i -lt $Bytes.Length;$i++){$out.Add([byte]($Bytes[$i] -bxor 0x5A))};return ,($out.ToArray()) }
    }
    $keyMarker='fl-'+('LEAKMARKER'*3)+'startKEY'+'Zq7_x'
    if($keyMarker.Length -ne 46){throw 'the start-tests marker is not a well-formed key'}
    $keyHolder=New-Object Security.SecureString;foreach($c in $keyMarker.ToCharArray()){$keyHolder.AppendChar($c)};$keyHolder.MakeReadOnly()
    $keyStorePath=Join-Path $temp 'api-key.dat'
    & $module { param($P) $script:FastLlmApiKeyProtector=$P } $keyProtector
    try {
        & $module { param($R,$K) Write-FastLlmApiKeyStore -InstallRoot $R -ApiKeyHolder $K } $temp $keyHolder
        $keyId=[string](& $module { param($K) Get-FastLlmApiKeyId -ApiKeyHolder $K } $keyHolder)
        function Invoke-KeyStart($StartPlan,$Fresh,$Failures,[string]$ApiKey){
            $state.fresh=$Fresh;$state.events.Clear();$state.supervisorPlans.Clear();$state.supervisorFailures.Clear();$state.supervisorKeys.Clear();$state.fallbackArgs=$null;$state.planBound.Clear();$state.componentOk=$true;$state.failComponent='';$fallbackHost.Clear()
            foreach($queued in $Failures){$state.supervisorFailures.Enqueue($queued)}
            $outcome=[pscustomobject]@{failure=$null;result=$null}
            $keyOptions=@{};if($ApiKey){$keyOptions.ApiKey=$ApiKey}
            try{$outcome.result=Start-FastLlmServer -Plan $StartPlan -CatalogPath $catalogPath -InstallRoot $temp @keyOptions 6>&1 | ForEach-Object { if($_ -is [Management.Automation.InformationRecord]){$fallbackHost.Add([string]$_.MessageData)}else{$_} }}catch{$outcome.failure=$_.Exception}
            return $outcome
        }
        $state.fallbackPlan=$vulkanStandIn;$vulkanStandIn.fallback.reason='hip-dll-missing'
        # Without the flag the supervisor is called as before: no key parameter at all.
        $outcome=Invoke-KeyStart $plan $savedFresh @() ''
        Check ($null -eq $outcome.failure -and ($state.supervisorKeys -join ',') -ceq 'none' -and ($state.supervisorBound -join ',') -ceq 'CatalogPath,InstallRoot,LoadTimeoutSeconds,Plan') 'api key off: a start without -ApiKey hands the supervisor no key parameter, although a key is stored'
        $outcome=Invoke-KeyStart $plan $savedFresh @() 'off'
        Check ($null -eq $outcome.failure -and ($state.supervisorKeys -join ',') -ceq 'none') 'api key off: -ApiKey off is the same start'
        $outcome=Invoke-KeyStart $plan $savedFresh @() 'on'
        Check ($null -eq $outcome.failure -and ($state.supervisorKeys -join ',') -ceq $keyId -and ($state.supervisorBound -join ',') -ceq 'ApiKeyHolder,CatalogPath,InstallRoot,LoadTimeoutSeconds,Plan' -and ($state.events -join ',') -ceq 'hash,reprobe,supervisor') 'api key on: the start reads the store and hands the supervisor the stored key (and nothing else changes)'
        Check (($state.planBound -join ';') -cnotmatch '(?i)key' -and ($state.observed | ConvertTo-Json -Depth 12) -cnotmatch 'LEAKMARKER|apiKey') 'api key on: the planner is called without anything about the key, and the plan carries none'
        # The HIP start fails; the one stand-in start gets the same key.
        $outcome=Invoke-KeyStart $autoHip $autoHip @((New-FallbackTestFailure 'hip-dll-missing' 'HipDllFailed')) 'on'
        Check ($null -eq $outcome.failure -and $state.supervisorPlans.Count -eq 2 -and $state.supervisorPlans[1].fallback.applied -and ($state.supervisorKeys -join ',') -ceq ($keyId+','+$keyId)) 'stand-in key: the stand-in (fallback) start is given the same key as the failed HIP start'
        $outcome=Invoke-KeyStart $autoHip $autoHip @((New-FallbackTestFailure 'hip-dll-missing' 'HipDllFailed')) ''
        Check ($null -eq $outcome.failure -and ($state.supervisorKeys -join ',') -ceq 'none,none') 'stand-in key: without the flag neither start gets a key'
        # The first failure's text is printed on the stand-in line: a key in it is scrubbed.
        $leakyFirst=New-Object InvalidOperationException("simulated start failure that quotes $keyMarker (api_keys: ****7_x)")
        $leakyFirst.Data['FastLlmFailureCode']='hip-dll-missing';$leakyFirst.Data['FastLlmReason']='HipDllFailed'
        $outcome=Invoke-KeyStart $autoHip $autoHip @($leakyFirst) 'on'
        $standInLine=@($fallbackHost | Where-Object { $_ -like '*Started the Vulkan setup instead*' })
        Check ($null -eq $outcome.failure -and $standInLine.Count -eq 1 -and $standInLine[0] -cnotmatch 'LEAKMARKER|7_x' -and $standInLine[0] -cmatch '<api-key>') 'scrub: the console line of the stand-in start prints the first failure with the key scrubbed'
        # An API key failure of the HIP start is never answered with the stand-in: another setup cannot fix the key.
        foreach($keyCode in @('api-key-not-enforced','api-key-listener-not-verified','api-key-invalid')){
            $keyFailure=New-FallbackTestFailure $keyCode 'ApiKeyFailed'
            $outcome=Invoke-KeyStart $autoHip $autoHip @($keyFailure) 'on'
            Check ($null -ne $outcome.failure -and $outcome.failure.Data['FastLlmFailureCode'] -ceq $keyCode -and $state.supervisorPlans.Count -eq 1 -and $null -eq $state.fallbackArgs) "an $keyCode failure does not fall back to the stand-in"
        }
        # The store becomes unreadable between the failed HIP start and the stand-in: refused, never a keyless stand-in.
        $state.beforeSupervisorFailure={ [IO.File]::WriteAllBytes($keyStorePath,[byte[]](1,2,3)) }.GetNewClosure()
        $outcome=Invoke-KeyStart $autoHip $autoHip @((New-FallbackTestFailure 'hip-dll-missing' 'HipDllFailed')) 'on'
        $state.beforeSupervisorFailure=$null
        Check ($null -ne $outcome.failure -and $outcome.failure.Data['FastLlmFailureCode'] -ceq 'api-key-unavailable' -and $state.supervisorPlans.Count -eq 1 -and ($state.supervisorKeys -join ',') -ceq $keyId -and $outcome.failure.Data['FastLlmFallbackAttempted'] -eq $true) 'stand-in key: when the key cannot be read for the stand-in start, it is refused (api-key-unavailable); the stand-in never starts without the key'
        # Fail closed: flag on and the store unreadable or missing: typed refusal before any check, probe or launch.
        $outcome=Invoke-KeyStart $plan $savedFresh @() 'on'
        Check ($null -ne $outcome.failure -and $outcome.failure.Data['FastLlmFailureCode'] -ceq 'api-key-unavailable' -and $outcome.failure.Data['FastLlmReason'] -ceq 'ApiKeyFailed' -and $state.events.Count -eq 0 -and $state.supervisorPlans.Count -eq 0 -and $outcome.failure.Message -cnotmatch 'LEAKMARKER') 'fail closed: -ApiKey on with an unreadable store is api-key-unavailable before any hash, probe or launch'
        Check ((@([IO.File]::ReadAllBytes($keyStorePath)) -join ',') -ceq '1,2,3') 'fail closed: the refused start created no key'
        Remove-Item -LiteralPath $keyStorePath -Force
        $outcome=Invoke-KeyStart $plan $savedFresh @() 'on'
        Check ($null -ne $outcome.failure -and $outcome.failure.Data['FastLlmFailureCode'] -ceq 'api-key-unavailable' -and $state.events.Count -eq 0 -and -not (Test-Path -LiteralPath $keyStorePath)) 'fail closed: -ApiKey on with no store is api-key-unavailable, nothing is started and no key is created'
        $outcome=Invoke-KeyStart $plan $savedFresh @() ''
        Check ($null -eq $outcome.failure -and ($state.supervisorKeys -join ',') -ceq 'none') 'api key off: a start without the flag is not affected by a missing store'
        $startText=& $module { (Get-Command Start-FastLlmServer).ScriptBlock.ToString() }
        Check ($startText.IndexOf('Read-FastLlmApiKeyStore -InstallRoot $InstallRoot') -gt 0 -and $startText.IndexOf('Read-FastLlmApiKeyStore -InstallRoot $InstallRoot') -lt $startText.IndexOf('Assert-FastLlmWindowsPrerequisites') -and $startText.Contains("if (`$ApiKey -ceq 'on') { `$startAgain.ApiKey = 'on' }")) 'Start-FastLlmServer reads the key before its first check and passes the flag on to the stand-in start'
    }
    finally {
        & $module { $script:FastLlmApiKeyProtector=$null }
        if(Test-Path -LiteralPath $keyStorePath){Remove-Item -LiteralPath $keyStorePath -Force}
        $state.fallbackPlan=$null;$state.fresh=$savedFresh;$state.supervisorFailures.Clear();$state.events.Clear();$state.beforeSupervisorFailure=$null
    }

    # ================= fast-llm.ps1 start -NoDownload: every acquisition path is blocked with a typed failure code =================
    # The real 'start' branch of fast-llm.ps1 is extracted from its AST and run with every I/O boundary replaced by a recorder, so no
    # Install-*, download or network seam can be reached unnoticed (the same technique as ui-flow-tests for the install branch).
    $cliTokens=$null;$cliErrors=$null
    $cliTree=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'fast-llm.ps1'),[ref]$cliTokens,[ref]$cliErrors)
    Check (@($cliErrors).Count -eq 0) 'fast-llm.ps1 parses'
    $cliSwitch=@($cliTree.FindAll({param($node) $node -is [Management.Automation.Language.SwitchStatementAst]},$true))[0]
    $startClause=@($cliSwitch.Clauses | Where-Object { $_.Item1.Extent.Text -ceq "'start'" })[0]
    $startText=$startClause.Item2.Extent.Text
    $startBranch=[scriptblock]::Create($startText.Substring(1,$startText.Length-2))
    $cliSource=[IO.File]::ReadAllText((Join-Path $root 'fast-llm.ps1'))
    Check ($cliSource.Contains('[switch] $NoDownload') -and $cliSource.Contains("-NoDownload is supported only by a live start.")) 'fast-llm.ps1 declares -NoDownload and refuses it outside a live start'
    # -NoReadyRecords: internal (used by match), start only; the start arm forwards it, Start-FastLlmServer forwards it to the supervisor.
    Check ($cliSource.Contains('[switch] $NoReadyRecords') -and $cliSource.Contains("-NoReadyRecords is internal (used by match) and supported only by start.") -and $cliSource.Contains('if ($NoReadyRecords) { $startPolicyOptions.NoReadyRecords = $true }')) 'fast-llm.ps1 declares -NoReadyRecords, refuses it outside start and the start arm forwards it to Start-FastLlmServer'
    $moduleSourceText=[IO.File]::ReadAllText((Join-Path $root 'src/FastLlm.psm1'))
    Check ($moduleSourceText.Contains('[switch] $NoReadyRecords') -and $moduleSourceText.Contains('if ($NoReadyRecords) { $supervisorOptions.NoReadyRecords = $true }')) 'Start-FastLlmServer declares -NoReadyRecords and forwards it into the supervisor options only when set'
    # The guard is a usage check before the standard-user guard, so these run on the elevated hosted runner too. The child word-wraps
    # its error text, so whitespace is collapsed before the message is matched.
    $nrrText='-NoReadyRecords is internal (used by match) and supported only by start.'
    $nrrCli=Invoke-StartTestCli @('status','-NoReadyRecords','-InstallRoot',(Join-Path $temp 'nrr-cli'))
    Check ($nrrCli.exit -ne 0 -and ($nrrCli.text -replace '\s+',' ').Contains($nrrText)) "cli: -NoReadyRecords with status throws the guard message (exit $($nrrCli.exit): $($nrrCli.text))"
    # switch with no server running becomes a start, but -NoReadyRecords is for match's own start only, so switch refuses it before anything runs.
    $nrrSwitch=Invoke-StartTestCli @('switch','-ModelId','example-model','-NoReadyRecords','-InstallRoot',(Join-Path $temp 'nrr-switch'))
    Check ($nrrSwitch.exit -ne 0 -and ($nrrSwitch.text -replace '\s+',' ').Contains($nrrText) -and -not (Test-Path -LiteralPath (Join-Path $temp 'nrr-switch'))) "cli: -NoReadyRecords with switch throws the guard message and creates nothing (exit $($nrrSwitch.exit): $($nrrSwitch.text))"

    $ndRoot=Join-Path $temp 'nodownload'
    New-Item -ItemType Directory -Path $ndRoot -Force | Out-Null
    $ndModel=Join-Path $ndRoot 'model.gguf'
    $script:nd=@{log=(New-Object 'Collections.Generic.List[string]');prereq=$true;engine=$true;modelExists=$true;consent=$true;startQueue=(New-Object 'Collections.Generic.Queue[object]');recovery=$true;planCalls=0;requestedModelIds=(New-Object 'Collections.Generic.List[string]');planFailure=$null;planResolve=(New-Object 'Collections.Generic.List[bool]');planFallbackArgs=(New-Object 'Collections.Generic.List[string]')}
    function Reset-Nd { $script:nd.log.Clear();$script:nd.prereq=$true;$script:nd.engine=$true;$script:nd.consent=$true;$script:nd.startQueue.Clear();$script:nd.recovery=$true;$script:nd.planCalls=0;$script:nd.requestedModelIds.Clear();$script:nd.planFailure=$null;$script:nd.planResolve.Clear();$script:nd.planFallbackArgs.Clear();$script:ndPlanRecipeId='';$script:ndDryRun=$false;$script:ndUseFallback=$false;$script:ndFallbackReason='components-declined';$script:ndPlanOwnReason='';$script:ndPlannedRecipe=''
        if(Test-Path -LiteralPath $ndModel){Remove-Item -LiteralPath $ndModel -Force};Set-Content -LiteralPath $ndModel -Value 'x';$script:nd.modelExists=$true }
    function Get-FastLlmWindowsPrerequisiteStatus { $script:nd.log.Add('prerequisites');return [pscustomobject]@{applicable=$true;ready=$script:nd.prereq} }
    function Get-FastLlmCatalog { param($CatalogPath) $script:nd.log.Add('catalog');return [pscustomobject]@{engine=[pscustomobject]@{version='b-test';assets=[pscustomobject]@{vulkan=[pscustomobject]@{enabled=$true};rocm=[pscustomobject]@{enabled=$false}}}} }
    function Test-FastLlmEngineInstallation { param($InstallRoot,$EngineVersion,$BackendKey,$Asset) $script:nd.log.Add('engine-check');return $script:nd.engine }
    function Get-FastLlmHardware { param($CatalogPath,$InstallRoot) $script:nd.log.Add('hardware');return [pscustomobject]@{} }
    function Get-FastLlmPlan { param($Hardware,$CatalogPath,$Profile,$InstallRoot,$ModelId,$ContextSize,[switch]$AllowExperimentalModel,$RecipesPath,$GpuVariantsPath,$RecipeId,[switch]$ResolveFallback,$FallbackFromRecipe,$FallbackReason)
        $script:nd.log.Add('plan');$script:nd.planCalls++;$script:nd.requestedModelIds.Add([string]$ModelId)
        $script:nd.planResolve.Add([bool]$ResolveFallback);$script:nd.planFallbackArgs.Add(([string]$FallbackFromRecipe)+'|'+([string]$FallbackReason))
        if($script:nd.planFailure){throw $script:nd.planFailure}
        $ndPlan=[pscustomobject]@{modelPath=$ndModel;model=[pscustomobject]@{id='nd-model'}}
        if($script:ndPlanRecipeId){$ndPlan | Add-Member -NotePropertyName recipe -NotePropertyValue ([pscustomobject]@{id=$script:ndPlanRecipeId})}
        if($FallbackFromRecipe){
            $ndPlan | Add-Member -NotePropertyName recipe -NotePropertyValue ([pscustomobject]@{id='vulkan-recipe'}) -Force
            $ndPlan | Add-Member -NotePropertyName fallback -NotePropertyValue ([pscustomobject]@{fromRecipe=$FallbackFromRecipe;toRecipe='vulkan-recipe';toModelId='nd-model';reason=$FallbackReason;applied=$true})
            return $ndPlan
        }
        if($script:ndPlanOwnReason){$ndPlan | Add-Member -NotePropertyName fallback -NotePropertyValue ([pscustomobject]@{fromRecipe='hip-recipe';toRecipe='vulkan-recipe';toModelId='nd-model';reason=$script:ndPlanOwnReason;applied=$false})}
        if($script:ndPlanComponent){$ndPlan | Add-Member -NotePropertyName engineComponentId -NotePropertyValue 'llama.cpp-hip-b11658'}
        if($script:ndPlanHip){$ndPlan | Add-Member -NotePropertyName backend -NotePropertyValue 'hip'}
        return $ndPlan }
    function Write-FastLlmPlan { param($Plan,[switch]$Started) }
    # The fallback helper of fast-llm.ps1, taken from its source so the harness runs the shipped code.
    $declinedHelperAst=@($cliTree.FindAll({param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Get-FastLlmDeclinedFallbackPlan'},$true))[0]
    . ([scriptblock]::Create($declinedHelperAst.Extent.Text))
    function Test-FastLlmModelConsentReceipt { param($Model,$InstallRoot) $script:nd.log.Add('consent-check');return $script:nd.consent }
    function Install-FastLlmModel { param($Plan,$InstallRoot,$AcceptModelLicense,$Unattended) $script:nd.log.Add('INSTALL-MODEL');Set-Content -LiteralPath $ndModel -Value 'x';$script:nd.modelExists=$true;return $ndModel }
    function Install-FastLlmEngines { param($CatalogPath,$InstallRoot) $script:nd.log.Add('INSTALL-ENGINE') }
    function Install-FastLlmComponent { param($ComponentsPath,$ComponentId,$InstallRoot,$AcceptLicense,$Unattended) $script:nd.log.Add('INSTALL-COMPONENT');return $null }
    function Save-FastLlmVerifiedFile { param($Url,$Destination,$Sha256,$SizeBytes) $script:nd.log.Add('NETWORK-SAVE') }
    function Invoke-WebRequest { $script:nd.log.Add('NETWORK-WEB') }
    function Invoke-RestMethod { $script:nd.log.Add('NETWORK-REST') }
    function Get-FastLlmRecoveryPlan { param($Hardware,$CatalogPath,$InstallRoot,$Profile,$FailedModelId,$RequestedModelId,$ContextSize)
        $script:nd.log.Add('recovery-plan');if($script:nd.recovery){return [pscustomobject]@{model=[pscustomobject]@{id='other-model'}}};return $null }
    # The API key seams of the start branch: the store check (recorded, and failing on request) and the refusal for a flag that cannot be known.
    function Assert-FastLlmApiKeyStore { param($InstallRoot) $script:nd.log.Add('key-check');if($script:ndKeyUnreadable){$e=New-Object InvalidOperationException('api-key-unavailable: simulated');$e.Data['FastLlmFailureCode']='api-key-unavailable';$e.Data['FastLlmReason']='ApiKeyFailed';throw $e} }
    function New-FastLlmApiKeySettingFailure { $e=New-Object InvalidOperationException('api-key-setting-unreadable: simulated');$e.Data['FastLlmFailureCode']='api-key-setting-unreadable';$e.Data['FastLlmReason']='ApiKeyFailed';return $e }
    $script:ndApiKey='off';$script:ndKeyUnreadable=$false
    # The embeddings seam of the start branch: the availability check (recorded, and refusing on request).
    function Assert-FastLlmEmbeddingsAvailable { param($CatalogPath,$InstallRoot,$Port) $script:nd.log.Add('embeddings-check');$script:ndEmbeddingsCheckedPort=$Port;if($script:ndEmbeddingsRefused){$e=New-Object InvalidOperationException('embeddings-no-model: simulated');$e.Data['FastLlmFailureCode']='embeddings-no-model';$e.Data['FastLlmReason']='EmbeddingsRefused';throw $e} }
    $script:ndEmbeddings='off';$script:ndEmbeddingPort=8081;$script:ndEmbeddingsRefused=$false;$script:ndEmbeddingsCheckedPort=$null
    function Start-FastLlmServer { param($Plan,$CatalogPath,$InstallRoot,$LoadTimeoutSeconds,$VulkanBarMitigation,[switch]$ThroughputCanary,$DeviceBinding,[switch]$SelfTest,$IdleStopMinutes,[switch]$AllowSwitch,$ApiKey,$Embeddings,$EmbeddingPort)
        $script:nd.log.Add('start');$script:nd.startBound=@($PSBoundParameters.Keys | Sort-Object);$script:nd.startBar=$VulkanBarMitigation;$script:nd.startEmbeddings=([string]$Embeddings+'|'+[string]$EmbeddingPort)
        if($script:nd.startQueue.Count -gt 0){
            $next=$script:nd.startQueue.Dequeue()
            if($next -is [string]){$e=New-Object InvalidOperationException('simulated '+$next);$e.Data['FastLlmReason']=$next;throw $e}
            if($next -is [hashtable]){$e=New-Object InvalidOperationException('simulated '+$next.reason);$e.Data['FastLlmReason']=$next.reason;$e.Data['FastLlmFailureCode']=$next.code;if($next.ContainsKey('attempted') -and $next.attempted){$e.Data['FastLlmFallbackAttempted']=$true};if($next.ContainsKey('switchAttempted') -and $next.switchAttempted){$e.Data['FastLlmSwitchAttempted']=$true};throw $e}
            return [int]$next
        }
        return 0 }
    $script:ndDeviceBinding='off';$script:ndPlanRecipeId='';$script:ndIdleStop=0;$script:ndSwitchAllowed=$false
    $script:ndRecipe=$null;$script:ndPlanComponent=$false;$script:ndPlanHip=$false;$script:ndBar='auto';$script:ndHost=New-Object 'Collections.Generic.List[string]'
    $script:ndUnattended=$true;$script:ndDryRun=$false;$script:ndUseFallback=$false;$script:ndFallbackReason='components-declined';$script:ndPlanOwnReason='';$script:ndPlannedRecipe=''
    $script:ndSkipSelfTest=$true   # these start tests are not about serving quality: the self-test is skipped unless a check opts in
    function Invoke-NdStart([bool]$NoDownloadSwitch) {
        $DryRun=$script:ndDryRun;$InstallRoot=$ndRoot;$Profile='balanced';$ModelId='nd-model';$ContextSize=0;$AllowExperimentalModel=$false;$LoadTimeoutSeconds=30
        $AcceptModelLicense=$false;$NoReadyRecords=[switch]$false;$Unattended=$script:ndUnattended;$ThroughputCanary=$false;$SkipSelfTest=[switch]$script:ndSkipSelfTest;$VulkanBarMitigation=$script:ndBar;$effectiveIdleStopMinutes=[int]$script:ndIdleStop;$effectiveApiKey=[string]$script:ndApiKey;$DeviceBinding=$script:ndDeviceBinding;$NoDownload=[switch]$NoDownloadSwitch;$UseFallback=[switch]$script:ndUseFallback;$FallbackReason=$script:ndFallbackReason;$PlannedRecipe=$script:ndPlannedRecipe;$effectiveSwitchAllowed=[bool]$script:ndSwitchAllowed
        $effectiveEmbeddings=[string]$script:ndEmbeddings;$effectiveEmbeddingPort=[int]$script:ndEmbeddingPort
        $selectionOptions=@{ModelId=$ModelId;ContextSize=0;AllowExperimentalModel=$false;RecipeId=$script:ndRecipe}
        $failure=$null
        function Write-Host { $script:ndHost.Add(($args -join ' ')) }
        try { if($DryRun) { foreach($ndOnce in 1) { & $startBranch | Out-Null } } else { & $startBranch | Out-Null } } catch { $failure=$_.Exception }  # the dry-run branch ends with break, which must not leave the test script
        return $failure
    }
    function Get-NdCode($Failure) { if($null -eq $Failure){return $null};return $Failure.Data['FastLlmFailureCode'] }
    function Test-NdNoAcquisition { return (@($script:nd.log | Where-Object { $_ -cmatch '^(INSTALL|NETWORK)' }).Count -eq 0) }

    # The install action (not start) is the only place a missing engine component is installed, and never on a dry run or unattended.
    $installClause=@($cliSwitch.Clauses | Where-Object { $_.Item1.Extent.Text -ceq "'install'" })[0]
    $installText=$installClause.Item2.Extent.Text
    Check ($installText.Contains("'needs-setup-component-missing'") -and $installText.Contains('Install-FastLlmComponent') -and $installText.Contains('-AcceptLicense:$AcceptLicense') -and $installText.Contains('Get-FastLlmStandingAcceptance') -and -not $startText.Contains('Install-FastLlmComponent') -and -not $startText.Contains('Get-FastLlmStandingAcceptance')) 'only the install action can install a missing engine component, and only with an accepted license (the switch or the standing setting); start never does'

    # -- blocked paths: a typed code, never RuntimeCheckFailed, and no Install-*/network seam is reached
    Reset-Nd; $script:nd.prereq=$false
    $f=Invoke-NdStart $true
    Check ((Get-NdCode $f) -ceq 'needs-setup-prerequisite-missing' -and $f.Data['FastLlmReason'] -cne 'RuntimeCheckFailed' -and (Test-NdNoAcquisition) -and -not $script:nd.log.Contains('hardware') -and -not $script:nd.log.Contains('start')) '-NoDownload: a missing runtime prerequisite is needs-setup-prerequisite-missing before any probe or start'
    Reset-Nd; $script:nd.engine=$false
    $f=Invoke-NdStart $true
    Check ((Get-NdCode $f) -ceq 'needs-setup-engine-missing' -and (Test-NdNoAcquisition) -and -not $script:nd.log.Contains('hardware') -and -not $script:nd.log.Contains('start')) '-NoDownload: a missing engine is needs-setup-engine-missing and Install-FastLlmEngines is never reached'
    Reset-Nd; Remove-Item -LiteralPath $ndModel -Force; $script:nd.modelExists=$false
    $f=Invoke-NdStart $true
    Check ((Get-NdCode $f) -ceq 'needs-setup-model-missing' -and (Test-NdNoAcquisition) -and -not $script:nd.log.Contains('start') -and -not $script:nd.log.Contains('recovery-plan')) '-NoDownload: a missing model file is needs-setup-model-missing, with no Install-FastLlmModel and no start'
    Reset-Nd; $script:nd.consent=$false
    $f=Invoke-NdStart $true
    Check ((Get-NdCode $f) -ceq 'needs-setup-consent-missing' -and (Test-NdNoAcquisition) -and -not $script:nd.log.Contains('start')) '-NoDownload: a present model without a consent receipt is needs-setup-consent-missing (no provisioning)'
    Reset-Nd; $script:nd.startQueue.Enqueue('ModelNeedsProvisioning')
    $f=Invoke-NdStart $true
    Check ((Get-NdCode $f) -ceq 'needs-setup-model-invalid' -and (Test-NdNoAcquisition) -and @($script:nd.log | Where-Object { $_ -ceq 'start' }).Count -eq 1 -and $script:nd.planCalls -eq 1) '-NoDownload: a model that fails verification inside start is needs-setup-model-invalid; the repair download path (Install-FastLlmModel) is not reached and there is no re-plan'
    Reset-Nd; $script:nd.startQueue.Enqueue('RuntimeCheckFailed')
    $f=Invoke-NdStart $true
    Check ($f -and $f.Data['FastLlmReason'] -ceq 'RuntimeCheckFailed' -and -not $script:nd.log.Contains('recovery-plan') -and (Test-NdNoAcquisition) -and @($script:nd.log | Where-Object { $_ -ceq 'start' }).Count -eq 1 -and $script:nd.requestedModelIds.Count -eq 1) '-NoDownload: a genuine runtime failure never triggers model recovery or substitution (one start, no recovery plan)'
    Reset-Nd; $script:nd.startQueue.Enqueue('PlanChanged')
    $f=Invoke-NdStart $true
    Check ($null -eq $f -and @($script:nd.log | Where-Object { $_ -ceq 'start' }).Count -eq 2 -and (Test-NdNoAcquisition) -and @($script:nd.requestedModelIds | Where-Object { $_ -cne 'nd-model' }).Count -eq 0) '-NoDownload: a PlanChanged re-plan is not an acquisition and keeps the pinned -ModelId'
    Reset-Nd
    $f=Invoke-NdStart $true
    Check ($null -eq $f -and (Test-NdNoAcquisition) -and @($script:nd.log | Where-Object { $_ -ceq 'start' }).Count -eq 1) '-NoDownload: a healthy start still starts exactly once'
    # A recipe whose engine component is not installed: the plan raises needs-setup-component-missing; a start never installs it and never falls back.
    foreach($componentCase in @(@{label='-NoDownload';noDownload=$true;unattended=$true},@{label='default';noDownload=$false;unattended=$false},@{label='-Unattended';noDownload=$false;unattended=$true})){
        Reset-Nd
        $componentFailure=New-Object InvalidOperationException('needs-setup-component-missing: The engine component test-engine-1 is not installed.')
        $componentFailure.Data['FastLlmFailureCode']='needs-setup-component-missing';$componentFailure.Data['FastLlmComponentId']='test-engine-1'
        $script:nd.planFailure=$componentFailure
        $savedUnattended=$script:ndUnattended;$script:ndUnattended=$componentCase.unattended
        $f=Invoke-NdStart $componentCase.noDownload
        $script:ndUnattended=$savedUnattended
        Check ((Get-NdCode $f) -ceq 'needs-setup-component-missing' -and $f.Message -like '*test-engine-1*' -and (Test-NdNoAcquisition) -and -not $script:nd.log.Contains('start') -and -not $script:nd.log.Contains('recovery-plan') -and $script:nd.planCalls -eq 1) "start ($($componentCase.label)): a missing engine component is needs-setup-component-missing with no install call, no start, no recovery and no built-in fallback"
    }


    # -- the start resolves every plan through the fallback (never installing), and a window start names the setup it previewed
    Reset-Nd
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and $script:nd.planResolve.Count -eq 1 -and $script:nd.planResolve[0]) 'start: the plan is requested with -ResolveFallback'
    Reset-Nd; $script:nd.startQueue.Enqueue('PlanChanged')
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and $script:nd.planResolve.Count -eq 2 -and @($script:nd.planResolve | Where-Object { -not $_ }).Count -eq 0) 'start: every re-plan in the loop is requested with -ResolveFallback'
    Reset-Nd; $script:ndPlanRecipeId='hip-recipe'; $script:ndPlannedRecipe='hip-recipe'
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and $script:nd.log.Contains('start')) 'start -PlannedRecipe: the plan for that recipe starts'
    Reset-Nd; $script:ndPlanRecipeId='other-recipe'; $script:ndPlannedRecipe='hip-recipe'
    $f=Invoke-NdStart $false
    Check ($null -ne $f -and (Get-NdCode $f) -ceq 'planned-recipe-not-applicable' -and $f.Message -like '*does not apply*' -and -not $script:nd.log.Contains('start') -and (Test-NdNoAcquisition)) 'start -PlannedRecipe with an unrelated final setup fails closed ("does not apply"), before provisioning or launch'
    Reset-Nd; $script:ndPlanRecipeId='hip-recipe'; $script:ndPlannedRecipe='hip-recipe'; $script:ndUseFallback=$true; $script:ndPlanHip=$true
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and $script:nd.planFallbackArgs.Contains('hip-recipe|components-declined') -and $script:nd.log.Contains('start') -and (Test-NdNoAcquisition)) 'start -UseFallback -PlannedRecipe <hip id>: the Vulkan stand-in is planned with reason components-declined and runs'
    Reset-Nd; $script:ndPlanRecipeId='hip-recipe'; $script:ndPlannedRecipe='hip-recipe'; $script:ndUseFallback=$true; $script:ndPlanHip=$true; $script:ndFallbackReason='components-install-failed'; $script:ndPlanOwnReason='components-pending'
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and $script:nd.planFallbackArgs.Contains('hip-recipe|components-install-failed')) 'start -UseFallback -FallbackReason components-install-failed: a plan waiting on components is stamped with that reason'
    Reset-Nd; $script:ndPlanRecipeId='hip-recipe'; $script:ndPlannedRecipe='hip-recipe'; $script:ndUseFallback=$true; $script:ndPlanHip=$true; $script:ndPlanOwnReason='components-unverified'
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and $script:nd.planFallbackArgs.Contains('hip-recipe|components-unverified') -and -not $script:nd.planFallbackArgs.Contains('hip-recipe|components-declined')) 'start -UseFallback keeps components-unverified: only a plan waiting on components is restamped'
    Reset-Nd; $script:ndPlanRecipeId='hip-recipe'; $script:ndPlannedRecipe='hip-recipe'; $script:ndUseFallback=$true; $script:ndPlanHip=$true; $script:ndPlanOwnReason='hip-dll-blocked'; $script:ndFallbackReason='components-install-failed'
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and $script:nd.planFallbackArgs.Contains('hip-recipe|hip-dll-blocked')) 'start -UseFallback keeps a typed reason whatever -FallbackReason says'
    Reset-Nd
    $script:ndPlanHip=$false
    Reset-Nd; $script:ndPlanRecipeId='vulkan-only'; $script:ndUseFallback=$true
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and @($script:nd.planFallbackArgs | Where-Object { $_ -ne '|' }).Count -eq 0) 'start -UseFallback on a plan that is not a HIP setup changes nothing'
    $script:ndPlanRecipeId='';$script:ndUseFallback=$false;$script:ndPlannedRecipe=''
    Check ($cliSource.Contains("-PlannedRecipe cannot be combined with -Recipe or -ModelId") -and $cliSource.Contains("-UseFallback cannot be combined with -Recipe") -and $cliSource.Contains('[string] $PlannedRecipe') -and $cliSource.Contains('[switch] $UseFallback')) 'fast-llm.ps1 declares -PlannedRecipe and -UseFallback and refuses them with an explicit recipe (-PlannedRecipe also with -ModelId)'

    # -- a failure of the fallback attempt is final: no re-plan onto the HIP setup, no repair of its model, no recovery
    foreach($taggedReason in @('PlanChanged','ModelNeedsProvisioning','RuntimeCheckFailed')){
        Reset-Nd; $script:nd.startQueue.Enqueue(@{reason=$taggedReason;code='';attempted=$true})
        $f=Invoke-NdStart $false
        Check ($null -ne $f -and $f.Data['FastLlmFallbackAttempted'] -eq $true -and @($script:nd.log | Where-Object { $_ -ceq 'start' }).Count -eq 1 -and $script:nd.planCalls -eq 1 -and -not $script:nd.log.Contains('recovery-plan') -and -not $script:nd.log.Contains('INSTALL-MODEL')) "a tagged $taggedReason from the fallback attempt propagates: one start, no re-plan, no model repair, no recovery"
    }
    Reset-Nd; $script:nd.startQueue.Enqueue(@{reason='ModelNeedsProvisioning';code='';attempted=$true})
    $f=Invoke-NdStart $true
    Check ($null -ne $f -and (Get-NdCode $f) -ceq 'needs-setup-model-invalid' -and $f.Data['FastLlmFallbackAttempted'] -eq $true -and @($script:nd.log | Where-Object { $_ -ceq 'start' }).Count -eq 1 -and (Test-NdNoAcquisition)) '-NoDownload: a tagged ModelNeedsProvisioning from the fallback attempt becomes needs-setup-model-invalid and keeps the tag'
    # An auto plan that fell back to Vulkan recovers on Vulkan as today.
    Reset-Nd; $script:ndPlanRecipeId='hip-recipe'; $script:ndUseFallback=$true; $script:ndPlanHip=$true; $script:nd.startQueue.Enqueue('RuntimeCheckFailed')
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and $script:nd.log.Contains('recovery-plan') -and $script:nd.requestedModelIds[$script:nd.requestedModelIds.Count-1] -ceq 'other-model') 'an auto plan that fell back to the Vulkan setup gets Vulkan model recovery as today'
    $script:ndPlanHip=$false;$script:ndUseFallback=$false;$script:ndPlanRecipeId=''
    # start -DryRun applies the planned-recipe check too.
    Reset-Nd; $script:ndDryRun=$true; $script:ndPlanRecipeId='other-recipe'; $script:ndPlannedRecipe='hip-recipe'
    $f=Invoke-NdStart $false
    Check ($null -ne $f -and (Get-NdCode $f) -ceq 'planned-recipe-not-applicable') 'start -DryRun -PlannedRecipe with an unrelated setup fails closed'
    Reset-Nd; $script:ndDryRun=$true; $script:ndPlanRecipeId='hip-recipe'; $script:ndPlannedRecipe='hip-recipe'
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and $script:nd.log.Contains('plan') -and -not $script:nd.log.Contains('start')) 'start -DryRun -PlannedRecipe for the matching setup previews without starting'
    $script:ndDryRun=$false;$script:ndPlanRecipeId='';$script:ndPlannedRecipe=''
    Check ($cliSource.Contains('-PlannedRecipe needs a recipe id.') -and $cliSource.Contains("`$_.Exception.Data['FastLlmFallbackAttempted']")) 'fast-llm.ps1 refuses an empty -PlannedRecipe and rethrows a failed fallback attempt'

    # -- the API key (opt-in): the CLI checks the store before anything else, hands Start-FastLlmServer only the flag, and never retries a key failure
    Reset-Nd
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and ($script:nd.startBound -join ',') -ceq 'CatalogPath,InstallRoot,LoadTimeoutSeconds,Plan,VulkanBarMitigation' -and -not $script:nd.log.Contains('key-check')) 'api-key-start: with the key off the start is called as before and the key store is never read'
    Reset-Nd; $script:ndApiKey='on'
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and ($script:nd.startBound -join ',') -ceq 'ApiKey,CatalogPath,InstallRoot,LoadTimeoutSeconds,Plan,VulkanBarMitigation' -and $script:nd.log.IndexOf('key-check') -ge 0 -and $script:nd.log.IndexOf('key-check') -lt $script:nd.log.IndexOf('hardware')) 'api-key-start: with the key on the store is checked before the first hardware probe and Start-FastLlmServer receives only -ApiKey'
    Reset-Nd; $script:ndApiKey='on'; $script:ndKeyUnreadable=$true
    $f=Invoke-NdStart $false
    Check ((Get-NdCode $f) -ceq 'api-key-unavailable' -and (Test-NdNoAcquisition) -and -not $script:nd.log.Contains('hardware') -and -not $script:nd.log.Contains('plan') -and -not $script:nd.log.Contains('start')) 'api-key-start: an unreadable key store is api-key-unavailable before any probe, plan or start (nothing is started)'
    $script:ndKeyUnreadable=$false
    Reset-Nd; $script:ndApiKey='undetermined'
    $f=Invoke-NdStart $false
    Check ((Get-NdCode $f) -ceq 'api-key-setting-unreadable' -and -not $script:nd.log.Contains('key-check') -and -not $script:nd.log.Contains('hardware') -and -not $script:nd.log.Contains('start')) 'api-key-start: a flag that cannot be known is api-key-setting-unreadable before anything runs'
    foreach($keyStartCode in @('api-key-not-enforced','api-key-unavailable','api-key-listener-not-verified')){
        Reset-Nd; $script:ndApiKey='on'; $script:nd.startQueue.Enqueue(@{reason='ApiKeyFailed';code=$keyStartCode})
        $f=Invoke-NdStart $false
        Check ((Get-NdCode $f) -ceq $keyStartCode -and @($script:nd.log | Where-Object { $_ -ceq 'start' }).Count -eq 1 -and -not $script:nd.log.Contains('recovery-plan') -and (Test-NdNoAcquisition)) "api-key-start: a start that fails with $keyStartCode is not retried, re-planned or recovered with another model"
    }
    # A key failure that lost its reason is still never retried: the code alone decides.
    Reset-Nd; $script:ndApiKey='on'; $script:nd.startQueue.Enqueue(@{reason='RuntimeCheckFailed';code='api-key-not-enforced'})
    $f=Invoke-NdStart $false
    Check ((Get-NdCode $f) -ceq 'api-key-not-enforced' -and @($script:nd.log | Where-Object { $_ -ceq 'start' }).Count -eq 1 -and -not $script:nd.log.Contains('recovery-plan')) 'api-key-start: an api-key code is never answered with model recovery, whatever reason it carries'
    $script:ndApiKey='off'
    $f=Invoke-NdStart $false
    Check ($cliSource.Contains("if (`$effectiveApiKey -ceq 'on') { `$startPolicyOptions.ApiKey = 'on' }") -and $cliSource -cnotmatch 'startPolicyOptions\.ApiKeyHolder|Read-FastLlmApiKeyStore|Get-FastLlmApiKeyText') 'api-key-start: the command line passes the flag only; it never holds a key holder'

    # -- embeddings (opt-in): asked about before any probe, handed to Start-FastLlmServer only when on, and a refusal is final
    Reset-Nd
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and -not $script:nd.log.Contains('embeddings-check') -and $script:nd.startBound -cnotcontains 'Embeddings' -and $script:nd.startBound -cnotcontains 'EmbeddingPort') 'embeddings-start: with embeddings off nothing is checked and the start is handed no embeddings option (the call it always was)'
    Reset-Nd; $script:ndEmbeddings='on'; $script:ndEmbeddingPort=18282
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and $script:nd.log.IndexOf('embeddings-check') -ge 0 -and $script:nd.log.IndexOf('embeddings-check') -lt $script:nd.log.IndexOf('hardware') -and [int]$script:ndEmbeddingsCheckedPort -eq 18282 -and $script:nd.startBound -ccontains 'Embeddings' -and $script:nd.startBound -ccontains 'EmbeddingPort' -and $script:nd.startEmbeddings -ceq 'on|18282') 'embeddings-start: with embeddings on the availability check runs before the first hardware probe, and the start is handed on and the port'
    Reset-Nd; $script:ndEmbeddingsRefused=$true
    $f=Invoke-NdStart $false
    Check ((Get-NdCode $f) -ceq 'embeddings-no-model' -and (Test-NdNoAcquisition) -and -not $script:nd.log.Contains('hardware') -and -not $script:nd.log.Contains('plan') -and -not $script:nd.log.Contains('start')) 'embeddings-start: a refused option is embeddings-no-model before any probe, plan, download or start (nothing is started)'
    Reset-Nd; $script:ndApiKey='on'; $script:ndKeyUnreadable=$true
    $f=Invoke-NdStart $false
    Check ((Get-NdCode $f) -ceq 'api-key-unavailable' -and -not $script:nd.log.Contains('embeddings-check')) 'embeddings-start: the API key refusal still comes first'
    $script:ndApiKey='off'; $script:ndKeyUnreadable=$false; $script:ndEmbeddingsRefused=$false
    foreach($embeddingsStartCode in @('embeddings-no-model','embeddings-not-measured','embeddings-gpu-not-offered')){
        Reset-Nd; $script:nd.startQueue.Enqueue(@{reason='EmbeddingsRefused';code=$embeddingsStartCode})
        $f=Invoke-NdStart $false
        Check ((Get-NdCode $f) -ceq $embeddingsStartCode -and @($script:nd.log | Where-Object { $_ -ceq 'start' }).Count -eq 1 -and -not $script:nd.log.Contains('recovery-plan') -and (Test-NdNoAcquisition)) "embeddings-start: a start that is refused with $embeddingsStartCode is not retried, re-planned or recovered with another model"
    }
    $script:ndEmbeddings='off'; $script:ndEmbeddingPort=8081

    # -- idle stop (opt-in): the CLI hands it to Start-FastLlmServer only when it is on, and says why when the run ended on it
    if(-not (Get-Command Get-FastLlmUiIdleStopText -ErrorAction SilentlyContinue)){ . (Join-Path $root 'src/FastLlm.UiFlow.ps1') }
    function Get-FastLlmStatus { param($InstallRoot) return $script:ndIdleStatus }
    $script:ndIdleStatus=[pscustomobject]@{phase='stopped';active=$false;stopReason='idle';idleStopMinutes=30}
    Reset-Nd; $script:ndIdleStop=30; $script:ndHost.Clear()
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and ($script:nd.startBound -join ',') -ceq 'CatalogPath,IdleStopMinutes,InstallRoot,LoadTimeoutSeconds,Plan,VulkanBarMitigation') 'idle-start: Start-FastLlmServer receives IdleStopMinutes when it is on'
    Check (@($script:ndHost | Where-Object { $_ -ceq 'Stopped after 30 min idle to free GPU memory. Apps get no answer until you start FastLLM again.' }).Count -eq 1) 'idle-start: a start that ended on the idle stop says so (exit 0, no failure)'
    $script:ndIdleStatus=[pscustomobject]@{phase='stopped';active=$false;stopReason='user'}
    Reset-Nd; $script:ndIdleStop=30; $script:ndHost.Clear()
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and @($script:ndHost | Where-Object { $_ -like 'Stopped after*' }).Count -eq 0) 'idle-start: a start that ended on a user stop prints no idle sentence'
    $script:ndIdleStatus=[pscustomobject]@{phase='stopped';active=$false;stopReason='idle';idleStopMinutes=30}
    Reset-Nd; $script:ndIdleStop=0; $script:ndHost.Clear()
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and ($script:nd.startBound -join ',') -ceq 'CatalogPath,InstallRoot,LoadTimeoutSeconds,Plan,VulkanBarMitigation' -and @($script:ndHost | Where-Object { $_ -like 'Stopped after*' }).Count -eq 0) 'idle-start: with the idle stop off nothing is passed and nothing is printed'
    $script:ndIdleStop=0
    Remove-Item -Path Function:Get-FastLlmStatus -ErrorAction SilentlyContinue
    # -- model switch (opt-in): the CLI hands -AllowSwitch to Start-FastLlmServer only with -SwitchAllowed, and a failure after a switch is final
    Reset-Nd
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and ($script:nd.startBound -join ',') -ceq 'CatalogPath,InstallRoot,LoadTimeoutSeconds,Plan,VulkanBarMitigation') 'switch-start: a start without -SwitchAllowed calls Start-FastLlmServer exactly as before (no -AllowSwitch)'
    Reset-Nd; $script:ndSwitchAllowed=$true
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and ($script:nd.startBound -join ',') -ceq 'AllowSwitch,CatalogPath,InstallRoot,LoadTimeoutSeconds,Plan,VulkanBarMitigation') 'switch-start: -SwitchAllowed reaches Start-FastLlmServer as -AllowSwitch and nothing else changes'
    foreach($taggedReason in @('PlanChanged','ModelNeedsProvisioning','RuntimeCheckFailed','SwitchFailed')){
        Reset-Nd; $script:ndSwitchAllowed=$true; $script:nd.startQueue.Enqueue(@{reason=$taggedReason;code='switch-failed-stopped';switchAttempted=$true})
        $f=Invoke-NdStart $false
        Check ($null -ne $f -and $f.Data['FastLlmSwitchAttempted'] -eq $true -and @($script:nd.log | Where-Object { $_ -ceq 'start' }).Count -eq 1 -and $script:nd.planCalls -eq 1 -and -not $script:nd.log.Contains('recovery-plan') -and -not $script:nd.log.Contains('INSTALL-MODEL')) "switch-start: a failure after a model switch ($taggedReason) ends the start: one start, no re-plan, no model repair, no recovery"
    }
    Reset-Nd; $script:ndSwitchAllowed=$true; $script:nd.startQueue.Enqueue(@{reason='ModelNeedsProvisioning';code='';switchAttempted=$true})
    $f=Invoke-NdStart $true
    Check ($null -ne $f -and $f.Data['FastLlmSwitchAttempted'] -eq $true -and (Get-NdCode $f) -cne 'needs-setup-model-invalid' -and (Test-NdNoAcquisition)) 'switch-start: with -NoDownload a failure after a model switch is passed on as it is'
    # What 'switch' becomes when no server is running: a start with switching allowed. With the key setting on it is a keyed start like any other.
    Reset-Nd; $script:ndSwitchAllowed=$true; $script:ndApiKey='on'
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and ($script:nd.startBound -join ',') -ceq 'AllowSwitch,ApiKey,CatalogPath,InstallRoot,LoadTimeoutSeconds,Plan,VulkanBarMitigation' -and $script:nd.log.IndexOf('key-check') -ge 0 -and $script:nd.log.IndexOf('key-check') -lt $script:nd.log.IndexOf('hardware')) 'switch-start: a start with switching allowed and the key setting on gets -AllowSwitch and -ApiKey, after the key store check'
    Reset-Nd; $script:ndSwitchAllowed=$true; $script:ndApiKey='on'; $script:ndKeyUnreadable=$true
    $f=Invoke-NdStart $false
    Check ((Get-NdCode $f) -ceq 'api-key-unavailable' -and -not $script:nd.log.Contains('hardware') -and -not $script:nd.log.Contains('start')) 'switch-start: with switching allowed an unreadable key store is still api-key-unavailable before anything runs (never a keyless start)'
    $script:ndKeyUnreadable=$false; $script:ndApiKey='off'
    $script:ndSwitchAllowed=$false
    # -- Device binding: the CLI passes -DeviceBinding only when it is not off (an off start calls Start-FastLlmServer exactly as before)
    Reset-Nd
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and ($script:nd.startBound -join ',') -ceq 'CatalogPath,InstallRoot,LoadTimeoutSeconds,Plan,VulkanBarMitigation' -and $script:nd.startBar -ceq 'auto') 'default start: Start-FastLlmServer is called without -DeviceBinding and always forwards -VulkanBarMitigation auto'
    Reset-Nd; $script:ndSkipSelfTest=$false
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and ($script:nd.startBound -join ',') -ceq 'CatalogPath,InstallRoot,LoadTimeoutSeconds,Plan,SelfTest,VulkanBarMitigation') 'start without -SkipSelfTest: Start-FastLlmServer receives -SelfTest'
    $script:ndSkipSelfTest=$true
    Reset-Nd; $script:ndDeviceBinding='record'
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and ($script:nd.startBound -join ',') -ceq 'CatalogPath,DeviceBinding,InstallRoot,LoadTimeoutSeconds,Plan,VulkanBarMitigation') '-DeviceBinding record: Start-FastLlmServer receives it'
    # -- -DeviceBinding enforce: the CLI passes it on, and a DeviceBindingFailed failure is NEVER retried, re-planned, recovered or model-swapped
    foreach($recoveryAllowed in @($false,$true)){
        Reset-Nd; $script:ndDeviceBinding='enforce'; $script:nd.recovery=$recoveryAllowed; $script:nd.startQueue.Enqueue('DeviceBindingFailed')
        $f=Invoke-NdStart $false
        Check ($null -ne $f -and $f.Data['FastLlmReason'] -ceq 'DeviceBindingFailed' -and ($script:nd.startBound -join ',') -ceq 'CatalogPath,DeviceBinding,InstallRoot,LoadTimeoutSeconds,Plan,VulkanBarMitigation' -and @($script:nd.log | Where-Object { $_ -ceq 'start' }).Count -eq 1 -and -not $script:nd.log.Contains('recovery-plan') -and $script:nd.planCalls -eq 1 -and $script:nd.requestedModelIds.Count -eq 1 -and (Test-NdNoAcquisition)) "-DeviceBinding enforce: a DeviceBindingFailed start is rethrown after exactly one start (no retry, no re-plan, no recovery plan, no model swap; recovery available: $recoveryAllowed)"
    }
    Reset-Nd; $script:ndDeviceBinding='enforce'; $script:nd.startQueue.Enqueue('DeviceBindingFailed')
    $f=Invoke-NdStart $true
    Check ($null -ne $f -and $f.Data['FastLlmReason'] -ceq 'DeviceBindingFailed' -and @($script:nd.log | Where-Object { $_ -ceq 'start' }).Count -eq 1 -and -not $script:nd.log.Contains('recovery-plan') -and (Test-NdNoAcquisition)) '-DeviceBinding enforce with -NoDownload: the DeviceBindingFailed failure is rethrown unchanged'
    # N-1: a failure that carries a device-binding-* code is never recovered, even if its reason is the recoverable RuntimeCheckFailed
    # (this is the only thing that stops the CLI guard being dead code: delete the code half of the guard and these fail).
    foreach($recoveryAllowed in @($false,$true)){
        Reset-Nd; $script:ndDeviceBinding='enforce'; $script:nd.recovery=$recoveryAllowed; $script:nd.startQueue.Enqueue(@{reason='RuntimeCheckFailed';code='device-binding-post-load-mismatch'})
        $f=Invoke-NdStart $false
        Check ($null -ne $f -and $f.Data['FastLlmReason'] -ceq 'RuntimeCheckFailed' -and $f.Data['FastLlmFailureCode'] -ceq 'device-binding-post-load-mismatch' -and @($script:nd.log | Where-Object { $_ -ceq 'start' }).Count -eq 1 -and -not $script:nd.log.Contains('recovery-plan') -and $script:nd.planCalls -eq 1 -and $script:nd.requestedModelIds.Count -eq 1 -and (Test-NdNoAcquisition)) "a RuntimeCheckFailed carrying a device-binding-* code is rethrown after one start with no recovery (recovery available: $recoveryAllowed)"
    }
    Reset-Nd; $script:ndDeviceBinding='enforce'; $script:nd.startQueue.Enqueue(@{reason='RuntimeCheckFailed';code='startup-or-runtime-check-failed'})
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and $script:nd.log.Contains('recovery-plan')) 'a RuntimeCheckFailed with an ordinary failure code is still recovered'
    Check ($cliSource.Contains("-clike 'device-binding-*'") -and $cliSource.Contains('$DeviceBinding = $DeviceBinding.ToLowerInvariant()')) 'fast-llm.ps1 rethrows on a device-binding-* failure code and normalises -DeviceBinding to lowercase'
    Reset-Nd; $script:ndDeviceBinding='enforce'; $script:nd.startQueue.Enqueue('RuntimeCheckFailed')
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and $script:nd.log.Contains('recovery-plan')) '-DeviceBinding enforce: an ordinary RuntimeCheckFailed is still recovered exactly as before'
    $script:ndDeviceBinding='off'
    Check ($cliSource.Contains("[ValidateSet('off', 'record', 'enforce')]") -and $cliSource.Contains("[string] `$DeviceBinding = 'off'") -and $cliSource.Contains('-DeviceBinding is supported only by a live start.') -and $cliSource.Contains("`$PSBoundParameters.ContainsKey('DeviceBinding')")) 'fast-llm.ps1 declares -DeviceBinding off|record|enforce and refuses it outside a live start'

    # -- the default start (no switch) is unchanged: it still provisions and recovers exactly as before
    Reset-Nd; Remove-Item -LiteralPath $ndModel -Force; $script:nd.modelExists=$false
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and ($script:nd.log -join ',') -ceq 'hardware,plan,INSTALL-MODEL,hardware,plan,consent-check,start') 'default start, model missing: provisions through Install-FastLlmModel, re-plans, then starts (no prerequisite or engine pre-check added)'
    Reset-Nd; $script:nd.startQueue.Enqueue('ModelNeedsProvisioning')
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and ($script:nd.log -join ',') -ceq 'hardware,plan,consent-check,start,INSTALL-MODEL,hardware,plan,consent-check,start') 'default start, corrupt model: still repaired through Install-FastLlmModel and re-planned'
    Reset-Nd; $script:nd.startQueue.Enqueue('RuntimeCheckFailed')
    $f=Invoke-NdStart $false
    Check ($null -eq $f -and ($script:nd.log -join ',') -ceq 'hardware,plan,consent-check,start,hardware,recovery-plan,hardware,plan,consent-check,start' -and $script:nd.requestedModelIds[$script:nd.requestedModelIds.Count-1] -ceq 'other-model') 'default start, runtime failure: model recovery and substitution still happen'
    Reset-Nd; $script:nd.consent=$false
    $f=Invoke-NdStart $false
    Check ($null -ne $f -and $null -eq (Get-NdCode $f) -and $script:nd.log.Contains('INSTALL-MODEL')) 'default start, no consent receipt: still provisions (and the failure carries no typed -NoDownload code)'

    # -- a plan on an engine component (HIP) never recovers onto another recipe or engine, whatever the user typed; a built-in Vulkan recipe start keeps its recovery
    foreach($componentCase in @(
            @{label='a component-engine plan, no -Recipe, self-test failure';recipe=$null;component=$true;queued=@{reason='RuntimeCheckFailed';code='self-test-failed'};code='self-test-failed'},
            @{label='a component-engine plan with -Recipe, load timeout (no code)';recipe='fixture.hip-recipe';component=$true;queued='RuntimeCheckFailed';code=$null},
            @{label='a hip-backend plan with -Recipe, self-test failure';recipe='fixture.hip-recipe';component=$false;hipBackend=$true;queued=@{reason='RuntimeCheckFailed';code='self-test-failed'};code='self-test-failed'})){
        Reset-Nd; $script:ndRecipe=$componentCase.recipe; $script:ndPlanComponent=$componentCase.component; $script:ndPlanHip=$componentCase.ContainsKey("hipBackend"); $script:nd.startQueue.Enqueue($componentCase.queued)
        $f=Invoke-NdStart $false
        Check ($null -ne $f -and $f.Data['FastLlmReason'] -ceq 'RuntimeCheckFailed' -and (Get-NdCode $f) -ceq $componentCase.code -and -not $script:nd.log.Contains('recovery-plan') -and @($script:nd.log | Where-Object { $_ -ceq 'start' }).Count -eq 1 -and $script:nd.planCalls -eq 1 -and $script:nd.requestedModelIds.Count -eq 1 -and (Test-NdNoAcquisition)) "$($componentCase.label): rethrown with its own code, no model recovery, re-plan or substitution"
    }
    $script:ndPlanComponent=$false;$script:ndPlanHip=$false
    foreach($vulkanRecipe in @($null,'rx-7900-xtx.qwen3.8-27b-ud-q4-k-m-4af51b35.32k')){
        Reset-Nd; $script:ndRecipe=$vulkanRecipe; $script:nd.startQueue.Enqueue('RuntimeCheckFailed')
        $f=Invoke-NdStart $false
        $recipeLabel=if($vulkanRecipe){'a UI-forwarded Vulkan -Recipe'}else{'an auto-selected'}
        Check ($null -eq $f -and $script:nd.log.Contains('recovery-plan') -and $script:nd.requestedModelIds[$script:nd.requestedModelIds.Count-1] -ceq 'other-model') "$recipeLabel built-in Vulkan start: a runtime failure still recovers exactly as before"
    }
    $script:ndRecipe=$null
    Check ($cliSource.Contains('$planOnEngineComponent') -and $cliSource.Contains('-not $planOnEngineComponent -and -not $NoDownload -and -not $recoveryAttempted') -and -not $cliSource.Contains('-not $selectionOptions.RecipeId')) 'fast-llm.ps1 keys the recovery guard on the plan (engine component or hip backend), not on the typed -Recipe'

    # -- an explicit -VulkanBarMitigation on|off with a HIP plan is not silently ignored (one line); Vulkan plans and the auto default print nothing
    $barLine='Resizable BAR mitigation is a Vulkan setting and does not apply to the HIP engine.'
    foreach($barCase in @(@{bar='on';hip=$true;expect=1},@{bar='off';hip=$true;expect=1},@{bar='auto';hip=$true;expect=0},@{bar='on';hip=$false;expect=0})){
        Reset-Nd; $script:ndBar=$barCase.bar; $script:ndPlanHip=$barCase.hip; $script:ndHost.Clear()
        $f=Invoke-NdStart $false
        Check ($null -eq $f -and @($script:ndHost | Where-Object { $_ -ceq $barLine }).Count -eq $barCase.expect) "-VulkanBarMitigation $($barCase.bar) with a $(if($barCase.hip){'HIP'}else{'Vulkan'}) plan prints the not-applicable line $($barCase.expect) time(s)"
    }
    $script:ndBar='auto';$script:ndPlanHip=$false

    # -- update-check / update: argument validation and the cached notice wiring (static; no PowerShell can run a real start here)
    $statusClause=@($cliSwitch.Clauses | Where-Object { $_.Item1.Extent.Text -ceq "'status'" })[0]
    $updateCheckClause=@($cliSwitch.Clauses | Where-Object { $_.Item1.Extent.Text -ceq "'update-check'" })[0]
    $updateClause=@($cliSwitch.Clauses | Where-Object { $_.Item1.Extent.Text -ceq "'update'" })[0]
    Check ($cliSource.Contains("'stop', 'update-check', 'update', 'components', 'settings')]") -and $cliSource.Contains('[switch] $Yes') -and $cliSource.Contains("[ValidateSet('stable', 'canary')]") -and $cliSource.Contains('[string] $Channel')) 'fast-llm.ps1 declares update-check, update, -Yes and -Channel stable|canary'
    Check ($cliSource.Contains("-Yes is supported only by update and models.") -and $cliSource.Contains("-Channel is supported only by update-check and update.") -and $cliSource.Contains("`$PSBoundParameters.ContainsKey('Channel')")) 'fast-llm.ps1 refuses -Yes and -Channel for any other action'
    Check ($cliSource.Contains('$Action -eq ''update'' -and $Unattended -and -not $Yes') -and $cliSource.Contains('update -Unattended requires -Yes')) 'update refuses -Unattended without -Yes before doing anything'
    Check ($cliSource.Contains("FastLlm.Update.ps1") -and -not ([IO.File]::ReadAllText((Join-Path $root 'src/FastLlm.psm1'))).Contains('FastLlm.Update.ps1')) 'FastLlm.Update.ps1 is dot-sourced by fast-llm.ps1 and never by FastLlm.psm1'
    Check ($null -ne $statusClause -and $null -ne $updateCheckClause -and $null -ne $updateClause) 'the status, update-check and update clauses exist'
    Check ($statusClause.Item2.Extent.Text.Contains('Get-FastLlmCachedUpdateNotice') -and $startText.Contains('Get-FastLlmCachedUpdateNotice')) 'start and status print the cached update notice'

    # -- model switch: the switch action, its two switches, and what `switch` does when no server is running
    Check ($cliSource.Contains("'status', 'switch', 'stop', 'update-check'") -and $cliSource.Contains('[switch] $SwitchAllowed') -and $cliSource.Contains('[switch] $SwitchForce')) 'fast-llm.ps1 declares the switch action, -SwitchAllowed and -SwitchForce'
    Check ($cliSource.Contains('-SwitchAllowed is supported only by a live start.') -and $cliSource.Contains('-SwitchForce is supported only by switch.') -and $cliSource.Contains('switch needs exactly one of -ModelId <id> or -Recipe <id>.')) 'fast-llm.ps1 refuses -SwitchAllowed outside a live start, -SwitchForce outside switch, and a switch without exactly one target'
    Check ($startText.Contains('if ($effectiveSwitchAllowed) { $startPolicyOptions.AllowSwitch = $true }') -and $startText.Contains("`$_.Exception.Data['FastLlmSwitchAttempted']")) 'the start branch passes -AllowSwitch only when asked and rethrows a failure that follows a model switch'
    $switchClause=@($cliSwitch.Clauses | Where-Object { $_.Item1.Extent.Text -ceq "'switch'" })[0]
    Check ($null -ne $switchClause) 'the switch clause exists'
    $switchClauseText=$switchClause.Item2.Extent.Text
    $switchBranch=[scriptblock]::Create($switchClauseText.Substring(1,$switchClauseText.Length-2))
    $script:ndSwitchRequest=$null
    function Request-FastLlmSwitch { param($InstallRoot,$CatalogPath,$ModelId,$RecipeId,[switch]$Force) $script:ndSwitchRequest=@{}; foreach($key in $PSBoundParameters.Keys){ $script:ndSwitchRequest[$key]=$PSBoundParameters[$key] } }
    function Invoke-NdSwitch([string]$Model,[string]$RecipeName,[bool]$ForceSwitch) {
        $InstallRoot=$ndRoot;$catalogPath='catalog.json';$ModelId=$Model;$Recipe=$RecipeName;$SwitchForce=[switch]$ForceSwitch
        $script:ndSwitchRequest=$null
        & $switchBranch | Out-Null
        return $script:ndSwitchRequest
    }
    $sent=Invoke-NdSwitch 'model-b' '' $false
    Check ($null -ne $sent -and (@($sent.Keys | Sort-Object) -join ',') -ceq 'CatalogPath,InstallRoot,ModelId' -and $sent['ModelId'] -ceq 'model-b' -and $sent['InstallRoot'] -ceq $ndRoot) 'switch -ModelId hands the model id to the request writer (no force)'
    $sent=Invoke-NdSwitch '' 'recipe-b' $true
    Check ($null -ne $sent -and (@($sent.Keys | Sort-Object) -join ',') -ceq 'CatalogPath,Force,InstallRoot,RecipeId' -and $sent['RecipeId'] -ceq 'recipe-b' -and [bool]$sent['Force']) 'switch -Recipe -SwitchForce hands the recipe id and force to the request writer'
    Remove-Item -Path Function:Request-FastLlmSwitch -ErrorAction SilentlyContinue
    $switchActionAst=@($cliTree.FindAll({param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Get-FastLlmSwitchCliAction'},$true))
    Check ($switchActionAst.Count -eq 1) 'fast-llm.ps1 defines Get-FastLlmSwitchCliAction'
    . ([scriptblock]::Create($switchActionAst[0].Extent.Text))
    Check ((Get-FastLlmSwitchCliAction -Status ([pscustomobject]@{phase='ready';active=$true})) -ceq 'switch' -and (Get-FastLlmSwitchCliAction -Status ([pscustomobject]@{phase='loading';active=$true})) -ceq 'switch') 'switch with a supervised server running is a switch request to that server'
    Check ((Get-FastLlmSwitchCliAction -Status ([pscustomobject]@{phase='stopped';active=$false;stopReason='idle';idleStopMinutes=30})) -ceq 'start' -and (Get-FastLlmSwitchCliAction -Status ([pscustomobject]@{phase='stopped';active=$false})) -ceq 'start' -and (Get-FastLlmSwitchCliAction -Status ([pscustomobject]@{phase='failed';active=$false})) -ceq 'start' -and (Get-FastLlmSwitchCliAction -Status $null) -ceq 'start') 'switch with no supervised server running (idle-stopped, stopped, failed or never started) is a normal start of the target'
    Check ($cliSource.Contains("if ((Get-FastLlmSwitchCliAction -Status (Get-FastLlmStatus -InstallRoot `$InstallRoot)) -ceq 'start') {") -and $cliSource -match "(?s)Get-FastLlmSwitchCliAction -Status \(Get-FastLlmStatus.{0,400}\`$effectiveAction = 'start'.{0,200}\`$effectiveSwitchAllowed = \`$true") 'fast-llm.ps1 turns that case into the start action with switching allowed, before anything is planned or locked'
    # The parameters themselves are never assigned to (PowerShell variable names ignore case, so a local named like a parameter IS the parameter):
    # the converted values live in locals, and everything after that point reads the locals.
    $switchAssigned=@($cliTree.FindAll({param($node) $node -is [Management.Automation.Language.AssignmentStatementAst] -and $node.Left -is [Management.Automation.Language.VariableExpressionAst]},$true) | ForEach-Object { $_.Left.VariablePath.UserPath })
    Check (@($switchAssigned | Where-Object { @('Action','SwitchAllowed','SwitchForce') -contains $_ }).Count -eq 0 -and $switchAssigned -ccontains 'effectiveAction' -and $switchAssigned -ccontains 'effectiveSwitchAllowed') 'fast-llm.ps1 never assigns to -Action, -SwitchAllowed or -SwitchForce; the effective action and opt-in are locals'
    $afterSwitchBlock=$cliSource.Substring($cliSource.IndexOf("`$effectiveSwitchAllowed = `$true"))
    Check ($afterSwitchBlock.Contains('switch ($effectiveAction) {') -and $afterSwitchBlock.Contains("if (`$effectiveAction -in @('install', 'start') -and -not `$DryRun) {") -and $afterSwitchBlock.Contains("`$Recipe -and `$effectiveAction -in @('plan', 'start', 'install', 'doctor')") -and $afterSwitchBlock -notmatch '\$SwitchAllowed\b' -and @([regex]::Matches($afterSwitchBlock,'\$Action\b')).Count -eq 2) 'after that point the dispatch, the operation lock and the experimental gate read the effective action (the parameter is read only for components and models)'
    Check ($statusClause.Item2.Extent.Text.Contains('Get-FastLlmUiSwitchStatusText -Status $statusDocument') -and $statusClause.Item2.Extent.Text.Contains('if (-not $AsJson)')) 'status prints the switch block in the document and, outside -AsJson, one plain line about it'
    Check (-not $statusClause.Item2.Extent.Text.Contains('Invoke-FastLlmUpdateCheck') -and -not $startText.Contains('Invoke-FastLlmUpdateCheck') -and -not $statusClause.Item2.Extent.Text.Contains('Invoke-FastLlmVerifiedUpdate') -and -not $startText.Contains('Invoke-FastLlmVerifiedUpdate')) 'start and status make no update request'
    Check ($updateCheckClause.Item2.Extent.Text.Contains('Invoke-FastLlmUpdateCheck') -and $updateCheckClause.Item2.Extent.Text.Contains('-Force') -and $updateClause.Item2.Extent.Text.Contains('Invoke-FastLlmVerifiedUpdate') -and $updateClause.Item2.Extent.Text.Contains('exit $updateExit')) 'update-check forces a check and update runs the verified flow with its exit code'

    # ================= fast-llm.ps1 install: components under an accepted license, the fallback model otherwise (visible), nothing downloaded without consent =================
    # The real 'install' branch and the real Write-FastLlmPlan are taken from the source and run with every I/O boundary replaced by a recorder.
    $installBodyText=$installClause.Item2.Extent.Text
    $installBranch=[scriptblock]::Create($installBodyText.Substring(1,$installBodyText.Length-2))
    $planWriterAst=@($cliTree.FindAll({param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Write-FastLlmPlan'},$true))[0]
    . ([scriptblock]::Create($planWriterAst.Extent.Text))
    $script:ins=@{log=(New-Object 'Collections.Generic.List[string]');componentsInstalled=$false;standing='';unverified=$false;explicitFailure=$false;resolveSeen=(New-Object 'Collections.Generic.List[bool]')}
    function New-InsPlan([string]$RecipeId,[string]$Backend,[string]$ModelName) {
        $built=[pscustomobject]@{selectedAdapters=@([pscustomobject]@{name='AMD Radeon RX 7900 XT'});backend=$Backend;engineVersion='b';profile='balanced'
            recipe=[pscustomobject]@{id=$RecipeId;label='Measured by Bitworks';evidenceUrl=$null};model=[pscustomobject]@{id=$ModelName;quantization='q';servingMode='s';contextSize=1024};splitMode='none';endpoint='http://127.0.0.1:1/v1';warnings=@()}
        return $built
    }
    function Get-FastLlmCatalog { param($CatalogPath) return [pscustomobject]@{models=@()} }
    function Install-FastLlmEngines { param($CatalogPath,$InstallRoot) $script:ins.log.Add('INSTALL-ENGINE') }
    function Get-FastLlmHardware { param($HardwareFile,$CatalogPath,$InstallRoot) return [pscustomobject]@{} }
    function Get-FastLlmComponentLicenseSettings { param($InstallRoot) return [pscustomobject]@{mode='ask';acceptedAt='';accepted=@()} }
    function Get-FastLlmStandingAcceptance { param($InstallRoot,$ComponentsPath,$ComponentId) $script:ins.log.Add('standing-check');return $script:ins.standing }
    function Install-FastLlmComponent { param($ComponentsPath,$ComponentId,$InstallRoot,[switch]$AcceptLicense,$SettingAcceptedAt,$SettingAcceptedLicenses,[switch]$Unattended,[switch]$PassThru)
        $script:ins.log.Add('INSTALL-COMPONENT:'+$ComponentId+':accept='+[bool]$AcceptLicense+':setting='+[string]$SettingAcceptedAt);$script:ins.componentsInstalled=$true;return $null }
    function Install-FastLlmModel { param($Plan,$InstallRoot,$AcceptModelLicense,$Unattended) $script:ins.log.Add('INSTALL-MODEL:'+$Plan.model.id);return 'model-path' }
    function Write-FastLlmState { param($InstallRoot,$State) }
    function Get-FastLlmPlan { param($Hardware,$CatalogPath,$Profile,$InstallRoot,$ModelId,$ContextSize,[switch]$AllowExperimentalModel,$RecipesPath,$GpuVariantsPath,$RecipeId,[switch]$ResolveFallback,$FallbackFromRecipe,$FallbackReason)
        $script:ins.resolveSeen.Add([bool]$ResolveFallback)
        if($FallbackFromRecipe){
            $standIn=New-InsPlan 'vulkan-recipe' 'Vulkan' 'vk-model'
            $standIn | Add-Member -NotePropertyName fallback -NotePropertyValue ([pscustomobject]@{fromRecipe=$FallbackFromRecipe;toRecipe='vulkan-recipe';toModelId='vk-model';reason=$FallbackReason;applied=$true})
            return $standIn
        }
        if($RecipeId){
            if(-not $script:ins.componentsInstalled){$e=New-Object InvalidOperationException('needs-setup-component-missing');$e.Data['FastLlmFailureCode']='needs-setup-component-missing';$e.Data['FastLlmComponentId']='eng-hip';throw $e}
            return (New-InsPlan $RecipeId 'hip' 'hip-model')
        }
        $hipPlan=New-InsPlan 'hip-recipe' 'hip' 'hip-model'
        if($script:ins.componentsInstalled){return $hipPlan}
        $hipPlan | Add-Member -NotePropertyName engineComponentId -NotePropertyValue 'eng-hip'
        $pendingItem=[pscustomobject]@{id='rt-hip';name='AMD ROCm runtime';kind='runtime';version='10';sourceHosts=@('repo.radeon.com');redirectHosts=@();downloadBytes=565123456;licenseLinks=@([pscustomobject]@{title='AMD EULA';url='https://www.amd.com/eula'});consent='accept';unverified=[bool]$script:ins.unverified}
        $hipPlan | Add-Member -NotePropertyName setup -NotePropertyValue ([pscustomobject]@{pendingComponents=@($pendingItem)})
        $hipPlan | Add-Member -NotePropertyName fallback -NotePropertyValue ([pscustomobject]@{fromRecipe='hip-recipe';toRecipe='vulkan-recipe';toModelId='vk-model';reason=$(if($script:ins.unverified){'components-unverified'}else{'components-pending'});applied=$false})
        return $hipPlan
    }
    function Invoke-InsInstall([bool]$AcceptLicenseSwitch,[bool]$UnattendedSwitch,[string]$ExplicitRecipe='',[bool]$UseFallbackSwitch=$false,[string]$ReasonSwitch='components-declined') {
        $script:ins.log.Clear();$script:ins.resolveSeen.Clear();$script:ins.componentsInstalled=$false
        $InstallRoot='synthetic-no-files';$catalogPath='synthetic-catalog';$componentsFilePath='synthetic-components';$HardwareFile=$null;$ExpectedModelProvenanceSha256='';$EngineOnly=$false;$DryRun=$false;$AsJson=$false
        $Unattended=$UnattendedSwitch;$AcceptModelLicense=$true;$Profile='balanced';$AcceptLicense=[switch]$AcceptLicenseSwitch;$UseFallback=[switch]$UseFallbackSwitch;$FallbackReason=$ReasonSwitch
        $selectionOptions=@{ModelId='';ContextSize=0;AllowExperimentalModel=$false;RecipeId=$ExplicitRecipe}
        $output=New-Object 'Collections.Generic.List[string]';$failure=$null
        $oldOs=$env:OS;$env:OS='Windows_NT'
        function Write-Host { $output.Add(($args -join ' ')) }
        try { & $installBranch | Out-Null } catch { $failure=$_.Exception } finally { $env:OS=$oldOs }
        return [pscustomobject]@{failure=$failure;text=($output -join "`n");log=@($script:ins.log)}
    }
    $noAccept=Invoke-InsInstall $false $true
    Check ($null -eq $noAccept.failure -and @($noAccept.log | Where-Object { $_ -like 'INSTALL-COMPONENT*' }).Count -eq 0 -and $noAccept.log -contains 'INSTALL-MODEL:vk-model' -and $noAccept.log -notcontains 'INSTALL-MODEL:hip-model') 'install without -AcceptLicense and without a covering setting: no component is downloaded, the fallback model is installed, no failure'
    Check ($noAccept.text.Contains("FastLLM's best setup for your card uses the AMD HIP runtime, which isn't installed. FastLLM will use the Vulkan setup instead.") -and $noAccept.text.Contains('-AcceptLicense') -and $noAccept.text.Contains('AMD EULA') -and $noAccept.text.Contains('https://www.amd.com/eula')) 'that install prints the fallback line, the -AcceptLicense hint and the license links'
    function Get-InsPendingPlanText {
        $script:ins.componentsInstalled=$false; $AsJson=$false
        $pendingPlan=Get-FastLlmPlan -Hardware $null -CatalogPath 'c' -Profile 'balanced' -InstallRoot 'r'
        $lines=New-Object 'Collections.Generic.List[string]'
        function Write-Host { $lines.Add(($args -join ' ')) }
        Write-FastLlmPlan -Plan $pendingPlan
        return ($lines -join "`n")
    }
    function Get-InsFallbackPlanText([bool]$LiveStart,[string]$Reason='components-pending') {
        $AsJson=$false
        $appliedPlan=Get-FastLlmPlan -Hardware $null -CatalogPath 'c' -Profile 'balanced' -InstallRoot 'r' -FallbackFromRecipe 'hip-recipe' -FallbackReason $Reason
        $lines=New-Object 'Collections.Generic.List[string]'
        function Write-Host { $lines.Add(($args -join ' ')) }
        if($LiveStart){ Write-FastLlmPlan -Plan $appliedPlan -Started } else { Write-FastLlmPlan -Plan $appliedPlan }
        return ($lines -join "`n")
    }
    $verbatimStarted="FastLLM's best setup for your card uses the AMD HIP runtime, which isn't installed. Started the Vulkan setup instead."
    $liveText=Get-InsFallbackPlanText $true
    Check ($liveText.Split("`n") -ccontains $verbatimStarted) 'a live start with components pending prints the exact fallback line'
    $previewText=Get-InsFallbackPlanText $false
    Check (-not $previewText.Contains('Started') -and $previewText.Contains('FastLLM will use the Vulkan setup instead.')) 'plan, install and start -DryRun (no -Started) do not claim the Vulkan setup was started'
    $startSrc=[IO.File]::ReadAllText((Join-Path $root 'fast-llm.ps1'))
    Check (([regex]::Matches($startSrc,'Write-FastLlmPlan -Plan \$plan -Started')).Count -eq 1 -and $startSrc.Contains('Write-FastLlmPlan -Plan $plan' + "`n" + '            if (-not $AsJson) { foreach ($noteLine')) 'only the live start loop passes -Started'
    $pendingText=Get-InsPendingPlanText
    Check ($pendingText.Contains('AMD ROCm runtime 10, 565.1 MB, from repo.radeon.com') -and $pendingText.Contains('if the components are not installed')) 'the pending list shows decimal megabytes'
    $oldCulture=[Threading.Thread]::CurrentThread.CurrentCulture
    try { [Threading.Thread]::CurrentThread.CurrentCulture=[Globalization.CultureInfo]::GetCultureInfo('de-DE'); $germanText=Get-InsPendingPlanText } finally { [Threading.Thread]::CurrentThread.CurrentCulture=$oldCulture }
    Check ($germanText.Contains('565.1 MB, from')) 'the pending size is formatted with the invariant culture'
    Check (-not $noAccept.text.Contains('Started the Vulkan setup')) 'an install that only plans the Vulkan setup does not claim it was started'
    Check ($noAccept.log -contains 'standing-check') 'without the switch the standing setting is consulted'
    $accepted=Invoke-InsInstall $true $true
    Check ($null -eq $accepted.failure -and $accepted.log -contains 'INSTALL-COMPONENT:eng-hip:accept=True:setting=' -and $accepted.log -contains 'INSTALL-MODEL:hip-model' -and $accepted.log.IndexOf('INSTALL-COMPONENT:eng-hip:accept=True:setting=') -lt $accepted.log.IndexOf('INSTALL-MODEL:hip-model') -and $accepted.log -notcontains 'standing-check') 'install -AcceptLicense: the engine chain is installed first (explicit switch), then the HIP model of the re-planned setup'
    $script:ins.standing='2026-10-16T10:00:00.0000000Z'
    $standing=Invoke-InsInstall $false $true
    Check ($null -eq $standing.failure -and $standing.log -contains 'INSTALL-COMPONENT:eng-hip:accept=False:setting=2026-10-16T10:00:00.0000000Z' -and $standing.log -contains 'INSTALL-MODEL:hip-model') 'install with the setting on and covering: the components are installed on the standing acceptance, then the HIP model'
    $script:ins.standing=''
    $notCovered=Invoke-InsInstall $false $true
    Check (@($notCovered.log | Where-Object { $_ -like 'INSTALL-COMPONENT*' }).Count -eq 0 -and $notCovered.log -contains 'INSTALL-MODEL:vk-model') 'a pending member with a license outside the accepted set behaves as the setting off: fallback, no download'
    $script:ins.unverified=$true
    $unverified=Invoke-InsInstall $true $true
    Check ($null -eq $unverified.failure -and @($unverified.log | Where-Object { $_ -like 'INSTALL-COMPONENT*' }).Count -eq 0 -and $unverified.log -contains 'INSTALL-MODEL:vk-model' -and $unverified.text.Contains('components -Remove rt-hip') -and $unverified.text.Contains('failed its file check')) 'an unverified pending member is never reinstalled (even with -AcceptLicense): visible fallback and the components -Remove steps'
    $script:ins.unverified=$false
    $declined=Invoke-InsInstall $false $true '' $true
    Check ($null -eq $declined.failure -and @($declined.log | Where-Object { $_ -like 'INSTALL-COMPONENT*' }).Count -eq 0 -and $declined.log -contains 'INSTALL-MODEL:vk-model') 'install -UseFallback installs the stand-in model and no component'
    Check ($declined.text.Contains("Using the Vulkan setup: the AMD license wasn't accepted.")) 'install -UseFallback prints that the AMD license was not accepted'
    $installFailed=Invoke-InsInstall $false $true '' $true 'components-install-failed'
    Check ($null -eq $installFailed.failure -and $installFailed.log -contains 'INSTALL-MODEL:vk-model' -and $installFailed.text.Contains('Using the Vulkan setup: the engine components could not be installed. Start again to retry.') -and -not $installFailed.text.Contains("license wasn't accepted")) 'install -UseFallback -FallbackReason components-install-failed prints the could-not-be-installed note, not the license line'
    # An explicit recipe keeps the refusal path, now honouring the switch and the setting for the component install.
    $explicitUnattended=Invoke-InsInstall $false $true 'hip-recipe'
    Check ($null -ne $explicitUnattended.failure -and $explicitUnattended.failure.Data['FastLlmFailureCode'] -ceq 'needs-setup-component-missing' -and @($explicitUnattended.log | Where-Object { $_ -like 'INSTALL-*' -and $_ -ne 'INSTALL-ENGINE' }).Count -eq 0) 'install -Recipe <hip> -Unattended with neither the switch nor the setting still refuses, and installs nothing'
    $explicitAccept=Invoke-InsInstall $true $true 'hip-recipe'
    Check ($null -eq $explicitAccept.failure -and $explicitAccept.log -contains 'INSTALL-COMPONENT:eng-hip:accept=True:setting=' -and $explicitAccept.log -contains 'INSTALL-MODEL:hip-model') 'install -Recipe <hip> -AcceptLicense installs the component, then the HIP model'
    $script:ins.standing='2026-10-16T10:00:00.0000000Z'
    $explicitStanding=Invoke-InsInstall $false $true 'hip-recipe'
    Check ($null -eq $explicitStanding.failure -and $explicitStanding.log -contains 'INSTALL-COMPONENT:eng-hip:accept=False:setting=2026-10-16T10:00:00.0000000Z' -and $explicitStanding.log -contains 'INSTALL-MODEL:hip-model') 'install -Recipe <hip> -Unattended with a covering setting installs the component, then the HIP model'
    $script:ins.standing=''
    $explicitInteractive=Invoke-InsInstall $false $false 'hip-recipe'
    Check ($null -eq $explicitInteractive.failure -and $explicitInteractive.log -contains 'INSTALL-COMPONENT:eng-hip:accept=False:setting=') 'install -Recipe <hip> without -Unattended still reaches the component install (a show-type license asks on the console; an accept-type license refuses there)'
# The background host plans through the same shared fallback: its Get-FastLlmPlan call asks for -ResolveFallback and it has no install path.
$hostText=[IO.File]::ReadAllText((Join-Path $root 'src/FastLlm.BackgroundHost.ps1'))
$hostPlanCall=[regex]::Match($hostText,'(?s)\$plan = Get-FastLlmPlan.*?\r?\n\s*\$plan \| Add-Member')
Check ($hostPlanCall.Success -and $hostPlanCall.Value.Contains('-ResolveFallback')) 'background host: the plan is requested with -ResolveFallback'
Check ($hostText -notmatch 'Install-FastLlm(Component|Model|Engines)\s+-') 'background host: no install function is called'
} finally {
    foreach($name in $saved.Keys){& $module {param($N,$B) Set-Item -Path ('Function:script:'+$N) -Value $B} $name $saved[$name]}
    if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp -Recurse -Force}
}
Write-Host "$count start-boundary checks passed. Native calls were replaced; this is not hardware qualification."
