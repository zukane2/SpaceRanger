# Stage the curated source tree for publication. ROM-derived code, local
# dependency checkouts, build outputs, and diagnostic captures are excluded.
$ErrorActionPreference = 'Stop'
$Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$Pub = Join-Path $Root 'build-native\public-repo'
$Origin = (& git -C $Root remote get-url origin 2>$null)
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($Origin)) {
    throw 'Could not determine the repository origin URL.'
}
$Origin = $Origin.Trim()
if (-not (Test-Path (Join-Path $Pub '.git') -PathType Container)) {
    if (Test-Path $Pub) {
        throw "Publication staging path exists but is not a Git checkout: $Pub"
    }
    New-Item -ItemType Directory -Path (Split-Path $Pub -Parent) -Force | Out-Null
    & git clone $Origin $Pub
    if ($LASTEXITCODE -ne 0) { throw "Could not clone repository origin: $Origin" }
}
else {
    & git -C $Pub remote set-url origin $Origin
    if ($LASTEXITCODE -ne 0) { throw 'Could not update the staging checkout origin.' }
}
Get-ChildItem $Pub -Force | Where-Object { $_.Name -ne '.git' } |
    Remove-Item -Recurse -Force

$files = @(
    '.gitignore', 'CMakeLists.txt', 'README.md', 'LICENSE', 'CONTRIBUTING.md',
    'rom\README.md', 'rsp\ts2_audio.toml',
    'config\toystory2.us.rev0.recomp.toml', 'config\toystory2.us.rev0.syms.toml',
    'config\toystory2.us.rev0.splat.auto.yaml', 'config\toystory2.us.rev0.splat.working.yaml',
    'tools\run_overlays_pass10.ps1', 'tools\audit_native_boundaries.py', 'tools\audit_text_as_functions.py',
    'tools\audit_unhandled_cache.py', 'tools\audit_lowmem_overlay_table.py', 'tools\map_lowmem_overlays.py',
    'tools\audit_func_80098B60.py', 'tools\audit_recomp_refs.py', 'tools\audit_project.py',
    'tools\test_input_replay_format.cpp',
    'tools\test_audio_rsp.cpp', 'tools\test_audio_pacing.cpp', 'tools\test_audio_replay.cpp',
    'tools\audio_rsp_scalar.cpp', 'tools\test_frame_matching.cpp', 'tools\test_ts2_projection.cpp',
    'tools\replay_test.ps1', 'tools\package_release.ps1', 'tools\export_dep_patches.ps1', 'tools\make_public_tree.ps1',
    'tools\release\README.txt', 'tools\release\THIRD-PARTY-NOTICES.txt',
    'tools\release\art\make_launcher_art.py', 'tools\release\art\Fredoka-OFL.txt'
)
$dirs = @('src', 'include', 'patches', '.github')
# Only approved assets are published (allowlist).
$assetFiles = @(
    'InterVariable.ttf', 'NotoEmoji-Regular.ttf', 'recomp.rcss',
    'promptfont\promptfont.ttf', 'TS2Menu-Fredoka.ttf',
    'launcher-background.svg', 'launcher-logo.svg', 'launcher-moon.svg', 'launcher-rocket.svg'
)
foreach ($asset in $assetFiles) { $files += "assets\$asset" }
foreach ($file in $files) {
    $source = Join-Path $Root $file
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
        throw "Missing curated publication input: $source"
    }
    $destination = Join-Path $Pub $file
    New-Item -ItemType Directory -Path (Split-Path $destination) -Force | Out-Null
    Copy-Item $source $destination
}
foreach ($directory in $dirs) {
    $source = Join-Path $Root $directory
    $destination = Join-Path $Pub $directory
    Copy-Item $source $destination -Recurse
}
Get-ChildItem $Pub -Recurse -File -Include '*.bak*', '*_backup', '*.orig', '*.rej', '*.before-*' |
    Remove-Item -Force
# Only the current dependency snapshots belong in the public tree.
Get-ChildItem (Join-Path $Pub 'patches\deps') -Filter 'ts2-*.patch' -File -ErrorAction SilentlyContinue |
    Remove-Item -Force
New-Item -ItemType Directory (Join-Path $Pub 'docs') -Force | Out-Null
Copy-Item (Join-Path $Root 'docs\BUILDING.md') (Join-Path $Pub 'docs\BUILDING.md')

# Safety net: no ROM images, generated recomp output, executables, or large binaries.
$bad = Get-ChildItem $Pub -Recurse -File -Force | Where-Object {
    $_.FullName -notlike "$Pub\.git\*" -and (
        $_.Extension -in '.z64', '.n64', '.v64', '.bin', '.exe', '.dll' -or
        $_.Name -like 'funcs_*.c' -or $_.Length -gt 2MB)
}
if ($bad) { throw "Refusing publication tree contents: $($bad.FullName -join ', ')" }
& git -C $Pub add -A
if ($LASTEXITCODE -ne 0) { throw 'Could not stage the curated public tree.' }
$staged = (& git -C $Pub status --short | Measure-Object).Count
"Staged files: $staged"
"Origin: $Origin"
