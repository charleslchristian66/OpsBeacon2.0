[CmdletBinding()]
param(
    [Parameter(Mandatory)][AllowEmptyString()][string]$KB,
    [ValidateSet('local', 'remote')][string]$Execution = 'local',
    [string]$Target = [Environment]::MachineName,
    [ValidateRange(5, 600)][int]$TimeoutSeconds = 120
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $PSScriptRoot 'LocalCollector.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'Api.psm1') -Force
if (-not (ConvertTo-BeaconKBId $KB)) {
    Read-BeaconInstalledKB -KB $KB
    return
}
$nativeJob = $null
$queued = $null
try {
    # Reuse the assessment's Windows target validation, authenticated remoting,
    # target worker and persisted job evidence. Remote failure never falls back.
    $queued = New-BeaconJob -Data @{
        target = $Target
        execution = $Execution
        kbNumber = $KB
    } -Root $root -Action 'kbLookup'
    $nativeJob = Get-Job -Name "OpsBeacon-$($queued.id)" -ErrorAction Stop
    $finished = Wait-Job -Job $nativeJob -Timeout $TimeoutSeconds
    if (-not $finished) {
        throw "KB lookup exceeded its $TimeoutSeconds-second collection deadline."
    }
    $state = Get-Content -LiteralPath (Join-Path $root "jobs/$($queued.id).status.json") -Raw -Encoding UTF8 |
        ConvertFrom-Json
    if ($state.state -ne 'Completed') {
        throw $(if ($state.Error) {
                [string]$state.Error
            } else {
                'The KB collection worker did not complete.'
            })
    }
    if (-not $state.result -or $state.result.status -notin @('Found', 'NotFound', 'InvalidInput', 'UnableToVerify')) {
        throw 'The KB collection worker returned no valid lookup result.'
    }
    $state.result | Add-Member -NotePropertyName jobId -NotePropertyValue $queued.id -Force
    $state.result | Add-Member -NotePropertyName requestedTarget -NotePropertyValue $Target -Force
    $state.result
} catch {
    $failure = $_.Exception.Message
    if ($nativeJob -and $nativeJob.State -in @('Running', 'NotStarted', 'Blocked')) {
        Stop-Job -Job $nativeJob -ErrorAction SilentlyContinue
    }
    if ($queued) {
        # Preserve an honest terminal state if a command deadline interrupts
        # its own worker; do not leave a cancelled lookup recorded as Running.
        try {
            Import-Module (Join-Path $PSScriptRoot 'JobStatus.psm1') -Force
            $statusPath = Join-Path $root "jobs/$($queued.id).status.json"
            $interrupted = Get-Content -LiteralPath $statusPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($interrupted.state -in @('Queued', 'Running')) {
                $interrupted.state = 'Failed'
                $interrupted.completedAt = [datetime]::UtcNow.ToString('o')
                $interrupted | Add-Member -NotePropertyName Error -NotePropertyValue $failure -Force
                Write-BeaconJobStatus -Path $statusPath -Value $interrupted
            }
        } catch {
            Write-Warning "The lookup failed and its job status could not be updated: $($_.Exception.Message)"
        }
    }
    [pscustomobject]@{
        requestedKB = $KB
        normalizedKB = (ConvertTo-BeaconKBId $KB)
        status = 'UnableToVerify'
        installed = $null
        source = $null
        requestedTarget = $Target
        queriedAtUtc = $null
        inventorySource = 'Get-HotFix / Win32_QuickFixEngineering'
        coverage = 'Unavailable'
        inventoryCount = $null
        matches = @()
        error = $failure
        jobId = if ($queued) {
            $queued.id
        } else {
            $null
        }
        coverageNote = 'The selected target could not be verified. No installed-update conclusion or local fallback is permitted.'
    }
} finally {
    if ($nativeJob) {
        if ($nativeJob.State -in @('Running', 'NotStarted', 'Blocked')) {
            Stop-Job -Job $nativeJob -ErrorAction SilentlyContinue
        }
        Remove-Job -Job $nativeJob -Force -ErrorAction SilentlyContinue
    }
}
