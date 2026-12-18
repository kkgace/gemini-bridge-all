[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$SshHost,
    [Parameter(Mandatory = $true)][string]$LogFile
)

$ErrorActionPreference = 'Continue'
$logDir = Split-Path -Parent $LogFile
if ($logDir -and !(Test-Path -LiteralPath $logDir)) {
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null
}

function Resolve-SshExe {
    $sysSsh = Join-Path $env:SystemRoot 'System32\OpenSSH\ssh.exe'
    if (Test-Path -LiteralPath $sysSsh) { return $sysSsh }
    $cmd = Get-Command ssh.exe -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source) { return $cmd.Source }
    throw 'OpenSSH ssh.exe not found. Install Windows OpenSSH Client optional feature.'
}

function Rotate-LogIfLarge([string]$Path, [long]$MaxBytes = 5242880) {
    if (Test-Path -LiteralPath $Path) {
        $item = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
        if ($item -and $item.Length -gt $MaxBytes) {
            $bak = "$Path.1"
            if (Test-Path -LiteralPath $bak) { Remove-Item -LiteralPath $bak -Force -ErrorAction SilentlyContinue }
            Move-Item -LiteralPath $Path -Destination $bak -Force -ErrorAction SilentlyContinue
        }
    }
}

$sshExe = Resolve-SshExe
$sshArgs = @(
    '-N', '-T',
    '-o', 'BatchMode=yes',
    '-o', 'ConnectTimeout=10',
    '-o', 'ServerAliveInterval=15',
    '-o', 'ServerAliveCountMax=3',
    '-o', 'ExitOnForwardFailure=yes',
    $SshHost
)

while ($true) {
    Rotate-LogIfLarge -Path $LogFile
    $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    "[$ts] Starting: $sshExe $($sshArgs -join ' ')" | Out-File -FilePath $LogFile -Append -Encoding utf8
    try {
        & $sshExe @sshArgs 2>&1 | Out-File -FilePath $LogFile -Append -Encoding utf8
        $rc = $LASTEXITCODE
    } catch {
        $_ | Out-String | Out-File -FilePath $LogFile -Append -Encoding utf8
        $rc = -1
    }
    $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    "[$ts] SSH tunnel exited with code $rc; reconnecting in 5s..." | Out-File -FilePath $LogFile -Append -Encoding utf8
    Start-Sleep -Seconds 5
}
