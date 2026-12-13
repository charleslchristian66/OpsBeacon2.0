[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ZipPath,
    [Parameter(Mandatory = $true)][string]$StagingDirectory,
    [Parameter(Mandatory = $true)][string]$ExtractionDirectory,
    [switch]$UseExistingExtraction,
    [ValidateRange(1024, 65535)][int]$Port = 8097
)
$ErrorActionPreference = 'Stop'
if ((Test-Path -LiteralPath $ExtractionDirectory) -and -not $UseExistingExtraction) {
    throw 'Use a new extraction directory, or explicitly validate an existing extraction.'
}
if (-not $UseExistingExtraction) {
    New-Item -ItemType Directory -Path $ExtractionDirectory | Out-Null
}
# Reproduce Windows download provenance, then use Explorer's own ZIP extraction.
Set-Content -LiteralPath $ZipPath -Stream Zone.Identifier -Value "[ZoneTransfer]`r`nZoneId=3" -Encoding ASCII
if (-not $UseExistingExtraction) {
    $shell = New-Object -ComObject Shell.Application
    $archive = $shell.NameSpace([IO.Path]::GetFullPath($ZipPath))
    $destination = $shell.NameSpace([IO.Path]::GetFullPath($ExtractionDirectory))
    if (-not $archive -or -not $destination) {
        throw 'Explorer ZIP namespaces are unavailable.'
    }
    $destination.CopyHere($archive.Items(), 1556)
}
$manifest = Get-Content (Join-Path $StagingDirectory 'staged-hashes.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$root = Join-Path $ExtractionDirectory 'OpsBeacon-Live'
$deadline = [datetime]::UtcNow.AddMinutes(10)
do {
    Start-Sleep -Milliseconds 500
    $files = @(Get-ChildItem -LiteralPath $root -Recurse -File -ErrorAction SilentlyContinue)
}while ($files.Count -lt $manifest.Count -and [datetime]::UtcNow -lt $deadline)
if ($files.Count -ne $manifest.Count) {
    throw 'Explorer extraction file count does not match the stage.'
}
foreach ($entry in $manifest) {
    if ((Get-FileHash -LiteralPath (Join-Path $root $entry.path) -Algorithm SHA256).Hash -ne $entry.sha256) {
        throw "Extracted hash mismatch: $($entry.path)"
    }
}
$code = @($files | Where-Object {
        $_.Extension -in '.ps1', '.psm1', '.psd1', '.dll'
    })
$inherited = @($code | Where-Object {
        Get-Item -LiteralPath $_.FullName -Stream Zone.Identifier -ErrorAction SilentlyContinue
    }).Count
# Some Windows Explorer versions do not propagate the ZIP zone. Enforce the
# reported blocked-DLL condition so this remains a meaningful regression test.
foreach ($file in $code) {
    Set-Content -LiteralPath $file.FullName -Stream Zone.Identifier -Value "[ZoneTransfer]`r`nZoneId=3" -Encoding ASCII
}
$beforePolicy = Get-ExecutionPolicy -List | Out-String
$dll = Join-Path $root 'vendor/Pode/2.13.4/Libs/netstandard2.0/Pode.dll'
$beforeHash = (Get-FileHash -LiteralPath $dll -Algorithm SHA256).Hash
$out = Join-Path $ExtractionDirectory 'launcher.stdout.log'
$err = Join-Path $ExtractionDirectory 'launcher.stderr.log'
# Invoke the distributed CMD launcher, including its process-local Bypass option.
$process = Start-Process -FilePath $env:ComSpec -ArgumentList @('/d', '/c', ('""' + (Join-Path $root 'Start-OpsBeacon.cmd') + '" -Port ' + $Port + '"')) -WorkingDirectory $root -WindowStyle Hidden -RedirectStandardOutput $out -RedirectStandardError $err -PassThru
$deadline = [datetime]::UtcNow.AddSeconds(60)
$info = $null
do {
    Start-Sleep -Milliseconds 500
    try {
        $info = Invoke-RestMethod "http://127.0.0.1:$Port/api/config" -TimeoutSec 2
    } catch {
    }
}while (-not $info -and [datetime]::UtcNow -lt $deadline)
if (-not $info) {
    throw "Launcher did not start. Read $out and $err"
}
if ($info.mode -ne 'live' -or $info.target -ne [Environment]::MachineName) {
    throw 'Unexpected portal identity.'
}
if ((Get-FileHash -LiteralPath $dll -Algorithm SHA256).Hash -ne $beforeHash) {
    throw 'Startup changed DLL bytes.'
}
if (Get-Item -LiteralPath $dll -Stream Zone.Identifier -ErrorAction SilentlyContinue) {
    throw 'DLL remains blocked.'
}
if ((Get-ExecutionPolicy -List | Out-String) -ne $beforePolicy) {
    throw 'Startup changed persistent execution policy.'
}
$result = [pscustomobject]@{
    passed = $true
    zipSHA256 = (Get-FileHash -LiteralPath $ZipPath -Algorithm SHA256).Hash
    extractedFiles = $files.Count
    explorerInheritedBlockedCodeFiles = $inherited
    explicitlyBlockedCodeFiles = $code.Count
    dllBytesPreserved = $true
    executionPoliciesUnchanged = $true
    root = $root
    baseUrl = "http://127.0.0.1:$Port"
    launcherProcessId = $process.Id
    browserDownloadVerified = $false
}
$result | ConvertTo-Json | Set-Content (Join-Path $ExtractionDirectory 'startup-results.json') -Encoding UTF8
$result
# Leave this isolated portal running for live assessment and browser checks.
# Stop it afterwards with this extracted deployment's Stop-OpsBeacon.ps1 -Port.
