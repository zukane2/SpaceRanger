#!/usr/bin/env python3
"""Fast source-only checks for SpaceRanger's repository and test wiring."""
from __future__ import annotations
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
errors: list[str] = []

def require(condition: bool, message: str) -> None:
    if not condition:
        errors.append(message)

required_files = [
    "include/ts2_input_replay_format.hpp",
    "tools/test_input_replay_format.cpp",
    "tools/tests/CMakeLists.txt",
    ".github/workflows/ci.yml",
    "docs/BUILDING.md",
    "README.md",
]
for relative in required_files:
    require((ROOT / relative).is_file(), f"missing required file: {relative}")

def read(relative: str) -> str:
    path = ROOT / relative
    try:
        return path.read_text(encoding="utf-8")
    except OSError as exc:
        errors.append(f"cannot read {relative}: {exc}")
        return ""

replay = read("src/input_replay.cpp")
runtime = read("src/stage79_first_vi_audio_wakeup.cpp")
render = read("src/render_support.cpp")
frontend_patch = read("patches/deps/deps_RecompFrontend.patch")
cmake = read("CMakeLists.txt")
public_tree = read("tools/make_public_tree.ps1")
release = read("tools/package_release.ps1")
replay_script = read("tools/replay_test.ps1")

require("ts2_validate_input_replay" in replay and "ts2_validate_input_replay" in runtime,
        "automated startup must validate replay files")
require("if (replaying)" in replay,
        "replay mode must intercept every controller index rather than fall through to live input")
require("live input is disabled" in replay,
        "invalid replay diagnostics must state that live input is disabled")
require("InputArray<std::atomic_bool> rumble_active" in frontend_patch,
        "RecompFrontend patch must use atomic rumble state")
require(".load(std::memory_order_relaxed)" in frontend_patch and ".store(on, std::memory_order_relaxed)" in frontend_patch,
        "rumble atomic reads and writes must use explicit memory-order operations")
require("full_buffers_safe" in render and "relocation_check_once" in render,
        "full draw-distance relocation must check upper RDRAM before use")
require("canary was modified" in render,
        "full draw-distance relocation must check its canary during runtime")
require("add_test(NAME ts2_input_replay_format_check" in cmake,
        "root CMake must register the replay-format regression test")
require("add_test(NAME ts2_projection_check" in cmake,
        "root CMake must register the projection regression test")
require("tools/release/public" not in public_tree,
        "public-tree script must not refer to the removed release/public directory")
require("Capridog/SpaceRanger" not in public_tree,
        "public-tree script must clone this checkout's configured origin")
require("C:\\SpaceRanger" not in release and "C:/SpaceRanger" not in release,
        "release packaging must not hardcode a developer checkout path")
require("SpaceRanger.smooth-20260923.exe" not in replay_script,
        "replay harness must use the current CMake executable name")
require("replay finished at frame" in replay_script,
        "replay harness must require the runtime completion marker")
require("RESULT=PASS" in replay_script and "metricsPath" in replay_script,
        "replay harness must verify and report its metrics output")

# These are maintained source and developer scripts. Dependency patch context
# is excluded because it contains historical upstream lines by design.
for directory in ("src", "tools"):
    for path in (ROOT / directory).rglob("*"):
        if path.resolve() == Path(__file__).resolve():
            continue
        if not path.is_file() or path.suffix.lower() not in {
            ".cpp", ".c", ".h", ".hpp", ".ps1", ".py"
        }:
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        if "C:/SpaceRanger" in text or "C:\\SpaceRanger" in text:
            errors.append(f"hardcoded C:\\SpaceRanger path remains in {path.relative_to(ROOT)}")

if errors:
    for error in errors:
        print(f"FAIL: {error}", file=sys.stderr)
    raise SystemExit(1)
print("PASS: SpaceRanger source and build-script audit")
