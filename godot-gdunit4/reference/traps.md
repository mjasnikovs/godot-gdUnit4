# The measurements

Every number here came from running `godot/` on Godot 4.8 with gdUnit4 6.2.3.
Method after each claim.

## 1. Strict warnings stop the test file from loading

Measured with all 50 warnings set to error: `health_test.gd` without its two ignore
lines produced 16 parse errors and exit code **105**. The third error below is from a
suite that casts:

```
Parse Error: The function "is_equal()" returns a value that will be discarded if not used.
Parse Error: "await" keyword is unnecessary because the expression isn't a coroutine nor a signal.
Parse Error: Casting "Variant" to "Health" is unsafe.
```

Not a failing test — a file that never loads. The suite disappears from the run.

Fix: `return_value_discarded` and `redundant_await` relaxed at the top of the
suite, only the ones it uses. The `Variant` from `mock`, `verify` and `on` goes into
a typed local, which clears `unsafe_method_access`. Game code relaxes nothing.

The `unsafe_cast` error came from `auto_free(Health.new()) as Health`. A typed
declaration has no cast and no warning:

```gdscript
	health = auto_free(Health.new())  # var health: Health
```

## 2. The runner is fail-fast by default

`GdUnitTestCIRunner._ready()` calls `_executor.fail_fast(true)`.

Measured: a suite with 7 test functions and one failure in the middle reported
`Executed test cases : (4/4)`. The three tests after the failure never ran, and the
summary looked like a small suite rather than a truncated one.

Fix: `-c` (`--continue`) to run the whole set.

## 3. Headless is refused, then works fine

Without the flag, exit **103**:

```
Headless mode is not supported!
Please note that tests that use UI interaction do not work correctly in headless mode.
```

With `--ignoreHeadlessMode`, measured on the project's own suites:

| Simulation | `--headless` | `xvfb-run` |
|---|---|---|
| `simulate_action_press` | works | works |
| `simulate_key_press` | works | works |
| mouse click on a `Button`, converted position | works | works |
| mouse click on a `Button`, position hardcoded as `(210, 108)` | **misses** | works |

The framework's banner is wrong about input. What differs is the window: under
`--headless` it is 64x64, not the 960x540 the project asks for, so `(210, 108)` is
outside it. The converted position there is `(14, 21.2)`, and the click lands. An
earlier version of this page blamed the display; it had clicked the wrong pixel.

That works because this project stretches its viewport. With the default, no stretch,
the viewport is 64x64 as well. Measured: a button at `(200, 100)` was never hovered.
After `get_tree().root.size` was set to 1152x648, before the scene loaded, the same
click landed.

What headless cannot do is draw. `get_viewport().get_texture().get_image()` returns
null and prints an error. A test that reads pixels needs a display.

## 4. Mouse coordinates are window pixels

The project's viewport is 320x180 with `window_width_override=960`, so the canvas
is scaled 3x.

`play_button.get_global_rect()` reported `P: (20, 20), S: (100, 32)`. Clicking at
canvas centre `(70, 36)` hovered the parent `Control`, not the button. Clicking at
`(210, 108)` hovered the `Button`.

`get_viewport().get_screen_transform() * rect.get_center()` returned exactly
`(210, 108)`. Use it instead of a hardcoded multiplier, which also breaks headless (3).

## 5. simulate_action_pressed presses and releases

Source, `GdUnitSceneRunnerImpl.gd:118`:

```gdscript
func simulate_action_pressed(action: String, event_index := -1) -> GdUnitSceneRunner:
	simulate_action_press(action, event_index)
	simulate_action_release(action, event_index)
	return self
```

Measured: `simulate_action_pressed(&"dpad_right")` followed by
`simulate_frames(10)` left `velocity.x` at `0.0`. The action was already released
when the first frame ran.

Fix: `simulate_action_press` → `simulate_frames` → `simulate_action_release`.
Same shape for `simulate_key_pressed` and `simulate_mouse_button_pressed`.

## 6. A passing is_not_emitted spends the whole timeout

| Call | Measured |
|---|---|
| `await assert_signal(m).is_not_emitted("died")` | 2s 9ms |
| `await assert_signal(m).wait_until(100).is_not_emitted("died")` | 112ms |

There is nothing to wait for, so it waits out the default 2000ms. Two of them made
the health suite take 4s 41ms. With `wait_until(100)` on both, the same suite
finished in **267ms**.

## 7. An orphan node passes the test and fails the run

A `Health.new()` without `auto_free`, run without `--quiet` so the report shows:

```
WARNING: Detected 1 possible orphan nodes.
Statistics: 1 test cases | 0 errors | 0 failures | 0 flaky | 0 skipped | 1 orphans | PASSED 14ms
Exit code: 101
```

The test says PASSED. Under `--quiet` that report is gone, and Godot prints one leak
warning at exit: `WARNING: 1 ObjectDB instance was leaked at exit`. The exit code is
what says the run failed. CI that checks for a non-zero exit catches it; CI that greps for
"FAILED" does not.

`RefCounted` subjects never orphan. Mocks and spies of `Node` subclasses do not
either — gdUnit4 frees the double itself.

## 8. A fuzzer argument must stay inferred

gdUnit4 re-reads the default expression from source and evaluates it
(`GdUnitExpressionRunner`). A typed fuzzer parameter broke that:

```gdscript
func test_x(fuzzer: Fuzzer = Fuzzers.rand_str(1, 12)) -> void:
```

```
Invalid call. Nonexistent function 'new' in base 'GDScript'.
Invalid assignment of property or key '_iteration_index' ... on a base object of type 'Nil'.
```

`fuzzer := Fuzzers.rand_str(1, 12)` works. The price is one
`@warning_ignore("inferred_declaration")` on that test function.

Only the fuzzer is affected. Measured on 4.8: `_test_parameters: Array = [...]`,
`fuzzer_iterations: int = 50`, `_do_skip: bool = ...` and `_skip_reason: String = ...`
all run, so they are typed.

## 9. An unknown test argument silently skips the test

`GdUnitTestSuiteScanner._build_test_attribute` ends with:

```gdscript
	if not collected_unknown_aruments.is_empty():
		attribute.is_skipped = true
		attribute.skip_reason = "Unknown test case argument's %s found." % collected_unknown_aruments
```

The recognised names, after stripping a leading underscore: `timeout`, `do_skip`,
`skip_reason`, `fuzzer_iterations`, `fuzzer_seed`, `test_parameters`. Anything else
turns the test into a skip. A typo in `_test_parameters` costs you the test with no
error.

## 10. An exported node needs `node_paths` in the `.tscn`

`@export var health: Health` written into the `.tscn` as `health = NodePath("Health")`
reads back as `<null>` after `PackedScene.instantiate()` — **when the node line
lacks the `node_paths` header**. Measured on 4.8, before and after the scene
enters the tree.

With the header it resolves on `instantiate()`:

```
[node name="Player" type="CharacterBody2D" node_paths=PackedStringArray("health")]
script = ExtResource("1")
health = NodePath("Health")
```

The editor writes that header when you drag a node into the slot. A hand-written
`.tscn` forgets it. So the fix is the header, not a `$Health` path in the script.

## 11. Stop fails in the editor on 6.2.3 (regression)

Measured in the editor under `xvfb-run`, with a test that runs for 50 seconds. "Button"
is the inspector's own button, or the handler call it makes.

| Started by | Then | 6.2.1 | 6.2.3 |
|---|---|---|---|
| button | Stop button | not run | stops |
| button | Alt+F8 | stops | **keeps running** |
| Alt+F7 | Alt+F8 | stops | **keeps running** |
| Alt+F7 | Stop button | stops | **keeps running** |
| Alt+F5 or Alt+F6 | Stop button | not run | **keeps running** |
| button | Expand All, Stop button | stops | **keeps running** |
| button | Collapse All, Stop button | not run | **keeps running** |
| Alt+F7 | the tests finish | scene closes | **scene stays open** |

Alt+F8 on 6.2.3 only prints this:

```
ERROR: No not call `GdUnitCommandStopTestSession` direcly!
```

`GdUnitBaseCommand._shortcut_input` calls `execute()` itself, so
`GdUnitCommandHandler._running_command` stays `null` and Stop has nothing to stop.
Expand All and Collapse All go through the handler and replace the run stored there.
The change is upstream commit `9bff8ead`, first released in 6.2.2. `master` at
`0cd4eb792` (2026-12-18) still fails.

Fix: select the tests in the inspector tree and use its Run, Debug and Stop buttons.
The Run Overall button is hidden by default.

If an Alt+F7 run is already stuck, Godot's own Stop (F8) ends it. Alt+F7 does nothing
after that. Measured: the inspector's Debug and Stop buttons still work.
