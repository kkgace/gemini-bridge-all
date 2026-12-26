[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('status', 'logs', 'start', 'stop', 'restart', 'verify', 'uninstall', 'help')]
    [string]$Command = 'help',
    [Parameter(Position = 1)]
    [string]$Origin = ''
)

$ErrorActionPreference = 'Stop'
$taskNames = @('GeminiBridge-Serve', 'GeminiBridge-Tunnel', 'GeminiBridge-Health')
$stateDir = Join-Path $env:LOCALAPPDATA 'GeminiBridge'
$logsDir = Join-Path $stateDir 'logs'
$lastVerifyPath = Join-Path $logsDir 'last-verify.json'
$healthStatusPath = Join-Path $logsDir 'health-status.json'

function Show-Usage {
    @'
Usage: manage.ps1 <command> [origin_url]

Commands:
  status                 Show scheduled tasks, loop processes, listening PID, and last verify
  logs                   Tail serve.log, tunnel.log, and health.log
  start                  Start Scheduled Tasks
  stop                   Stop Scheduled Tasks and loop processes
  restart                Restart Scheduled Tasks
  verify <origin_url>    Test public HTTPS /mcp and OAuth metadata endpoints
  uninstall              Stop and unregister Scheduled Tasks
'@ | Write-Host
}

function Get-NormalizedCommandLine([string]$CommandLine) {
    if ([string]::IsNullOrWhiteSpace($CommandLine)) { return '' }
    return (($CommandLine -replace '["'']', ' ') -replace '\s+', ' ').Trim()
}

function Get-BridgeLoopProcesses {
    Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
        $cmd = Get-NormalizedCommandLine $_.CommandLine
        ($cmd -match 'run-serve-loop\.ps1|run-tunnel-loop\.ps1|run-health-loop\.ps1|run-bridge-loop\.py') -or
        ($_.Name -eq 'gemini-bridge.exe' -and $cmd -match '\b(serve|health|ssh-tunnel)\b') -or
        ($_.Name -match '^pythonw?\.exe$' -and $cmd -match 'gemini_bridge\.cli\s+(serve|health|ssh-tunnel)') -or
        ($_.Name -eq 'ssh.exe' -and $cmd -match '(^|\s)-N(\s|$)' -and $cmd -match '(^|\s)-T(\s|$)')
    }
}

function Stop-BridgeTasksAndProcs {
    foreach ($name in $taskNames) {
        if (Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue) {
            Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
        }
    }
    foreach ($p in @(Get-BridgeLoopProcesses)) {
        Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
    }
}

function Get-RuntimePort {
    $runtimePath = Join-Path $stateDir 'runtime.json'
    if (Test-Path -LiteralPath $runtimePath) {
        try {
            $runtime = Get-Content -LiteralPath $runtimePath -Raw -Encoding utf8 | ConvertFrom-Json
            if ($runtime.port) { return [int]$runtime.port }
        } catch {
        }
    }
    return $null
}

switch ($Command) {
    'status' {
        Write-Host '--- Scheduled tasks ---'
        $tasks = @(Get-ScheduledTask -TaskName $taskNames -ErrorAction SilentlyContinue)
        if ($tasks.Count) {
            $tasks | Select-Object TaskName, State | Format-Table -AutoSize
        } else {
            Write-Host 'No GeminiBridge scheduled tasks found.'
        }

        Write-Host '--- Loop / service processes ---'
        $procs = @(Get-BridgeLoopProcesses)
        if ($procs.Count) {
            $procs | Select-Object ProcessId, Name, CommandLine | Format-Table -Wrap -AutoSize
        } else {
            Write-Host 'No serve, tunnel, or health loop processes found.'
        }

        Write-Host '--- Local listeners ---'
        $runtimePort = Get-RuntimePort
        $listeners = Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
            Where-Object {
                ($_.LocalPort -ge 47645 -and $_.LocalPort -le 47655) -or
                ($runtimePort -and $_.LocalPort -eq $runtimePort)
            }
        if ($listeners) {
            $listeners | Select-Object LocalAddress, LocalPort, OwningProcess | Format-Table -AutoSize
        } else {
            Write-Host 'No local listeners on 47645-47655 or the runtime.json port.'
        }

        Write-Host '--- Last verify ---'
        if (Test-Path -LiteralPath $lastVerifyPath) {
            Get-Content -LiteralPath $lastVerifyPath -Raw -Encoding utf8 | Write-Host
        } else {
            Write-Host "No last verify recorded at $lastVerifyPath"
        }

        Write-Host '--- Last health ---'
        if (Test-Path -LiteralPath $healthStatusPath) {
            Get-Content -LiteralPath $healthStatusPath -Raw -Encoding utf8 | Write-Host
        } else {
            Write-Host "No health snapshot recorded at $healthStatusPath"
        }
    }
    'logs' {
        $files = @(
            (Join-Path $logsDir 'serve.log'),
            (Join-Path $logsDir 'tunnel.log'),
            (Join-Path $logsDir 'health.log')
        ) | Where-Object { Test-Path -LiteralPath $_ }
        if (!$files) {
            Write-Host "No log files found under $logsDir"
            exit 0
        }
        Get-Content -Path $files -Tail 30 -Wait
    }
    'start' {
        foreach ($name in $taskNames) {
            if (Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue) {
                Start-ScheduledTask -TaskName $name
            }
        }
        Start-Sleep -Seconds 2
        Get-ScheduledTask -TaskName $taskNames -ErrorAction SilentlyContinue |
            Select-Object TaskName, State | Format-Table -AutoSize
    }
    'stop' {
        Stop-BridgeTasksAndProcs
        Write-Host 'Stopped GeminiBridge serve, tunnel, and health tasks.'
    }
    'restart' {
        Stop-BridgeTasksAndProcs
        Start-Sleep -Seconds 1
        foreach ($name in $taskNames) {
            if (Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue) {
                Start-ScheduledTask -TaskName $name
            }
        }
        Start-Sleep -Seconds 2
        Get-ScheduledTask -TaskName $taskNames -ErrorAction SilentlyContinue |
            Select-Object TaskName, State | Format-Table -AutoSize
    }
    'verify' {
        $Origin = $Origin.Trim().TrimEnd('/')
        if ($Origin -notmatch '^https://') {
            throw 'Usage: manage.ps1 verify https://your-domain.example'
        }
        if (!(Test-Path -LiteralPath $logsDir)) {
            New-Item -ItemType Directory -Force -Path $logsDir | Out-Null
        }
        $record = [ordered]@{
            checkedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
            origin = $Origin
            mcpStatus = $null
            wwwAuthenticate = $null
            metadataStatus = $null
            ok = $false
        }
        Write-Host "=== GET $Origin/mcp (expect 401) ==="
        try {
            $r1 = Invoke-WebRequest -UseBasicParsing -Uri "$Origin/mcp" -TimeoutSec 10
            Write-Host "HTTP $($r1.StatusCode)"
            $record.mcpStatus = [int]$r1.StatusCode
        } catch {
            $resp = $_.Exception.Response
            if ($resp) {
                $record.mcpStatus = [int]$resp.StatusCode
                $record.wwwAuthenticate = [string]$resp.Headers['WWW-Authenticate']
                Write-Host "HTTP $($record.mcpStatus) $($resp.StatusDescription)"
                Write-Host "WWW-Authenticate: $($record.wwwAuthenticate)"
                $resp.Close()
            } else {
                $record.error = $_.Exception.Message
                ($record | ConvertTo-Json) | Set-Content -LiteralPath $lastVerifyPath -Encoding utf8
                throw
            }
        }
        Write-Host "=== GET $Origin/.well-known/oauth-protected-resource/mcp (expect 200) ==="
        $r2 = Invoke-WebRequest -UseBasicParsing -Uri "$Origin/.well-known/oauth-protected-resource/mcp" -TimeoutSec 10
        Write-Host "HTTP $($r2.StatusCode)"
        Write-Host $r2.Content
        $record.metadataStatus = [int]$r2.StatusCode
        $record.ok = ($record.mcpStatus -eq 401 -and $record.wwwAuthenticate -and $record.metadataStatus -eq 200)
        ($record | ConvertTo-Json) | Set-Content -LiteralPath $lastVerifyPath -Encoding utf8
        if (-not $record.ok) {
            throw "Verify failed: expected /mcp 401 with WWW-Authenticate and metadata 200."
        }
    }
    'uninstall' {
        Stop-BridgeTasksAndProcs
        foreach ($name in $taskNames) {
            if (Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue) {
                Unregister-ScheduledTask -TaskName $name -Confirm:$false
            }
        }
        Write-Host 'Unregistered GeminiBridge serve, tunnel, and health tasks.'
    }
    default {
        Show-Usage
    }
}
