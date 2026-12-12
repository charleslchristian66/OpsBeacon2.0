[CmdletBinding()]
param([string]$BaseUrl = 'http://127.0.0.1:8097', [string]$OutputDirectory = (Join-Path ([IO.Path]::GetTempPath()) 'OpsBeacon-KB-portal-checks'))
$ErrorActionPreference = 'Stop'
$checks = New-Object 'Collections.Generic.List[object]'
function Rejects($Name, $Body, $Headers, $Action = 'kbLookup') {
    $code = $null
    try {
        Invoke-WebRequest -UseBasicParsing "$BaseUrl/api/jobs/$Action" -Method Post -ContentType 'application/json' -Body ($Body |
                ConvertTo-Json) -Headers $Headers -TimeoutSec 20 |
                Out-Null
    } catch {
        $code = [int]$_.Exception.Response.StatusCode
    }
    if ($code -ne 400) {
        throw "FAILED: $Name (HTTP $code)"
    }
    $checks.Add([pscustomobject]@{
            name = $Name
            passed = $true
        })
}
$info = Invoke-RestMethod "$BaseUrl/api/config" -TimeoutSec 20
$body = @{
    target = $info.target
    execution = 'local'
    kbNumber = 'KB5132688'
}
Rejects 'KB route requires custom header' $body @{}
Rejects 'KB route rejects cross-origin mutation' $body @{
    'X-OpsBeacon-Live' = '1'
    Origin = 'http://untrusted.invalid'
}
$bad = $body.Clone()
$bad.target = 'OTHER-COMPUTER'
Rejects 'KB route rejects redirected local identity' $bad @{
    'X-OpsBeacon-Live' = '1'
}
Rejects 'Unknown public action rejected' $body @{
    'X-OpsBeacon-Live' = '1'
} 'unknown'
New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
$checks |
    ConvertTo-Json |
    Set-Content -LiteralPath (Join-Path $OutputDirectory 'kb-portal-api-checks.json') -Encoding UTF8
$checks | Format-Table -AutoSize
