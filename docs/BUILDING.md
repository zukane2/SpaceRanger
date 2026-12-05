# Building SpaceRanger

The build currently targets Windows 10/11 x64. The project can be cloned or
copied to any local directory; development scripts resolve paths from the
repository location instead of assuming a fixed drive or checkout path.

Nothing derived from the ROM is committed. Generate the recompiled game code
from your own supported Toy Story 2 ROM for each build.

## Requirements

- Windows 10/11 x64
- Visual Studio 2022 with the "Desktop development with C++" workload
- CMake 3.20 or newer and Git
- Python 3.11 or newer (the audit scripts use `tomllib`), installed in a
  project-local virtual environment

Create the virtual environment from the repository root:

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install --upgrade pip
```

## 1. ROM

Copy your Toy Story 2 (N64, USA) revision 0 ROM to
`rom/baserom.us.rev0.z64`. The ROM is ignored by Git and must not be committed.

## 2. Dependencies

Dependencies are restored from the upstream repositories and pinned base
commits documented in `patches/deps/MANIFEST.md`. Apply each matching patch
inside the corresponding checkout. Example:

```powershell
git clone https://github.com/rt64/rt64 deps/rt64
git -C deps/rt64 checkout 5473732a822a4423b5696e7cb18fecc425a59875
git -C deps/rt64 submodule update --init --recursive
git -C deps/rt64 apply ../../patches/deps/deps_rt64.patch
```

Repeat the process using the exact base commits and patches in the manifest
for plume, N64ModernRuntime, its N64Recomp submodule, RecompFrontend, and
tools/N64Recomp. Do not update a dependency independently without regenerating
its patch and manifest entry.

## 3. Recompile the game code

Build N64Recomp (and RSPRecomp) from `tools/N64Recomp` into
`build/N64Recomp/Release`. From the repository root, run:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\run_overlays_pass10.ps1
```

The script runs the ROM/function-map preflight audits before recompilation and
writes generated C into `generated/<run id>`. Copy that generated output to
`RecompiledFuncs/` as described by the project's regeneration workflow.

Generate the audio microcode with RSPRecomp from `rsp/ts2_audio.toml`; the
generated `rsp/ts2_aspMain.cpp` is local build output and is not committed.

## 4. Build

From the repository root:

```powershell
cmake -S . -B build-native -G "Visual Studio 17 2022" -A x64
cmake --build build-native --config Release --target spaceranger
```

The game executable is `build-native/Release/SpaceRanger.exe`. To create a
player package that excludes the ROM and user configuration, run:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\package_release.ps1
```

The archive is written under `build-native/package/`.

## 5. Tests

CTest is enabled by default. The ROM-independent projection and replay-format
tests are built with the normal test configuration:

```powershell
cmake --build build-native --config Release --target ts2_projection_check ts2_input_replay_format_check
ctest --test-dir build-native -C Release --output-on-failure
```

Optional integration checks can be enabled at configure time:

```powershell
cmake -S . -B build-native -DTS2_BUILD_AUDIO_TESTS=ON -DTS2_BUILD_RENDER_TESTS=ON
cmake --build build-native --config Release
ctest --test-dir build-native -C Release --output-on-failure
```

The audio smoke test needs the supported ROM at the configured path and the
audio pacing test uses SDL's dummy audio driver. The RT64 frame-matching test
is CPU-only but requires the RT64 dependency checkout. These tests do not
replace a real play-through of every level.

GitHub Actions runs the portable source checks and ROM-independent tests. A
full game build and end-to-end level test cannot run from the public repository
alone because the ROM, generated recompilation output, and generated audio
microcode are intentionally excluded.

## 6. Deterministic input recording and replay

- `TS2_INPUT_RECORD=<file>` records controller 1 input with game-frame tags.
- `TS2_INPUT_REPLAY=<file>` replays a frame-tagged or legacy recording.
- Missing, truncated, malformed, or out-of-order replay files are rejected
  before automated startup; replay mode never falls back to a live controller.
- `TS2_REPLAY_EXIT=1` exits after the recording has ended and the final
  release interval has elapsed.
- `tools/replay_test.ps1` runs from `build-native/Release` by default. Use
  `-BuildDirectory` to select another build output, and `-FfmpegPath` when
  video capture is requested and ffmpeg is not on PATH.

A replay test is successful only when the process exits normally, reports the
replay-complete marker, and writes non-empty display metrics. Its logs,
metrics, and optional video are kept under `build-native/replay-runs/`.
