[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$BridgeExe,
    [int]$Port = 47645,
    [Parameter(Mandatory = $true)][string]$Origin,
    [Parameter(Mandatory = $true)][string]$LogFile,
    [string]$SshHost = ''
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

while ($true) {
    Rotate-LogIfLarge -Path $LogFile
    if (!(Test-Path -LiteralPath $BridgeExe)) {
        Write-PlainLog -Path $LogFile -Message "Failure: missing interpreter: $BridgeExe"
        Start-Sleep -Seconds 5
        continue
    }
    $argList = @('serve', '--port', "$Port", '--origin', $Origin)
    if ($SshHost) { $argList += @('--ssh-host', $SshHost) }
    Write-PlainLog -Path $LogFile -Message "Starting: $BridgeExe $($argList -join ' ')"
    $result = Invoke-LoggedNative -FilePath $BridgeExe -ArgumentList $argList -LogFile $LogFile
    $kind = Get-ServeFailureKind -Text $result.Output -ExitCode $result.ExitCode
    Write-PlainLog -Path $LogFile -Message "Failure: $kind; exited with code $($result.ExitCode); restarting in 5s..."
    Start-Sleep -Seconds 5
}
