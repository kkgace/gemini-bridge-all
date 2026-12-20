[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('status', 'logs', 'start', 'stop', 'restart', 'verify', 'uninstall', 'help')]
    [string]$Command = 'help',
    [Parameter(Position = 1)]
    [string]$Origin = ''
)

$ErrorActionPreference = 'Stop'
$taskNames = @('GeminiBridge-Serve', 'GeminiBridge-Tunnel')
$logsDir = Join-Path $env:LOCALAPPDATA 'GeminiBridge\logs'

function Show-Usage {
    @'
Usage: manage.ps1 <command> [origin_url]

Commands:
  status                 Show Scheduled Task states and local listeners
  logs                   Tail serve.log and tunnel.log
  start                  Start both Scheduled Tasks
  stop                   Stop both Scheduled Tasks and loop processes
  restart                Restart both Scheduled Tasks
  verify <origin_url>    Test public HTTPS /mcp and OAuth metadata endpoints
  uninstall              Stop and unregister both Scheduled Tasks
'@ | Write-Host
}

function Stop-BridgeTasksAndProcs {
    foreach ($name in $taskNames) {
        if (Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue) {
            Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
        }
    }
    $procs = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
        ($_.CommandLine -match 'run-serve-loop\.ps1|run-tunnel-loop\.ps1|run-bridge-loop\.py') -or
        ($_.Name -eq 'gemini-bridge.exe' -and $_.CommandLine -match '\bserve\b') -or
        ($_.Name -eq 'python.exe' -and $_.CommandLine -match 'gemini_bridge\.cli\s+serve')
    }
    foreach ($p in $procs) {
        Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
    }
}

switch ($Command) {
    'status' {
        Get-ScheduledTask -TaskName $taskNames -ErrorAction SilentlyContinue |
            Select-Object TaskName, State | Format-Table -AutoSize
        Write-Host '--- Local listeners (47645-47655) ---'
        $listeners = Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
            Where-Object { $_.LocalPort -ge 47645 -and $_.LocalPort -le 47655 }
        if ($listeners) {
            $listeners | Select-Object LocalAddress, LocalPort, OwningProcess | Format-Table -AutoSize
        } else {
            Write-Host 'No local listeners on 47645-47655.'
        }
    }
    'logs' {
        $files = @((Join-Path $logsDir 'serve.log'), (Join-Path $logsDir 'tunnel.log')) |
            Where-Object { Test-Path -LiteralPath $_ }
        if (!$files) {
            Write-Host "No log files found under $logsDir"
            exit 0
        }
        Get-Content -Path $files -Tail 30 -Wait
    }
    'start' {
        foreach ($name in $taskNames) {
            Start-ScheduledTask -TaskName $name
        }
        Start-Sleep -Seconds 2
        Get-ScheduledTask -TaskName $taskNames | Select-Object TaskName, State | Format-Table -AutoSize
    }
    'stop' {
        Stop-BridgeTasksAndProcs
        Write-Host 'Stopped GeminiBridge-Serve and GeminiBridge-Tunnel.'
    }
    'restart' {
        Stop-BridgeTasksAndProcs
        Start-Sleep -Seconds 1
        foreach ($name in $taskNames) {
            Start-ScheduledTask -TaskName $name
        }
        Start-Sleep -Seconds 2
        Get-ScheduledTask -TaskName $taskNames | Select-Object TaskName, State | Format-Table -AutoSize
    }
    'verify' {
        $Origin = $Origin.Trim().TrimEnd('/')
        if ($Origin -notmatch '^https://') {
            throw 'Usage: manage.ps1 verify https://your-domain.example'
        }
        Write-Host "=== GET $Origin/mcp (expect 401) ==="
        try {
            $r1 = Invoke-WebRequest -UseBasicParsing -Uri "$Origin/mcp" -TimeoutSec 10
            Write-Host "HTTP $($r1.StatusCode)"
        } catch [System.Net.WebException] {
            if ($_.Exception.Response) {
                $resp = $_.Exception.Response
                Write-Host "HTTP $([int]$resp.StatusCode) $($resp.StatusDescription)"
                Write-Host "WWW-Authenticate: $($resp.Headers['WWW-Authenticate'])"
                $resp.Close()
            } else {
                throw
            }
        }
        Write-Host "=== GET $Origin/.well-known/oauth-protected-resource/mcp (expect 200) ==="
        $r2 = Invoke-WebRequest -UseBasicParsing -Uri "$Origin/.well-known/oauth-protected-resource/mcp" -TimeoutSec 10
        Write-Host "HTTP $($r2.StatusCode)"
        Write-Host $r2.Content
    }
    'uninstall' {
        Stop-BridgeTasksAndProcs
        foreach ($name in $taskNames) {
            if (Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue) {
                Unregister-ScheduledTask -TaskName $name -Confirm:$false
            }
        }
        Write-Host 'Unregistered GeminiBridge-Serve and GeminiBridge-Tunnel.'
    }
    default {
        Show-Usage
    }
}
