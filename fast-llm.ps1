#requires -Version 5.1

[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('install', 'plan', 'start', 'match', 'doctor', 'models', 'recipes', 'status', 'switch', 'stop', 'update-check', 'update', 'components', 'settings')]
    [string] $Action = 'start',

    [ValidateSet('fast', 'balanced', 'quality')]
    [string] $Profile = 'balanced',

    [string] $InstallRoot,

    [string] $ModelId,

    # plan/start/install: use this recipe ID from config/recipes.json; refuses if it does not apply. Cannot be combined with -ModelId.
    [string] $Recipe,

    [ValidateRange(0, 1048576)]
    [int] $ContextSize = 0,

    [switch] $AllowExperimentalModel,

    [switch] $EngineOnly,

    [ValidateRange(10, 1800)]
    [int] $LoadTimeoutSeconds = 300,

    [string] $HardwareFile,

    [switch] $AcceptModelLicense,

    [string] $ExpectedModelProvenanceSha256,

    [switch] $Unattended,

    [switch] $DryRun,

    [switch] $AsJson,

    # Vulkan Resizable-BAR mitigation for a live start: off = none, on = set GGML_VK_DISABLE_HOST_VISIBLE_VIDMEM=1 on the
    # Vulkan lane, auto = only when Resizable BAR is confidently detected as off. Absent means auto.
    # The alias V is exact, so -V still binds this parameter now that -Vision exists (an exact alias wins over a prefix).
    [Alias('V')]
    [ValidateSet('off', 'on', 'auto')]
    [string] $VulkanBarMitigation = 'auto',

    # doctor only: opt in to the live Vulkan memory-layout probe (a bounded child process). Default doctor never probes.
    [switch] $ProbeVulkanMemory,

    # doctor only: print the report with a summarized install-integrity block, as ordinary multi-line JSON whose lines stay short, for callers that bound the output size or the length of each output line.
    [switch] $Compact,

    # doctor only: write a local support bundle zip (the doctor report, the newest 5 run logs, a few settings, the installed components
    # and the version) to this path, which must not exist yet. Nothing is uploaded. With -ListOnly the entries and the redaction count
    # are printed as JSON and nothing is written.
    [string] $SupportBundle,
    [switch] $ListOnly,

    # doctor only: send one short fixed prompt to /v1/chat/completions, /v1/messages and /v1/responses of the running server and print the
    # pass/fail result as JSON. Needs a Ready server. Records numbers and verdicts only, never text. Never run by start.
    # The alias keeps the abbreviation -Api meaning -ApiCheck now that -ApiKey exists (an exact alias wins over a prefix).
    [Alias('Api')]
    [switch] $ApiCheck,

    # Advisory post-Ready prompt-processing measurement (live start only; default off).
    [switch] $ThroughputCanary,

    # start only: skip the post-load self-test
    [switch] $SkipSelfTest,

    # Live start only: per-start device binding. record = observe which GPU the plan resolves to and note GPU, slot or
    # driver changes since the last recorded start; it never changes the server arguments, the environment or the BAR policy.
    # enforce additionally fails the start when the GPU cannot be bound before launch, or when the server's device list after the model
    # loads does not match the bound GPU. That failure is typed (device-binding-<status> or device-binding-post-load-mismatch) and never
    # triggers model recovery or a model swap. off (default) is byte-identical to a start without the parameter.
    [ValidateSet('off', 'record', 'enforce')]
    [string] $DeviceBinding = 'off',

    # Live start only: NEVER download or install anything (model, engine or runtime). Every acquisition path is blocked and ends the
    # start with a typed failure code (needs-setup-model-missing, needs-setup-consent-missing, needs-setup-model-invalid,
    # needs-setup-engine-missing, needs-setup-prerequisite-missing), never RuntimeCheckFailed, and model recovery or substitution
    # is disabled. Absent means the default start, unchanged.
    # -No stays bound to this parameter (an exact alias wins over a prefix) now that -NoReadyRecords exists.
    [Alias('No')]
    [switch] $NoDownload,

    # update and models -Remove/-RemoveQuarantined: confirm without the interactive prompt (update -Unattended requires it).
    [switch] $Yes,

    # update-check and update only: the release channel to follow; persisted to settings.json before the check.
    [ValidateSet('stable', 'canary')]
    [string] $Channel,

    # update only: reinstall the version that was installed just before this one. One step back, from the signed release store only, with a
    # confirmation naming both versions that is always asked; refused with -Yes, -Unattended or -Channel. It is never done automatically.
    [switch] $Previous,

    # components only: -List (the default) shows every listed component; -Install <id> installs one through its license rule; -Remove <id> removes one.
    [switch] $List,

    [string] $Install,

    # components -Remove <id> removes an engine component; models -Remove <id> removes a downloaded model.
    [string] $Remove,

    # models only: list the downloaded models (id, size, in use, file check) and the leftover partial downloads, with the free disk space.
    [switch] $Installed,

    # models only: delete the leftover partial downloads. Needs -Yes (it is a second confirmation after the listing).
    [switch] $RemoveQuarantined,

    # components -Install and install: accept an accept-type component license on the command line (a show-type license is displayed, not accepted).
    # settings: required to turn -ComponentLicenses accept-automatically on, after the licenses are shown.
    [switch] $AcceptLicense,

    # settings only: ask (default) or accept-automatically. With accept-automatically, the licenses of the engine components listed in components.json
    # (title and host) count as accepted by you, so components can be installed without -AcceptLicense. Needs -AcceptLicense to turn on; ask turns it off.
    [ValidateSet('ask', 'accept-automatically')]
    [string] $ComponentLicenses,

    # start, install and plan: the loopback port the server listens on (1024-65535, default 8080). Text, not [int], so 18181.5 is refused
    # instead of rounded; checked by ConvertTo-FastLlmServerPort. An explicit value wins over the saved setting.
    [string] $ServerPort,

    # start, install, plan and settings: auto (default) leaves the server arguments unchanged; off appends --reasoning off.
    # An explicit value wins over the saved setting; on settings it saves the value (auto removes it).
    [ValidateSet('auto', 'off')]
    [string] $Thinking,

    # start, install, plan and settings: off (default) keeps --no-ui; on omits only --no-ui so the server serves its built-in chat page.
    # An explicit value wins over the saved setting; on settings it saves the value (off removes it).
    [ValidateSet('off', 'on')]
    [string] $ChatPage,

    # start, install, plan and settings: stop the server after this many minutes without requests, which frees its GPU memory: 0 (never, the
    # default), 15, 30 or 60. The server arguments are the same either way. An explicit value wins over the saved setting (and is not saved);
    # on settings it saves the value (0 removes it). Text, checked by ConvertTo-FastLlmIdleStopMinutes, so any other value is refused.
    [string] $IdleStopMinutes,

    # start, install, plan and settings: default (the default) leaves the server arguments unchanged; long asks for the measured long-context
    # setup of the model and engine, and is refused when nothing is measured for them (config/serving-profiles.json). An explicit value wins
    # over the saved setting (and is not saved); on settings it saves the value (default removes it).
    [ValidateSet('default', 'long')]
    [string] $KvContextProfile,

    # start, install, plan and settings: how many requests the server works on at once: 1 (the default) or 2. 2 needs a measured row that
    # allows it, and each request then gets the context divided by 2. An explicit value wins over the saved setting (and is not saved); on
    # settings it saves the value (1 removes it). Text, checked by ConvertTo-FastLlmSlots, so any other value is refused.
    [string] $KvSlots,

    # plan and start only: off (the default) leaves everything as it is (--no-mmproj stays); on asks for the vision option, which needs a measured
    # setup and an approved projector. This release lists neither, so a start with it is refused (typed, before anything starts): FastLLM cannot
    # verify yet where the projector is loaded. Never saved as a setting; the window and the start at sign-in never ask for it.
    # -V stays bound to -VulkanBarMitigation through that parameter's exact alias V (an exact alias wins over a prefix); -Vi binds this one.
    [ValidateSet('off', 'on')]
    [string] $Vision,

    # plan and start only: off (the default) leaves everything as it is (--spec-type none stays); ngram or mtp asks for the speculation option, which needs
    # a measured setup (mtp also an approved draft file). This release lists none, so a start with it is refused (typed, before anything starts). Never
    # saved as a setting; the window, the start at sign-in and every measurement tool never ask for it. -Sp binds this parameter.
    [ValidateSet('off', 'ngram', 'mtp')]
    [string] $Speculation,

    # settings only: save the loopback port (1024-65535; 8080 is the default and removes the saved value). Text for the same reason as -ServerPort.
    [string] $Port,

    # settings only, written -ApiKey on|off|rotate|show: the optional API key (off by default). on = the server requires a key from the next
    # start (a key is created if there is none); off = no key from the next start; rotate = create a new key in place of the stored one;
    # show = print the key. settings.json holds only the flag apiKey "on"; the key is kept in a per-user protected store and is never an
    # argument of the server. The parameter itself is named -KeyAction so that no existing abbreviation becomes ambiguous; -ApiKey is its alias.
    [Alias('ApiKey')]
    [ValidateSet('on', 'off', 'rotate', 'show')]
    [string] $KeyAction,
    # settings only: on adds the per-user Run entry (shown in Windows' Startup apps) so FastLLM makes one start attempt when you sign in; off removes it.
    # Default off. The Run entry is the truth, not settings.json; settings always shows the state and the last sign-in attempt. If Windows has it
    # turned off in Startup apps, on changes nothing and says so.
    [ValidateSet('on', 'off')]
    [string] $StartAtSignIn,

    # start and settings: off (the default) or on. on = after the model is Ready, FastLLM also starts a second local server for embeddings
    # (/v1/embeddings) with the installed embedding model, on the CPU, on its own loopback port. It is refused when no approved embedding
    # model is installed or when nothing is measured for it (this release lists no embedding model). An explicit value wins over the saved
    # setting (and is not saved); on settings it saves the value (off removes it).
    [ValidateSet('off', 'on')]
    [string] $Embeddings,

    # start and settings: the loopback port of the embeddings server (1024-65535, default 8081; it must differ from the model's port). Text,
    # for the same reason as -ServerPort. On settings it saves the value (8081 removes it).
    [string] $EmbeddingPort,

    # start, install and plan: ignore the saved settings for this run (explicit parameters still apply).
    [switch] $IgnoreUserSettings,

    # start only, internal: used by match; not for normal use. The start leaves no last-ready, device-identity or self-test record at Ready.
    [switch] $NoReadyRecords,

    # start only: the setup a preview showed (a recipe id). The start picks the setup automatically, like a start without -Recipe, and runs it
    # or the Vulkan setup that stands in for it; any other final setup is refused. Not with -Recipe or -ModelId.
    [string] $PlannedRecipe,

    # plan, install and start: use the Vulkan setup that stands in for the automatically chosen HIP setup (reason components-declined unless -FallbackReason says otherwise). Not with -Recipe.
    [switch] $UseFallback,

    # With -UseFallback only: why the stand-in is used when the plan was waiting on components (components-declined, the default, or components-install-failed).
    # A plan whose own reason is something else keeps that reason.
    [ValidateSet('components-declined', 'components-install-failed')]
    [string] $FallbackReason = 'components-declined',

    # plan, start and install with -Recipe of a community-experimental or bitworks-experimental recipe: required in addition to the experimental switch being on.
    [switch] $AcceptExperimental,

    # recipes only, with -AsJson: each listed recipe with its engine's requires chain (install state, license consent kind, source hosts, license links). Read-only and offline.
    [switch] $Detail,

    # models only: install the preload set (every model the planner can pick for the common VRAM tiers, plus the recommended recipes' components).
    # Needs -ApprovedModelsPath: a model licence is accepted only for the model ids and revisions listed there, a component licence only for the listed id and version.
    [switch] $Preload,

    # models only: report the preload set state (fastllm.preload-status.v1). Read-only; never downloads.
    [switch] $PreloadStatus,

    # models -Preload only: stop after the first install (or failure). A row skipped for disk space does not count.
    [switch] $Next,

    # models -Preload and -PreloadStatus: the approved list (JSON: models[{modelId,revision}], components[{id,version}]).
    [string] $ApprovedModelsPath,

    # models -Preload and -PreloadStatus: GiB (1024^3) that must stay free after a download.
    [ValidateRange(0, 1048576)]
    [int] $MinFreeGB = 50,

    # models -Preload and -PreloadStatus: also write the JSON (UTF-8, no BOM) to this file, atomically.
    [string] $OutputPath,

    # Live start only: let this server change its model on request (the switch action). Off by default: a start without it never looks for
    # a switch request, and the server arguments are the same either way.
    [switch] $SwitchAllowed,

    # switch only: do not wait for requests in progress to finish (they are cut off). Without it a server that is still answering after
    # 60 seconds is not switched.
    [switch] $SwitchForce
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$projectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$catalogPath = Join-Path (Join-Path $projectRoot 'config') 'catalog.json'
$modulePath = Join-Path (Join-Path $projectRoot 'src') 'FastLlm.psm1'

if (-not $InstallRoot) {
    $localData = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
    if (-not $localData) {
        $localData = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::UserProfile)) '.fast-llm'
    }
    $InstallRoot = Join-Path (Join-Path $localData 'Bitworks') 'FastLLM'
}

# match runs one pinned test and takes no tuning parameters: the model, context and engine setup are fixed, so a different value would make the line meaningless.
if ($Action -eq 'match') {
    $matchRejected = @(@('ModelId', 'Recipe', 'ContextSize', 'Profile', 'VulkanBarMitigation', 'HardwareFile', 'DryRun') | Where-Object { $PSBoundParameters.ContainsKey($_) })
    if ($matchRejected.Count -gt 0) { throw ('match takes no tuning parameters; remove -' + ($matchRejected -join ', -') + '. Usage: fast-llm.ps1 match [-InstallRoot <folder>] [-OutputPath <new file>] [-LoadTimeoutSeconds <n>]') }
}
if ($HardwareFile -and $Action -ne 'plan') {
    throw '-HardwareFile is a development fixture input and is permitted only with the non-executing plan action.'
}
if ($EngineOnly -and $Action -ne 'install') { throw '-EngineOnly is supported only by install.' }
if (($PSBoundParameters.ContainsKey('VulkanBarMitigation') -or $ThroughputCanary) -and ($Action -ne 'start' -or $DryRun)) {
    throw '-VulkanBarMitigation and -ThroughputCanary are supported only by a live start.'
}
# ValidateSet ignores case and keeps the typed value; every later comparison is case-sensitive, so normalise once here.
$DeviceBinding = $DeviceBinding.ToLowerInvariant()
if ($PSBoundParameters.ContainsKey('ComponentLicenses')) { $ComponentLicenses = ([string] $ComponentLicenses).ToLowerInvariant() }
if ($PSBoundParameters.ContainsKey('DeviceBinding') -and ($Action -ne 'start' -or $DryRun)) {
    throw '-DeviceBinding is supported only by a live start.'
}
if ($NoDownload -and ($Action -ne 'start' -or $DryRun)) { throw '-NoDownload is supported only by a live start.' }
# A usage check like the others here, so it is reported before the standard-user guard; only the start action itself (never switch) takes it.
if ($NoReadyRecords -and $Action -ne 'start') { throw '-NoReadyRecords is internal (used by match) and supported only by start.' }
if ($SwitchAllowed -and ($Action -ne 'start' -or $DryRun)) { throw '-SwitchAllowed is supported only by a live start.' }
if ($SwitchForce -and $Action -ne 'switch') { throw '-SwitchForce is supported only by switch.' }
if ($Action -eq 'switch' -and ([bool] $ModelId -eq [bool] $Recipe)) { throw 'switch needs exactly one of -ModelId <id> or -Recipe <id>.' }
if ($Yes -and $Action -notin @('update', 'models')) { throw '-Yes is supported only by update and models.' }
if ($PSBoundParameters.ContainsKey('Channel') -and $Action -notin @('update-check', 'update')) { throw '-Channel is supported only by update-check and update.' }
if ($Previous -and $Action -ne 'update') { throw '-Previous is supported only by update.' }
if ($Previous -and $Unattended) { throw 'update -Previous cannot run with -Unattended: going back to the previous version is always an explicit action; nothing was changed.' }
if ($Previous -and $Yes) { throw 'update -Previous cannot be combined with -Yes: the confirmation naming both versions is always asked; nothing was changed.' }
if ($Previous -and $PSBoundParameters.ContainsKey('Channel')) { throw 'update -Previous cannot be combined with -Channel; nothing was changed.' }
if ($List -and $Action -ne 'components') { throw '-List is supported only by components.' }
if ($PSBoundParameters.ContainsKey('Install') -and $Action -ne 'components') { throw '-Install is supported only by components.' }
if ($PSBoundParameters.ContainsKey('Remove') -and $Action -notin @('components', 'models')) { throw '-Remove is supported only by components and models.' }
if (($Installed -or $RemoveQuarantined) -and $Action -ne 'models') { throw '-Installed and -RemoveQuarantined are supported only by models.' }
if ($Action -eq 'models' -and @(@([bool] $Installed, $PSBoundParameters.ContainsKey('Remove'), [bool] $RemoveQuarantined, [bool] $Preload, [bool] $PreloadStatus) | Where-Object { $_ }).Count -gt 1) {
    throw 'models takes one of -Installed, -Remove <id>, -RemoveQuarantined, -Preload or -PreloadStatus.'
}
if ($Action -eq 'models' -and $PSBoundParameters.ContainsKey('Remove') -and [string]::IsNullOrWhiteSpace($Remove)) { throw 'models -Remove needs a model id.' }
if ($Yes -and $Action -eq 'models' -and -not ($PSBoundParameters.ContainsKey('Remove') -or $RemoveQuarantined)) { throw '-Yes is supported only with models -Remove or -RemoveQuarantined.' }
if (($Preload -or $PreloadStatus -or $Next -or $PSBoundParameters.ContainsKey('ApprovedModelsPath') -or $PSBoundParameters.ContainsKey('MinFreeGB') -or ($PSBoundParameters.ContainsKey('OutputPath') -and $Action -ne 'match')) -and $Action -ne 'models') {
    throw '-Preload, -PreloadStatus, -Next, -ApprovedModelsPath, -MinFreeGB and -OutputPath are only valid with the models action (-OutputPath also with match).'
}
if ($Preload -and $PreloadStatus) { throw '-Preload and -PreloadStatus cannot be combined.' }
if ($Preload -and [string]::IsNullOrWhiteSpace($ApprovedModelsPath)) { throw '-Preload requires -ApprovedModelsPath; no licence is accepted without an approved list.' }
if ($Next -and -not $Preload) { throw '-Next is supported only with models -Preload.' }
if (($PSBoundParameters.ContainsKey('ApprovedModelsPath') -or $PSBoundParameters.ContainsKey('MinFreeGB') -or ($PSBoundParameters.ContainsKey('OutputPath') -and $Action -ne 'match')) -and -not ($Preload -or $PreloadStatus)) {
    throw '-ApprovedModelsPath, -MinFreeGB and -OutputPath are supported only with models -Preload or -PreloadStatus.'
}
if ($PSBoundParameters.ContainsKey('OutputPath') -and [string]::IsNullOrWhiteSpace($OutputPath)) { throw '-OutputPath needs a file path.' }
if ($AcceptLicense -and $Action -notin @('components', 'install', 'settings') -and -not ($Action -eq 'models' -and $Preload)) { throw '-AcceptLicense is supported only by components -Install, install and settings.' }
if ($PSBoundParameters.ContainsKey('ComponentLicenses') -and $Action -ne 'settings') { throw '-ComponentLicenses is supported only by settings.' }
if ($Action -eq 'settings' -and $AcceptLicense -and -not ($PSBoundParameters.ContainsKey('ComponentLicenses') -and $ComponentLicenses -ceq 'accept-automatically')) {
    throw '-AcceptLicense with settings only goes with -ComponentLicenses accept-automatically; nothing was changed.'
}
if ($Action -eq 'settings' -and $PSBoundParameters.ContainsKey('ComponentLicenses') -and $ComponentLicenses -ceq 'accept-automatically' -and -not $AcceptLicense) {
    throw 'settings -ComponentLicenses accept-automatically needs -AcceptLicense: it shows the licenses first, and nothing was changed.'
}
if ($PSBoundParameters.ContainsKey('PlannedRecipe') -and $Action -ne 'start') { throw '-PlannedRecipe is supported only by start.' }
if ($PSBoundParameters.ContainsKey('PlannedRecipe') -and [string]::IsNullOrWhiteSpace($PlannedRecipe)) { throw '-PlannedRecipe needs a recipe id.' }
if ($PSBoundParameters.ContainsKey('PlannedRecipe') -and ($Recipe -or $ModelId)) { throw '-PlannedRecipe cannot be combined with -Recipe or -ModelId.' }
if ($UseFallback -and $Action -notin @('plan', 'install', 'start')) { throw '-UseFallback is supported only by plan, install and start.' }
if ($PSBoundParameters.ContainsKey('FallbackReason') -and -not $UseFallback) { throw '-FallbackReason is supported only with -UseFallback.' }
if ($UseFallback -and $Recipe) { throw '-UseFallback cannot be combined with -Recipe: an explicit recipe never falls back.' }
if ($AcceptExperimental -and $Action -notin @('plan', 'start', 'install')) { throw '-AcceptExperimental is supported only by plan, start and install.' }
if ($Detail -and ($Action -ne 'recipes' -or -not $AsJson)) { throw '-Detail is supported only by recipes with -AsJson.' }
if ($Action -eq 'components') {
    if (@(@([bool] $List, $PSBoundParameters.ContainsKey('Install'), $PSBoundParameters.ContainsKey('Remove')) | Where-Object { $_ }).Count -gt 1) {
        throw 'components takes one of -List, -Install <id> or -Remove <id>.'
    }
    if ($AcceptLicense -and -not $PSBoundParameters.ContainsKey('Install')) { throw '-AcceptLicense is supported only with components -Install.' }
    if (($PSBoundParameters.ContainsKey('Install') -and [string]::IsNullOrWhiteSpace($Install)) -or ($PSBoundParameters.ContainsKey('Remove') -and [string]::IsNullOrWhiteSpace($Remove))) {
        throw 'components -Install and -Remove need a component id.'
    }
}
if ($Action -eq 'update' -and $Unattended -and -not $Yes) { throw 'update -Unattended requires -Yes; nothing was changed.' }
if ($ProbeVulkanMemory -and $Action -ne 'doctor') { throw '-ProbeVulkanMemory is supported only by doctor.' }
if ($Compact -and $Action -ne 'doctor') { throw '-Compact is supported only by doctor.' }
if ($PSBoundParameters.ContainsKey('SupportBundle') -and ($Action -ne 'doctor' -or [string]::IsNullOrWhiteSpace($SupportBundle))) { throw '-SupportBundle <zip path> is supported only by doctor.' }
if ($ApiCheck -and ($Action -ne 'doctor' -or $PSBoundParameters.ContainsKey('SupportBundle'))) { throw '-ApiCheck is supported only by doctor and cannot be combined with -SupportBundle.' }
if ($ListOnly -and -not $PSBoundParameters.ContainsKey('SupportBundle')) { throw '-ListOnly is supported only with doctor -SupportBundle.' }
if ($Action -eq 'start' -and $AsJson -and -not $DryRun) {
    throw '-AsJson is supported with start only when -DryRun is also specified; a foreground server owns its console output.'
}
if ($Action -eq 'install' -and $DryRun) {
    throw 'install -DryRun is not supported because install is an acquisition action. Use plan for a non-mutating decision preview.'
}
if ($PSBoundParameters.ContainsKey('ExpectedModelProvenanceSha256')) {
    if ($ExpectedModelProvenanceSha256 -cnotmatch '^[0-9a-f]{64}$' -or $Action -ne 'install' -or
        -not $AcceptModelLicense -or -not $ModelId -or $EngineOnly -or $DryRun -or $HardwareFile) {
        throw '-ExpectedModelProvenanceSha256 requires install, an exact -ModelId, and explicit -AcceptModelLicense; it cannot be used for engine-only, fixture, or dry-run actions.'
    }
}

if ($env:OS -eq 'Windows_NT') {
    $offlineFixturePlan = $Action -eq 'plan' -and -not [string]::IsNullOrWhiteSpace($HardwareFile)
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    if (-not $offlineFixturePlan -and $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Any live operation in this alpha, including hardware planning, must run as a standard user. Do not elevate it or register it as a service.'
    }
}

$labAppLifetime = $null
try {
# Managed installations share a lifetime lease before importing application code.
# Ordinary reviewed source checkouts do not create installation state or a lease.
. (Join-Path (Join-Path $projectRoot 'src') 'FastLlm.LabApp.ps1')
$labAppLifetime = Enter-FastLlmLabAppLifetime -SourceRoot $projectRoot
Import-Module $modulePath -Force
. (Join-Path (Join-Path $projectRoot 'src') 'FastLlm.UiFlow.ps1')
. (Join-Path (Join-Path $projectRoot 'src') 'FastLlm.Trust.ps1')
. (Join-Path (Join-Path $projectRoot 'src') 'FastLlm.Update.ps1')
# Components is dot-sourced here and in the control window, never imported through FastLlm.psm1.
. (Join-Path (Join-Path $projectRoot 'src') 'FastLlm.Components.ps1')
# Serving settings (port) is dot-sourced here and in fast-llm-ui.ps1, never imported through FastLlm.psm1.
. (Join-Path (Join-Path $projectRoot 'src') 'FastLlm.ServingSettings.ps1')
# The start-at-sign-in switch (settings -StartAtSignIn only); no other action registers anything.
. (Join-Path (Join-Path $projectRoot 'src') 'FastLlm.SignInStart.ps1')
# The support bundle reads settings.json, so like the serving settings it is dot-sourced here and in fast-llm-ui.ps1, never through FastLlm.psm1.
. (Join-Path (Join-Path $projectRoot 'src') 'FastLlm.SupportBundle.ps1')
# Connection info and the API-format check are dot-sourced here and in fast-llm-ui.ps1, never through FastLlm.psm1.
. (Join-Path (Join-Path $projectRoot 'src') 'FastLlm.ConnectInfo.ps1')
# The window accessibility check for doctor runs in a child process; its helper lives with the Fluent support code.
. (Join-Path (Join-Path $projectRoot 'src') 'FastLlm.UiFluentSupport.ps1')
# switch asks the RUNNING supervisor to change its model. With no supervised server running (it stopped when idle, was stopped, failed or was
# never started) there is nothing to switch from: the request is then a normal start of the target, with model switching allowed.
function Get-FastLlmSwitchCliAction {
    param($Status)
    if ($null -ne $Status -and $Status.PSObject.Properties['active'] -and [bool] $Status.active) { return 'switch' }
    return 'start'
}
# The parameters are never assigned to. From here on the action that runs is $effectiveAction and the opt-in is $effectiveSwitchAllowed: the
# same as -Action and -SwitchAllowed, except that switch with no server running is the start action with switching allowed.
$effectiveAction = [string] $Action
$effectiveSwitchAllowed = [bool] $SwitchAllowed
if ($Action -eq 'switch') {
    if ((Get-FastLlmSwitchCliAction -Status (Get-FastLlmStatus -InstallRoot $InstallRoot)) -ceq 'start') {
        Write-Host 'No FastLLM server is running, so this is a normal start of the requested model, with model switching allowed.'
        $effectiveAction = 'start'
        $effectiveSwitchAllowed = $true
    }
}
$recipesPath = Join-Path (Join-Path $PSScriptRoot 'config') 'recipes.json'
$componentsFilePath = Join-Path (Join-Path $PSScriptRoot 'config') 'components.json'
$selectionOptions = @{
    ModelId = $ModelId; ContextSize = $ContextSize; AllowExperimentalModel = $AllowExperimentalModel
    RecipesPath = $recipesPath; GpuVariantsPath = (Join-Path (Join-Path $PSScriptRoot 'config') 'gpu-variants.json'); RecipeId = $Recipe
}

# Serving settings (port). Validated here, next to the other parameter checks, and resolved once: explicit parameter, then saved
# settings (unless -IgnoreUserSettings), then the default. The planner takes 0 for the catalog port, so the default plan call is unchanged.
if ($PSBoundParameters.ContainsKey('ServerPort') -and $effectiveAction -notin @('plan', 'install', 'start')) { throw '-ServerPort is supported only by plan, install and start.' }
if ($PSBoundParameters.ContainsKey('Port') -and $effectiveAction -ne 'settings') { throw '-Port is supported only by settings.' }
if ($PSBoundParameters.ContainsKey('KeyAction') -and $effectiveAction -ne 'settings') { throw '-ApiKey is supported only by settings.' }
# ValidateSet ignores case; the later comparisons are exact. The value is lower-cased into its own variable (the parameter itself is never assigned to).
$requestedKeyAction = $null
if ($PSBoundParameters.ContainsKey('KeyAction')) { $requestedKeyAction = $KeyAction.ToLowerInvariant() }
# The key is printed only by settings -ApiKey show on its own: never inside a JSON document, and never next to another change.
if ($PSBoundParameters.ContainsKey('KeyAction') -and $requestedKeyAction -ceq 'show' -and ($AsJson -or @($PSBoundParameters.Keys | Where-Object { $_ -cin @('Port', 'Thinking', 'ChatPage', 'IdleStopMinutes', 'KvContextProfile', 'KvSlots', 'ComponentLicenses', 'StartAtSignIn', 'Embeddings', 'EmbeddingPort') }).Count -gt 0)) {
    throw 'settings -ApiKey show prints the key and nothing else: it cannot be combined with -AsJson or with another setting.'
}
if ($PSBoundParameters.ContainsKey('Thinking') -and $effectiveAction -notin @('plan', 'install', 'start', 'settings')) { throw '-Thinking is supported only by plan, install, start and settings.' }
if ($PSBoundParameters.ContainsKey('ChatPage') -and $effectiveAction -notin @('plan', 'install', 'start', 'settings')) { throw '-ChatPage is supported only by plan, install, start and settings.' }
if ($PSBoundParameters.ContainsKey('IdleStopMinutes') -and $effectiveAction -notin @('plan', 'install', 'start', 'settings')) { throw '-IdleStopMinutes is supported only by plan, install, start and settings.' }
if ($PSBoundParameters.ContainsKey('StartAtSignIn') -and $effectiveAction -ne 'settings') { throw '-StartAtSignIn is supported only by settings.' }
# ValidateSet ignores case; the value is lower-cased into its own variable (the parameter itself is never assigned to).
$requestedStartAtSignIn = $null
if ($PSBoundParameters.ContainsKey('StartAtSignIn')) { $requestedStartAtSignIn = $StartAtSignIn.ToLowerInvariant() }
if ($PSBoundParameters.ContainsKey('IdleStopMinutes')) { $null = ConvertTo-FastLlmIdleStopMinutes -Value $IdleStopMinutes }
if ($PSBoundParameters.ContainsKey('KvContextProfile') -and $effectiveAction -notin @('plan', 'install', 'start', 'settings')) { throw '-KvContextProfile is supported only by plan, install, start and settings.' }
if ($PSBoundParameters.ContainsKey('KvSlots') -and $effectiveAction -notin @('plan', 'install', 'start', 'settings')) { throw '-KvSlots is supported only by plan, install, start and settings.' }
if ($PSBoundParameters.ContainsKey('KvSlots')) { $null = ConvertTo-FastLlmSlots -Value $KvSlots }
# The vision option: plan and start only, and never saved. ValidateSet ignores case; the value is lower-cased into its own variable.
if ($PSBoundParameters.ContainsKey('Vision') -and $effectiveAction -notin @('plan', 'start')) { throw '-Vision is supported only by plan and start.' }
$requestedVision = $null
if ($PSBoundParameters.ContainsKey('Vision')) { $requestedVision = $Vision.ToLowerInvariant() }
# The speculation option: plan and start only, and never saved. The value is lower-cased into its own variable.
if ($PSBoundParameters.ContainsKey('Speculation') -and $effectiveAction -notin @('plan', 'start')) { throw '-Speculation is supported only by plan and start.' }
$requestedSpeculation = $null
if ($PSBoundParameters.ContainsKey('Speculation')) { $requestedSpeculation = $Speculation.ToLowerInvariant() }
# The embedding sidecar: start and settings only. The value is lower-cased into its own variable (the parameters are never assigned to).
if (($PSBoundParameters.ContainsKey('Embeddings') -or $PSBoundParameters.ContainsKey('EmbeddingPort')) -and $effectiveAction -notin @('start', 'settings')) { throw '-Embeddings and -EmbeddingPort are supported only by start and settings.' }
$requestedEmbeddings = $null
if ($PSBoundParameters.ContainsKey('Embeddings')) { $requestedEmbeddings = $Embeddings.ToLowerInvariant() }
if ($PSBoundParameters.ContainsKey('EmbeddingPort')) { $null = ConvertTo-FastLlmEmbeddingPort -Value $EmbeddingPort }
# ValidateSet ignores case; the settings converter is exact, so the typed value is lower-cased once after binding.
if ($PSBoundParameters.ContainsKey('Thinking')) { $Thinking = $Thinking.ToLowerInvariant() }
if ($PSBoundParameters.ContainsKey('ChatPage')) { $ChatPage = $ChatPage.ToLowerInvariant() }
# -KvContextProfile is lower-cased into its own variable (the parameter itself is never assigned to).
$requestedContextProfile = $null
if ($PSBoundParameters.ContainsKey('KvContextProfile')) { $requestedContextProfile = $KvContextProfile.ToLowerInvariant() }
if ($IgnoreUserSettings -and $effectiveAction -notin @('plan', 'install', 'start')) { throw '-IgnoreUserSettings is supported only by plan, install and start.' }
if ($PSBoundParameters.ContainsKey('ServerPort')) { $null = ConvertTo-FastLlmServerPort -Value $ServerPort }
if ($PSBoundParameters.ContainsKey('Port')) { $null = ConvertTo-FastLlmServerPort -Value $Port }
if ($effectiveAction -in @('plan', 'install', 'start', 'doctor')) {
    $servingBound = @{}
    if ($PSBoundParameters.ContainsKey('ServerPort')) { $servingBound.ServerPort = $ServerPort }
    if ($PSBoundParameters.ContainsKey('Thinking')) { $servingBound.Thinking = $Thinking }
    if ($PSBoundParameters.ContainsKey('ChatPage')) { $servingBound.ChatPage = $ChatPage }
    if ($PSBoundParameters.ContainsKey('IdleStopMinutes')) { $servingBound.IdleStopMinutes = $IdleStopMinutes }
    if ($PSBoundParameters.ContainsKey('KvContextProfile')) { $servingBound.KvContextProfile = $requestedContextProfile }
    if ($PSBoundParameters.ContainsKey('KvSlots')) { $servingBound.KvSlots = $KvSlots }
    if ($PSBoundParameters.ContainsKey('Embeddings')) { $servingBound.Embeddings = $requestedEmbeddings }
    if ($PSBoundParameters.ContainsKey('EmbeddingPort')) { $servingBound.EmbeddingPort = $EmbeddingPort }
    $servingOptions = Resolve-FastLlmServingOptions -InstallRoot $InstallRoot -Bound $servingBound -IgnoreUserSettings:$IgnoreUserSettings
    # A live start says so when the settings file could not be read; plan, dry runs and JSON output stay clean.
    if ($effectiveAction -eq 'start' -and -not $DryRun -and -not $AsJson -and -not $IgnoreUserSettings) {
        $servingWarning = Get-FastLlmServingSettingsWarning -InstallRoot $InstallRoot
        if ($null -ne $servingWarning) { Write-Warning $servingWarning }
    }
    if ($servingOptions.serverPort -ne 8080) { $selectionOptions.ServerPort = [int] $servingOptions.serverPort }
    if ($servingOptions.thinking -ceq 'off') { $selectionOptions.Thinking = 'off' }
    if ($servingOptions.chatPage -ceq 'on') { $selectionOptions.ChatPage = 'on' }
    # Context profile and slots reach the planner only when one is not its default, so the default plan call keeps the exact parameter set it
    # always had and never opens the serving profiles file. With no measured row for the model and engine the planner refuses the option.
    # The background starts (window, sign-in) build the same options from the same function.
    $servingPlanOptions = Get-FastLlmServingPlanOptions -Options $servingOptions -ConfigRoot $(if ($PSScriptRoot) { Join-Path $PSScriptRoot 'config' } else { '' })
    foreach ($servingPlanKey in @($servingPlanOptions.Keys)) { $selectionOptions[$servingPlanKey] = $servingPlanOptions[$servingPlanKey] }
    # Vision reaches the planner only when it is on (so the default plan call keeps the exact parameter set it always had), with the profile rows
    # file its add-on rows are read from. The saved settings have no vision key: -IgnoreUserSettings and the background starts are unaffected.
    # (Guarded by the bound parameter like the options above, so a harness that runs only this block never reads a variable it did not set.)
    if ($PSBoundParameters.ContainsKey('Vision') -and $requestedVision -ceq 'on') {
        $selectionOptions.Vision = 'on'
        if (-not $selectionOptions.ContainsKey('KvProfilesPath')) { $selectionOptions.KvProfilesPath = Join-Path (Join-Path $PSScriptRoot 'config') 'serving-profiles.json' }
    }
    # Speculation reaches the planner only when it is on, with the profile rows file its add-on rows are read from (nothing saved, so -IgnoreUserSettings
    # and the background starts are unaffected).
    if ($PSBoundParameters.ContainsKey('Speculation') -and $requestedSpeculation -cne 'off') {
        $selectionOptions.Speculation = $requestedSpeculation
        if (-not $selectionOptions.ContainsKey('KvProfilesPath')) { $selectionOptions.KvProfilesPath = Join-Path (Join-Path $PSScriptRoot 'config') 'serving-profiles.json' }
    }
    # The idle stop never reaches the planner: it changes no server argument. It is handed to the start only.
    $effectiveIdleStopMinutes = [int] $servingOptions.idleStopMinutes
    # The API key never reaches the planner either, and no plan or dry run mentions it. A live start gets the flag from the saved setting
    # only (there is no start parameter, and -IgnoreUserSettings gives off). 'undetermined' is refused inside the start, before anything runs.
    $effectiveApiKey = 'off'
    if ([string] $servingOptions.apiKey -ceq 'on') { $effectiveApiKey = 'on' }
    if ([bool] $servingOptions.apiKeyUndetermined) { $effectiveApiKey = 'undetermined' }
    # The embedding sidecar never reaches the planner either: a plan, a dry run and the text server's arguments are the same with or without
    # it. Only a live start is handed the option, and only when it is on.
    $effectiveEmbeddings = [string] $servingOptions.embeddings
    $effectiveEmbeddingPort = [int] $servingOptions.embeddingPort
}

# A fixture plan (-HardwareFile) never runs an engine: the planner refuses a recipe whose engine would have to be probed (the HIP engine).
if ($HardwareFile) { $selectionOptions.NoEngineExecution = $true }

# -Started: only the live start passes it; plan, install and start -DryRun start nothing, so they say what will be used.
function Write-FastLlmPlan {
    param($Plan, [switch] $Started)
    $fallbackVerb = 'FastLLM will use the Vulkan setup instead.'
    if ($Started) { $fallbackVerb = 'Started the Vulkan setup instead.' }

    if ($AsJson) {
        $Plan | ConvertTo-Json -Depth 12
        return
    }

    Write-Host "Hardware:  $((@($Plan.selectedAdapters | ForEach-Object { $_.name })) -join ' + ')"
    Write-Host "Backend:   $($Plan.backend) / llama.cpp $($Plan.engineVersion)"
    Write-Host "Profile:   $($Plan.profile)"
    Write-Host "Setup:     $($Plan.recipe.label)"
    if ($Plan.recipe.evidenceUrl) { Write-Host "Results:   $($Plan.recipe.evidenceUrl)" }
    Write-Host "Model:     $($Plan.model.id) ($($Plan.model.quantization))"
    Write-Host "Serving:   $($Plan.model.servingMode)"
    if ($Plan.PSObject.Properties['servingProfile'] -and $Plan.servingProfile) {
        # One request gets the per-slot context; the total is shown as the total, never as each request's context.
        Write-Host "Context:   $($Plan.servingProfile.contextPerSlot) tokens per request ($($Plan.servingProfile.slots) at once, $($Plan.model.contextSize) in total; context profile $($Plan.servingProfile.id))"
    }
    else { Write-Host "Context:   $($Plan.model.contextSize) tokens" }
    if ($Plan.PSObject.Properties['vision'] -and $Plan.vision) {
        Write-Host "Vision:    on (projector $($Plan.vision.componentId), $($Plan.vision.extraFreeVramMiB) MiB more free memory, $($Plan.vision.requiredFreeVramMiB) MiB in total). A start with vision is refused in this release ($($Plan.vision.startRefusal)): FastLLM cannot verify yet where the projector is loaded. Nothing would start."
    }
    if ($Plan.PSObject.Properties['speculation'] -and $Plan.speculation) {
        $speculationNote = 'a start is not refused for the speculation option itself'
        if ([string] $Plan.speculation.mode -ceq 'mtp') { $speculationNote = "a start with a draft file is refused in this release ($($Plan.speculation.startRefusal)): FastLLM cannot verify yet where the draft model is loaded. Nothing would start" }
        Write-Host "Speculation: $($Plan.speculation.mode) ($($Plan.speculation.specType); $($Plan.speculation.extraFreeVramMiB) MiB more free memory, $($Plan.speculation.requiredFreeVramMiB) MiB in total). $speculationNote."
    }
    Write-Host "GPU plan:  $(@($Plan.selectedAdapters).Count) device(s); split mode $($Plan.splitMode)"
    Write-Host 'Placement: requested all GPU layers; startup must pass API and reported-layer checks (physical residency remains unqualified)'
    Write-Host "Endpoint:  $($Plan.endpoint)"
    if ($Plan.PSObject.Properties['setup'] -and $Plan.setup -and $Plan.setup.PSObject.Properties['pendingComponents'] -and @($Plan.setup.pendingComponents).Count -gt 0) {
        Write-Host 'Needs:     engine components that are not installed:'
        foreach ($needed in @($Plan.setup.pendingComponents)) {
            $neededState = ''
            if ([bool] $needed.unverified) { $neededState = ' (installed, but failed its file check)' }
            Write-Host ("  - {0} {1}, {2} MB, from {3}{4}" -f $needed.name, $needed.version, (([double] $needed.downloadBytes / 1e6).ToString('F1', [System.Globalization.CultureInfo]::InvariantCulture)), (@($needed.sourceHosts) -join ', '), $neededState)
            foreach ($neededLink in @($needed.licenseLinks)) { Write-Host ("      license: {0} <{1}>" -f $neededLink.title, $neededLink.url) }
        }
    }
    if ($Plan.PSObject.Properties['fallback'] -and $Plan.fallback) {
        $fallbackTarget = 'a Vulkan setup'
        if ($Plan.fallback.toRecipe) { $fallbackTarget = [string] $Plan.fallback.toRecipe }
        if ([bool] $Plan.fallback.applied) {
            Write-Host "Fallback:  using $fallbackTarget instead of $($Plan.fallback.fromRecipe) ($($Plan.fallback.reason))"
            if ([string] $Plan.fallback.reason -ceq 'components-pending') { Write-Host "FastLLM's best setup for your card uses the AMD HIP runtime, which isn't installed. $fallbackVerb" }
            elseif ([string] $Plan.fallback.reason -ceq 'components-unverified') { Write-Host "FastLLM's best setup for your card uses the AMD HIP runtime, which is installed but failed its file check. $fallbackVerb" }
            elseif ([string] $Plan.fallback.reason -ceq 'components-declined') { Write-Host "Using the Vulkan setup: the AMD license wasn't accepted." }
            elseif ([string] $Plan.fallback.reason -ceq 'components-install-failed') { Write-Host 'Using the Vulkan setup: the engine components could not be installed. Start again to retry.' }
            else { Write-Host "FastLLM's best setup for your card could not run here ($($Plan.fallback.reason)). $fallbackVerb" }
        }
        else { Write-Host "Fallback:  if the components are not installed, $fallbackTarget is used ($($Plan.fallback.reason))" }
    }
    if (@($Plan.warnings).Count -gt 0) {
        Write-Host 'Warnings:'
        foreach ($warning in @($Plan.warnings)) {
            Write-Host "  - $warning"
        }
    }
}

# -UseFallback: the Vulkan setup that stands in for the automatically chosen HIP setup. The reason is stamped (components-declined, or the one given
# with -FallbackReason) only when the plan was waiting on components; a plan whose own reason is another one (components-unverified, a typed failure)
# keeps it. A plan that is not a HIP setup (and has no fallback to apply) stays as it is.
function Get-FastLlmDeclinedFallbackPlan {
    param($Plan, $Hardware, [string] $Reason = 'components-declined')
    $fromRecipeId = ''
    $stampedReason = $Reason
    if ($Plan.PSObject.Properties['fallback'] -and $Plan.fallback) {
        $fromRecipeId = [string] $Plan.fallback.fromRecipe
        if ([string] $Plan.fallback.reason -cne 'components-pending' -and -not [string]::IsNullOrWhiteSpace([string] $Plan.fallback.reason)) { $stampedReason = [string] $Plan.fallback.reason }
    }
    elseif ($Plan.PSObject.Properties['backend'] -and ([string] $Plan.backend) -ieq 'hip' -and $Plan.PSObject.Properties['recipe'] -and $Plan.recipe -and $Plan.recipe.PSObject.Properties['id']) { $fromRecipeId = [string] $Plan.recipe.id }
    if (-not $fromRecipeId) { return $Plan }
    return Get-FastLlmPlan -Hardware $Hardware -CatalogPath $catalogPath -Profile $Profile -InstallRoot $InstallRoot @selectionOptions -FallbackFromRecipe $fromRecipeId -FallbackReason $stampedReason
}

# An interactive prompt only when a person can answer: not with -Unattended, -NonInteractive, redirected input or no user session.
function Test-FastLlmCliInteractive {
    if ($Unattended) { return $false }
    if (-not [Environment]::UserInteractive) { return $false }
    try { if ([Console]::IsInputRedirected) { return $false } } catch { return $false }
    foreach ($commandLineArgument in @([Environment]::GetCommandLineArgs())) { if ([string] $commandLineArgument -like '-NonI*') { return $false } }
    return $true
}

$operationLock = $null
# components -Install/-Remove take the same lock for mutual exclusion only: it is a separate variable so the failure writer below never records a component
# command in status.json.
$componentsLock = $null
try {
    # An experimental recipe is refused before anything is planned, locked or downloaded.
    if ($Recipe -and $effectiveAction -in @('plan', 'start', 'install', 'doctor')) {
        $gateComponents = @()
        if (Test-Path -LiteralPath $componentsFilePath -PathType Leaf) { $gateComponents = @(Get-FastLlmComponents -ComponentsPath $componentsFilePath) }
        Assert-FastLlmExperimentalRecipeAllowed -InstallRoot $InstallRoot -RecipeId $Recipe -Recipes @(Read-FastLlmRecipes -Path $recipesPath) -Components $gateComponents -AcceptExperimental:$AcceptExperimental
    }
    if ($effectiveAction -in @('install', 'start') -and -not $DryRun) {
        if ($env:OS -ne 'Windows_NT') { throw 'Live execution is Windows-only. Use plan -HardwareFile for offline testing.' }
        $operationLock = Enter-FastLlmOperation -InstallRoot $InstallRoot
        Write-FastLlmState -InstallRoot $InstallRoot -State ([ordered]@{ schemaVersion=1; runId=[Guid]::NewGuid().ToString('N'); phase='preparing'; action=$effectiveAction })
    }
    # components -Install and -Remove change what a start or an install relies on, so they take the same operation lock (and write no status).
    if ($Action -eq 'components' -and ($PSBoundParameters.ContainsKey('Install') -or $PSBoundParameters.ContainsKey('Remove'))) {
        $componentsLock = Enter-FastLlmOperation -InstallRoot $InstallRoot
    }
    # -OutputPath: fail fast on an unusable directory and remove any earlier file, so a failed run never leaves a stale report.
    if (($Preload -or $PreloadStatus) -and $OutputPath) { Initialize-FastLlmPreloadOutputPath -Path $OutputPath }
    # models -Preload takes the same operation lock as components -Install: a download must not overlap an install, start or component change.
    if ($Action -eq 'models' -and $Preload -and -not $DryRun) {
        if ($env:OS -ne 'Windows_NT') { throw 'Live execution is Windows-only. Use models -Preload -DryRun for offline testing.' }
        $componentsLock = Enter-FastLlmOperation -InstallRoot $InstallRoot
    }
    switch ($effectiveAction) {
        'models' {
            $preloadTiersPath = Join-Path (Join-Path $PSScriptRoot 'config') 'preload-tiers.json'
            $preloadGpuVariantsPath = Join-Path (Join-Path $PSScriptRoot 'config') 'gpu-variants.json'
            if ($Preload) {
                $preloadArguments = @{
                    CatalogPath = $catalogPath; RecipesPath = $recipesPath; GpuVariantsPath = $preloadGpuVariantsPath; TiersPath = $preloadTiersPath
                    InstallRoot = $InstallRoot; ApprovedModelsPath = $ApprovedModelsPath; ComponentsPath = $componentsFilePath; MinFreeGB = $MinFreeGB
                }
                $preloadRun = Invoke-FastLlmPreloadRun -InstallArguments ($preloadArguments + @{ AcceptModelLicense = $AcceptModelLicense; AcceptLicense = $AcceptLicense; Unattended = $Unattended; Next = $Next; DryRun = $DryRun }) -OutputPath $OutputPath
                if ($AsJson) { ConvertTo-FastLlmPreloadJson -InputObject $preloadRun }
                else {
                    foreach ($preloadRow in @($preloadRun.rows)) { Write-Host ('{0} {1} {2}' -f $preloadRow.kind, $preloadRow.id, $preloadRow.action) }
                    if ($preloadRun.PSObject.Properties['error']) { Write-Host ('preload failed: ' + $preloadRun.error) }
                }
                exit ([int] $preloadRun.exitCode)
            }
            if ($PreloadStatus) {
                $statusArguments = @{
                    CatalogPath = $catalogPath; RecipesPath = $recipesPath; GpuVariantsPath = $preloadGpuVariantsPath; TiersPath = $preloadTiersPath
                    InstallRoot = $InstallRoot; ComponentsPath = $componentsFilePath; MinFreeGB = $MinFreeGB; AppRoot = $projectRoot
                }
                if ($ApprovedModelsPath) { $statusArguments.ApprovedModelsPath = $ApprovedModelsPath }
                $preloadState = Get-FastLlmPreloadStatus @statusArguments
                $statusJson = ConvertTo-FastLlmPreloadJson -InputObject $preloadState
                if ($OutputPath) { Write-FastLlmPreloadOutputFile -Path $OutputPath -Json $statusJson }
                if ($AsJson) { $statusJson }
                else {
                    foreach ($statusModel in @($preloadState.models)) { Write-Host ('{0} {1}' -f $statusModel.modelId, $statusModel.reason) }
                    foreach ($statusComponent in @($preloadState.components)) { Write-Host ('component {0} present={1} verified={2}' -f $statusComponent.id, $statusComponent.present, $statusComponent.verified) }
                }
                exit 0
            }
            if ($Installed) {
                $installedRows = @(Get-FastLlmInstalledModels -InstallRoot $InstallRoot -CatalogPath $catalogPath)
                if ($AsJson) { ConvertTo-Json -InputObject @($installedRows) -Depth 6; break }
                if ($installedRows.Count -eq 0) { Write-Host 'No models are downloaded.' }
                else {
                    Write-Host ('{0,-28} {1,8}  {2,-7}  {3}' -f 'Model', 'Size', 'In use', 'File check')
                    foreach ($installedRow in $installedRows) {
                        $inUseText = if ($installedRow.inUse) { 'yes (' + $installedRow.inUseReason + ')' } else { 'no' }
                        $checkText = if ($installedRow.sizeMatches -and $installedRow.consent) { 'ok' } elseif (-not $installedRow.sizeMatches) { 'size differs' } else { 'no consent record' }
                        if ($installedRow.supersededBy) { $checkText = $checkText + ' (superseded by ' + $installedRow.supersededBy + ')' }
                        Write-Host ('{0,-28} {1,5} GB  {2,-7}  {3}' -f $installedRow.id, (Format-FastLlmModelStoreGigabytes -Bytes $installedRow.sizeBytes), $inUseText, $checkText)
                    }
                }
                $leftoverRows = @(Get-FastLlmModelLeftovers -InstallRoot $InstallRoot)
                if ($leftoverRows.Count -gt 0) {
                    Write-Host 'Leftover partial downloads (remove them with: models -RemoveQuarantined -Yes):'
                    foreach ($leftoverRow in $leftoverRows) { Write-Host ('  {0}  {1} GB{2}' -f $leftoverRow.name, (Format-FastLlmModelStoreGigabytes -Bytes $leftoverRow.sizeBytes), $(if ($leftoverRow.locked) { '  (being downloaded)' } else { '' })) }
                }
                $freeBytes = Get-FastLlmModelStoreFreeBytes -InstallRoot $InstallRoot
                if ($null -ne $freeBytes) { Write-Host ('Free disk space: {0} GB' -f (Format-FastLlmModelStoreGigabytes -Bytes $freeBytes)) }
                break
            }
            if ($PSBoundParameters.ContainsKey('Remove')) {
                $removeCatalog = Get-FastLlmCatalog -CatalogPath $catalogPath
                $removeModel = @($removeCatalog.models | Where-Object { [string] $_.id -ceq $Remove })[0]
                if ($null -eq $removeModel) { throw (New-FastLlmTypedFailure -Code 'not-in-catalog' -Message "There is no model '$Remove' in the catalog. Nothing was removed.") }
                $removeRow = @(Get-FastLlmInstalledModels -InstallRoot $InstallRoot -CatalogPath $catalogPath | Where-Object { $_.id -ceq $Remove })[0]
                if ($null -eq $removeRow) { throw (New-FastLlmTypedFailure -Code 'not-installed' -Message "The model file for '$Remove' is not on this PC. Nothing was removed.") }
                # The lock is taken before the question: a busy or serving install is refused without asking, and nothing is removed.
                try { $componentsLock = Enter-FastLlmOperation -InstallRoot $InstallRoot }
                catch { throw (New-FastLlmTypedFailure -Code 'operation-in-progress' -Message 'FastLLM is busy or serving for this installation; stop it first. Nothing was removed.') }
                $confirmationText = Get-FastLlmModelRemovalConfirmationText -DisplayName (Get-FastLlmModelDisplayName -Model $removeModel) -SizeBytes ([int64] $removeRow.sizeBytes)
                Write-Host $confirmationText
                if (-not $Yes) {
                    if (-not (Test-FastLlmCliInteractive)) {
                        throw (New-FastLlmTypedFailure -Code 'confirmation-required' -Message 'Nothing was removed. Run the command again with -Yes to confirm.')
                    }
                    $answer = Read-Host 'Remove it? [y/N]'
                    if ($answer -cnotmatch '^(?i:y|yes)$') { Write-Host 'Nothing was removed.'; break }
                }
                $removal = Remove-FastLlmInstalledModel -InstallRoot $InstallRoot -CatalogPath $catalogPath -ModelId $Remove -OperationLockHeld
                if ($AsJson) { $removal | ConvertTo-Json -Depth 4 }
                if (-not $removal.removed) { throw (New-FastLlmTypedFailure -Code ([string] $removal.reason) -Message "Nothing was removed ($($removal.reason)).") }
                if (-not $AsJson) { Write-Host "Removed '$Remove'." }
                break
            }
            if ($RemoveQuarantined) {
                $leftoverRows = @(Get-FastLlmModelLeftovers -InstallRoot $InstallRoot)
                if ($leftoverRows.Count -eq 0) { Write-Host 'There are no leftover partial downloads.'; break }
                # The lock is taken before the question: a busy or serving install is refused without asking.
                try { $componentsLock = Enter-FastLlmOperation -InstallRoot $InstallRoot }
                catch { throw (New-FastLlmTypedFailure -Code 'operation-in-progress' -Message 'FastLLM is busy or serving for this installation; stop it first. Nothing was removed.') }
                Write-Host 'Leftover partial downloads:'
                foreach ($leftoverRow in $leftoverRows) { Write-Host ('  {0}  {1} GB{2}' -f $leftoverRow.name, (Format-FastLlmModelStoreGigabytes -Bytes $leftoverRow.sizeBytes), $(if ($leftoverRow.locked) { '  (being downloaded, kept)' } else { '' })) }
                if (-not $Yes) { throw (New-FastLlmTypedFailure -Code 'confirmation-required' -Message 'Nothing was removed. Run the command again with -Yes to delete the files listed above.') }
                $leftoverResults = @(Remove-FastLlmModelLeftovers -InstallRoot $InstallRoot -Names @($leftoverRows | Where-Object { -not $_.locked } | ForEach-Object { [string] $_.name }) -OperationLockHeld)
                if ($AsJson) { ConvertTo-Json -InputObject @($leftoverResults) -Depth 4 }
                else { foreach ($leftoverResult in $leftoverResults) { Write-Host ('{0}: {1}' -f $leftoverResult.name, $(if ($leftoverResult.removed) { 'removed' } else { 'kept (' + $leftoverResult.reason + ')' })) } }
                if (@($leftoverResults | Where-Object { -not $_.removed }).Count -gt 0) { exit 1 }
                break
            }
            $catalog = Get-FastLlmCatalog -CatalogPath $catalogPath
            if ($AsJson) { ConvertTo-Json -InputObject @($catalog.models) -Depth 12 }
            else { $catalog.models | Select-Object id, quantization, contextSize, requiredFreeVramMiB, servingMode | Format-Table -AutoSize }
        }
        'recipes' {
            # Experimental recipes are listed only when the experimental switch is on; each is marked with its label.
            $recipeList = @(Select-FastLlmVisibleRecipes -Recipes @(Read-FastLlmRecipes -Path $recipesPath) -ExperimentalComponents ([string] (Get-FastLlmComponentSettings -InstallRoot $InstallRoot).experimentalComponents))
            if ($AsJson -and $Detail) {
                $detailCatalog = Get-FastLlmCatalog -CatalogPath $catalogPath
                $detailComponents = @(Get-FastLlmComponents -ComponentsPath $componentsFilePath)
                $detailInventory = @(Get-FastLlmComponentInventory -ComponentsPath $componentsFilePath -InstallRoot $InstallRoot)
                ConvertTo-Json -InputObject @(Get-FastLlmRecipeChooserRows -Recipes $recipeList -Components $detailComponents -Inventory $detailInventory -Catalog $detailCatalog -InstallRoot $InstallRoot) -Depth 8
            }
            elseif ($AsJson) { ConvertTo-Json -InputObject $recipeList -Depth 12 }
            elseif ($recipeList.Count -eq 0) { Write-Host 'This release has no published recipes.' }
            else {
                foreach ($listed in $recipeList) {
                    Write-Host ("{0} - {1} - {2} x{3} - {4}, {5} tokens" -f $listed.id, (Get-FastLlmRecipeLabel ([string] $listed.origin)), $listed.gpu.variant, $listed.gpu.count, $listed.components.model, $listed.runtime.contextSize)
                }
            }
        }
        'components' {
            if ($PSBoundParameters.ContainsKey('Install')) {
                # The standing componentLicenses setting counts as the license acceptance when it covers every license of the chain; -AcceptLicense still wins.
                $settingAcceptedAt = ''
                $settingAcceptedLicenses = @()
                if (-not $AcceptLicense) { $settingAcceptedLicenses = @((Get-FastLlmComponentLicenseSettings -InstallRoot $InstallRoot).accepted) }
                if (-not $AcceptLicense) { $settingAcceptedAt = [string] (Get-FastLlmStandingAcceptance -InstallRoot $InstallRoot -ComponentsPath $componentsFilePath -ComponentId $Install) }
                $installResult = Install-FastLlmComponent -ComponentsPath $componentsFilePath -ComponentId $Install -InstallRoot $InstallRoot -AcceptLicense:$AcceptLicense -SettingAcceptedAt $settingAcceptedAt -SettingAcceptedLicenses @($settingAcceptedLicenses) -Unattended:$Unattended -PassThru
                $installedRoot = [string] $installResult.root
                if ($AsJson) { [pscustomobject]@{ id = $Install; installed = $true; path = $installedRoot; installedComponents = @($installResult.installed) } | ConvertTo-Json -Depth 5 }
                elseif (@($installResult.installed).Count -eq 0) { Write-Host "Component '$Install' is already installed and verified: $installedRoot" }
                else { foreach ($newlyInstalled in @($installResult.installed)) { Write-Host "Installed and verified component '$($newlyInstalled.id)': $($newlyInstalled.path)" } }
            }
            elseif ($PSBoundParameters.ContainsKey('Remove')) {
                Remove-FastLlmComponent -ComponentsPath $componentsFilePath -ComponentId $Remove -InstallRoot $InstallRoot -OperationLockHeld:([bool] (Get-Variable -Name componentsLock -ValueOnly -ErrorAction SilentlyContinue)) | Out-Null
                if ($AsJson) { [pscustomobject]@{ id = $Remove; removed = $true } | ConvertTo-Json -Depth 4 }
                else { Write-Host "Removed component '$Remove'." }
            }
            else {
                $componentInventory = @(Get-FastLlmComponentInventory -ComponentsPath $componentsFilePath -InstallRoot $InstallRoot)
                if ($AsJson) { ConvertTo-Json -InputObject @($componentInventory) -Depth 6 }
                elseif ($componentInventory.Count -eq 0) { Write-Host 'This release lists no components.' }
                else { foreach ($componentLine in @(Format-FastLlmComponentList -Inventory $componentInventory)) { Write-Host $componentLine } }
            }
        }
        'settings' {
            # No operation lock: this only reads and writes settings.json.
            if ($PSBoundParameters.ContainsKey('ComponentLicenses')) {
                if ($ComponentLicenses -ceq 'accept-automatically') {
                    $licenseComponents = @(Get-FastLlmComponents -ComponentsPath $componentsFilePath)
                    foreach ($disclosureLine in @(Format-FastLlmLicenseDisclosure -Components $licenseComponents)) { Write-Host $disclosureLine }
                    Set-FastLlmComponentLicenseSettings -InstallRoot $InstallRoot -Mode 'accept-automatically' -Accepted @(Get-FastLlmAcceptableLicenseIdentities -Components $licenseComponents) -AcceptedAt ((Get-Date).ToUniversalTime().ToString('o'))
                }
                else { Set-FastLlmComponentLicenseSettings -InstallRoot $InstallRoot -Mode 'ask' }
            }
            if ($PSBoundParameters.ContainsKey('Port')) { Set-FastLlmServingSettings -InstallRoot $InstallRoot -ServerPort $Port }
            if ($PSBoundParameters.ContainsKey('Thinking')) { Set-FastLlmServingSettings -InstallRoot $InstallRoot -Thinking $Thinking }
            if ($PSBoundParameters.ContainsKey('ChatPage')) { Set-FastLlmServingSettings -InstallRoot $InstallRoot -ChatPage $ChatPage }
            if ($PSBoundParameters.ContainsKey('IdleStopMinutes')) { Set-FastLlmServingSettings -InstallRoot $InstallRoot -IdleStopMinutes $IdleStopMinutes }
            if ($PSBoundParameters.ContainsKey('KvContextProfile')) { Set-FastLlmServingSettings -InstallRoot $InstallRoot -KvContextProfile $requestedContextProfile }
            if ($PSBoundParameters.ContainsKey('KvSlots')) { Set-FastLlmServingSettings -InstallRoot $InstallRoot -KvSlots $KvSlots }
            if ($PSBoundParameters.ContainsKey('Embeddings')) { Set-FastLlmServingSettings -InstallRoot $InstallRoot -Embeddings $requestedEmbeddings }
            if ($PSBoundParameters.ContainsKey('EmbeddingPort')) { Set-FastLlmServingSettings -InstallRoot $InstallRoot -EmbeddingPort $EmbeddingPort }
            $apiKeyLines = @()
            if ($PSBoundParameters.ContainsKey('KeyAction')) {
                $apiKeyChange = Invoke-FastLlmApiKeySetting -InstallRoot $InstallRoot -Action $requestedKeyAction
                if ($requestedKeyAction -ceq 'show') {
                    # The one place the command line prints the key: on this explicit request, as the only output, and nowhere else.
                    # It is written straight to the console's standard output. A cmdlet (Write-Output, Write-Host) would be handed the
                    # key as input, and PowerShell module logging records a cmdlet's input.
                    [Console]::Out.WriteLine([string] $apiKeyChange.key)
                    break
                }
                $apiKeyLines = @($apiKeyChange.lines)
            }
            $signInEnabled = $null
            if ($PSBoundParameters.ContainsKey('StartAtSignIn')) { $signInEnabled = ($requestedStartAtSignIn -ceq 'on') }
            $signInView = Invoke-FastLlmSignInSettingsAction -AppRoot $projectRoot -InstallRoot $InstallRoot -Enabled $signInEnabled
            $licenseState = Get-FastLlmComponentLicenseSettings -InstallRoot $InstallRoot
            $servingState = Get-FastLlmServingSettings -InstallRoot $InstallRoot
            # The key's public id (never the key), when a key is stored and this user can read it.
            $apiKeyStoreState = Get-FastLlmApiKeyStoreState -InstallRoot $InstallRoot
            $apiKeySettingText = [string] $servingState.apiKey
            if ([bool] $servingState.apiKeyUndetermined) { $apiKeySettingText = 'unreadable' }
            if ($AsJson) {
                $settingsDocument = [ordered]@{ componentLicenses = $licenseState; serverPort = $servingState.serverPort; thinking = $servingState.thinking; chatPage = $servingState.chatPage; idleStopMinutes = $servingState.idleStopMinutes; contextProfile = $servingState.contextProfile; slots = $servingState.slots; apiKey = $apiKeySettingText }
                if ($apiKeyStoreState.available) { $settingsDocument.apiKeyId = [string] $apiKeyStoreState.apiKeyId }
                $signInFields = Get-FastLlmSignInCliFields -View $signInView
                foreach ($signInKey in @($signInFields.Keys)) { $settingsDocument[$signInKey] = $signInFields[$signInKey] }
                $settingsDocument.embeddings = [string] $servingState.embeddings
                $settingsDocument.embeddingPort = [int] $servingState.embeddingPort
                $settingsDocument | ConvertTo-Json -Depth 6
            }
            else {
                foreach ($apiKeyLine in $apiKeyLines) { Write-Host $apiKeyLine }
                if ([string] $licenseState.mode -ceq 'accept-automatically') {
                    Write-Host "componentLicenses: accept-automatically (turned on $($licenseState.acceptedAt); $(@($licenseState.accepted).Count) license(s) accepted)"
                }
                else { Write-Host 'componentLicenses: ask' }
                Write-Host "serverPort: $($servingState.serverPort)"
                Write-Host "thinking: $($servingState.thinking)"
                Write-Host "chatPage: $($servingState.chatPage)"
                Write-Host "idleStopMinutes: $($servingState.idleStopMinutes)"
                Write-Host "contextProfile: $($servingState.contextProfile)"
                Write-Host "slots: $($servingState.slots)"
                if ($apiKeySettingText -ceq 'on' -and $apiKeyStoreState.available) { Write-Host "apiKey: on (key id $($apiKeyStoreState.apiKeyId))" }
                elseif ($apiKeySettingText -ceq 'on') { Write-Host 'apiKey: on, but the stored key cannot be read: FastLLM will not start until you create a new key (settings -ApiKey rotate) or turn the key off' }
                elseif ($apiKeySettingText -ceq 'unreadable') { Write-Host 'apiKey: not set, and a key is stored (or the saved value is not on or off): FastLLM will not start until you choose (settings -ApiKey on or -ApiKey off)' }
                else { Write-Host 'apiKey: off' }
                foreach ($signInLine in @(Format-FastLlmSignInCliLines -View $signInView)) { Write-Host $signInLine }
                Write-Host "embeddings: $($servingState.embeddings)"
                Write-Host "embeddingPort: $($servingState.embeddingPort)"
            }
        }
        'status' {
            $statusDocument = Remove-FastLlmDeviceBindingPrivateFields -Status (Get-FastLlmStatus -InstallRoot $InstallRoot)
            # Additive: how to connect an app (URL, model name, context limit, client settings). A failure here never hides the status.
            try { Add-Member -InputObject $statusDocument -MemberType NoteProperty -Name connection -Value (Get-FastLlmConnectionInfo -Status $statusDocument -InstallRoot $InstallRoot) -Force } catch { $null = $_ }
            $statusDocument | ConvertTo-Json -Depth 12
            # Cached notice only (no network). Not in -AsJson mode: status already prints one JSON document.
            if (-not $AsJson) {
                # A model switch is in the document as its switch block; here it is also said in one plain line.
                try { $switchLine = Get-FastLlmUiSwitchStatusText -Status $statusDocument; if ($switchLine) { Write-Host $switchLine } } catch { $null = $_ }
                # The embedding sidecar is in the document as its sidecars block; here it is also said in one plain line.
                try { $embeddingsLine = Get-FastLlmEmbeddingsStatusText -Status $statusDocument; if ($embeddingsLine) { Write-Host $embeddingsLine } } catch { $null = $_ }
                # A run that failed because the saved context profile or requests at once has no measured setup says so, with the fix.
                try {
                    if ($statusDocument.PSObject.Properties['failureCode'] -and [string] $statusDocument.phase -ceq 'failed') {
                        $savedServingLine = Get-FastLlmSavedServingFailureText -Code ([string] $statusDocument.failureCode)
                        if ($savedServingLine) { Write-Host $savedServingLine }
                    }
                } catch { $null = $_ }
                # A start at sign-in that was refused for the saved embeddings says so, until embeddings are turned off.
                try { $signInLine = Get-FastLlmSignInAttentionText -InstallRoot $InstallRoot; if ($signInLine) { Write-Host $signInLine } } catch { $null = $_ }
                try {
                    if (Get-Command -Name Get-FastLlmCachedUpdateNotice -ErrorAction SilentlyContinue) {
                        $cachedNotice = Get-FastLlmCachedUpdateNotice -InstallRoot $InstallRoot -AppRoot $PSScriptRoot
                        if ($cachedNotice) { Write-Host $cachedNotice }
                    }
                } catch { }
            }
        }
        'update-check' {
            if ($PSBoundParameters.ContainsKey('Channel')) { Set-FastLlmUpdateSettings -InstallRoot $InstallRoot -UpdateChannel $Channel }
            $checkResult = Invoke-FastLlmUpdateCheck -InstallRoot $InstallRoot -AppRoot $PSScriptRoot -Force
            if ($AsJson) { $checkResult | ConvertTo-Json -Depth 8; break }
            switch ([string]$checkResult.status) {
                'disabled' { Write-Host 'Update checks are turned off (updateCheck is off in settings.json).' }
                'not-a-release' { Write-Host 'This is not an installed FastLLM release (no RELEASE.json), so there is nothing to check.' }
                'failed' { Write-Host 'The update check could not be completed. Try again later.' }
                'available' { Write-Host ('FastLLM {0} is available: {1}. Run "fast-llm.ps1 update" to install it.' -f $checkResult.latest.version, $checkResult.latest.htmlUrl) }
                default { Write-Host ('FastLLM {0} is up to date.' -f $checkResult.installed) }
            }
        }
        'update' {
            if ($Previous) {
                # The explicit reinstall of the previous version: the same verified install as an update, after the reinstall decision and a confirmation naming both versions.
                $reinstallResult = Invoke-FastLlmReinstallPrevious -InstallRoot $InstallRoot -AppRoot $PSScriptRoot -Approve (New-FastLlmReinstallApprover)
                $reinstallReport = Get-FastLlmReinstallCliReport -Result $reinstallResult
                if ($AsJson) { $reinstallResult | ConvertTo-Json -Depth 4 } else { Write-Host $reinstallReport.text }
                if ([int]$reinstallReport.exitCode -ne 0) { exit ([int]$reinstallReport.exitCode) }
                break
            }
            if ($PSBoundParameters.ContainsKey('Channel')) { Set-FastLlmUpdateSettings -InstallRoot $InstallRoot -UpdateChannel $Channel }
            $checkResult = Invoke-FastLlmUpdateCheck -InstallRoot $InstallRoot -AppRoot $PSScriptRoot -Force
            if ([string]$checkResult.status -cne 'available') {
                if ($AsJson) { $checkResult | ConvertTo-Json -Depth 8; break }
                switch ([string]$checkResult.status) {
                    'disabled' { Write-Host 'Update checks are turned off (updateCheck is off in settings.json).' }
                    'not-a-release' { Write-Host 'This is not an installed FastLLM release (no RELEASE.json), so there is nothing to update.' }
                    'failed' { Write-Host 'The update check could not be completed. Try again later.' }
                    default { Write-Host ('FastLLM {0} is up to date.' -f $checkResult.installed) }
                }
                break
            }
            $updateLatest = $checkResult.latest
            if (-not $AsJson) {
                Write-Host ('FastLLM {0} is available: {1}' -f $updateLatest.version, $updateLatest.htmlUrl)
                Write-Host 'The update will:'
                Write-Host '  1. stop a running FastLLM server and confirm it stopped'
                Write-Host '  2. download SHA256SUMS (size-capped) and read the installer hash from it'
                Write-Host '  3. download the installer and check its size and SHA-256'
                Write-Host '  4. check the installer signature against the pinned publisher'
                Write-Host '  5. check the installer version equals the release and is newer than this install'
                Write-Host '  6. run the per-user installer, then check the installed files against FastLLM.cat'
            }
            if (-not $Yes) {
                $answer = Read-Host ('Install FastLLM {0} now? [y/N]' -f $updateLatest.version)
                if ($answer -notmatch '^\s*[yY]') {
                    if ($AsJson) { [pscustomobject]@{ status = 'declined'; step = 'confirm'; reason = 'not-confirmed' } | ConvertTo-Json -Depth 4 }
                    else { Write-Host 'Not installed.' }
                    break
                }
            }
            $updateResult = Invoke-FastLlmVerifiedUpdate -InstallRoot $InstallRoot -AppRoot $PSScriptRoot -Latest $updateLatest -Silent:$Unattended
            if ($AsJson) { $updateResult | ConvertTo-Json -Depth 4 }
            elseif ([string]$updateResult.status -ceq 'installed') { Write-Host ('FastLLM {0} is installed.' -f $updateLatest.version) }
            elseif ([string]$updateResult.status -ceq 'failed' -and [string]$updateResult.step -ceq 'integrity') { Write-Host ("FastLLM {0} was installed, but its files don't match the signed catalog ({1}). Reinstall FastLLM from https://github.com/bitworks-io/amd-inference/releases" -f $updateLatest.version, $updateResult.reason) }
            else { Write-Host ('Update {0} at {1}: {2}' -f $updateResult.status, $updateResult.step, $updateResult.reason) }
            if ([string]$updateResult.status -ceq 'refused') { $updateExit = 3 }
            elseif ([string]$updateResult.status -cne 'installed') { $updateExit = 1 }
            else { $updateExit = 0 }
            if ($updateExit -ne 0) { exit $updateExit }
        }
        'match' {
            # The pinned speed test: it starts and stops its own child server, so this process takes no operation lock (the child start does).
            $matchResult = Invoke-FastLlmMatch -InstallRoot $InstallRoot -AppRoot $PSScriptRoot -CliPath $PSCommandPath -CatalogPath $catalogPath -OutputPath $OutputPath -LoadTimeoutSeconds $LoadTimeoutSeconds
            Write-Output ([string] $matchResult.line)
            foreach ($matchExtraLine in @($matchResult.extraLines)) { Write-Output ([string] $matchExtraLine) }
            exit ([int] $matchResult.exitCode)
        }
        'stop' { Request-FastLlmStop -InstallRoot $InstallRoot }
        'switch' {
            # Reached only with a supervised server running (see Get-FastLlmSwitchCliAction): the request is written for the run that is ready,
            # and that supervisor stops its server and starts the other model. Nothing is planned, locked or started by this process.
            $switchRequest = @{ InstallRoot = $InstallRoot; CatalogPath = $catalogPath }
            if ($ModelId) { $switchRequest.ModelId = $ModelId } else { $switchRequest.RecipeId = $Recipe }
            if ($SwitchForce) { $switchRequest.Force = $true }
            Request-FastLlmSwitch @switchRequest
        }
        'install' {
            if ($env:OS -ne 'Windows_NT') {
                throw 'Installation is supported only on Windows. Use the plan action with -HardwareFile for fixture testing.'
            }
            if ($ExpectedModelProvenanceSha256) {
                $reviewCatalog = Get-FastLlmCatalog -CatalogPath $catalogPath
                $reviewModel = @($reviewCatalog.models | Where-Object { [string]$_.id -ceq $ModelId })
                if ($reviewModel.Count -ne 1) { throw 'The exact model selected during license review is unavailable.' }
                Assert-FastLlmUiExpectedProvenance -Model $reviewModel[0] -ExpectedSha256 $ExpectedModelProvenanceSha256
            }
            Install-FastLlmEngines -CatalogPath $catalogPath -InstallRoot $InstallRoot
            if ($EngineOnly) {
                Write-Host 'Verified engine installed. No model license was accepted and no weights were downloaded.'
                Write-FastLlmState -InstallRoot $InstallRoot -State ([ordered]@{schemaVersion=1;phase='engine-installed'})
                break
            }
            $hardware = Get-FastLlmHardware -HardwareFile $HardwareFile -CatalogPath $catalogPath -InstallRoot $InstallRoot
            $installNote = @()
            try {
                $plan = Get-FastLlmPlan -Hardware $hardware -CatalogPath $catalogPath -Profile $Profile -InstallRoot $InstallRoot @selectionOptions -ResolveFallback:$UseFallback
            }
            catch {
                # An explicit recipe on an engine component that is not installed: the component is installed when -AcceptLicense or the standing
                # setting covers its licenses (a plain interactive install still shows a show-type license and asks); unattended with neither,
                # and a dry run, refuse. Nothing falls back.
                $missingComponentId = [string] $_.Exception.Data['FastLlmComponentId']
                if ([string] $_.Exception.Data['FastLlmFailureCode'] -cne 'needs-setup-component-missing' -or -not $missingComponentId -or $DryRun) { throw }
                $missingAcceptedAt = ''
                $missingAcceptedLicenses = @()
                if (-not $AcceptLicense) {
                    $missingAcceptedLicenses = @((Get-FastLlmComponentLicenseSettings -InstallRoot $InstallRoot).accepted)
                    $missingAcceptedAt = [string] (Get-FastLlmStandingAcceptance -InstallRoot $InstallRoot -ComponentsPath $componentsFilePath -ComponentId $missingComponentId)
                }
                if ($Unattended -and -not $AcceptLicense -and -not $missingAcceptedAt) { throw }
                Install-FastLlmComponent -ComponentsPath $componentsFilePath -ComponentId $missingComponentId -InstallRoot $InstallRoot -AcceptLicense:$AcceptLicense -SettingAcceptedAt $missingAcceptedAt -SettingAcceptedLicenses @($missingAcceptedLicenses) -Unattended:$Unattended | Out-Null
                $plan = Get-FastLlmPlan -Hardware $hardware -CatalogPath $catalogPath -Profile $Profile -InstallRoot $InstallRoot @selectionOptions
            }
            if ($UseFallback) { $plan = Get-FastLlmDeclinedFallbackPlan -Plan $plan -Hardware $hardware -Reason $FallbackReason }
            elseif ($plan.PSObject.Properties['setup'] -and $plan.setup -and $plan.setup.PSObject.Properties['pendingComponents'] -and @($plan.setup.pendingComponents).Count -gt 0) {
                # The automatically chosen setup needs engine components that are not installed. They are installed here only with the accepted
                # licenses (-AcceptLicense, or the standing setting when it covers every license of the chain); otherwise the fallback setup is
                # installed and this is said out loud. A component that is installed but failed its file check is never reinstalled in place.
                $pendingEngineId = [string] $plan.engineComponentId
                $unverifiedPending = @(@($plan.setup.pendingComponents) | Where-Object { [bool] $_.unverified })
                $pendingAcceptedAt = ''
                $pendingAcceptedLicenses = @()
                if (-not $DryRun -and $unverifiedPending.Count -eq 0 -and -not $AcceptLicense) {
                    $pendingAcceptedLicenses = @((Get-FastLlmComponentLicenseSettings -InstallRoot $InstallRoot).accepted)
                    $pendingAcceptedAt = [string] (Get-FastLlmStandingAcceptance -InstallRoot $InstallRoot -ComponentsPath $componentsFilePath -ComponentId $pendingEngineId)
                }
                if (-not $DryRun -and $unverifiedPending.Count -eq 0 -and ($AcceptLicense -or $pendingAcceptedAt)) {
                    Install-FastLlmComponent -ComponentsPath $componentsFilePath -ComponentId $pendingEngineId -InstallRoot $InstallRoot -AcceptLicense:$AcceptLicense -SettingAcceptedAt $pendingAcceptedAt -SettingAcceptedLicenses @($pendingAcceptedLicenses) -Unattended:$Unattended | Out-Null
                    $plan = Get-FastLlmPlan -Hardware $hardware -CatalogPath $catalogPath -Profile $Profile -InstallRoot $InstallRoot @selectionOptions
                }
                else {
                    foreach ($unverifiedItem in $unverifiedPending) {
                        $installNote += "The component '$($unverifiedItem.id)' is installed but failed its file check, and FastLLM does not reinstall it in place. To reinstall it: run '.\fast-llm.ps1 components -Remove $($unverifiedItem.id)', then run install again."
                    }
                    if ($unverifiedPending.Count -eq 0) {
                        $installNote += 'To install the HIP setup, accept these licenses by running install again with -AcceptLicense, or turn on the setting: .\fast-llm.ps1 settings -ComponentLicenses accept-automatically -AcceptLicense'
                        foreach ($noteItem in @($plan.setup.pendingComponents)) {
                            foreach ($noteLink in @($noteItem.licenseLinks)) { $installNote += ("  license for {0}: {1} <{2}>" -f $noteItem.name, $noteLink.title, $noteLink.url) }
                        }
                    }
                    $plan = Get-FastLlmPlan -Hardware $hardware -CatalogPath $catalogPath -Profile $Profile -InstallRoot $InstallRoot @selectionOptions -FallbackFromRecipe ([string] $plan.fallback.fromRecipe) -FallbackReason ([string] $plan.fallback.reason)
                }
            }
            if ($ExpectedModelProvenanceSha256) {
                Assert-FastLlmUiExpectedProvenance -Model $plan.model -ExpectedSha256 $ExpectedModelProvenanceSha256
            }
            Write-FastLlmPlan -Plan $plan
            if (-not $AsJson) { foreach ($noteLine in $installNote) { Write-Host $noteLine } }
            if ($DryRun) {
                break
            }
            $modelPath = Install-FastLlmModel -Plan $plan -InstallRoot $InstallRoot -AcceptModelLicense:$AcceptModelLicense -Unattended:$Unattended
            if (-not $AsJson) {
                Write-Host "Installed verified model: $modelPath"
                Write-Host "Run: .\fast-llm.ps1 start -Profile $Profile"
            }
            Write-FastLlmState -InstallRoot $InstallRoot -State ([ordered]@{ schemaVersion=1; phase='installed'; modelId=$plan.model.id; performanceQualified=$false })
        }
        'plan' {
            $hardware = Get-FastLlmHardware -HardwareFile $HardwareFile -CatalogPath $catalogPath -InstallRoot $InstallRoot
            $plan = Get-FastLlmPlan -Hardware $hardware -CatalogPath $catalogPath -Profile $Profile -InstallRoot $InstallRoot @selectionOptions -ResolveFallback:$UseFallback
            if ($UseFallback) { $plan = Get-FastLlmDeclinedFallbackPlan -Plan $plan -Hardware $hardware -Reason $FallbackReason }
            Write-FastLlmPlan -Plan $plan
        }
        'start' {
            if ($DryRun) {
                $hardware = Get-FastLlmHardware -CatalogPath $catalogPath -InstallRoot $InstallRoot
                $plan = Get-FastLlmPlan -Hardware $hardware -CatalogPath $catalogPath -Profile $Profile -InstallRoot $InstallRoot @selectionOptions -ResolveFallback
                if ($UseFallback) { $plan = Get-FastLlmDeclinedFallbackPlan -Plan $plan -Hardware $hardware -Reason $FallbackReason }
                if ($PlannedRecipe -and -not (Test-FastLlmPlanMatchesPlannedRecipe -Plan $plan -PlannedRecipe $PlannedRecipe)) {
                    throw (New-FastLlmTypedFailure -Code 'planned-recipe-not-applicable' -Message "The setup '$PlannedRecipe' does not apply to this PC any more. Nothing was started; choose a setup again.")
                }
                Write-FastLlmPlan -Plan $plan
                break
            }

            if ($NoDownload) {
                # Blocked acquisition: a missing runtime prerequisite or engine is a typed needs-setup failure, never an install.
                $noDownloadPrerequisites = Get-FastLlmWindowsPrerequisiteStatus
                if ($noDownloadPrerequisites.applicable -and -not $noDownloadPrerequisites.ready) {
                    throw (New-FastLlmTypedFailure -Code 'needs-setup-prerequisite-missing' -Message 'A Windows prerequisite is missing and -NoDownload forbids installing anything.')
                }
                $noDownloadCatalog = Get-FastLlmCatalog -CatalogPath $catalogPath
                $noDownloadEngineReady = $false
                foreach ($noDownloadBackend in @('vulkan', 'rocm')) {
                    $noDownloadAsset = $noDownloadCatalog.engine.assets.PSObject.Properties[$noDownloadBackend]
                    if ($noDownloadAsset -and [bool] $noDownloadAsset.Value.enabled -and
                        (Test-FastLlmEngineInstallation -InstallRoot $InstallRoot -EngineVersion ([string] $noDownloadCatalog.engine.version) -BackendKey $noDownloadBackend -Asset $noDownloadAsset.Value)) {
                        $noDownloadEngineReady = $true
                    }
                }
                if (-not $noDownloadEngineReady) {
                    throw (New-FastLlmTypedFailure -Code 'needs-setup-engine-missing' -Message 'The verified engine is not installed and -NoDownload forbids installing it.')
                }
            }
            # The API key, fail closed and first: a flag that cannot be known, or a key that is on but cannot be read, ends the start here with
            # a typed refusal, before any hardware probe, plan or launch. Nothing is started without the key that was asked for, and no key is created.
            if ($effectiveApiKey -ceq 'undetermined') { throw (New-FastLlmApiKeySettingFailure) }
            if ($effectiveApiKey -ceq 'on') { Assert-FastLlmApiKeyStore -InstallRoot $InstallRoot }
            # Embeddings, when on: refused here, typed, before any hardware probe, plan, download or launch, when no approved embedding model is
            # installed, when nothing is measured for it, or when its placement is not the CPU. (The start checks it again.)
            if ($effectiveEmbeddings -ceq 'on') { Assert-FastLlmEmbeddingsAvailable -CatalogPath $catalogPath -InstallRoot $InstallRoot -Port $effectiveEmbeddingPort }
            $maximumPlanAttempts = 3
            $serverCompleted = $false
            $recoveryAttempted = $false
            for ($planAttempt = 1; $planAttempt -le $maximumPlanAttempts; $planAttempt++) {
                $hardware = Get-FastLlmHardware -CatalogPath $catalogPath -InstallRoot $InstallRoot
                # A start never installs anything: an automatically chosen setup whose engine components are missing, unverified or unable to run
                # resolves to the Vulkan setup that stands in for it (-ResolveFallback), and the plan says so.
                $plan = Get-FastLlmPlan -Hardware $hardware -CatalogPath $catalogPath -Profile $Profile -InstallRoot $InstallRoot @selectionOptions -ResolveFallback
                if ($UseFallback) { $plan = Get-FastLlmDeclinedFallbackPlan -Plan $plan -Hardware $hardware -Reason $FallbackReason }
                # A window start names the setup its preview showed: the final plan is that setup or the one that stands in for it, or nothing starts.
                # After a model recovery the plan is no longer the previewed setup by design (the documented recovery to a smaller cached model, as
                # it works today for the Vulkan setup), so the check applies to the first plans only.
                if ($PlannedRecipe -and -not $recoveryAttempted -and -not (Test-FastLlmPlanMatchesPlannedRecipe -Plan $plan -PlannedRecipe $PlannedRecipe)) {
                    throw (New-FastLlmTypedFailure -Code 'planned-recipe-not-applicable' -Message "The setup '$PlannedRecipe' does not apply to this PC any more. Nothing was started; choose a setup again.")
                }
                # Vision, refused here before anything is provisioned or started: a plan with a vision block never starts (the start refuses it again).
                if ($plan.PSObject.Properties['vision'] -and $plan.vision) { Assert-FastLlmVisionStartable -Plan $plan -CatalogPath $catalogPath -InstallRoot $InstallRoot }
                # Speculation, the same: a plan with a speculation block must pass the start check here, before anything is provisioned or started.
                if ($plan.PSObject.Properties['speculation'] -and $plan.speculation) { Assert-FastLlmSpeculationStartable -Plan $plan -CatalogPath $catalogPath -InstallRoot $InstallRoot }
                Write-FastLlmPlan -Plan $plan -Started
                if ($VulkanBarMitigation -in @('on', 'off') -and $plan.PSObject.Properties['backend'] -and [string] $plan.backend -ieq 'hip') {
                    Write-Host 'Resizable BAR mitigation is a Vulkan setting and does not apply to the HIP engine.'
                }
                $modelReady = (Test-Path -LiteralPath ([string] $plan.modelPath) -PathType Leaf) -and
                    (Test-FastLlmModelConsentReceipt -Model $plan.model -InstallRoot $InstallRoot)
                if (-not $modelReady) {
                    if ($NoDownload) {
                        if (-not (Test-Path -LiteralPath ([string] $plan.modelPath) -PathType Leaf)) {
                            throw (New-FastLlmTypedFailure -Code 'needs-setup-model-missing' -Message 'The selected model is not installed and -NoDownload forbids downloading it.')
                        }
                        throw (New-FastLlmTypedFailure -Code 'needs-setup-consent-missing' -Message 'The selected model has no exact consent receipt and -NoDownload forbids provisioning it.')
                    }
                    if ($recoveryAttempted) { throw 'The cached recovery artifact or consent changed. Recovery cannot download or accept a replacement.' }
                    Write-Host 'The selected model is missing or lacks an exact consent receipt; provisioning it before startup.'
                    Install-FastLlmModel -Plan $plan -InstallRoot $InstallRoot -AcceptModelLicense:$AcceptModelLicense -Unattended:$Unattended | Out-Null
                    Write-Host 'Provisioning finished; re-detecting hardware and free VRAM before startup.'
                    continue
                }

                # Cached notice only (no network, state\update-check.json): once, after the plan and before the foreground server launches.
                # It is cosmetic and must never affect the start: strict-mode-safe once guard, only when loaded, any error ignored.
                if (-not (Get-Variable -Name FastLlmUpdateNoticeShown -Scope Script -ErrorAction SilentlyContinue)) {
                    $script:FastLlmUpdateNoticeShown = $true
                    try {
                        if (Get-Command -Name Get-FastLlmCachedUpdateNotice -ErrorAction SilentlyContinue) {
                            $cachedNotice = Get-FastLlmCachedUpdateNotice -InstallRoot $InstallRoot -AppRoot $PSScriptRoot
                            if ($cachedNotice) { Write-Host $cachedNotice }
                        }
                    } catch { }
                }
                # The BAR policy is always passed so the auto default reaches the start; the other options only when asked.
                $startPolicyOptions = @{}
                $startPolicyOptions.VulkanBarMitigation = $VulkanBarMitigation
                if ($ThroughputCanary) { $startPolicyOptions.ThroughputCanary = $true }
                if (-not $SkipSelfTest) { $startPolicyOptions.SelfTest = $true }
                if ($NoReadyRecords) { $startPolicyOptions.NoReadyRecords = $true }
                if ($DeviceBinding -ne 'off') { $startPolicyOptions.DeviceBinding = $DeviceBinding }
                if ($effectiveIdleStopMinutes -gt 0) { $startPolicyOptions.IdleStopMinutes = $effectiveIdleStopMinutes }
                # Only when asked: the supervisor then also looks for a switch request, and a switch is a full start of the other model.
                if ($effectiveSwitchAllowed) { $startPolicyOptions.AllowSwitch = $true }
                # Only the flag is passed, and only when it is on; the start reads the key store itself.
                if ($effectiveApiKey -ceq 'on') { $startPolicyOptions.ApiKey = 'on' }
                # Only when it is on: the start checks the installed embedding model and its measured row first, and refuses the option
                # (typed, nothing started) when either is missing. A refusal is final: no re-plan and no other model can lift it.
                if ($effectiveEmbeddings -ceq 'on') { $startPolicyOptions.Embeddings = 'on'; $startPolicyOptions.EmbeddingPort = $effectiveEmbeddingPort }
                try {
                    $exitCode = Start-FastLlmServer -Plan $plan -CatalogPath $catalogPath -InstallRoot $InstallRoot -LoadTimeoutSeconds $LoadTimeoutSeconds @startPolicyOptions
                }
                catch {
                    # A failure that follows a model switch is final (the switch already restored the previous model once, or a switched model
                    # failed while serving): no re-plan, no model repair and no recovery start here.
                    if ($_.Exception.Data['FastLlmSwitchAttempted']) { throw }
                    # With -DeviceBinding enforce, a device-binding failure is never retried, re-planned or recovered with another model.
                    if ($NoDownload -and $_.Exception.Data['FastLlmReason'] -eq 'ModelNeedsProvisioning') {
                        $invalidModelFailure = New-FastLlmTypedFailure -Code 'needs-setup-model-invalid' -Message 'The selected model failed verification and -NoDownload forbids repairing or re-downloading it.'
                        if ($_.Exception.Data['FastLlmFallbackAttempted']) {
                            $invalidModelFailure.Data['FastLlmFallbackAttempted'] = $true
                            $invalidModelFailure.Data['FastLlmFallbackFirstCode'] = $_.Exception.Data['FastLlmFallbackFirstCode']
                        }
                        throw $invalidModelFailure
                    }
                    # A failure of the fallback attempt (the stand-in's own start) ends the start: no re-plan onto the HIP setup, no repair, no recovery.
                    if ($_.Exception.Data['FastLlmFallbackAttempted']) { throw }
                    if ($_.Exception.Data['FastLlmReason'] -ceq 'DeviceBindingFailed' -or [string]$_.Exception.Data['FastLlmFailureCode'] -clike 'device-binding-*') { throw }
                    # An API key failure (unavailable, not enforced, the listener is not this run's server) is never retried, re-planned or recovered with another model.
                    if ($_.Exception.Data['FastLlmReason'] -ceq 'ApiKeyFailed' -or [string]$_.Exception.Data['FastLlmFailureCode'] -clike 'api-key-*') { throw }
                    # A plan on an engine component (HIP) never recovers onto another recipe or engine: the failure is rethrown with its own code.
                    # Keyed on the PLAN, so a built-in Vulkan recipe start (including a UI-forwarded -Recipe) keeps its recovery.
                    $planOnEngineComponent = [bool](($plan.PSObject.Properties['engineComponentId'] -and $plan.engineComponentId) -or ($plan.PSObject.Properties['backend'] -and [string]$plan.backend -ieq 'hip'))
                    if ($_.Exception.Data['FastLlmReason'] -eq 'RuntimeCheckFailed' -and -not $planOnEngineComponent -and -not $NoDownload -and -not $recoveryAttempted -and $planAttempt -lt $maximumPlanAttempts) {
                        $recoveryAttempted = $true
                        $recoveryHardware = Get-FastLlmHardware -CatalogPath $catalogPath -InstallRoot $InstallRoot
                        $recovery = Get-FastLlmRecoveryPlan -Hardware $recoveryHardware -CatalogPath $catalogPath -InstallRoot $InstallRoot -Profile $Profile -FailedModelId $plan.model.id -RequestedModelId $ModelId -ContextSize $ContextSize
                        if ($recovery) {
                            $selectionOptions.ModelId = $recovery.model.id
                            # -Recipe and -ModelId cannot be combined; recovery is an explicit cached model.
                            $selectionOptions.RecipeId = $null
                            # The cached model is a recovery, not the user's choice: the plan is labelled estimated.
                            $selectionOptions.Recovered = $true
                            Write-Host "The automatic choice failed runtime checks. Trying previously smoke-tested, cached model '$($recovery.model.id)' once; it will be rehashed and checked again."
                            continue
                        }
                    }
                    if ($_.Exception.Data['FastLlmReason'] -eq 'PlanChanged' -and $planAttempt -lt $maximumPlanAttempts) {
                        Write-Host "$($_.Exception.Message) Re-planning before launch."
                        continue
                    }
                    if ($_.Exception.Data['FastLlmReason'] -eq 'ModelNeedsProvisioning' -and -not $recoveryAttempted -and $planAttempt -lt $maximumPlanAttempts) {
                        Write-Host "$($_.Exception.Message) Repairing the exact consented artifact before re-planning."
                        Install-FastLlmModel -Plan $plan -InstallRoot $InstallRoot -AcceptModelLicense:$AcceptModelLicense -Unattended:$Unattended | Out-Null
                        continue
                    }
                    throw
                }
                if ($exitCode -ne 0) {
                    throw "llama-server exited with code $exitCode."
                }
                $serverCompleted = $true
                # An idle stop is a normal end (exit 0); the status says why, and so does this line.
                if ($effectiveIdleStopMinutes -gt 0) {
                    try {
                        $idleFinalStatus = Get-FastLlmStatus -InstallRoot $InstallRoot
                        if ($idleFinalStatus.PSObject.Properties['stopReason'] -and [string] $idleFinalStatus.stopReason -ceq 'idle') { Write-Host (Get-FastLlmUiIdleStopText -Minutes $effectiveIdleStopMinutes) }
                    } catch { $null = $_ }
                }
                break
            }
            if (-not $serverCompleted) {
                throw "Hardware/model selection did not stabilize within $maximumPlanAttempts attempts. Close GPU-heavy applications and run start again."
            }

        }
        'doctor' {
            if ($ApiCheck) {
                # User-run only: never called by start or Ready. Needs a Ready server; prints the verdicts as JSON.
                $apiCheckRun = Invoke-FastLlmDoctorApiCheck -InstallRoot $InstallRoot -Status (Get-FastLlmStatus -InstallRoot $InstallRoot)
                if ($null -ne $apiCheckRun.message) { Write-Host $apiCheckRun.message; exit $apiCheckRun.exitCode }
                $apiCheckRun.result | ConvertTo-Json -Depth 5
                exit $apiCheckRun.exitCode
            }
            $catalog = Get-FastLlmCatalog -CatalogPath $catalogPath
            $windowsPrerequisites = Get-FastLlmWindowsPrerequisiteStatus
            $vulkanVerified = Test-FastLlmEngineInstallation -InstallRoot $InstallRoot -EngineVersion ([string] $catalog.engine.version) -BackendKey 'vulkan' -Asset $catalog.engine.assets.vulkan
            # Install integrity: the installed files against the signed FastLLM.cat. The signature skip is a hidden test seam that
            # applies ONLY to an unsigned catalog (reason not-valid, Authenticode status exactly NotSigned) AND FASTLLM_TEST_SKIP_CATALOG_SIGNATURE=1; any other signature
            # failure is never skipped. Nothing in the product sets the variable.
            $installIntegrityResult = Test-FastLlmInstallIntegrity -AppRoot $PSScriptRoot
            if ($installIntegrityResult.status -ceq 'failed' -and $installIntegrityResult.reason -ceq 'catalog-signature' -and
                $installIntegrityResult.catalogSignature -and $installIntegrityResult.catalogSignature.reason -ceq 'not-valid' -and
                $installIntegrityResult.catalogSignature.detail -ceq 'NotSigned' -and
                $env:FASTLLM_TEST_SKIP_CATALOG_SIGNATURE -ceq '1') {
                $installIntegrityResult = Test-FastLlmInstallIntegrity -AppRoot $PSScriptRoot -SkipSignatureForTest
            }
            $installIntegritySummary = switch ([string]$installIntegrityResult.status) {
                'ok' { 'Install integrity: ok' }
                'not-installed' { 'Install integrity: not an installed release (no FastLLM.cat)' }
                default {
                    $integrityDetail = @(@($installIntegrityResult.mismatches) | Select-Object -First 5)
                    if (-not $integrityDetail.Count -and $installIntegrityResult.catalogSignature) { $integrityDetail = @([string]$installIntegrityResult.catalogSignature.reason) }
                    'Install integrity: FAILED (' + [string]$installIntegrityResult.reason + '): ' + ($integrityDetail -join ', ')
                }
            }
            # Advisory: the Fluent window's accessibility mode, read in a child process. Names only; never changes the exit status.
            try { $windowAccessibility = Get-FastLlmDoctorWindowAccessibility -SupportScript (Join-Path (Join-Path $projectRoot 'src') 'FastLlm.UiFluentSupport.ps1') }
            catch { $windowAccessibility = [pscustomobject] @{ status = 'not-checked'; fields = @(); reason = 'child-failed'; summary = 'Window accessibility: not checked (child-failed)' } }
            $diagnostic = [ordered] @{
                timestamp      = (Get-Date).ToUniversalTime().ToString('o')
                windows        = $env:OS -eq 'Windows_NT'
                installRoot    = $InstallRoot
                catalogVersion = [string] $catalog.catalogVersion
                engineVersion  = [string] $catalog.engine.version
                rocmEnabled    = [bool] $catalog.engine.assets.rocm.enabled
                rocmDisabledReason = [string] $catalog.engine.assets.rocm.disabledReason
                rocmVerified   = Test-FastLlmEngineInstallation -InstallRoot $InstallRoot -EngineVersion ([string] $catalog.engine.version) -BackendKey 'rocm' -Asset $catalog.engine.assets.rocm
                rocmEngine     = Get-FastLlmEngineExecutable -InstallRoot $InstallRoot -EngineVersion ([string] $catalog.engine.version) -BackendKey 'rocm' -EntryPoint ([string] $catalog.engine.assets.rocm.entryPoint)
                vulkanEnabled  = [bool] $catalog.engine.assets.vulkan.enabled
                vulkanVerified = $vulkanVerified
                windowsPrerequisites = $windowsPrerequisites
                prerequisiteInventory = $null
                prerequisiteInventoryError = $null
                windowsInventory = $null
                inventoryError = $null
                driverGuidance = @()
                driverGuidanceError = $null
                vulkanRuntimeReady = [bool] ($vulkanVerified -and $windowsPrerequisites.applicable -and $windowsPrerequisites.ready)
                vulkanEngine   = Get-FastLlmEngineExecutable -InstallRoot $InstallRoot -EngineVersion ([string] $catalog.engine.version) -BackendKey 'vulkan' -EntryPoint ([string] $catalog.engine.assets.vulkan.entryPoint)
                hardware       = $null
                plan           = $null
                vulkanMemory   = $null
                vulkanMemoryError = $null
                # doctor prints one JSON document, so the human line travels inside it as summary.
                installIntegrity = [pscustomobject] @{
                    appRoot          = [string] $PSScriptRoot
                    status           = [string] $installIntegrityResult.status
                    reason           = $installIntegrityResult.reason
                    catalogSignature = $installIntegrityResult.catalogSignature
                    mismatches       = @($installIntegrityResult.mismatches)
                    summary          = $installIntegritySummary
                }
                windowAccessibility = $windowAccessibility
                error          = $null
            }
            if ($installIntegrityResult.status -ceq 'failed') { $diagnostic.error = 'Install integrity failed: ' + $installIntegritySummary.Substring('Install integrity: FAILED '.Length) }
            try { $diagnostic.prerequisiteInventory = Get-FastLlmPrerequisiteInventory }
            catch { $diagnostic.prerequisiteInventoryError = 'prerequisite-inventory-unavailable' }
            try { $diagnostic.windowsInventory = Get-FastLlmWindowsInventory } catch { $diagnostic.inventoryError = $_.Exception.Message }
            # Advisory only: keep exact PnP records separate from the serving-engine adapters.
            try { $diagnostic.driverGuidance = @(Get-FastLlmInventoryDriverGuidance -WindowsInventory $diagnostic.windowsInventory) }
            catch { $diagnostic.driverGuidanceError = 'driver-guidance-unavailable' }
            try {
                $diagnostic.hardware = Get-FastLlmHardware -HardwareFile $HardwareFile -CatalogPath $catalogPath -InstallRoot $InstallRoot
                $diagnostic.plan = Get-FastLlmPlan -Hardware $diagnostic.hardware -CatalogPath $catalogPath -Profile $Profile -InstallRoot $InstallRoot @selectionOptions
            }
            catch {
                # Appended, never replacing an earlier install-integrity failure.
                if ($diagnostic.error) { $diagnostic.error = [string]$diagnostic.error + '; ' + $_.Exception.Message }
                else { $diagnostic.error = $_.Exception.Message }
            }
            # Configured mitigation policy; the live Resizable-BAR probe runs only with -ProbeVulkanMemory and a Vulkan plan.
            # Advisory: never changes the exit status, never creates the install root.
            try {
                $diagnosticAdapters = @()
                $diagnosticAdapterObjects = @()
                $diagnosticBackend = ''
                if ($diagnostic.plan) {
                    $diagnosticAdapterObjects = @($diagnostic.plan.selectedAdapters)
                    $diagnosticAdapters = @(@($diagnostic.plan.selectedAdapters) | ForEach-Object { [string]$_.name })
                    $diagnosticBackend = [string]$diagnostic.plan.backend
                }
                $diagnostic.vulkanMemory = Get-FastLlmVulkanMemoryDiagnostic -AdapterNames $diagnosticAdapters -Backend $diagnosticBackend -Probe:$ProbeVulkanMemory -Adapters $diagnosticAdapterObjects
            }
            catch { $diagnostic.vulkanMemoryError = 'vulkan-memory-diagnostic-unavailable' }
            if ($PSBoundParameters.ContainsKey('SupportBundle')) {
                # Local only: the zip is written to the path the user gave and nothing is sent anywhere. A doctor error is part of the report,
                # not a reason to withhold the bundle.
                New-FastLlmSupportBundle -InstallRoot $InstallRoot -AppRoot $PSScriptRoot -OutputPath $SupportBundle -Doctor $diagnostic -ListOnly:$ListOnly | ConvertTo-Json -Depth 5
            }
            else {
                if ($Compact) { ConvertTo-FastLlmCompactDoctorReport -Diagnostic $diagnostic | ConvertTo-Json -Depth 12 }
                else { $diagnostic | ConvertTo-Json -Depth 12 }
                if ($diagnostic.error) {
                    exit 2
                }
            }
        }
    }
}
catch {
    $failure = $_
    # A device-binding failure never trusts its code to be clean already: the same pattern as ConvertTo-FastLlmDeviceBindingCode in
    # src/FastLlm.Runtime.ps1 (private to the module, so inlined here; a test asserts the two patterns are the same string).
    # Non-conforming or empty becomes device-binding-unavailable. The result is used for status.json and for the console.
    $isBindingFailure = $failure.Exception.Data['FastLlmReason'] -ceq 'DeviceBindingFailed'
    $bindingCode = $null
    if ($isBindingFailure) {
        $bindingCode = [string] $failure.Exception.Data['FastLlmFailureCode']
        if ($bindingCode -cnotmatch '^device-binding-[a-z-]{1,40}$') { $bindingCode = 'device-binding-unavailable' }
    }
    if ($operationLock) {
        try {
            $state = Get-FastLlmStatus -InstallRoot $InstallRoot
            $state.phase = 'failed'
            # A typed failure (for example a blocked -NoDownload acquisition) is recorded so a supervising caller can classify it.
            if ($isBindingFailure) {
                $state | Add-Member -NotePropertyName failureCode -NotePropertyValue $bindingCode -Force
            } elseif ($failure.Exception.Data['FastLlmFailureCode']) {
                $state | Add-Member -NotePropertyName failureCode -NotePropertyValue ([string] $failure.Exception.Data['FastLlmFailureCode']) -Force
            }
            Write-FastLlmState -InstallRoot $InstallRoot -State $state
        } catch { Write-Warning 'Failure status could not be saved; the operation lock will still be released.' }
    }
    # The text is printed, so it passes the API key scrub first (the function is the module's; before the module is loaded no key was read).
    $failureMessage = [string] $failure.Exception.Message
    if (Get-Command -Name ConvertTo-FastLlmKeyFreeText -ErrorAction SilentlyContinue) { $failureMessage = ConvertTo-FastLlmKeyFreeText -Text ([ref] $failureMessage) }
    # A device-binding failure prints its message only when it already carries the conforming '<code>: ' prefix; otherwise a fixed text (no part of the message).
    if ($isBindingFailure -and -not $failureMessage.StartsWith($bindingCode + ': ', [StringComparison]::Ordinal)) {
        $failureMessage = $bindingCode + ': device binding failed (details withheld; see status)'
    }
    # A caller that captures stderr (the window's ProcessHost) gets the message whole on one line; Windows PowerShell 5.1 would add the script path,
    # wrap at 120 columns and add record lines. An interactive console keeps Write-Error.
    # Encoding contract with the window (New-FastLlmUiCliStartInfo in src/FastLlm.UiFlow.ps1): only when FASTLLM_STDERR_ENCODING is exactly 'utf-8'
    # (the window sets it on its own children) the message is written as UTF-8 without a byte order mark, which the window decodes; the writer is
    # flushed, not disposed, so the process's own standard error handle stays open. Any other value, or none, writes it as before (console encoding).
    if ([Console]::IsErrorRedirected) {
        if ([string] $env:FASTLLM_STDERR_ENCODING -ceq 'utf-8') {
            $errorWriter = New-Object IO.StreamWriter([Console]::OpenStandardError(), (New-Object Text.UTF8Encoding($false)))
            $errorWriter.WriteLine($failureMessage)
            $errorWriter.Flush()
        }
        else { [Console]::Error.WriteLine($failureMessage) }
    }
    else { Write-Error $failureMessage -ErrorAction Continue }
    exit 1
}
finally { if ($operationLock) { $operationLock.Dispose() }; if ($componentsLock) { $componentsLock.Dispose() } }
}
finally { if ($labAppLifetime) { $labAppLifetime.Dispose() } }
