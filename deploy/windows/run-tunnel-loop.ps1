[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$SshHost,
    [Parameter(Mandatory = $true)][string]$LogFile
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

function Resolve-SshExe {
    $sysSsh = Join-Path $env:SystemRoot 'System32\OpenSSH\ssh.exe'
    if (Test-Path -LiteralPath $sysSsh) { return $sysSsh }
    $cmd = Get-Command ssh.exe -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source) { return $cmd.Source }
    return $null
}

$consecutive = 0
while ($true) {
    Rotate-LogIfLarge -Path $LogFile
    $sshExe = Resolve-SshExe
    if (!$sshExe) {
        Write-PlainLog -Path $LogFile -Message 'Failure: missing interpreter: OpenSSH ssh.exe not found. Install Windows OpenSSH Client optional feature.'
        Start-Sleep -Seconds 5
        continue
    }
    $sshArgs = @(
        '-N', '-T',
        '-o', 'BatchMode=yes',
        '-o', 'ConnectTimeout=10',
        '-o', 'ServerAliveInterval=15',
        '-o', 'ServerAliveCountMax=3',
        '-o', 'ExitOnForwardFailure=yes',
        $SshHost
    )
    Write-PlainLog -Path $LogFile -Message "Starting: $sshExe $($sshArgs -join ' ')"
    $started = Get-Date
    $result = Invoke-LoggedNative -FilePath $sshExe -ArgumentList $sshArgs -LogFile $LogFile
    $ran = ((Get-Date) - $started).TotalSeconds
    $forwardFailed = Test-ForwardFailure -Text $result.Output
    $decision = Get-TunnelReconnectDelay -ConsecutiveForwardFailures $consecutive -ForwardFailed $forwardFailed -RanSeconds $ran
    $consecutive = [int]$decision.Failures
    $reason = if ($forwardFailed) { 'remote port forwarding failed' } else { "SSH tunnel exited with code $($result.ExitCode)" }
    Write-PlainLog -Path $LogFile -Message "$reason; reconnecting in $($decision.Delay)s..."
    Start-Sleep -Seconds ([int]$decision.Delay)
}
