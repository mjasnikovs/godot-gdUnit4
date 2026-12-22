#!/usr/bin/env bash
# Runs every gdUnit4 suite in res://test.
# Uses a virtual display when one is available, so the render test really runs.
# Set GDUNIT_HEADLESS=1 to force the headless run; the render test then skips.
set -euo pipefail

cd "$(dirname "$0")"
GODOT="${GODOT_BIN:-godot}"
# A CI runner has no sound card, and Godot prints errors about it without the Dummy driver.
# --quiet keeps a pass silent. A failure is the exit code; its detail is in reports/.
ARGS=(--quiet --audio-driver Dummy -s addons/gdUnit4/bin/GdUnitCmdTool.gd -c -a res://test)

if [ -n "${GDUNIT_HEADLESS:-}" ]; then
	exec "$GODOT" --headless "${ARGS[@]}" --ignoreHeadlessMode
elif [ -n "${DISPLAY:-}" ]; then
	exec "$GODOT" "${ARGS[@]}"
elif command -v xvfb-run >/dev/null 2>&1; then
	# No input method reaches the virtual display, and Godot warns when XMODIFIERS names one.
	# A CI runner has no Vulkan driver, and its desktop OpenGL cannot set V-Sync. Godot prints
	# an error for each. OpenGL ES in software avoids both; it needs the libegl1 package.
	exec env -u XMODIFIERS LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a "$GODOT" --rendering-driver opengl3_es "${ARGS[@]}"
else
	exec "$GODOT" --headless "${ARGS[@]}" --ignoreHeadlessMode
fi
