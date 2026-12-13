[CmdletBinding()]
param([string]$OutputDirectory = (Join-Path ([IO.Path]::GetTempPath()) ('OpsBeacon-KB-checks-' + [guid]::NewGuid().ToString('N'))))
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'src/LocalCollector.psm1') -Force
Import-Module (Join-Path $root 'src/Api.psm1') -Force
$checks = New-Object 'Collections.Generic.List[object]'
function Check($Name, $Passed) {
    $checks.Add([pscustomobject]@{
            name = $Name
            passed = [bool]$Passed
        })
    if (-not $Passed) {
        throw "FAILED: $Name"
    }
}
$script:kbFixture = @(
    [pscustomobject]@{
        HotFixID = 'KB5132688'
        InstalledOn = [datetime]'2026-11-11'
        Description = 'Security Update'
    },
    [pscustomobject]@{
        HotFixID = 'KB513268'
        InstalledOn = $null
        Description = 'Update'
    }
)
foreach ($inputKB in @('KB5132688', '5132688', ' kb5132688 ', 5132688)) {
    $r = Read-BeaconInstalledKB -KB $inputKB -ReadInventory {
        $script:kbFixture
    }
    Check "Found with normalized input: $inputKB" ($r.status -eq 'Found' -and $r.installed -eq $true -and $r.normalizedKB -ceq 'KB5132688' -and $r.matches.Count -eq 1 -and $r.matches[0].installedOn -eq '2026-11-11')
}
$r = Read-BeaconInstalledKB -KB '51326' -ReadInventory {
    $script:kbFixture
}
Check 'Substring is not an exact inventory match' ($r.status -eq 'NotFound' -and $r.installed -eq $false -and $r.matches.Count -eq 0 -and $r.inventoryCount -eq 2)
$r = Read-BeaconInstalledKB -KB '513268' -ReadInventory {
    $script:kbFixture
}
Check 'Exact shorter ID matches only its own row' ($r.status -eq 'Found' -and $r.matches.Count -eq 1 -and $r.matches[0].kbId -eq 'KB513268' -and $null -eq $r.matches[0].installedOn -and $r.matches[0].installationDateNote)
$r = Read-BeaconInstalledKB -KB '9999999' -ReadInventory {
    $script:kbFixture
}
Check 'NotFound is scoped to the queried inventory' ($r.status -eq 'NotFound' -and $r.coverage -eq 'Collected' -and $r.coverageNote -like '*does not prove*' -and $r.source -eq [Environment]::MachineName -and $r.queriedAtUtc.EndsWith('Z'))
$r = Read-BeaconInstalledKB -KB '9999999' -ReadInventory {
}
Check 'Successful empty inventory is a scoped no match' ($r.status -eq 'NotFound' -and $r.inventoryCount -eq 0 -and $r.installed -eq $false)
foreach ($inputKB in @($null, '', ' ', 'KB', 'KB0', 'KB00123', '-5132688', '5132688.0', 'KB5132688-extra', "KB513`n2688", '99999999999', $true)) {
    $r = Read-BeaconInstalledKB -KB $inputKB -ReadInventory {
        throw 'Invalid input must not query inventory'
    }
    Check "Invalid input is rejected before collection: [$inputKB]" ($r.status -eq 'InvalidInput' -and $null -eq $r.installed -and $r.coverage -eq 'NotQueried' -and $null -eq $r.source -and $r.error -notlike '*must not query*')
}
$r = Read-BeaconInstalledKB -KB @('5132688', '513268') -ReadInventory {
    throw 'Must not query'
}
Check 'Multiple IDs are invalid' ($r.status -eq 'InvalidInput')
$r = Read-BeaconInstalledKB -KB '5132688' -ReadInventory {
    throw 'Access denied'
}
Check 'Collection failure is UnableToVerify, never NotFound' ($r.status -eq 'UnableToVerify' -and $null -eq $r.installed -and $r.coverage -eq 'Unavailable' -and $r.error -eq 'Access denied')
$r = Read-BeaconInstalledKB -KB '5132688' -ReadInventory {
    $script:kbFixture[0]
    Write-Error 'Inventory interrupted'
}
Check 'Partial output followed by error cannot assert installed or absent' ($r.status -eq 'UnableToVerify' -and $null -eq $r.installed -and $r.matches.Count -eq 0)
$r = Read-BeaconInstalledKB -KB '5132688' -ReadInventory {
    [pscustomobject]@{
        HotFixID = 'not-a-kb'
    }
}
Check 'Malformed inventory cannot become no match' ($r.status -eq 'UnableToVerify')
$data = @{
    target = [Environment]::MachineName
    execution = 'local'
    kbNumber = '5132688'
    events = $true
    connectivity = $true
}
$request = ConvertTo-BeaconRequest $data $root 'kbLookup'
Check 'Lookup uses existing target validation and disables unrelated collectors' ($request.query.kbNumber -eq '5132688' -and -not $request.options.events -and -not $request.options.connectivity -and $request.destinations.Count -eq 0)
$bad = $data.Clone()
$bad.target = 'OTHER-COMPUTER'
$rejected = $false
try {
    ConvertTo-BeaconRequest $bad $root 'kbLookup' | Out-Null
} catch {
    $rejected = $true
}
Check 'Local lookup cannot redirect to another computer' $rejected
$remote = $data.Clone()
$remote.execution = 'remote'
$remote.target = 'authorized.example.test'
$request = ConvertTo-BeaconRequest $remote $root 'kbLookup'
Check 'Remote lookup retains explicit Windows target' ($request.options.execution -eq 'remote' -and $request.options.target -eq 'authorized.example.test')
# Exercise the actual worker dispatcher with remoting failure, without making
# a network connection or inventing a live installed-update result.
$fixtureRoot = Join-Path $OutputDirectory 'dispatch-fixture'
New-Item -ItemType Directory -Path (Join-Path $fixtureRoot 'src'), (Join-Path $fixtureRoot 'jobs') -Force | Out-Null
foreach ($name in @('Invoke-Job.ps1', 'JobStatus.psm1', 'LocalCollector.psm1', 'TargetWorker.ps1')) {
    Copy-Item -LiteralPath (Join-Path $root "src/$name") -Destination (Join-Path $fixtureRoot "src/$name")
}
$fixtureId = [guid]::NewGuid().ToString()
$request | ConvertTo-Json -Depth 10 | Set-Content (Join-Path $fixtureRoot "jobs/$fixtureId.request.json") -Encoding UTF8
@{
    submittedAt = [datetime]::UtcNow.ToString('o')
} | ConvertTo-Json | Set-Content (Join-Path $fixtureRoot "jobs/$fixtureId.status.json") -Encoding UTF8
function New-PSSession {
    throw 'Test remoting unavailable'
}
function Get-HotFix {
    throw 'Local hotfix fallback must never run'
}
try {
    & (Join-Path $fixtureRoot 'src/Invoke-Job.ps1') -Id $fixtureId
} finally {
    Remove-Item Function:\New-PSSession
    Remove-Item Function:\Get-HotFix
}
$failed = Get-Content (Join-Path $fixtureRoot "jobs/$fixtureId.status.json") -Raw | ConvertFrom-Json
Check 'Failed remote dispatch records no actual source and forbids portal fallback' ($failed.state -eq 'Failed' -and $failed.Error -eq 'Test remoting unavailable' -and $null -eq $failed.actualSource -and $failed.portalFallbackAllowed -eq $false)
$cliResult = & (Join-Path $root 'src/Find-InstalledKB.ps1') -KB ''
Check 'Command entry returns InvalidInput without starting collection' ($cliResult.status -eq 'InvalidInput')
$cliResult = & (Join-Path $root 'src/Find-InstalledKB.ps1') -KB '5132688' -Execution local -Target 'OTHER-COMPUTER'
Check 'Command entry reports unverified target as UnableToVerify' ($cliResult.status -eq 'UnableToVerify' -and $null -eq $cliResult.installed -and $null -eq $cliResult.source)
foreach ($name in @('Api.psm1', 'Find-InstalledKB.ps1')) {
    Copy-Item -LiteralPath (Join-Path $root "src/$name") -Destination (Join-Path $fixtureRoot "src/$name")
}
Copy-Item -LiteralPath (Join-Path $root 'config.json') -Destination (Join-Path $fixtureRoot 'config.json')
# Replace only the staged fixture worker with a deliberately slow test worker.
'Start-Sleep -Seconds 30' | Set-Content (Join-Path $fixtureRoot 'src/Invoke-Job.ps1') -Encoding UTF8
$cliResult = & (Join-Path $fixtureRoot 'src/Find-InstalledKB.ps1') -KB '5132688' -TimeoutSeconds 5
Check 'Command deadline returns UnableToVerify without installed evidence' ($cliResult.status -eq 'UnableToVerify' -and $null -eq $cliResult.installed -and $cliResult.error -like '*deadline*' -and $cliResult.jobId)
$cancelled = Get-Content (Join-Path $fixtureRoot "jobs/$($cliResult.jobId).status.json") -Raw | ConvertFrom-Json
Check 'Cancelled lookup records a terminal Failed job' ($cancelled.state -eq 'Failed' -and $cancelled.Error -like '*deadline*' -and $cancelled.completedAt)
$checks | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $OutputDirectory 'kb-checks.json') -Encoding UTF8
$checks | Format-Table -AutoSize
Write-Output "Results: $(Join-Path $OutputDirectory 'kb-checks.json')"
