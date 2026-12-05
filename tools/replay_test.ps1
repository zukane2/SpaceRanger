# Run a deterministic input replay and fail unless the game reports completion.
# Example: powershell -File tools\replay_test.ps1 -Inputs fp-test.inputs -Video
param(
    [string]$Name = 'replay',
    [string]$BuildDirectory = '',
    [string]$Exe = 'SpaceRanger.exe',
    [string]$Inputs = 'fp-test.inputs',
    [hashtable]$Env = @{},
    [string]$FfmpegPath = '',
    [int]$MaxSeconds = 300,
    [switch]$Video,
    [switch]$Fullscreen
)
$ErrorActionPreference = 'Stop'
$Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
if ([IO.Path]::GetFileName($Name) -ne $Name -or [string]::IsNullOrWhiteSpace($Name)) {
    throw "Name must be a simple file-name component: $Name"
}
if ($MaxSeconds -lt 1) { throw 'MaxSeconds must be at least 1.' }
if ([IO.Path]::IsPathRooted($BuildDirectory)) {
    $Dir = (Resolve-Path $BuildDirectory).Path
}
elseif ($BuildDirectory) {
    $Dir = (Resolve-Path (Join-Path $Root $BuildDirectory)).Path
}
else {
    $Dir = Join-Path $Root 'build-native\Release'
}
$GamePath = if ([IO.Path]::IsPathRooted($Exe)) { $Exe } else { Join-Path $Dir $Exe }
$InputPath = if ([IO.Path]::IsPathRooted($Inputs)) { $Inputs } else { Join-Path $Dir $Inputs }
if (-not (Test-Path -LiteralPath $GamePath -PathType Leaf)) {
    throw "Game executable not found: $GamePath"
}
if (-not (Test-Path -LiteralPath $InputPath -PathType Leaf)) {
    throw "Replay input file not found: $InputPath"
}

$OutDir = Join-Path $Root 'build-native\replay-runs'
New-Item -ItemType Directory -Force $OutDir | Out-Null
$Stamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$Base = Join-Path $OutDir "$Name-$Stamp"
$Graphics = Join-Path $Dir 'spaceranger-config\graphics.json'
$GraphicsBackup = "$Graphics.replay-backup"
if ($Fullscreen -and -not (Test-Path -LiteralPath $Graphics -PathType Leaf)) {
    throw "Fullscreen replay requested but graphics config is missing: $Graphics"
}
if ($Video) {
    if ($FfmpegPath) {
        if (-not (Test-Path -LiteralPath $FfmpegPath -PathType Leaf)) {
            throw "ffmpeg not found: $FfmpegPath"
        }
    }
    else {
        $ffmpegCommand = Get-Command ffmpeg.exe -ErrorAction SilentlyContinue
        if (-not $ffmpegCommand) { throw 'Video capture requested but ffmpeg.exe is not on PATH; pass -FfmpegPath.' }
        $FfmpegPath = $ffmpegCommand.Source
    }
}

$managedEnv = @(
    'TS2_INPUT_RECORD', 'TS2_INPUT_REPLAY', 'TS2_REPLAY_EXIT',
    'TS2_TRANSITION_HARD_CUT', 'TS2_VISIBILITY_DIAGNOSTICS', 'TS2_DISPLAY_METRICS'
)
$envKeys = @($managedEnv + @($Env.Keys) | Select-Object -Unique)
$previousEnv = @{}
foreach ($key in $envKeys) {
    $previousEnv[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
}
$game = $null
$rec = $null
$graphicsBackedUp = $false
try {
    [Environment]::SetEnvironmentVariable('TS2_INPUT_RECORD', '', 'Process')
    [Environment]::SetEnvironmentVariable('TS2_INPUT_REPLAY', $InputPath, 'Process')
    [Environment]::SetEnvironmentVariable('TS2_REPLAY_EXIT', '1', 'Process')
    [Environment]::SetEnvironmentVariable('TS2_TRANSITION_HARD_CUT', '1', 'Process')
    [Environment]::SetEnvironmentVariable('TS2_VISIBILITY_DIAGNOSTICS', '', 'Process')
    [Environment]::SetEnvironmentVariable('TS2_DISPLAY_METRICS', "$Base.metrics.csv", 'Process')
    foreach ($key in $Env.Keys) {
        [Environment]::SetEnvironmentVariable($key, [string]$Env[$key], 'Process')
    }

    if ($Fullscreen) {
        Copy-Item $Graphics $GraphicsBackup -Force
        $graphicsBackedUp = $true
        $graphicsText = [IO.File]::ReadAllText($Graphics)
        if ($graphicsText -notmatch '"wm_option"\s*:') {
            throw "graphics.json does not contain wm_option: $Graphics"
        }
        $graphicsText = [regex]::Replace(
            $graphicsText,
            '"wm_option"\s*:\s*"[^"]*"',
            '"wm_option": "Fullscreen"',
            1
        )
        [IO.File]::WriteAllText($Graphics, $graphicsText, (New-Object Text.UTF8Encoding($false)))
    }

    # Keep other windows from covering desktop capture during the replay.
    (New-Object -ComObject Shell.Application).MinimizeAll()
    Start-Sleep -Milliseconds 800
    $startArgs = @{
        FilePath = $GamePath
        WorkingDirectory = $Dir
        PassThru = $true
        RedirectStandardError = "$Base.log"
        RedirectStandardOutput = "$Base.out.log"
    }
    $game = Start-Process @startArgs

    if ($Video) {
        Start-Sleep -Seconds 3
        $recArgs = @{
            FilePath = $FfmpegPath
            PassThru = $true
            WindowStyle = 'Hidden'
            RedirectStandardError = "$Base.ffmpeg.log"
            ArgumentList = @(
                '-y', '-loglevel', 'error', '-f', 'lavfi', '-i', 'ddagrab=framerate=60,hwdownload,format=bgra',
                '-t', "$($MaxSeconds + 5)", '-vf', 'scale=960:-2', '-c:v', 'libx264',
                '-preset', 'ultrafast', '-crf', '20', '-pix_fmt', 'yuv420p', "$Base.mkv"
            )
        }
        $rec = Start-Process @recArgs
    }

    $deadline = (Get-Date).AddSeconds($MaxSeconds)
    while (-not $game.HasExited -and (Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 250
        $game.Refresh()
    }
    if (-not $game.HasExited) {
        Stop-Process -Id $game.Id -Force -ErrorAction SilentlyContinue
        throw "Replay timed out after $MaxSeconds seconds. See $Base.log"
    }
    $game.WaitForExit()
    if ($game.ExitCode -ne 0) {
        throw "SpaceRanger exited with code $($game.ExitCode). See $Base.log"
    }

    $logText = if (Test-Path "$Base.log") { [IO.File]::ReadAllText("$Base.log") } else { '' }
    if ($logText -notmatch 'TS2 INPUT: replay finished at frame ') {
        throw "Process exited without the replay-complete marker; replay is not considered successful. See $Base.log"
    }
    $metricsPath = "$Base.metrics.csv"
    if (-not (Test-Path -LiteralPath $metricsPath -PathType Leaf) -or (Get-Item $metricsPath).Length -eq 0) {
        throw "Replay completed but no display metrics were written: $metricsPath"
    }
    "RESULT=PASS"
    "METRICS=$metricsPath"
    "LOG=$Base.log"
    if ($Video) { "VIDEO=$Base.mkv" }
}
finally {
    if ($game -and -not $game.HasExited) {
        Stop-Process -Id $game.Id -Force -ErrorAction SilentlyContinue
    }
    if ($rec -and -not $rec.HasExited) {
        $recDeadline = (Get-Date).AddSeconds(15)
        while (-not $rec.HasExited -and (Get-Date) -lt $recDeadline) {
            Start-Sleep -Milliseconds 250
            $rec.Refresh()
        }
        if (-not $rec.HasExited) { Stop-Process -Id $rec.Id -Force -ErrorAction SilentlyContinue }
    }
    if ($graphicsBackedUp -and (Test-Path -LiteralPath $GraphicsBackup)) {
        Copy-Item $GraphicsBackup $Graphics -Force
        Remove-Item $GraphicsBackup -Force
    }
    foreach ($key in $previousEnv.Keys) {
        [Environment]::SetEnvironmentVariable($key, $previousEnv[$key], 'Process')
    }
}
