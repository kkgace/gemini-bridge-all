[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$BridgeExe,
    [int]$Port = 47645,
    [Parameter(Mandatory = $true)][string]$Origin,
    [Parameter(Mandatory = $true)][string]$SshHost,
    [Parameter(Mandatory = $true)][string]$LogFile,
    [string]$StatusFile = ''
)

$ErrorActionPreference = 'Continue'
$common = Join-Path $PSScriptRoot 'loop-common.ps1'
if (!(Test-Path -LiteralPath $common)) {
    throw "Missing $common"
}
. $common

$logDir = Split-Path -Parent $LogFile
if ($logDir -and !(Test-Path -LiteralPath $logDir)) {
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null
}
if (-not $StatusFile) {
    $StatusFile = Join-Path $logDir 'health-status.json'
}

while ($true) {
    Rotate-LogIfLarge -Path $LogFile
    if (!(Test-Path -LiteralPath $BridgeExe)) {
        Write-PlainLog -Path $LogFile -Message "Failure: missing interpreter: $BridgeExe"
        Start-Sleep -Seconds 5
        continue
    }
    $argList = @(
        'health', '--supervise',
        '--port', "$Port",
        '--origin', $Origin,
        '--ssh-host', $SshHost,
        '--log-file', $LogFile,
        '--status-file', $StatusFile
    )
    Write-PlainLog -Path $LogFile -Message "Starting: $BridgeExe $($argList -join ' ')"
    $result = Invoke-LoggedNative -FilePath $BridgeExe -ArgumentList $argList -LogFile $LogFile
    Write-PlainLog -Path $LogFile -Message "Health supervisor exited with code $($result.ExitCode); restarting in 5s..."
    Start-Sleep -Seconds 5
}
