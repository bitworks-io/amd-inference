#requires -Version 5.1
# Test stand-in for the child "fast-llm.ps1 start" that match launches: it runs the REAL supervisor (Invoke-FastLlmSupervisedServer)
# against the mock llama-server, holding the operation lock as the CLI does. On a failure it writes the typed failure code into
# status.json the way the CLI's top-level catch does. Modes are the mock server's ('ok', 'partial').
param([Parameter(Mandatory = $true)][string]$InstallRoot, [Parameter(Mandatory = $true)][int]$Port, [string]$Mode = 'ok', [switch]$NoReadyRecords)
$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
Import-Module (Join-Path $repo 'src/FastLlm.psm1') -Force
$module = Get-Module FastLlm
$plan = [pscustomobject]@{
    enginePath = (Get-Process -Id $PID).Path
    serverArguments = @('-NoLogo', '-NoProfile', '-File', (Join-Path $PSScriptRoot 'mock-server.ps1'), '-Port', "$Port", '-Mode', $Mode, '-Model', 'test-model', '-Context', '1024')
    endpoint = "http://127.0.0.1:$Port/v1"; selectedAdapters = @([pscustomobject]@{ device = 'Vulkan0' })
    hardwareFingerprint = 'synthetic'; engineVersion = 'test'; model = [pscustomobject]@{ id = 'test-model'; contextSize = 1024; sha256 = ('0' * 64) }
    catalogVersion = 'test'; backend = 'Vulkan'; splitMode = 'none'; tensorSplit = $null; modelPath = 'test-model'
    recipe = [pscustomobject]@{ id = 'r1'; origin = 'bitworks'; label = 'Measured'; evidenceUrl = 'https://bitworks.io/amd/results/x'; expected = $null }
    requestedThinking = 'auto'; requestedChatPage = 'off'; requestedServerPort = [int]$Port
}
$plan.model | Add-Member -NotePropertyMembers @{ parallel = 1; cacheTypeK = 'f16'; cacheTypeV = 'f16' }
$lock = & $module { param($R) Enter-FastLlmOperation $R } $InstallRoot
try {
    & $module { param($P, $R, $C, $N) Invoke-FastLlmSupervisedServer -Plan $P -InstallRoot $R -LoadTimeoutSeconds 120 -CatalogPath $C -NoReadyRecords:$N } $plan $InstallRoot (Join-Path $repo 'config/catalog.json') ([bool]$NoReadyRecords) | Out-Null
}
catch {
    $failure = $_
    & $module {
        param($R, $F)
        $state = Get-FastLlmStatus -InstallRoot $R
        $state.phase = 'failed'
        if ($F.Exception.Data['FastLlmFailureCode']) { $state | Add-Member -NotePropertyName failureCode -NotePropertyValue ([string] $F.Exception.Data['FastLlmFailureCode']) -Force }
        Write-FastLlmState -InstallRoot $R -State $state
    } $InstallRoot $failure
    exit 1
}
finally { $lock.Dispose() }
