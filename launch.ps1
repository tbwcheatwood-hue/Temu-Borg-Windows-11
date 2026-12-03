param(
    [switch]$NoBrowser
)

$ErrorActionPreference = 'Stop'

$RepoRoot = $PSScriptRoot
$LocalNodeDir = Join-Path $env:USERPROFILE '.local\node'
if (Test-Path -LiteralPath $LocalNodeDir) {
    $env:PATH = "$LocalNodeDir;$env:PATH"
}

$LogDir = Join-Path $env:LOCALAPPDATA 'temu-borg'
New-Item -ItemType Directory -Path $LogDir -Force | Out-Null

$DaemonExe = Join-Path $RepoRoot 'target\release\lm-swarm.exe'
$ConfigPath = Join-Path $RepoRoot 'lm-swarm.toml'
$FrontendDir = Join-Path $RepoRoot 'frontend'
$ViteBin = Join-Path $FrontendDir 'node_modules\vite\bin\vite.js'

$DaemonLog = Join-Path $LogDir 'daemon.log'
$DaemonErrLog = Join-Path $LogDir 'daemon.err.log'
$UiLog = Join-Path $LogDir 'ui.log'
$UiErrLog = Join-Path $LogDir 'ui.err.log'

$DaemonHealthUrl = 'http://127.0.0.1:8080/health'
$UiUrl = 'http://127.0.0.1:5173/'

function Show-FailureAndExit {
    param([string]$Message)
    if ($NoBrowser) {
        Write-Error "$Message (Logs: $LogDir)"
        exit 1
    }
    try {
        $shell = New-Object -ComObject WScript.Shell
        $null = $shell.Popup("$Message`n`nCheck logs in:`n$LogDir", 0, 'Temu Borg', 16)
    } catch {
        Write-Error "$Message (Logs: $LogDir)"
    }
    exit 1
}

function Test-Url {
    param([string]$Url)
    try {
        $resp = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 2
        return ($resp.StatusCode -ge 200 -and $resp.StatusCode -lt 300)
    } catch {
        return $false
    }
}

function Wait-ForUrl {
    param(
        [string]$Url,
        [int]$TimeoutSeconds
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        if (Test-Url -Url $Url) {
            return $true
        }
        Start-Sleep -Milliseconds 300
    }
    return $false
}

if (-not (Test-Path -LiteralPath $DaemonExe)) {
    Show-FailureAndExit "Daemon executable not found:`n$DaemonExe"
}

if (-not (Test-Path -LiteralPath $ConfigPath)) {
    & $DaemonExe --init-config $ConfigPath | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $ConfigPath)) {
        Show-FailureAndExit "Failed to initialize default config at:`n$ConfigPath"
    }
}

if (-not (Test-Url -Url $DaemonHealthUrl)) {
    Start-Process -FilePath $DaemonExe `
        -ArgumentList @('--config', "`"$ConfigPath`"") `
        -WorkingDirectory $RepoRoot `
        -WindowStyle Hidden `
        -RedirectStandardOutput $DaemonLog `
        -RedirectStandardError $DaemonErrLog | Out-Null

    if (-not (Wait-ForUrl -Url $DaemonHealthUrl -TimeoutSeconds 15)) {
        Show-FailureAndExit "Temu Borg daemon did not become healthy at $DaemonHealthUrl."
    }
}

if (-not (Test-Url -Url $UiUrl)) {
    if (-not (Test-Path -LiteralPath $ViteBin)) {
        Show-FailureAndExit "Vite entrypoint not found:`n$ViteBin`nRun 'npm install' in $FrontendDir."
    }

    $LocalNodeExe = Join-Path $LocalNodeDir 'node.exe'
    $NodeExe = if (Test-Path -LiteralPath $LocalNodeExe) {
        $LocalNodeExe
    } else {
        $cmd = Get-Command node -ErrorAction SilentlyContinue
        if ($cmd) { $cmd.Source } else { $null }
    }

    if (-not $NodeExe) {
        Show-FailureAndExit 'Node.js executable (node.exe) was not found.'
    }

    Start-Process -FilePath $NodeExe `
        -ArgumentList @("`"$ViteBin`"", '--host', '127.0.0.1', '--port', '5173') `
        -WorkingDirectory $FrontendDir `
        -WindowStyle Hidden `
        -RedirectStandardOutput $UiLog `
        -RedirectStandardError $UiErrLog | Out-Null

    if (-not (Wait-ForUrl -Url $UiUrl -TimeoutSeconds 25)) {
        Show-FailureAndExit "Temu Borg frontend did not become ready at $UiUrl."
    }
}

if (-not $NoBrowser) {
    Start-Process $UiUrl | Out-Null
}
