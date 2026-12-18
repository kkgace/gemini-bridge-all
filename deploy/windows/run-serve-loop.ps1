[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$BridgeExe,
    [int]$Port = 47645,
    [Parameter(Mandatory = $true)][string]$Origin,
    [Parameter(Mandatory = $true)][string]$LogFile
)

$ErrorActionPreference = 'Continue'
$logDir = Split-Path -Parent $LogFile
if ($logDir -and !(Test-Path -LiteralPath $logDir)) {
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null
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

while ($true) {
    Rotate-LogIfLarge -Path $LogFile
    $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    "[$ts] Starting: $BridgeExe serve --port $Port --origin $Origin" | Out-File -FilePath $LogFile -Append -Encoding utf8
    try {
        & $BridgeExe serve --port $Port --origin $Origin 2>&1 | Out-File -FilePath $LogFile -Append -Encoding utf8
        $rc = $LASTEXITCODE
    } catch {
        $_ | Out-String | Out-File -FilePath $LogFile -Append -Encoding utf8
        $rc = -1
    }
    $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    "[$ts] Exited with code $rc; restarting in 5s..." | Out-File -FilePath $LogFile -Append -Encoding utf8
    Start-Sleep -Seconds 5
}
