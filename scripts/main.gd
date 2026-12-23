extends Node3D

const COIN_SCENE: PackedScene = preload("res://scenes/coin.tscn")
const HEAVY_TOKEN_SCENE: PackedScene = preload("res://scenes/heavy_token.tscn")
const COIN_SCRIPT = preload("res://scripts/coin.gd")

const START_BALANCE: int = 50
const ZEN_REGEN_FLOOR: int = 15
const ZEN_REGEN_INTERVAL: float = 2.5
const MAX_TABLES: int = 12
const SAVE_VERSION: int = 2
const SAVE_DEBOUNCE: float = 2.0
const CHARGE_TIME: float = 0.85
const MIN_IMPULSE: float = 0.155
const MAX_IMPULSE: float = 0.244
const DROP_Z_SHELF: float = -0.32
const PICKER_DRAG_THRESHOLD: float = 16.0
const PICKER_INERTIA_DAMP: float = 6.5
const BELL_PITCH_STEPS := [1.0, 1.122, 1.26]
const CHARGE_HAPTIC_STEPS := [0.25, 0.50, 0.75, 1.0]

@export var save_path: String = "user://save.json"
@export var persistence_enabled: bool = true
@export var launch_cooldown: float = 0.15

@onready var _pin_board: Node3D = $PinBoard
@onready var _pusher: AnimatableBody3D = $Pusher
@onready var _coins: Node3D = $Coins
@onready var _payout_area: Area3D = $PayoutArea
@onready var _jackpot_light: OmniLight3D = $JackpotLight
@onready var _top_bar: Control = $HUD/TopBar
@onready var _table_bar: Control = $HUD/TableBar
@onready var _balance_label: Label = $HUD/TopBar/BalanceBadge/BalanceLabel
@onready var _payout_label: Label = $HUD/TopBar/PayoutBadge/PayoutLabel
@onready var _reset_button: Button = $HUD/TopBar/ResetButton
@onready var _prev_table_button: Button = $HUD/TableBar/PrevTableButton
@onready var _next_table_button: Button = $HUD/TableBar/NextTableButton
@onready var _table_picker_button: Button = $HUD/TableBar/TablePickerButton
@onready var _picker_overlay: Control = $HUD/TablePickerOverlay
@onready var _picker_backdrop: Button = $HUD/TablePickerOverlay/Backdrop
@onready var _picker_close_button: Button = $HUD/TablePickerOverlay/ModalPanel/VBox/Header/CloseButton
@onready var _picker_scroll: ScrollContainer = $HUD/TablePickerOverlay/ModalPanel/VBox/Scroll
@onready var _picker_grid: GridContainer = $HUD/TablePickerOverlay/ModalPanel/VBox/Scroll/TableGrid
@onready var _charge_bar: ProgressBar = $HUD/ChargeBar
@onready var _toast_label: Label = $HUD/ToastLabel
@onready var _clink_sound: AudioStreamPlayer = $Sounds/Clink
@onready var _launch_sound: AudioStreamPlayer = $Sounds/Launch
@onready var _bell_sound: AudioStreamPlayer = $Sounds/Bell
@onready var _gate_sound: AudioStreamPlayer = $Sounds/Gate
@onready var _payout_sound: AudioStreamPlayer = $Sounds/Payout
@onready var _jackpot_sound: AudioStreamPlayer = $Sounds/Jackpot
@onready var _drain_sound: AudioStreamPlayer = $Sounds/Drain

var balance: int = START_BALANCE
var payout: int = 0
var table_payout: int = 0
var live_coins: int = 0

var _tables: Array[Dictionary] = []
var _active_table: int = 0
var _next_table_id: int = 1
var _board_thumb_cache: Dictionary = {}

var _pointer_down := false
var _charging := false
var _charge := 0.0
var _last_haptic_step := -1
var _has_launched := false
var _toast_timer := 0.0
var _regen_timer := 0.0
var _jackpot_light_boost := 0.0
var _shower_queue: Array[float] = []
var _shower_timer := 0.0
var _sparkle_mat: StandardMaterial3D
var _save_dirty := false
var _save_debounce := 0.0
var _launch_cooldown := 0.0
var _oob_timer := 0.0

var _coin_multimesh_node: MultiMeshInstance3D
var _coin_mm: MultiMesh
var _standard_coins: Array[RigidBody3D] = []

var _picker_cards: Array[PanelContainer] = []
var _picker_drag_active := false
var _picker_drag_moved := false
var _picker_drag_start := Vector2.ZERO
var _picker_last_y := 0.0
var _picker_last_ms := 0
var _picker_scroll_f := 0.0
var _picker_scroll_vel := 0.0
var _picker_pressed_idx := -1
var _picker_touch_id := -1


func _ready() -> void:
	COIN_SCRIPT.set_clink_handler(_play_clink)
	_pin_board.set_coins_container(_coins)
	_setup_coin_multimesh()
	_coins.child_entered_tree.connect(_on_coins_child_entered)
	_coins.child_exiting_tree.connect(_on_coins_child_exiting)
	_payout_area.body_entered.connect(_on_payout_area_body_entered)
	_pin_board.bell_hit.connect(_on_bell_hit)
	_pin_board.bonus_gate_triggered.connect(_on_bonus_gate_triggered)
	_pin_board.coin_drained.connect(_on_coin_drained)
	_pin_board.coin_gilded.connect(_on_coin_gilded)
	_reset_button.pressed.connect(_restart)
	_prev_table_button.pressed.connect(prev_table)
	_next_table_button.pressed.connect(next_table)
	_table_picker_button.pressed.connect(open_table_picker)
	_picker_backdrop.pressed.connect(close_table_picker)
	_picker_close_button.pressed.connect(close_table_picker)
	_apply_safe_area_insets()
	get_viewport().size_changed.connect(_apply_safe_area_insets)

	_sparkle_mat = StandardMaterial3D.new()
	_sparkle_mat.albedo_color = Color(1.0, 0.85, 0.35)
	_sparkle_mat.emission_enabled = true
	_sparkle_mat.emission = Color(1.0, 0.72, 0.18)
	_sparkle_mat.emission_energy_multiplier = 2.6
	_sparkle_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	if persistence_enabled and load_game():
		_show_toast("Welcome back!")
	else:
		_tables = _make_default_tables()
		_active_table = 0
		_next_table_id = _tables.size() + 1
		_apply_table_state(_tables[0])
		_toast_label.text = "Hold anywhere to launch"
		_toast_label.modulate.a = 0.9
	_update_hud()


func _exit_tree() -> void:
	COIN_SCRIPT.set_clink_handler(Callable())


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED \
			or what == NOTIFICATION_APPLICATION_FOCUS_OUT \
			or what == NOTIFICATION_WM_CLOSE_REQUEST:
		if persistence_enabled and is_inside_tree():
			_save_dirty = false
			save_game()


func _process(delta: float) -> void:
	if _launch_cooldown > 0.0:
		_launch_cooldown = maxf(0.0, _launch_cooldown - delta)
	if _charging:
		_charge = minf(1.0, _charge + delta / CHARGE_TIME)
		_charge_bar.value = _charge * 100.0
		_pin_board.set_charge(_charge)
		for i in CHARGE_HAPTIC_STEPS.size():
			if _charge >= CHARGE_HAPTIC_STEPS[i] and i > _last_haptic_step:
				_last_haptic_step = i
				Input.vibrate_handheld(8)
	_charge_bar.visible = _charging

	# Fade toast smoothly after its hold period.
	if _toast_timer > 0.0:
		_toast_timer -= delta
		if _toast_timer < 0.45:
			_toast_label.modulate.a = maxf(0.0, _toast_timer / 0.45)
	elif _has_launched and _toast_label.modulate.a > 0.0:
		_toast_label.modulate.a = maxf(0.0, _toast_label.modulate.a - delta * 2.0)

	# Decay warm jackpot glow pulse.
	if _jackpot_light_boost > 0.0:
		_jackpot_light_boost = maxf(0.0, _jackpot_light_boost - delta * 2.2)
		_jackpot_light.light_energy = 0.7 + _jackpot_light_boost * 1.8

	# Gentle zen coin regeneration whenever balance dips below 15.
	if balance < ZEN_REGEN_FLOOR:
		_regen_timer += delta
		if _regen_timer >= ZEN_REGEN_INTERVAL:
			_regen_timer -= ZEN_REGEN_INTERVAL
			balance += 1
			_mark_dirty()
			_update_hud()
	else:
		_regen_timer = 0.0

	# Staggered bell shower coin drops onto the upper pusher shelf.
	if not _shower_queue.is_empty():
		_shower_timer -= delta
		if _shower_timer <= 0.0:
			var target_x: float = _shower_queue.pop_front()
			_drop_flat_coin_on_shelf(target_x, false)
			_shower_timer = 0.12

	# Debounced autosave so bursts of activity coalesce into a single write.
	if persistence_enabled and _save_dirty:
		_save_debounce -= delta
		if _save_debounce <= 0.0:
			_save_dirty = false
			save_game()

	# Periodic out-of-bounds cleanup instead of per-coin _physics_process.
	_oob_timer += delta
	if _oob_timer >= 0.5:
		_oob_timer = 0.0
		for child in _coins.get_children():
			if not (child is RigidBody3D):
				continue
			var p: Vector3 = (child as RigidBody3D).global_position
			if p.y < -2.5 or absf(p.x) > 3.0 or p.z < -3.0 or p.z > 3.0:
				child.queue_free()

	_update_coin_multimesh()

	# Smooth inertial scrolling for the Table Picker gallery.
	if _picker_overlay.visible and not _picker_drag_active and absf(_picker_scroll_vel) > 12.0:
		var max_scroll := _picker_max_scroll()
		_picker_scroll_f += _picker_scroll_vel * delta
		if _picker_scroll_f <= 0.0:
			_picker_scroll_f = 0.0
			_picker_scroll_vel = 0.0
		elif _picker_scroll_f >= max_scroll:
			_picker_scroll_f = max_scroll
			_picker_scroll_vel = 0.0
		else:
			_picker_scroll_vel *= exp(-PICKER_INERTIA_DAMP * delta)
		_picker_scroll.scroll_vertical = int(round(_picker_scroll_f))


# Handles touch-drag scrolling and tap selection inside the Table Picker before
# individual controls eat the gesture. Emulated mouse events (device == -1) are
# ignored on touchscreens so drags never double-fire.
func _input(event: InputEvent) -> void:
	if not _picker_overlay.visible:
		return
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed:
			if _picker_drag_active or not _picker_scroll.get_global_rect().has_point(st.position):
				return
			_picker_touch_id = st.index
			_picker_begin_drag(st.position)
			get_viewport().set_input_as_handled()
		elif _picker_drag_active and st.index == _picker_touch_id:
			_picker_touch_id = -1
			_picker_end_drag()
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		if _picker_drag_active and sd.index == _picker_touch_id:
			_picker_update_drag(sd.position)
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.device == -1:
			return
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if mb.pressed:
			if _picker_drag_active or not _picker_scroll.get_global_rect().has_point(mb.position):
				return
			_picker_begin_drag(mb.position)
			get_viewport().set_input_as_handled()
		elif _picker_drag_active and _picker_touch_id == -1:
			_picker_end_drag()
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if mm.device == -1:
			return
		if _picker_drag_active and _picker_touch_id == -1:
			_picker_update_drag(mm.position)
			get_viewport().set_input_as_handled()


# Mouse and touch both feed the same pointer state. On Android, touches are
# emulated as mouse events as well, so presses are made idempotent.
func _unhandled_input(event: InputEvent) -> void:
	if _picker_overlay.visible:
		if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
			close_table_picker()
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed and _is_over_hud_button(event.position):
			return
		_set_pointer(event.pressed)
	elif event is InputEventScreenTouch:
		if event.pressed and _is_over_hud_button(event.position):
			return
		_set_pointer(event.pressed)
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_R:
			_restart()
		elif event.keycode == KEY_L:
			new_layout()
		elif event.keycode == KEY_BRACKETLEFT or event.keycode == KEY_LEFT:
			prev_table()
		elif event.keycode == KEY_BRACKETRIGHT or event.keycode == KEY_RIGHT:
			next_table()


func _apply_safe_area_insets() -> void:
	var win_size := DisplayServer.window_get_size()
	var vp_size := get_viewport().get_visible_rect().size
	var safe_top := 0.0
	if win_size.y > 0 and vp_size.y > 0.0:
		var safe := DisplayServer.get_display_safe_area()
		safe_top = float(safe.position.y) * (vp_size.y / float(win_size.y))
	var top_pad := maxf(36.0, safe_top + 10.0)
	_top_bar.offset_top = top_pad
	_top_bar.offset_bottom = top_pad + 68.0
	_table_bar.offset_top = top_pad + 80.0
	_table_bar.offset_bottom = top_pad + 148.0


func _is_over_hud_button(pos: Vector2) -> bool:
	if _top_bar.visible and _top_bar.get_global_rect().grow(16.0).has_point(pos):
		return true
	if _table_bar.visible and _table_bar.get_global_rect().grow(16.0).has_point(pos):
		return true
	for btn in [_reset_button, _prev_table_button, _next_table_button, _table_picker_button]:
		if btn.visible and btn.get_global_rect().has_point(pos):
			return true
	return false


func _set_pointer(pressed: bool) -> void:
	if pressed == _pointer_down:
		return
	_pointer_down = pressed
	if pressed:
		if balance <= 0:
			balance += 10
			_show_toast("Fresh handful of coins!")
			_update_hud()
		_charging = true
		_charge = 0.0
		_last_haptic_step = -1
		_pin_board.set_charge(0.0)
	elif _charging:
		_charging = false
		_pin_board.set_charge(0.0)
		launch(_charge)


## Fires a coin from the right-side plunger up the semicircular brass arch.
## Enforces a short launch cadence and re-fires any resting lane coin instead
## of stacking overlapping coins inside the shooter lane.
func launch(power: float) -> bool:
	if _launch_cooldown > 0.0:
		return false
	var lane: Dictionary = _pin_board.inspect_launch_lane()
	if bool(lane["busy"]):
		return false
	var p := clampf(power, 0.0, 1.0)
	var resting: RigidBody3D = lane["resting_coin"]
	if resting != null:
		resting.sleeping = false
		resting.continuous_cd = true
		resting.linear_velocity = Vector3.ZERO
		resting.angular_velocity = Vector3.ZERO
		resting.global_transform = Transform3D(_pin_board.global_transform.basis, _pin_board.cup_position())
		resting.apply_central_impulse(_pin_board.up_slope() * lerpf(MIN_IMPULSE, MAX_IMPULSE, p))
		_launch_sound.pitch_scale = randf_range(0.94, 1.06) + p * 0.08
		_launch_sound.play()
		_launch_cooldown = launch_cooldown
		_has_launched = true
		return true

	if balance <= 0:
		balance += 10
		_show_toast("Fresh handful of coins!")
	var coin := COIN_SCENE.instantiate() as RigidBody3D
	coin.continuous_cd = true
	_coins.add_child(coin)
	coin.global_transform = Transform3D(_pin_board.global_transform.basis, _pin_board.cup_position())
	coin.tree_exiting.connect(_on_coin_removed)
	live_coins = _coins.get_child_count()
	coin.apply_central_impulse(_pin_board.up_slope() * lerpf(MIN_IMPULSE, MAX_IMPULSE, p))
	_launch_sound.pitch_scale = randf_range(0.94, 1.06) + p * 0.08
	_launch_sound.play()
	_launch_cooldown = launch_cooldown
	balance -= 1
	_has_launched = true
	_mark_dirty()
	_update_hud()
	return true


## Gently drops a flat coin (or heavy token) directly onto the upper pusher shelf.
func spawn_coin_at(point: Vector3) -> bool:
	return _drop_flat_coin_on_shelf(clampf(point.x, -0.80, 0.80), false)


func _drop_flat_coin_on_shelf(x_pos: float, heavy: bool) -> bool:
	var scene := HEAVY_TOKEN_SCENE if heavy else COIN_SCENE
	var coin := scene.instantiate() as RigidBody3D
	coin.position = Vector3(
		clampf(x_pos, -0.78, 0.78),
		0.18 if heavy else 0.16,
		DROP_Z_SHELF + randf_range(-0.02, 0.02)
	)
	coin.rotation = Vector3(0.0, randf() * TAU, 0.0)
	_coins.add_child(coin)
	coin.tree_exiting.connect(_on_coin_removed)
	live_coins = _coins.get_child_count()
	return true


# Start with a clean, flat, settled-looking two-tier pile (61 coins) positioned
# clear of UpperBackWall and the pusher's full sweep so nothing spills while idle.
func _prefill_table() -> void:
	# 16 flat coins across the upper pusher shelf (top y = 0.092), centered safely
	# between UpperBackWall (z = -0.46) and the retracted front edge (z = -0.28).
	for i in 16:
		var coin := COIN_SCENE.instantiate() as RigidBody3D
		var x := lerpf(-0.81, 0.81, float(i) / 15.0) + randf_range(-0.005, 0.005)
		var z := -0.370 + randf_range(-0.004, 0.004)
		coin.position = Vector3(clampf(x, -0.84, 0.84), 0.101, z)
		coin.rotation = Vector3(0.0, randf() * TAU, 0.0)
		_coins.add_child(coin)
		coin.tree_exiting.connect(_on_coin_removed)
		live_coins += 1

	# 16 flat coins across Layer 1 back row, safely ahead of pusher max reach (z = 0.48).
	for i in 16:
		var coin := COIN_SCENE.instantiate() as RigidBody3D
		var x := lerpf(-0.82, 0.82, float(i) / 15.0) + randf_range(-0.005, 0.005)
		var z := 0.545 + randf_range(-0.004, 0.004)
		coin.position = Vector3(clampf(x, -0.85, 0.85), 0.009, z)
		coin.rotation = Vector3(0.0, randf() * TAU, 0.0)
		_coins.add_child(coin)
		coin.tree_exiting.connect(_on_coin_removed)
		live_coins += 1

	# 15 staggered flat coins across Layer 1 front row, near the front edge without tipping.
	for i in 15:
		var coin := COIN_SCENE.instantiate() as RigidBody3D
		var x := lerpf(-0.77, 0.77, float(i) / 14.0) + randf_range(-0.005, 0.005)
		var z := 0.640 + randf_range(-0.004, 0.004)
		coin.position = Vector3(clampf(x, -0.84, 0.84), 0.009, z)
		coin.rotation = Vector3(0.0, randf() * TAU, 0.0)
		_coins.add_child(coin)
		coin.tree_exiting.connect(_on_coin_removed)
		live_coins += 1

	# 14 flat coins on Layer 2 resting cleanly across the two Layer 1 rows.
	for i in 14:
		var coin := COIN_SCENE.instantiate() as RigidBody3D
		var x := lerpf(-0.75, 0.75, float(i) / 13.0) + randf_range(-0.005, 0.005)
		var z := 0.592 + randf_range(-0.004, 0.004)
		coin.position = Vector3(clampf(x, -0.82, 0.82), 0.027, z)
		coin.rotation = Vector3(0.0, randf() * TAU, 0.0)
		_coins.add_child(coin)
		coin.tree_exiting.connect(_on_coin_removed)
		live_coins += 1


func _play_clink(speed: float) -> void:
	var intensity := clampf((speed - 0.55) / 2.2, 0.0, 1.0)
	_clink_sound.volume_db = lerpf(-18.0, -7.0, intensity)
	_clink_sound.pitch_scale = randf_range(0.88, 1.14)
	_clink_sound.play()


func _on_bell_hit(ring_count: int, triggered_shower: bool) -> void:
	_bell_sound.pitch_scale = BELL_PITCH_STEPS[clampi(ring_count, 0, BELL_PITCH_STEPS.size() - 1)]
	_bell_sound.play()
	Input.vibrate_handheld(18)
	if triggered_shower:
		_jackpot_sound.pitch_scale = 1.06
		_jackpot_sound.play()
		_show_toast("Bell Shower! +5")
		for i in 5:
			_shower_queue.append(lerpf(-0.60, 0.60, float(i) / 4.0) + randf_range(-0.04, 0.04))
		_shower_timer = 0.05
	_mark_dirty()


func _on_bonus_gate_triggered(world_x: float) -> void:
	_gate_sound.pitch_scale = randf_range(0.98, 1.04)
	_gate_sound.play()
	Input.vibrate_handheld(25)
	_show_toast("Heavy Brass Token!")
	_drop_flat_coin_on_shelf(clampf(world_x, -0.70, 0.70), true)
	_mark_dirty()


func _on_coin_drained(coin: RigidBody3D) -> void:
	if not is_instance_valid(coin) or coin.is_queued_for_deletion():
		return
	_drain_sound.pitch_scale = randf_range(0.92, 1.04)
	_drain_sound.play()
	Input.vibrate_handheld(12)
	_show_toast("Out pocket!")
	_coins.remove_child(coin)
	coin.queue_free()
	live_coins = _coins.get_child_count()
	_mark_dirty()
	_update_hud()


func _on_coin_gilded(coin: RigidBody3D) -> void:
	if not is_instance_valid(coin) or coin.is_queued_for_deletion():
		return
	if not coin.make_gilded():
		return
	_bell_sound.pitch_scale = 1.38
	_bell_sound.play()
	Input.vibrate_handheld(14)
	_show_toast("Edge Graze! Gilded ×2")
	_mark_dirty()


## Returns the escalating tray payout multiplier (risky left ×5 down to safe right ×1).
func get_tray_multiplier(world_x: float) -> int:
	if world_x < -0.49:
		return 5
	elif world_x < 0.0:
		return 3
	elif world_x < 0.49:
		return 2
	return 1


func _on_coin_removed() -> void:
	live_coins = maxi(0, live_coins - 1)


func _setup_coin_multimesh() -> void:
	var coin_mesh := CylinderMesh.new()
	coin_mesh.top_radius = 0.045
	coin_mesh.bottom_radius = 0.045
	coin_mesh.height = 0.018
	coin_mesh.radial_segments = 16
	coin_mesh.rings = 1

	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.metallic = 0.88
	mat.roughness = 0.26

	_coin_mm = MultiMesh.new()
	_coin_mm.transform_format = MultiMesh.TRANSFORM_3D
	_coin_mm.use_colors = true
	_coin_mm.mesh = coin_mesh
	_coin_mm.instance_count = 192
	_coin_mm.visible_instance_count = 0

	_coin_multimesh_node = MultiMeshInstance3D.new()
	_coin_multimesh_node.name = "CoinMultiMesh"
	_coin_multimesh_node.multimesh = _coin_mm
	_coin_multimesh_node.material_override = mat
	_coin_multimesh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_coin_multimesh_node)


func _on_coins_child_entered(node: Node) -> void:
	if node is RigidBody3D and not bool(node.get("is_heavy_token")):
		_standard_coins.append(node as RigidBody3D)


func _on_coins_child_exiting(node: Node) -> void:
	if node is RigidBody3D:
		_standard_coins.erase(node as RigidBody3D)


func _update_coin_multimesh() -> void:
	if _coin_mm == null:
		return
	var count := _standard_coins.size()
	if count > _coin_mm.instance_count:
		_coin_mm.instance_count = int(ceili(float(count) / 64.0)) * 64
	_coin_mm.visible_instance_count = count
	for i in count:
		var c := _standard_coins[i]
		if not is_instance_valid(c):
			continue
		_coin_mm.set_instance_transform(i, c.global_transform)
		_coin_mm.set_instance_color(i, c.coin_color)


func _on_payout_area_body_entered(body: Node3D) -> void:
	if not body.is_in_group("coins"):
		return
	var tray_mult := get_tray_multiplier(body.global_position.x)
	var is_heavy := bool(body.get("is_heavy_token"))
	var is_gilded := bool(body.get("gilded"))
	var base_val := int(body.get("payout_value")) if body.get("payout_value") != null else 1
	var coin_mult := int(body.get("bonus_multiplier")) if body.get("bonus_multiplier") != null else 1
	var value := base_val * coin_mult * tray_mult
	var fx_pos := body.global_position

	if tray_mult >= 5:
		_jackpot_sound.pitch_scale = 1.0
		_jackpot_sound.play()
		_jackpot_light_boost = 1.0
		_spawn_sparkle_burst(Vector3(fx_pos.x, -0.18, 1.02))
		Input.vibrate_handheld(55)
		if is_gilded:
			_show_toast("Gilded Jackpot! +%d" % value)
		elif is_heavy:
			_show_toast("Mega Token! +%d" % value)
		else:
			_show_toast("Jackpot ×5! +%d" % value)
	elif tray_mult == 3:
		_payout_sound.pitch_scale = 1.12
		_payout_sound.play()
		Input.vibrate_handheld(18)
		if is_gilded:
			_show_toast("Gilded ×3! +%d" % value)
		elif is_heavy:
			_show_toast("Brass Token ×3! +%d" % value)
	else:
		_payout_sound.pitch_scale = 1.03 if tray_mult == 2 else 0.94
		_payout_sound.play()
		Input.vibrate_handheld(10)
		if is_gilded:
			_show_toast("Gilded ×%d! +%d" % [tray_mult, value])
		elif is_heavy:
			_show_toast("Brass Token ×%d! +%d" % [tray_mult, value])

	payout += value
	table_payout += value
	balance += value
	body.queue_free()
	_mark_dirty()
	_update_hud()


func _spawn_sparkle_burst(origin: Vector3) -> void:
	var particles := CPUParticles3D.new()
	var quad := BoxMesh.new()
	quad.size = Vector3(0.025, 0.025, 0.025)
	particles.mesh = quad
	particles.material_override = _sparkle_mat
	particles.one_shot = true
	particles.explosiveness = 0.92
	particles.amount = 18
	particles.lifetime = 0.65
	particles.direction = Vector3(0.0, 1.0, 0.25)
	particles.spread = 52.0
	particles.initial_velocity_min = 0.9
	particles.initial_velocity_max = 1.8
	particles.gravity = Vector3(0.0, -3.5, 0.0)
	particles.scale_amount_min = 0.6
	particles.scale_amount_max = 1.2
	particles.position = origin
	add_child(particles)
	particles.emitting = true
	particles.finished.connect(particles.queue_free)


func _snapshot_live_table(refund_midflight_live: bool) -> Dictionary:
	var midflight_refund := _shower_queue.size()
	var coin_list: Array[Dictionary] = []
	for child in _coins.get_children():
		if not (child is RigidBody3D):
			continue
		var p: Vector3 = child.global_position
		if p.y > 0.34:
			midflight_refund += 1
			if refund_midflight_live:
				_coins.remove_child(child)
				child.queue_free()
			continue
		if p.y < -0.05 or p.z > 0.80:
			continue
		var entry := {
			"x": snappedf(p.x, 0.0005),
			"y": snappedf(p.y, 0.0005),
			"z": snappedf(p.z, 0.0005),
			"ry": snappedf(child.rotation.y, 0.005),
			"heavy": bool(child.get("is_heavy_token")),
		}
		if bool(child.get("gilded")):
			entry["gilded"] = true
		coin_list.append(entry)

	if refund_midflight_live:
		balance += midflight_refund
		_shower_queue.clear()

	var table_id := 1
	if _active_table >= 0 and _active_table < _tables.size():
		table_id = int(_tables[_active_table].get("id", _active_table + 1))

	return {
		"table": {
			"id": table_id,
			"name": _pin_board.get_layout_name(),
			"payout": table_payout,
			"pusher_time": _pusher.get_cycle_phase(),
			"layout": _pin_board.get_layout_state(),
			"coins": coin_list,
		},
		"midflight_refund": midflight_refund,
	}


func _apply_table_state(table: Dictionary) -> void:
	table_payout = maxi(0, int(table.get("payout", 0)))
	var layout_data: Variant = table.get("layout", {})
	if layout_data is Dictionary:
		var info: Dictionary = _pin_board.restore_layout_state(layout_data)
		table["name"] = info.name
	_pusher.set_cycle_phase(float(table.get("pusher_time", 0.0)))

	for coin in _coins.get_children():
		_coins.remove_child(coin)
		coin.queue_free()
	_shower_queue.clear()
	live_coins = 0

	var saved_coins: Variant = table.get("coins", [])
	if saved_coins is Array and not (saved_coins as Array).is_empty():
		for entry in (saved_coins as Array):
			if not (entry is Dictionary):
				continue
			var d: Dictionary = entry
			var scene := HEAVY_TOKEN_SCENE if bool(d.get("heavy", false)) else COIN_SCENE
			var coin := scene.instantiate() as RigidBody3D
			coin.position = Vector3(
				float(d.get("x", 0.0)),
				float(d.get("y", 0.02)),
				float(d.get("z", 0.30))
			)
			coin.rotation = Vector3(0.0, float(d.get("ry", 0.0)), 0.0)
			_coins.add_child(coin)
			if bool(d.get("gilded", false)) and coin.has_method("make_gilded"):
				coin.make_gilded()
			coin.tree_exiting.connect(_on_coin_removed)
			live_coins += 1
	else:
		_prefill_table()


## Saves player pocket, lifetime total, and every table's independent state atomically as JSON.
func save_game(path: String = "") -> bool:
	var target := path if not path.is_empty() else save_path
	var snap := _snapshot_live_table(false)
	var saved_balance := balance + int(snap["midflight_refund"])
	var tables_out: Array[Dictionary] = []
	for i in _tables.size():
		if i == _active_table:
			tables_out.append(snap["table"])
		else:
			tables_out.append(_tables[i])
	if tables_out.is_empty():
		tables_out.append(snap["table"])

	var payload := {
		"version": SAVE_VERSION,
		"balance": saved_balance,
		"total_payout": payout,
		"active_table": clampi(_active_table, 0, tables_out.size() - 1),
		"next_table_id": _next_table_id,
		"tables": tables_out,
	}
	var json_text := JSON.stringify(payload)
	var tmp_path := target + ".tmp"
	var tmp_file := FileAccess.open(tmp_path, FileAccess.WRITE)
	if tmp_file != null:
		tmp_file.store_string(json_text)
		tmp_file.close()
		var abs_tmp := ProjectSettings.globalize_path(tmp_path)
		var abs_target := ProjectSettings.globalize_path(target)
		var err := DirAccess.rename_absolute(abs_tmp, abs_target)
		if err == OK:
			return true
	var file := FileAccess.open(target, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(json_text)
	file.close()
	return true


## Loads saved multi-table progress (v2) or migrates a legacy single-table save (v1).
func load_game(path: String = "") -> bool:
	var target := path if not path.is_empty() else save_path
	if not FileAccess.file_exists(target):
		return false
	var file := FileAccess.open(target, FileAccess.READ)
	if file == null:
		return false
	var raw := file.get_as_text()
	file.close()

	var parsed: Variant = JSON.parse_string(raw)
	if not (parsed is Dictionary):
		return false
	var data: Dictionary = parsed
	var version := int(data.get("version", 0))

	if version == 2:
		balance = maxi(0, int(data.get("balance", START_BALANCE)))
		payout = maxi(0, int(data.get("total_payout", 0)))
		var loaded_tables: Variant = data.get("tables", [])
		if not (loaded_tables is Array) or (loaded_tables as Array).is_empty():
			return false
		_tables.clear()
		for t in (loaded_tables as Array):
			if t is Dictionary:
				_tables.append(t)
		if _tables.is_empty():
			return false
		_active_table = clampi(int(data.get("active_table", 0)), 0, _tables.size() - 1)
		_next_table_id = maxi(_tables.size() + 1, int(data.get("next_table_id", _tables.size() + 1)))
	elif version == 1:
		balance = maxi(0, int(data.get("balance", START_BALANCE)))
		payout = maxi(0, int(data.get("payout", 0)))
		_tables = [{
			"id": 1,
			"name": _pin_board.get_layout_name(),
			"payout": payout,
			"pusher_time": float(data.get("pusher_time", 0.0)),
			"layout": data.get("layout", {}),
			"coins": data.get("coins", []),
		}]
		_active_table = 0
		_next_table_id = 2
	else:
		return false

	var reordered := _ensure_all_parlor_tables()
	_apply_table_state(_tables[_active_table])
	_has_launched = true
	_save_dirty = false
	if reordered:
		_mark_dirty()
	_update_hud()
	return true


func _make_default_tables() -> Array[Dictionary]:
	var count: int = _pin_board.get_archetype_count()
	var list: Array[Dictionary] = []
	for i in count:
		list.append({
			"id": i + 1,
			"name": _pin_board.get_archetype_name(i),
			"payout": 0,
			"pusher_time": 0.0,
			"layout": {
				"seed": 101 + i * 101,
				"archetype": i,
				"bell_rings": 0,
			},
			"coins": [],
		})
	return list


# Normalizes any loaded table list into canonical 0..11 parlor order with zero
# duplicate archetypes. Keeps the richer copy if an older save had duplicates.
func _ensure_all_parlor_tables() -> bool:
	var count: int = _pin_board.get_archetype_count()
	var active_arch := 0
	if _active_table >= 0 and _active_table < _tables.size():
		var a_lay: Variant = _tables[_active_table].get("layout", {})
		if a_lay is Dictionary:
			active_arch = clampi(int((a_lay as Dictionary).get("archetype", 0)), 0, count - 1)

	var changed := (_tables.size() != count)
	var by_arch: Dictionary = {}
	for i in _tables.size():
		var t: Dictionary = _tables[i]
		var lay: Variant = t.get("layout", {})
		var arch := int((lay as Dictionary).get("archetype", i)) if lay is Dictionary else i
		arch = clampi(arch, 0, count - 1)
		if arch != i or int(t.get("id", -1)) != arch + 1:
			changed = true
		if by_arch.has(arch):
			changed = true
			var prev: Dictionary = by_arch[arch]
			var prev_is_active := bool(prev.get("_was_active", false))
			var cur_is_active := (i == _active_table)
			var prev_pay := int(prev.get("payout", 0))
			var cur_pay := int(t.get("payout", 0))
			var prev_coins := (prev.get("coins", []) as Array).size() if prev.get("coins", []) is Array else 0
			var cur_coins := (t.get("coins", []) as Array).size() if t.get("coins", []) is Array else 0
			var keep_cur := false
			if cur_is_active and not prev_is_active:
				keep_cur = true
			elif cur_is_active == prev_is_active:
				if cur_pay > prev_pay or (cur_pay == prev_pay and cur_coins > prev_coins):
					keep_cur = true
			if not keep_cur:
				continue
		var entry := t.duplicate(true)
		entry["_was_active"] = (i == _active_table)
		by_arch[arch] = entry

	var canonical: Array[Dictionary] = []
	for arch in count:
		if by_arch.has(arch):
			var kept: Dictionary = by_arch[arch]
			kept.erase("_was_active")
			var lay_dict: Dictionary = kept.get("layout", {}) if kept.get("layout", {}) is Dictionary else {}
			lay_dict["archetype"] = arch
			kept["layout"] = lay_dict
			kept["id"] = arch + 1
			kept["name"] = _pin_board.get_archetype_name(arch)
			canonical.append(kept)
		else:
			changed = true
			canonical.append({
				"id": arch + 1,
				"name": _pin_board.get_archetype_name(arch),
				"payout": 0,
				"pusher_time": 0.0,
				"layout": {
					"seed": 101 + arch * 101,
					"archetype": arch,
					"bell_rings": 0,
				},
				"coins": [],
			})

	_tables = canonical
	_active_table = active_arch
	_next_table_id = count + 1
	return changed


func get_table_count() -> int:
	return _tables.size()


func get_active_table_index() -> int:
	return _active_table


## Creates a brand-new table with its own coin pile, layout, pusher phase, and counter.
func create_new_table(seed_override: int = -1, archetype_override: int = -1) -> Dictionary:
	if _tables.size() >= MAX_TABLES:
		_show_toast("Max %d tables — tap ↻ to refresh this one" % MAX_TABLES)
		return {}
	if _active_table >= 0 and _active_table < _tables.size():
		var snap := _snapshot_live_table(true)
		_tables[_active_table] = snap["table"]

	for coin in _coins.get_children():
		_coins.remove_child(coin)
		coin.queue_free()
	_shower_queue.clear()
	live_coins = 0
	table_payout = 0
	_launch_cooldown = 0.0

	var info: Dictionary = _pin_board.generate_layout(seed_override, archetype_override)
	_pusher.set_cycle_phase(0.0)
	_prefill_table()

	var new_id := _next_table_id
	_next_table_id += 1
	_tables.append({
		"id": new_id,
		"name": info.name,
		"payout": 0,
		"pusher_time": 0.0,
		"layout": _pin_board.get_layout_state(),
		"coins": [],
	})
	_active_table = _tables.size() - 1

	_gate_sound.pitch_scale = 1.08
	_gate_sound.play()
	Input.vibrate_handheld(15)
	_show_toast("New Table #%d: %s" % [new_id, info.name])
	_update_hud()
	if persistence_enabled:
		_save_dirty = false
		save_game()
	return info


## Switches to another table, preserving the outgoing table's exact coin pile and state.
func switch_table(index: int) -> bool:
	if _tables.size() <= 1:
		return false
	var target := posmod(index, _tables.size())
	if target == _active_table:
		return false
	var snap := _snapshot_live_table(true)
	_tables[_active_table] = snap["table"]
	_active_table = target
	_launch_cooldown = 0.0
	_apply_table_state(_tables[_active_table])

	_gate_sound.pitch_scale = 0.96
	_gate_sound.play()
	Input.vibrate_handheld(12)
	var t := _tables[_active_table]
	_show_toast("%s (%d/%d)" % [str(t.get("name", _pin_board.get_layout_name())), _active_table + 1, _tables.size()])
	_update_hud()
	if persistence_enabled:
		_save_dirty = false
		save_game()
	return true


func next_table() -> void:
	switch_table(_active_table + 1)


func prev_table() -> void:
	switch_table(_active_table - 1)


## Opens the warm-brass Table Picker gallery with board-only thumbnails.
func open_table_picker() -> void:
	_charging = false
	_pointer_down = false
	_pin_board.set_charge(0.0)
	if _active_table >= 0 and _active_table < _tables.size():
		_tables[_active_table]["name"] = _pin_board.get_layout_name()
		_tables[_active_table]["layout"] = _pin_board.get_layout_state()
	_picker_reset_drag()
	_rebuild_picker_grid()
	_picker_scroll.scroll_vertical = 0
	_picker_scroll_f = 0.0
	_picker_overlay.visible = true


## Closes the Table Picker gallery overlay.
func close_table_picker() -> void:
	_picker_reset_drag()
	_picker_overlay.visible = false


func _picker_reset_drag() -> void:
	if _picker_pressed_idx >= 0 and _picker_pressed_idx < _picker_cards.size():
		var card := _picker_cards[_picker_pressed_idx]
		if is_instance_valid(card):
			card.add_theme_stylebox_override("panel", _make_card_style(_picker_pressed_idx == _active_table))
	_picker_drag_active = false
	_picker_drag_moved = false
	_picker_pressed_idx = -1
	_picker_touch_id = -1
	_picker_scroll_vel = 0.0


func _picker_max_scroll() -> float:
	var content_h := maxf(_picker_grid.size.y, _picker_grid.get_combined_minimum_size().y)
	var view_h := _picker_scroll.size.y
	if view_h < 1.0:
		view_h = 200.0
	var by_size := maxf(0.0, content_h - view_h)
	var bar := _picker_scroll.get_v_scroll_bar()
	var by_bar := maxf(0.0, bar.max_value - bar.page) if bar != null else 0.0
	return maxf(by_size, by_bar)


func _picker_card_at(pos: Vector2) -> int:
	if not _picker_scroll.get_global_rect().has_point(pos):
		return -1
	for i in _picker_cards.size():
		var card := _picker_cards[i]
		if is_instance_valid(card) and card.get_global_rect().has_point(pos):
			return i
	return -1


func _picker_begin_drag(pos: Vector2) -> void:
	_picker_drag_active = true
	_picker_drag_moved = false
	_picker_drag_start = pos
	_picker_last_y = pos.y
	_picker_last_ms = Time.get_ticks_msec()
	_picker_scroll_f = float(_picker_scroll.scroll_vertical)
	_picker_scroll_vel = 0.0
	_picker_pressed_idx = _picker_card_at(pos)
	if _picker_pressed_idx >= 0 and _picker_pressed_idx < _picker_cards.size():
		_picker_cards[_picker_pressed_idx].add_theme_stylebox_override("panel", _make_card_style(true))


func _picker_update_drag(pos: Vector2) -> void:
	var dy := pos.y - _picker_last_y
	var now_ms := Time.get_ticks_msec()
	var dt := maxf(0.008, float(now_ms - _picker_last_ms) / 1000.0)
	_picker_last_y = pos.y
	_picker_last_ms = now_ms

	if not _picker_drag_moved and pos.distance_to(_picker_drag_start) > PICKER_DRAG_THRESHOLD:
		_picker_drag_moved = true
		if _picker_pressed_idx >= 0 and _picker_pressed_idx < _picker_cards.size():
			_picker_cards[_picker_pressed_idx].add_theme_stylebox_override("panel", _make_card_style(_picker_pressed_idx == _active_table))

	var max_scroll := _picker_max_scroll()
	_picker_scroll_f = clampf(_picker_scroll_f - dy, 0.0, max_scroll)
	_picker_scroll.scroll_vertical = int(round(_picker_scroll_f))
	var inst_vel := clampf(-dy / dt, -3600.0, 3600.0)
	_picker_scroll_vel = lerpf(_picker_scroll_vel, inst_vel, 0.55)


func _picker_end_drag() -> void:
	var was_drag := _picker_drag_moved
	var idx := _picker_pressed_idx
	if idx >= 0 and idx < _picker_cards.size() and is_instance_valid(_picker_cards[idx]):
		_picker_cards[idx].add_theme_stylebox_override("panel", _make_card_style(idx == _active_table))
	_picker_drag_active = false
	_picker_pressed_idx = -1
	if not was_drag and idx >= 0 and idx < _tables.size():
		_picker_scroll_vel = 0.0
		close_table_picker()
		if idx != _active_table:
			switch_table(idx)


func _get_board_thumbnail(layout_state: Dictionary) -> Texture2D:
	var key := "%d:%d" % [int(layout_state.get("seed", 0)), int(layout_state.get("archetype", 0))]
	if _board_thumb_cache.has(key):
		return _board_thumb_cache[key]
	var tex: Texture2D = _pin_board.render_layout_thumbnail(layout_state)
	_board_thumb_cache[key] = tex
	return tex


func _make_card_style(active: bool) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.20, 0.13, 0.08, 0.96) if active else Color(0.14, 0.09, 0.06, 0.92)
	s.border_width_left = 3 if active else 2
	s.border_width_top = 3 if active else 2
	s.border_width_right = 3 if active else 2
	s.border_width_bottom = 3 if active else 2
	s.border_color = Color(1.0, 0.82, 0.34, 1.0) if active else Color(0.65, 0.48, 0.22, 0.85)
	s.corner_radius_top_left = 14
	s.corner_radius_top_right = 14
	s.corner_radius_bottom_right = 14
	s.corner_radius_bottom_left = 14
	return s


func _rebuild_picker_grid() -> void:
	_picker_cards.clear()
	for child in _picker_grid.get_children():
		_picker_grid.remove_child(child)
		child.queue_free()

	for i in _tables.size():
		var t: Dictionary = _tables[i]
		var is_active := (i == _active_table)
		var card := PanelContainer.new()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.custom_minimum_size = Vector2(0, 256)
		card.mouse_filter = Control.MOUSE_FILTER_PASS
		card.set_meta("table_index", i)
		card.add_theme_stylebox_override("panel", _make_card_style(is_active))

		var margin := MarginContainer.new()
		margin.set_anchors_preset(Control.PRESET_FULL_RECT)
		margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
		margin.add_theme_constant_override("margin_left", 10)
		margin.add_theme_constant_override("margin_top", 10)
		margin.add_theme_constant_override("margin_right", 10)
		margin.add_theme_constant_override("margin_bottom", 10)
		card.add_child(margin)

		var vb := VBoxContainer.new()
		vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.add_theme_constant_override("separation", 6)
		margin.add_child(vb)

		var thumb := TextureRect.new()
		thumb.custom_minimum_size = Vector2(0, 188)
		thumb.size_flags_vertical = Control.SIZE_EXPAND_FILL
		thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var layout_state: Dictionary = t.get("layout", {}) if t.get("layout") is Dictionary else {}
		thumb.texture = _get_board_thumbnail(layout_state)
		vb.add_child(thumb)

		var title := Label.new()
		title.mouse_filter = Control.MOUSE_FILTER_IGNORE
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		title.add_theme_font_size_override("font_size", 20)
		title.add_theme_color_override("font_color", Color(1.0, 0.88, 0.50) if is_active else Color(0.92, 0.82, 0.62))
		title.text = str(t.get("name", _pin_board.get_layout_name()))
		vb.add_child(title)

		_picker_grid.add_child(card)
		_picker_cards.append(card)


func _mark_dirty() -> void:
	if not persistence_enabled:
		return
	_save_dirty = true
	_save_debounce = SAVE_DEBOUNCE


## Regenerates the active table's upper layout while keeping its lower coin pile intact.
func new_layout(seed_override: int = -1, archetype_override: int = -1) -> Dictionary:
	for coin in _coins.get_children():
		if coin is RigidBody3D and coin.global_position.y > 0.34:
			balance += 1
			_coins.remove_child(coin)
			coin.queue_free()
	var arch := archetype_override
	if arch < 0 and _active_table >= 0 and _active_table < _tables.size():
		var lay: Variant = _tables[_active_table].get("layout", {})
		if lay is Dictionary:
			arch = int((lay as Dictionary).get("archetype", _active_table))
	var info: Dictionary = _pin_board.generate_layout(seed_override, arch)
	if _active_table >= 0 and _active_table < _tables.size():
		_tables[_active_table]["name"] = info.name
		_tables[_active_table]["layout"] = _pin_board.get_layout_state()
	_gate_sound.pitch_scale = 1.08
	_gate_sound.play()
	Input.vibrate_handheld(15)
	_show_toast("New Board: %s" % info.name)
	_update_hud()
	if persistence_enabled:
		_save_dirty = false
		save_game()
	return info


func _restart() -> void:
	for coin in _coins.get_children():
		_coins.remove_child(coin)
		coin.queue_free()
	_shower_queue.clear()
	live_coins = 0
	table_payout = 0
	balance = maxi(balance, START_BALANCE)
	_regen_timer = 0.0
	_charging = false
	_charge = 0.0
	_launch_cooldown = 0.0
	_pin_board.set_charge(0.0)
	_pusher.set_cycle_phase(0.0)
	var cur_arch := 0
	if _active_table >= 0 and _active_table < _tables.size():
		var lay: Variant = _tables[_active_table].get("layout", {})
		if lay is Dictionary:
			cur_arch = int((lay as Dictionary).get("archetype", _active_table))
	var info: Dictionary = _pin_board.generate_layout(-1, cur_arch)
	_prefill_table()
	if _active_table >= 0 and _active_table < _tables.size():
		_tables[_active_table]["name"] = info.name
		_tables[_active_table]["payout"] = 0
		_tables[_active_table]["pusher_time"] = 0.0
		_tables[_active_table]["layout"] = _pin_board.get_layout_state()
		_tables[_active_table]["coins"] = []
	_show_toast("Fresh Table: %s" % info.name)
	_update_hud()
	if persistence_enabled:
		_save_dirty = false
		save_game()


func _show_toast(message: String) -> void:
	_toast_label.text = message
	_toast_label.modulate.a = 0.95
	_toast_timer = 1.6


func _update_hud() -> void:
	_balance_label.text = "Coins: %d" % balance
	_payout_label.text = "Total: %d" % payout
	if _active_table >= 0 and _active_table < _tables.size():
		var t := _tables[_active_table]
		_table_picker_button.text = "%s · %d ▾" % [str(t.get("name", _pin_board.get_layout_name())), table_payout]
	else:
		_table_picker_button.text = "%s · %d ▾" % [_pin_board.get_layout_name(), table_payout]
	var can_switch := _tables.size() > 1
	_prev_table_button.disabled = not can_switch
	_next_table_button.disabled = not can_switch
