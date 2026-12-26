# Shared helpers for Gemini Bridge Windows resident loops.
# Dot-source this file from run-*-loop.ps1.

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

function Write-PlainLog([string]$Path, [string]$Message) {
    $dir = Split-Path -Parent $Path
    if ($dir -and !(Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $line = "[$ts] $Message"
    $utf8 = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::AppendAllText($Path, $line + [Environment]::NewLine, $utf8)
}

function ConvertTo-NativeArgumentString([string[]]$ArgumentList) {
    $parts = foreach ($arg in $ArgumentList) {
        if ($null -eq $arg) { continue }
        $text = [string]$arg
        $escaped = $text -replace '(\\*)"', '$1$1\"'
        $escaped = $escaped -replace '(\\+)$', '$1$1'
        '"' + $escaped + '"'
    }
    return ($parts -join ' ')
}

function Invoke-LoggedNative {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$ArgumentList = @(),
        [Parameter(Mandatory = $true)][string]$LogFile
    )
    if (!(Test-Path -LiteralPath $FilePath)) {
        Write-PlainLog -Path $LogFile -Message "Failure: missing interpreter: $FilePath"
        return @{ ExitCode = 127; Output = "missing interpreter: $FilePath" }
    }
    $proc = $null
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $FilePath
        $psi.Arguments = ConvertTo-NativeArgumentString $ArgumentList
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        $proc = New-Object System.Diagnostics.Process
        $proc.StartInfo = $psi
        [void]$proc.Start()
        $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
        $stderrTask = $proc.StandardError.ReadToEndAsync()
        $proc.WaitForExit()
        $text = [string]$stdoutTask.Result + [string]$stderrTask.Result
        if ($text) {
            $utf8 = New-Object System.Text.UTF8Encoding $false
            [System.IO.File]::AppendAllText($LogFile, $text, $utf8)
            if (-not ($text.EndsWith("`n"))) {
                [System.IO.File]::AppendAllText($LogFile, [Environment]::NewLine, $utf8)
            }
        }
        return @{ ExitCode = [int]$proc.ExitCode; Output = $text }
    } catch {
        $msg = $_.Exception.Message
        Write-PlainLog -Path $LogFile -Message "Launch error: $msg"
        return @{ ExitCode = -1; Output = $msg }
    } finally {
        if ($proc) { $proc.Dispose() }
    }
}

function Get-ServeFailureKind([string]$Text, [int]$ExitCode) {
    $blob = ("$Text").ToLowerInvariant()
    if ($ExitCode -eq 127 -or $blob -match 'missing interpreter') { return 'missing interpreter' }
    if ($blob -match 'lock conflict|instance lock') { return 'lock conflict' }
    if ($blob -match 'bad origin|https origin|loopback url') { return 'bad origin' }
    if ($blob -match 'forward mismatch') { return 'forward mismatch' }
    if ($blob -match 'port conflict|address already in use|only one usage of each socket address|winerror 10048|winerror 10013|\[errno 98\]|\[errno 48\]') {
        return 'port conflict'
    }
    return 'serve exited'
}

function Test-ForwardFailure([string]$Text) {
    return ("$Text") -match 'remote port forwarding failed'
}

function Get-TunnelReconnectDelay {
    param(
        [int]$ConsecutiveForwardFailures,
        [bool]$ForwardFailed,
        [double]$RanSeconds,
        [int]$BaseSeconds = 5,
        [int]$CapSeconds = 300
    )
    if ($RanSeconds -ge 60 -and -not $ForwardFailed) {
        return @{ Delay = $BaseSeconds; Failures = 0 }
    }
    if (-not $ForwardFailed) {
        return @{ Delay = $BaseSeconds; Failures = 0 }
    }
    $failures = $ConsecutiveForwardFailures + 1
    $delay = [Math]::Min($BaseSeconds * [Math]::Pow(2, $failures - 1), $CapSeconds)
    return @{ Delay = [int]$delay; Failures = $failures }
}
