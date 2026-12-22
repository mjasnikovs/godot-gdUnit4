---
name: godot-gdunit4
description: >
  Write, run and debug gdUnit4 test suites for Godot 4 GDScript. Use when adding
  tests to a Godot project; when a test suite will not load, is silently skipped,
  or reports orphan nodes; when a mock, spy, stub or verify call behaves oddly;
  when a scene_runner input simulation does nothing; when a signal assertion hangs
  for two seconds; or when wiring gdUnit4 into CI. Triggers: gdUnit4, GdUnitTestSuite,
  assert_that, assert_int, assert_signal, monitor_signals, auto_free, scene_runner,
  simulate_frames, simulate_action_press, mock, spy, do_return, verify,
  verify_no_more_interactions, _test_parameters, Fuzzers, do_skip, GdUnitCmdTool,
  runtest.sh, ignoreHeadlessMode, orphan nodes, Godot unit test, TDD in Godot.
---

# gdUnit4 test suites (Godot 4)

Verified against Godot 4.8 and gdUnit4 6.2.3 by building the project in `godot/`
and running it. 50 test cases, green headless and under a display.

On Godot 4.8, do not stay on gdUnit4 6.2.1. Its mocks and spies work, but each one prints
`ERROR: Parameter "type" is null`. 6.2.3 prints nothing.

6.2.3 has a regression in the editor. Start and stop runs with the inspector's buttons,
not with Alt+F5, Alt+F6, Alt+F7 or Alt+F8, and leave Expand All and Collapse All alone
during a run. Otherwise Stop does nothing (`reference/traps.md`, 11). The command line
is not affected.

A test suite is one script that `extends GdUnitTestSuite`. Every function named
`test_*` is a test. There is no registration, no manifest, no runner class.

```gdscript
extends GdUnitTestSuite

@warning_ignore_start("return_value_discarded")


func test_damage_subtracts() -> void:
	var health: Health = auto_free(Health.new())
	add_child(health)
	health.take_damage(30)
	assert_int(health.c_health).is_equal(70)
```

## The first thing that will bite you

gdUnit4's assertions are a fluent chain. Every call returns the assert object and
the value is thrown away. `await` sits in front of calls that are not coroutines.
Both are warnings, and a project with warnings as errors **refuses to load the test
file at all** — reported as `Parse error` during discovery, exit code 105.

Put these right after the declaration, above everything else in the suite. A
suite with no `await` leaves out the second:

```gdscript
@warning_ignore_start("return_value_discarded")
@warning_ignore_start("redundant_await")
```

That is the whole file-wide relaxation, and only test code gets it. Game code
follows the `godot-code-style` skill and suppresses nothing.

Everything else in `godot-code-style` holds in a suite too. Four more gdUnit4 needs
are allowed: a fuzzer parameter keeps `:=`; a test reaches a node of the scene under
test with `runner.find_child(...)`; it may emit an engine signal the scene declares,
such as a `Button`'s `pressed`, to stand in for the input; and a suite omits
`class_name`, because gdUnit4 finds it by path.

`print` stays out: a failed assert is the report. The `is_inside_tree()` guard
after an `await` is for game code; a suite stays in the tree while it waits.

Doubles stay typed: read `mock`, `verify` and `on` into typed locals (below). Type
`_test_parameters`, `_do_skip` and `fuzzer_iterations` too. Two cases keep a
one-line `@warning_ignore`, never a file-wide one:

- a fuzzer parameter, which must stay `:=`-inferred because gdUnit4 re-reads its
  default from source: `@warning_ignore("inferred_declaration")` on the test.
- a `verify` with an argument matcher, which cannot go through a typed receiver:
  `@warning_ignore("unsafe_method_access")` on that line.

## The four hooks

| Hook | Runs |
|---|---|
| `before()` | once, before the suite |
| `before_test()` | before every test |
| `after_test()` | after every test |
| `after()` | once, after the suite |

Build the subject in `before_test`, so each test gets a fresh one.

```gdscript
var health: Health


func before_test() -> void:
	health = auto_free(Health.new())
	add_child(health)
```

`auto_free` releases the object when the test ends. A `Node` created without it
survives the test and gdUnit4 reports **orphan nodes**: exit code 101 while every
test passed. Under `--quiet` the only other sign is a leak warning Godot prints at exit. A `RefCounted` needs no `auto_free`.

## The assert families

Pick the family, then chain. The family decides which methods exist.

```text
assert_bool(v)   assert_int(v)     assert_float(v)   assert_str(v)
assert_array(v)  assert_dict(v)    assert_vector(v)  assert_object(v)
assert_file(v)   assert_result(v)  assert_that(v)
```

```gdscript
	assert_int(health.c_health).is_equal(0).is_not_negative()
	assert_array(inventory.items()).contains_exactly(["torch"]).not_contains(["sword"])
	assert_str(menu.play_button.text).is_equal("Play")
```

Full method list per family in `reference/asserts.md`.

## Signals

`monitor_signals` starts recording. It must be called **before** the action that
emits, and it returns the same object back.

```gdscript
func test_damaged_signal_carries_amount() -> void:
	var monitored: Health = monitor_signals(health)
	monitored.take_damage(15)
	await assert_signal(monitored).is_emitted("damaged", [15])
```

A passing `is_not_emitted` has nothing to wait for, so it burns the whole timeout — 2000ms
by default. Measured: 2s 9ms, against 112ms with `wait_until(100)`.

```gdscript
	await assert_signal(monitored).wait_until(100).is_not_emitted("died")
```

## Mocks, stubs and spies

A **mock** is a fake. It runs no real method body and returns type defaults. Field
initialisers and `_init` do run. `do_return`
fixes one method's answer.

```gdscript
	var weapon: Weapon = mock(Weapon)
	# on() and verify() return Variant. A typed local makes the next call checked.
	var stub: Weapon = do_return(false).on(weapon)
	stub.can_fire()
	turret.weapon = weapon

	assert_bool(turret.engage(ORIGIN, NEAR)).is_false()
	var checked: Weapon = verify(weapon)
	checked.can_fire()
	checked = verify(weapon, 0)
	checked.fire(NEAR)
```

`verify(weapon)` expects exactly one call and `verify(weapon, n)` expects `n`, so 0
means never. An argument matcher is the one call that cannot go through a typed
receiver:

```gdscript
	# A matcher is not a Vector2, so the verify receiver cannot be typed as Weapon.
	@warning_ignore("unsafe_method_access")
	verify(weapon, 2).fire(any_vector2())
```

A **spy** is a recording copy of a real instance. Real code runs on the copy. The
original keeps its own numbers and strings, but arrays, dictionaries and object
references are shared. A spy on a scene instance is the exception: it is the same node.

```gdscript
	var real: Weapon = auto_free(Weapon.new())
	add_child(real)
	var weapon: Weapon = spy(real)
	turret.weapon = weapon

	assert_bool(turret.engage(ORIGIN, NEAR)).is_true()
	var checked: Weapon = verify(weapon)
	checked.fire(NEAR)
	# The real fire() ran, so ammo really dropped.
	assert_int(weapon.c_ammo).is_equal(5)
```

`verify_no_interactions(x)` asserts nothing was called.
`verify_no_more_interactions(x)` asserts nothing was called **that you did not
already verify** — a probe call like `can_fire()` counts, so verify it too.

Full anatomy in `reference/doubles.md`.

## Scene runner

`scene_runner` loads a scene, puts it in the tree and drives it.

```gdscript
	var runner: GdUnitSceneRunner = scene_runner(PLAYER_SCENE_PATH)
	var player: Player = runner.scene()
	var start_y: float = player.global_position.y

	await runner.simulate_frames(20)

	assert_float(player.global_position.y).is_greater(start_y)
```

`simulate_action_pressed` presses **and releases** in one call. Holding a
direction takes three steps:

```gdscript
	runner.simulate_action_press(&"dpad_right")
	await runner.simulate_frames(10)
	assert_float(player.velocity.x).is_greater(0.0)
	assert_int(player.c_direction).is_equal(Player.Direction.right)

	runner.simulate_action_press(&"dpad_left")
	runner.simulate_action_release(&"dpad_right")
	await runner.simulate_frames(10)
	assert_float(player.velocity.x).is_less(0.0)
	assert_int(player.c_direction).is_equal(Player.Direction.left)

	runner.simulate_action_release(&"dpad_left")
	await runner.simulate_frames(10)
	assert_float(player.velocity.x).is_zero()
```

Mouse positions are **window** pixels, not canvas pixels. A project that stretches
320x180 into a 960x540 window puts a button drawn at canvas (20,20) under the
mouse at window (60,60). Let Godot do the maths:

```gdscript
	var center: Vector2 = menu.get_viewport().get_screen_transform() * menu.play_button.get_global_rect().get_center()
	runner.set_mouse_position(center)
```

Action events, key events and mouse clicks all work under `--headless` — measured, and
contrary to the framework's own warning banner. The headless window is 64x64, so a
hardcoded window position misses there. In a project that stretches its viewport, like
this one, the conversion above lands in both. Without stretch the viewport itself is
64x64, so set `get_tree().root.size` to the real window size before loading the scene.

## Skipping a test that needs a display

Headless draws nothing, so a test that reads pixels has to skip there.
`do_skip` is an expression evaluated at discovery. Prefix both arguments with an
underscore so they do not read as unused parameters.

```gdscript
func test_the_menu_is_drawn(
	_do_skip: bool = DisplayServer.get_name() == "headless", _skip_reason: String = "headless renders no image"
) -> void:
	var runner: GdUnitSceneRunner = scene_runner(MENU_SCENE_PATH)
	var menu: Menu = runner.scene()
	await runner.simulate_frames(2)
	# A window that is still opening skips frames, so wait for one that was drawn.
	await RenderingServer.frame_post_draw
	var image: Image = menu.get_viewport().get_texture().get_image()
	# The image has no letterbox margin, so scale by its own size, not by the screen transform.
	var image_scale: Vector2 = Vector2(image.get_size()) / menu.get_viewport().get_visible_rect().size
	var center: Vector2 = menu.play_button.get_global_rect().get_center() * image_scale
	# The menu's corner is empty, so it holds the clear colour.
	var background: Color = image.get_pixel(0, 0)
	assert_that(image.get_pixel(int(center.x), int(center.y))).is_not_equal(background)
```

Headless reports it as skipped and exits 0. Under `xvfb-run` it runs for real.

## Parameterized tests and fuzzers

One test, many runs. The parameter set is the last argument and must be named
`_test_parameters`.

```gdscript
func test_capacity_is_reached_after_n_adds(
	count: int, expected_full: bool, _test_parameters: Array = [[1, false], [3, false], [4, true]]
) -> void:
```

A fuzzer feeds a fresh random value per iteration. It is the one parameter that
must stay inferred, so its test carries a one-line ignore.

```gdscript
@warning_ignore("inferred_declaration")
func test_any_name_fits_until_capacity(fuzzer := Fuzzers.rand_str(1, 12), fuzzer_iterations: int = 50) -> void:
	# fuzzer_iterations has to be read or unused_parameter rejects the file, and
	# gdUnit4 needs the exact name so it cannot be underscore-prefixed.
	assert_int(fuzzer_iterations).is_equal(50)
	var fresh: Inventory = Inventory.new()
	for i: int in range(Inventory.CAPACITY):
		# The index prefix keeps names distinct. add() rejects duplicates and two
		# short random strings do collide.
		var item_name: String = "%d_%s" % [i, fuzzer.next_value()]
		assert_bool(fresh.add(item_name)).is_true()
	assert_bool(fresh.is_full()).is_true()
	assert_bool(fresh.add("one_too_many")).is_false()
	assert_array(fresh.items()).has_size(Inventory.CAPACITY)
```

The local is `item_name`, not `name`: a suite extends `Node`, so `name` shadows
`Node.name`.

An **unrecognised** argument name does not fail. gdUnit4 marks the test skipped
with reason "Unknown test case argument's". A typo in `_test_parameters` silently
stops the test from running.

## Running it

Import once on a fresh clone, `godot --headless --import`. Without it no `class_name`
resolves and the runner exits 1.

```sh
godot --headless --quiet -s addons/gdUnit4/bin/GdUnitCmdTool.gd --ignoreHeadlessMode -c -a res://test
env -u XMODIFIERS LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a godot --quiet --audio-driver Dummy --rendering-driver opengl3_es \
	-s addons/gdUnit4/bin/GdUnitCmdTool.gd -c -a res://test
```

Headless is refused without `--ignoreHeadlessMode` (exit 103). `-c` is not
optional in practice: without it the runner is **fail-fast** and stops at the
first failing test, so the run looks small rather than truncated. `--quiet` is
Godot's: it drops gdUnit4's report from stdout, so a pass prints nothing past the
banner. Errors still reach stderr, the exit code is the verdict, and
`reports/` holds the detail. The extra settings on the
`xvfb-run` line stop Godot printing errors on a machine with no sound card or GPU. They
need the `libegl1` package. `--headless` needs none of it.

A path with no suites in it **exits 0**. A typo in `-a` looks like a pass.

| Exit | Meaning |
|---|---|
| 0 | pass |
| 100 | a test failed |
| 101 | orphan nodes detected, tests passed |
| 103 | headless mode refused |
| 105 | a test script failed to parse |

Reports land in `res://reports/`. Git-ignore them.

## Build order

1. Enable the plugin: `addons/gdUnit4/` in the project, ticked in Project Settings.
2. One suite per script under test, in `test/`, named `<subject>_test.gd`. gdlint caps
   a class at 20 public methods, and every hook the suite defines counts: with
   `before_test` and `after_test` that leaves 18 tests, with all four hooks 16. A
   bigger subject gets one suite per behaviour, `<subject>_<behaviour>_test.gd`.
3. `extends GdUnitTestSuite` and the `@warning_ignore_start` lines the suite needs.
4. `before_test` builds the subject with `auto_free`.
5. Asserts first, then signals, then doubles, then the scene runner.
6. Run `gdformat` and `gdlint` with the `godot-code-style` configs.
7. Wire the CLI into CI. The step fails on any output past the engine banner or on
   a non-zero exit, 101 included (`reference/ci.md`).

## Reference

- `reference/asserts.md` — every assert family and its methods.
- `reference/doubles.md` — mock, spy, stub, argument matchers, verify counting.
- `reference/traps.md` — the measurements behind every claim above.
- `reference/ci.md` — CLI flags, exit codes, the GitHub workflow, strict typing.
