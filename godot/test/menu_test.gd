extends GdUnitTestSuite

@warning_ignore_start("return_value_discarded")
@warning_ignore_start("redundant_await")

# UI interaction: clicking a Button through the scene runner.

const MENU_SCENE_PATH: String = "res://scenes/menu.tscn"


func test_button_exists_and_is_labelled() -> void:
	var runner: GdUnitSceneRunner = scene_runner(MENU_SCENE_PATH)
	var menu: Menu = runner.scene()
	assert_object(menu.play_button).is_not_null()
	assert_str(menu.play_button.text).is_equal("Play")


# The button can always be driven directly, with no mouse and no display.
func test_pressing_the_button_emits_started() -> void:
	var runner: GdUnitSceneRunner = scene_runner(MENU_SCENE_PATH)
	var menu: Menu = monitor_signals(runner.scene())
	menu.play_button.pressed.emit()
	await assert_signal(menu).is_emitted("started")


# A click works under --headless too, as long as the position is converted.
func test_clicking_the_button_emits_started() -> void:
	var runner: GdUnitSceneRunner = scene_runner(MENU_SCENE_PATH)
	var menu: Menu = monitor_signals(runner.scene())

	# Mouse positions are window pixels. The project stretches a 320x180
	# viewport into a 960x540 window, so canvas coordinates miss by 3x. Under
	# --headless the window is 64x64, so a hardcoded multiplier misses as well.
	# get_screen_transform converts the button's rect into what the runner wants.
	var center: Vector2 = menu.get_viewport().get_screen_transform() * menu.play_button.get_global_rect().get_center()
	runner.set_mouse_position(center)
	await runner.simulate_frames(2)
	assert_object(menu.get_viewport().gui_get_hovered_control()).is_same(menu.play_button)

	runner.simulate_mouse_button_pressed(MOUSE_BUTTON_LEFT)
	await runner.simulate_frames(2)
	await assert_signal(menu).is_emitted("started")


# Headless draws nothing, so this one needs a display. do_skip is an expression
# evaluated at discovery, so the test reports as skipped instead of failing.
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
