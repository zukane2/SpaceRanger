param([string]$Version = '0.1.0')
# Package the player executable and required runtime files only. The ROM,
# user configuration, diagnostic captures, and build intermediates stay out.
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$buildRoot = Join-Path $projectRoot 'build-native'
$source = Join-Path $buildRoot 'Release'
$name = "SpaceRanger-v$Version-windows-x64"
$packageRoot = Join-Path $buildRoot 'package'
$stage = Join-Path $packageRoot $name
$out = Join-Path $stage 'SpaceRanger'
$exeSource = Join-Path $source 'SpaceRanger.exe'
$requiredFiles = @(
    $exeSource,
    (Join-Path $projectRoot 'tools\release\README.txt'),
    (Join-Path $projectRoot 'tools\release\THIRD-PARTY-NOTICES.txt'),
    (Join-Path $projectRoot 'LICENSE'),
    (Join-Path $projectRoot 'tools\release\art\Fredoka-OFL.txt')
)
foreach ($file in $requiredFiles) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        throw "Missing release input: $file"
    }
}
foreach ($file in 'SDL2.dll', 'dxcompiler.dll', 'dxil.dll', 'freetype.dll') {
    $path = Join-Path $source $file
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Missing runtime dependency: $path"
    }
}
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Path $out -Force | Out-Null
Copy-Item $exeSource (Join-Path $out 'SpaceRanger.exe')
foreach ($file in 'SDL2.dll', 'dxcompiler.dll', 'dxil.dll', 'freetype.dll') {
    Copy-Item (Join-Path $source $file) (Join-Path $out $file)
}
# Only approved assets ship; do not copy the entire build asset directory.
$assetFiles = @(
    'InterVariable.ttf', 'NotoEmoji-Regular.ttf', 'recomp.rcss',
    'promptfont\promptfont.ttf', 'TS2Menu-Fredoka.ttf',
    'launcher-background.svg', 'launcher-logo.svg', 'launcher-moon.svg', 'launcher-rocket.svg'
)
foreach ($asset in $assetFiles) {
    $sourceAsset = Join-Path (Join-Path $source 'assets') $asset
    if (-not (Test-Path -LiteralPath $sourceAsset -PathType Leaf)) {
        throw "Missing runtime asset: $sourceAsset"
    }
    $destination = Join-Path (Join-Path $out 'assets') $asset
    New-Item -ItemType Directory -Path (Split-Path $destination) -Force | Out-Null
    Copy-Item $sourceAsset $destination
}

# Set the PE subsystem to Windows GUI, after checking the optional-header range.
$exe = Join-Path $out 'SpaceRanger.exe'
$bytes = [IO.File]::ReadAllBytes($exe)
if ($bytes.Length -lt 0x40) { throw 'Executable is too small to contain a PE header.' }
$pe = [BitConverter]::ToInt32($bytes, 0x3C)
if ($pe -lt 0 -or ($pe + 0x5E) -gt $bytes.Length) { throw 'PE header or optional header is truncated.' }
if ([BitConverter]::ToUInt32($bytes, $pe) -ne 0x4550) { throw 'Invalid PE signature.' }
$optionalHeaderMagic = [BitConverter]::ToUInt16($bytes, $pe + 0x18)
if ($optionalHeaderMagic -ne 0x20B) { throw ('Expected a PE32+ x64 executable; optional-header magic was 0x{0:X4}.' -f $optionalHeaderMagic) }
$bytes[$pe + 0x5C] = 2
$bytes[$pe + 0x5D] = 0
[IO.File]::WriteAllBytes($exe, $bytes)

Copy-Item (Join-Path $projectRoot 'tools\release\README.txt') (Join-Path $out 'README.txt')
Copy-Item (Join-Path $projectRoot 'tools\release\THIRD-PARTY-NOTICES.txt') (Join-Path $out 'THIRD-PARTY-NOTICES.txt')
Copy-Item (Join-Path $projectRoot 'LICENSE') (Join-Path $out 'LICENSE.txt')
Copy-Item (Join-Path $projectRoot 'tools\release\art\Fredoka-OFL.txt') (Join-Path (Join-Path $out 'assets') 'OFL-fonts.txt')

# Safety net: never ship ROMs, diagnostic memory dumps, logs, or symbols.
$bad = Get-ChildItem $out -Recurse -File | Where-Object {
    $_.Extension -in '.z64', '.n64', '.v64', '.bin', '.log', '.pdb' -or $_.Length -eq 12582912
}
if ($bad) { throw "Refusing to package prohibited files: $($bad.FullName -join ', ')" }

New-Item -ItemType Directory -Path $packageRoot -Force | Out-Null
$zip = Join-Path $packageRoot "$name.zip"
if (Test-Path $zip) { Remove-Item $zip -Force }
# Windows tar (bsdtar) writes standard "/" ZIP entry separators.
$tar = Join-Path $env:SystemRoot 'System32\tar.exe'
if (-not (Test-Path -LiteralPath $tar -PathType Leaf)) { throw "Windows tar.exe was not found: $tar" }
& $tar -a -c -f $zip -C $stage SpaceRanger
if ($LASTEXITCODE -ne 0) { throw "tar failed: $LASTEXITCODE" }
Get-ChildItem $out -Recurse -File |
    Select-Object @{n='File';e={$_.FullName.Substring($out.Length + 1)}}, Length |
    Format-Table -AutoSize | Out-String
"ZIP=$zip  $((Get-Item $zip).Length) bytes"
"SHA256=$((Get-FileHash $zip).Hash)"
