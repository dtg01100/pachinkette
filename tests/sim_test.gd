extends SceneTree
## Headless physics & framing test for the warm brass portrait coin pusher.
## Run with:
##   godot --headless --path . --fixed-fps 60 --script res://tests/sim_test.gd

const IDLE_END_FRAME := 360
const DROPS := 40
const LAUNCHES := 60
const SIM_FRAMES := 2760
const PICKER_CHECK_FRAME := SIM_FRAMES + 2
const SPAM_END_FRAME := PICKER_CHECK_FRAME + 180
const SETTLE_END_FRAME := SPAM_END_FRAME + 180
const PLUNGER_CHECK_FRAME := SETTLE_END_FRAME + 25
const SHELF_ISO_FRAME := PLUNGER_CHECK_FRAME + 45
const DRAIN_START_FRAME := SHELF_ISO_FRAME + 15
const DRAIN_TEST_END_FRAME := DRAIN_START_FRAME + 240

var _main: Node3D
var _frames := 0
var _initial_prefill_coins := 0
var _drops := 0
var _launches := 0
var _launches_succeeded := 0
var _spam_launches_succeeded := 0
var _pre_spam_checked := false
var _plunger_test_coin: RigidBody3D = null
var _plunger_test_fired := false
var _behind_plunger_count := 0
var _drain_test_active := false
var _max_power_fired := 0
var _max_power_drained := 0
var _failed := false
var _max_y_seen := 0.0
var _min_board_x := 100.0
var _max_board_x := -100.0
var _max_deck_coin_y := 0.0
var _overshot_count := 0
var _escaped_count := 0
var _bell_hits := 0
var _gate_hits := 0
var _power_cursor := 0
var _mover_initial_xform: Dictionary = {}
var _mover_moved := false
var _swapped_layout := false


func _init() -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	_main = scene.instantiate()
	_main.persistence_enabled = false
	root.add_child(_main)
	_main.balance = 100000


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 2:
		var pb := _main.get_node("PinBoard")
		pb.bell_hit.connect(func(_r: int, _s: bool) -> void: _bell_hits += 1)
		pb.bonus_gate_triggered.connect(func(_x: float) -> void: _gate_hits += 1)
		pb.coin_drained.connect(func(_c: RigidBody3D) -> void:
			if _drain_test_active:
				_max_power_drained += 1
		)
		_check_orientation_and_framing()
		_check_all_layouts()
		_snapshot_movers()
		_initial_prefill_coins = _main.live_coins
	if _frames == 30:
		_verify_movers_animated()

	if _frames == IDLE_END_FRAME:
		if int(_main.payout) != 0 or int(_main.live_coins) != _initial_prefill_coins:
			printerr("FAIL: starter coins spilled while idle (payout=%d live=%d/%d)" % [_main.payout, _main.live_coins, _initial_prefill_coins])
			_failed = true
		else:
			print("idle start verified: payout=0 live=%d/%d after 2 full pusher cycles" % [_main.live_coins, _initial_prefill_coins])

	if _frames == 1560 and not _swapped_layout:
		_swapped_layout = true
		var swap_info: Dictionary = _main.new_layout(42, 0)
		print("mid-run layout swap: %s (movers=%d pins=%d)" % [swap_info.name, swap_info.moving_count, swap_info.pin_count])
		if int(swap_info.moving_count) < 2 or int(swap_info.pin_count) < 12:
			printerr("FAIL: mid-run swapped layout invalid: %s" % swap_info)
			_failed = true
		_snapshot_movers()
	if _frames == 1590:
		_verify_movers_animated()

	if _frames > IDLE_END_FRAME and _frames % 12 == 0 and _drops < DROPS:
		_main.spawn_coin_at(Vector3(randf_range(-0.75, 0.75), 0.0, -0.32))
		_drops += 1
	elif _frames > IDLE_END_FRAME and _frames % 28 == 0 and _drops >= DROPS and _launches < LAUNCHES:
		# Sweep aimed power range across right, center, and left without purposely draining.
		var powers := [0.0, 0.25, 0.5, 0.72, 0.84]
		var p: float = powers[_power_cursor % powers.size()]
		_power_cursor += 1
		if _main.launch(p):
			_launches_succeeded += 1
		_launches += 1

	var pb_frame: Node3D = _main.get_node("PinBoard")
	for coin in _main.get_node("Coins").get_children():
		var p: Vector3 = coin.global_position
		var lp_check: Vector3 = pb_frame.to_local(p)
		if lp_check.x > 0.79 and lp_check.z > 0.66 and lp_check.z < 0.82 and lp_check.y > -0.02 and lp_check.y < 0.08 and p.y > 0.20:
			if _behind_plunger_count < 3:
				printerr("behind_plunger hit: world=%s local=%s" % [p, lp_check])
			_behind_plunger_count += 1
		_max_y_seen = maxf(_max_y_seen, p.y)
		if p.y > 0.35 and p.x < 0.78:
			_min_board_x = minf(_min_board_x, p.x)
			_max_board_x = maxf(_max_board_x, p.x)
		# After startup settle (t > 2s), coins resting/sliding on the lower deck
		# must never get catapulted high into the air.
		if _frames > 120 and p.z > 0.15 and p.z < 0.76 and p.y < 0.35:
			_max_deck_coin_y = maxf(_max_deck_coin_y, p.y)
		# Detect coins escaping out of the cabinet bounds.
		if absf(p.x) > 1.15 or p.y > 2.2 or p.z < -1.35 or p.z > 1.55:
			_escaped_count += 1
		# Detect coins flying straight over the pusher into the tray high up.
		if p.z > 0.76 and p.y > 0.25:
			_overshot_count += 1

	if _frames % 300 == 0 and _frames <= SIM_FRAMES:
		_print_timeline()
	if _frames == SIM_FRAMES and not _pre_spam_checked:
		_pre_spam_checked = true
		_check_save_and_reload()
		_check_legacy_save_ordering()
		_open_table_picker_check()
		return false
	if _frames == PICKER_CHECK_FRAME:
		_finish_table_picker_check()
		_dump_state()
		return false
	if _frames > PICKER_CHECK_FRAME and _frames <= SPAM_END_FRAME:
		# Spam low-power (0.0) launches every single physics frame at 60 Hz.
		if _main.launch(0.0):
			_spam_launches_succeeded += 1
		return false
	if _frames == SETTLE_END_FRAME:
		_check_low_power_spam_clear()
		_start_plunger_backstop_test()
		return false
	if _frames == PLUNGER_CHECK_FRAME:
		_finish_plunger_backstop_test()
		return false
	if _frames == SHELF_ISO_FRAME:
		_check_shelf_does_not_block_launch()
		_check_risk_reward_multipliers()
		return false
	if _frames == DRAIN_START_FRAME:
		_drain_test_active = true
		return false
	if _frames > DRAIN_START_FRAME and _frames < DRAIN_TEST_END_FRAME:
		if (_frames - DRAIN_START_FRAME) % 15 == 1 and _max_power_fired < 6:
			if _main.launch(1.0):
				_max_power_fired += 1
		return false
	if _frames == DRAIN_TEST_END_FRAME:
		_check_max_power_drains()
		quit(1 if _failed else 0)
		return true
	return false


func _check_orientation_and_framing() -> void:
	var cam: Camera3D = _main.get_node("Camera3D")
	var forward := -cam.global_transform.basis.z
	if forward.y > -0.3:
		printerr("FAIL: camera is not looking down at the table (forward=%s)" % forward)
		_failed = true
	var light: DirectionalLight3D = _main.get_node("DirectionalLight3D")
	var light_forward := -light.global_transform.basis.z
	if light_forward.y >= 0.0:
		printerr("FAIL: light is not shining downward (forward=%s)" % light_forward)
		_failed = true

	# Verify key cabinet bounding corners project inside the portrait 720x1280 viewport.
	# Headless mode uses a square dummy window, so compute projection explicitly
	# against the real 9:16 portrait aspect with Camera3D.keep_aspect = KEEP_WIDTH.
	var aspect := 720.0 / 1280.0
	var tan_half_h := tan(deg_to_rad(cam.fov * 0.5))
	var tan_half_v := tan_half_h / aspect
	var cam_inv := cam.global_transform.affine_inverse()
	var corners: Array[Vector3] = [
		Vector3(-1.05, 1.72, -0.98),
		Vector3(1.05, 1.72, -0.98),
		Vector3(-1.05, 0.20, -0.98),
		Vector3(1.05, 0.20, -0.98),
		Vector3(-1.03, -0.08, 1.42),
		Vector3(1.03, -0.08, 1.42),
		Vector3(-1.03, -0.42, 1.42),
		Vector3(1.03, -0.42, 1.42),
		Vector3(1.202, 0.085, -0.224), # external brass plunger knob outermost edge at full pullback
	]
	for c in corners:
		var lc := cam_inv * c
		if lc.z >= -0.05:
			printerr("FAIL: cabinet corner %s is behind camera (lc=%s)" % [c, lc])
			_failed = true
			continue
		var depth := -lc.z
		var u := 0.5 + 0.5 * (lc.x / (depth * tan_half_h))
		var v := 0.5 - 0.5 * (lc.y / (depth * tan_half_v))
		if u < 0.02 or u > 0.98 or v < 0.02 or v > 0.98:
			printerr("FAIL: cabinet corner %s outside 9:16 portrait viewport (u=%.3f, v=%.3f)" % [c, u, v])
			_failed = true

	# Verify camera sightlines to the external side-mounted plunger are not occluded by PillarRight.
	var pillar: MeshInstance3D = _main.get_node("PillarRight")
	var pillar_box: BoxMesh = pillar.mesh as BoxMesh
	var p_half: Vector3 = pillar_box.size * 0.5
	var p_min: Vector3 = pillar.global_position - p_half
	var p_max: Vector3 = pillar.global_position + p_half
	var pb: Node3D = _main.get_node("PinBoard")
	var plunger_pts := {
		"crossbar": pb.to_global(Vector3(1.15, 0.022, 0.685)),
		"spring": pb.to_global(Vector3(1.15, 0.022, 0.746)),
		"bracket": pb.to_global(Vector3(1.15, 0.022, 0.805)),
		"knob_rest": pb.to_global(Vector3(1.15, 0.022, 0.865)),
		"knob_pull": pb.to_global(Vector3(1.15, 0.022, 0.960)),
	}
	var occluded: Array[String] = []
	for key in plunger_pts:
		if _ray_hits_aabb(cam.global_position, plunger_pts[key], p_min, p_max):
			occluded.append(key)
	if not occluded.is_empty():
		printerr("FAIL: PillarRight occludes external plunger parts: %s" % [occluded])
		_failed = true
	else:
		print("plunger sightline verified: unoccluded from camera (pillar y=[%.2f..%.2f])" % [p_min.y, p_max.y])


func _ray_hits_aabb(p0: Vector3, p1: Vector3, bmin: Vector3, bmax: Vector3) -> bool:
	var tmin := 0.0
	var tmax := 1.0
	for i in 3:
		var d := p1[i] - p0[i]
		if absf(d) < 1e-9:
			if p0[i] < bmin[i] or p0[i] > bmax[i]:
				return false
		else:
			var t1 := (bmin[i] - p0[i]) / d
			var t2 := (bmax[i] - p0[i]) / d
			if t1 > t2:
				var tmp := t1
				t1 = t2
				t2 = tmp
			tmin = maxf(tmin, t1)
			tmax = minf(tmax, t2)
			if tmin > tmax:
				return false
	return tmin < 0.999 and tmax > 0.001


func _check_all_layouts() -> void:
	var pb := _main.get_node("PinBoard")
	var count: int = pb.get_archetype_count()
	for arch in count:
		var info: Dictionary = pb.generate_layout(100 + arch, arch)
		print("layout %d: %s movers=%d pins=%d moving_gate=%s" % [arch, info.name, info.moving_count, info.pin_count, info.moving_gate])
		if int(info.moving_count) < 2:
			printerr("FAIL: layout %d (%s) has fewer than 2 movers (%d)" % [arch, info.name, info.moving_count])
			_failed = true
		if int(info.pin_count) < 12:
			printerr("FAIL: layout %d (%s) has fewer than 12 pins (%d)" % [arch, info.name, info.pin_count])
			_failed = true
	# Start simulation on archetype 0 ("Clockwork Parlor").
	pb.generate_layout(7, 0)


func _snapshot_movers() -> void:
	_mover_initial_xform.clear()
	_mover_moved = false
	var pb := _main.get_node("PinBoard")
	for node in pb.get_mover_nodes():
		_mover_initial_xform[node.get_instance_id()] = node.transform


func _verify_movers_animated() -> void:
	var pb := _main.get_node("PinBoard")
	var moved_count := 0
	for n in pb.get_mover_nodes():
		var node := n as Node3D
		var id: int = node.get_instance_id()
		if not _mover_initial_xform.has(id):
			continue
		var prev: Transform3D = _mover_initial_xform[id]
		var dist: float = node.position.distance_to(prev.origin)
		var rot_diff: float = absf(node.rotation.y - prev.basis.get_euler().y)
		if dist > 0.005 or rot_diff > 0.02:
			moved_count += 1
	_mover_moved = moved_count > 0
	if not _mover_moved:
		printerr("FAIL: no moving clockwork nodes changed position or rotation over 30 frames")
		_failed = true
	else:
		print("movers verified live: %d animated" % moved_count)


func _print_timeline() -> void:
	var pusher: Node3D = _main.get_node("Pusher")
	var coins: Node3D = _main.get_node("Coins")
	var total_z := 0.0
	var max_z := -100.0
	var sleeping := 0
	for coin in coins.get_children():
		var p: Vector3 = coin.global_position
		total_z += p.z
		max_z = maxf(max_z, p.z)
		if coin is RigidBody3D and coin.sleeping:
			sleeping += 1
	var n := coins.get_child_count()
	print("t=%.0fs pusher_z=%.2f avg_z=%.3f max_z=%.3f sleeping=%d/%d max_y=%.2f x=[%.2f..%.2f] deck_y=%.2f bell=%d gate=%d"
		% [_frames / 60.0, pusher.position.z, total_z / maxi(n, 1), max_z, sleeping, n, _max_y_seen, _min_board_x, _max_board_x, _max_deck_coin_y, _bell_hits, _gate_hits])


func _check_save_and_reload() -> void:
	var test_path := "/tmp/lizgame_save_test.json"
	var coins_node := _main.get_node("Coins")
	var t1_saved := 0
	var t1_heavy := 0
	var expected_balance: int = _main.balance + _main._shower_queue.size()
	for child in coins_node.get_children():
		if not (child is RigidBody3D):
			continue
		var p: Vector3 = child.global_position
		if p.y > 0.34:
			expected_balance += 1
		elif p.y >= -0.05 and p.z <= 0.80:
			t1_saved += 1
			if bool(child.get("is_heavy_token")):
				t1_heavy += 1
	# Guarantee at least one heavy token and one gilded standard coin on Table 1.
	if t1_heavy == 0:
		var heavy_scene: PackedScene = load("res://scenes/heavy_token.tscn")
		var tok := heavy_scene.instantiate() as RigidBody3D
		tok.position = Vector3(0.0, 0.14, -0.32)
		coins_node.add_child(tok)
		t1_saved += 1
		t1_heavy += 1
	var t1_gilded := 0
	for c in coins_node.get_children():
		if bool(c.get("gilded")):
			t1_gilded += 1
	if t1_gilded == 0:
		for c in coins_node.get_children():
			if not bool(c.get("is_heavy_token")) and c.global_position.y <= 0.34 and c.global_position.z <= 0.80:
				c.make_gilded()
				t1_gilded = 1
				break

	var t1_total_payout: int = _main.payout
	var t1_table_payout: int = _main.table_payout
	var t1_layout: Dictionary = _main.get_node("PinBoard").get_layout_state()
	var t1_phase: float = _main.get_node("Pusher").get_cycle_phase()

	# Switch to Table 2 (Grand Pendulum, pre-populated in the 12-table parlor) and give it distinct state.
	if int(_main.get_table_count()) != 12:
		printerr("FAIL: expected 12 pre-populated parlor tables (got=%d)" % _main.get_table_count())
		_failed = true
		return
	if not _main.switch_table(2):
		printerr("FAIL: switch_table(2) returned false")
		_failed = true
		return
	var t2_layout_init: Dictionary = _main.get_node("PinBoard").get_layout_state()
	if int(_main.get_active_table_index()) != 2 or int(_main.table_payout) != 0 or int(t2_layout_init.get("archetype", -1)) != 2:
		printerr("FAIL: table 2 initial state unexpected (active=%d table_payout=%d layout=%s)" % [_main.get_active_table_index(), _main.table_payout, t2_layout_init])
		_failed = true
		return
	var heavy_scene2: PackedScene = load("res://scenes/heavy_token.tscn")
	var t2_tok := heavy_scene2.instantiate() as RigidBody3D
	t2_tok.position = Vector3(0.15, 0.14, -0.32)
	coins_node.add_child(t2_tok)
	var t2_expected_coins := coins_node.get_child_count()
	_main.table_payout = 7
	_main.payout += 7
	_main.get_node("Pusher").set_cycle_phase(1.25)
	var expected_total_payout: int = t1_total_payout + 7

	# Switch back to Table 0 and verify its state was preserved intact.
	if not _main.switch_table(0):
		printerr("FAIL: switch_table(0) returned false")
		_failed = true
		return
	if int(_main.table_payout) != t1_table_payout:
		printerr("FAIL: table 0 table_payout changed after switch (got=%d expected=%d)" % [_main.table_payout, t1_table_payout])
		_failed = true
	if coins_node.get_child_count() != t1_saved:
		printerr("FAIL: table 0 coin count changed after switch (got=%d expected=%d)" % [coins_node.get_child_count(), t1_saved])
		_failed = true
	var t1_layout_back: Dictionary = _main.get_node("PinBoard").get_layout_state()
	if int(t1_layout_back.get("seed", -99)) != int(t1_layout.get("seed", -1)):
		printerr("FAIL: table 0 layout seed changed after switch (got=%s expected=%s)" % [t1_layout_back, t1_layout])
		_failed = true
	if absf(_main.get_node("Pusher").get_cycle_phase() - t1_phase) >= 0.001:
		printerr("FAIL: table 0 pusher phase changed after switch")
		_failed = true

	# Save multi-table v2 JSON and load into a completely fresh Main instance.
	var ok: bool = _main.save_game(test_path)
	if not ok:
		printerr("FAIL: save_game returned false for %s" % test_path)
		_failed = true
		return

	var scene: PackedScene = load("res://scenes/main.tscn")
	var fresh := scene.instantiate() as Node3D
	fresh.persistence_enabled = false
	root.add_child(fresh)
	var loaded: bool = fresh.load_game(test_path)
	if not loaded:
		printerr("FAIL: load_game returned false for %s" % test_path)
		_failed = true
	else:
		if int(fresh.get_table_count()) != 12 or int(fresh.get_active_table_index()) != 0:
			printerr("FAIL: multi-table count/active mismatch (count=%d active=%d)" % [fresh.get_table_count(), fresh.get_active_table_index()])
			_failed = true
		if int(fresh.payout) != expected_total_payout:
			printerr("FAIL: total payout mismatch after reload (got=%d expected=%d)" % [fresh.payout, expected_total_payout])
			_failed = true
		if int(fresh.balance) != expected_balance:
			printerr("FAIL: balance mismatch after reload (got=%d expected=%d)" % [fresh.balance, expected_balance])
			_failed = true
		if int(fresh.table_payout) != t1_table_payout:
			printerr("FAIL: table 0 payout mismatch after reload (got=%d expected=%d)" % [fresh.table_payout, t1_table_payout])
			_failed = true
		var fresh_t1_layout: Dictionary = fresh.get_node("PinBoard").get_layout_state()
		if int(fresh_t1_layout.get("seed", -99)) != int(t1_layout.get("seed", -1)) \
				or int(fresh_t1_layout.get("archetype", -99)) != int(t1_layout.get("archetype", -1)) \
				or int(fresh_t1_layout.get("bell_rings", -99)) != int(t1_layout.get("bell_rings", -1)):
			printerr("FAIL: table 0 layout mismatch after reload (got=%s expected=%s)" % [fresh_t1_layout, t1_layout])
			_failed = true
		if absf(fresh.get_node("Pusher").get_cycle_phase() - t1_phase) >= 0.001:
			printerr("FAIL: table 0 pusher phase mismatch after reload")
			_failed = true
		var fresh_t1_coins := fresh.get_node("Coins")
		var fresh_t1_heavy := 0
		var fresh_t1_gilded := 0
		for c in fresh_t1_coins.get_children():
			if bool(c.get("is_heavy_token")):
				fresh_t1_heavy += 1
			if bool(c.get("gilded")) and int(c.get("bonus_multiplier")) == 2:
				fresh_t1_gilded += 1
		if fresh_t1_coins.get_child_count() != t1_saved or fresh_t1_heavy != t1_heavy or fresh_t1_gilded < t1_gilded:
			printerr("FAIL: table 0 coins mismatch after reload (got=%d/%d/gilded=%d expected=%d/%d/gilded=%d)" % [fresh_t1_coins.get_child_count(), fresh_t1_heavy, fresh_t1_gilded, t1_saved, t1_heavy, t1_gilded])
			_failed = true

		# Switch the reloaded instance to Table 2 and verify its independent state.
		fresh.switch_table(2)
		var fresh_t2_layout: Dictionary = fresh.get_node("PinBoard").get_layout_state()
		var fresh_t2_coins := fresh.get_node("Coins")
		var fresh_t2_heavy := 0
		for c in fresh_t2_coins.get_children():
			if bool(c.get("is_heavy_token")):
				fresh_t2_heavy += 1
		if int(fresh_t2_layout.get("seed", -99)) != int(t2_layout_init.get("seed", -1)) or int(fresh_t2_layout.get("archetype", -99)) != 2:
			printerr("FAIL: table 2 layout mismatch after reload (got=%s)" % fresh_t2_layout)
			_failed = true
		if int(fresh.table_payout) != 7:
			printerr("FAIL: table 2 payout mismatch after reload (got=%d expected=7)" % fresh.table_payout)
			_failed = true
		if absf(fresh.get_node("Pusher").get_cycle_phase() - 1.25) >= 0.001:
			printerr("FAIL: table 2 pusher phase mismatch after reload")
			_failed = true
		if fresh_t2_coins.get_child_count() != t2_expected_coins or fresh_t2_heavy != 1:
			printerr("FAIL: table 2 coins mismatch after reload (got=%d/%d expected=%d/1)" % [fresh_t2_coins.get_child_count(), fresh_t2_heavy, t2_expected_coins])
			_failed = true
		if not _failed:
			print("multi-table save/reload verified: tables=12 t0=(coins=%d heavy=%d payout=%d) t2=(coins=%d heavy=%d payout=%d) total=%d"
				% [t1_saved, t1_heavy, t1_table_payout, t2_expected_coins, fresh_t2_heavy, fresh.table_payout, fresh.payout])

	root.remove_child(fresh)
	fresh.free()
	DirAccess.remove_absolute(test_path)


func _check_legacy_save_ordering() -> void:
	var test_path := "/tmp/lizgame_legacy_test.json"
	var payload := {
		"version": 2,
		"balance": 88,
		"total_payout": 19,
		"active_table": 0,
		"next_table_id": 4,
		"tables": [
			{"id": 9, "name": "Concentric Arch", "payout": 12, "pusher_time": 0.4, "layout": {"seed": 303, "archetype": 3, "bell_rings": 1}, "coins": []},
			{"id": 2, "name": "Brass Windmills", "payout": 5, "pusher_time": 0.2, "layout": {"seed": 202, "archetype": 1, "bell_rings": 0}, "coins": []},
			{"id": 7, "name": "Concentric Arch", "payout": 2, "pusher_time": 0.0, "layout": {"seed": 909, "archetype": 3, "bell_rings": 0}, "coins": []},
		],
	}
	var f := FileAccess.open(test_path, FileAccess.WRITE)
	if f == null:
		printerr("FAIL: could not write legacy test save %s" % test_path)
		_failed = true
		return
	f.store_string(JSON.stringify(payload))
	f.close()

	var scene: PackedScene = load("res://scenes/main.tscn")
	var fresh := scene.instantiate() as Node3D
	fresh.persistence_enabled = false
	root.add_child(fresh)
	var loaded: bool = fresh.load_game(test_path)
	if not loaded:
		printerr("FAIL: load_game failed on legacy out-of-order save")
		_failed = true
	else:
		if int(fresh.get_table_count()) != 12:
			printerr("FAIL: legacy save did not normalize to 12 tables (got=%d)" % fresh.get_table_count())
			_failed = true
		if int(fresh.get_active_table_index()) != 3:
			printerr("FAIL: active table did not track Concentric Arch (got=%d expected=3)" % fresh.get_active_table_index())
			_failed = true
		if int(fresh.table_payout) != 12:
			printerr("FAIL: legacy dedup did not keep richer active copy (got=%d expected=12)" % fresh.table_payout)
			_failed = true
		for i in fresh._tables.size():
			var t: Dictionary = fresh._tables[i]
			var lay: Dictionary = t.get("layout", {})
			if int(lay.get("archetype", -1)) != i or int(t.get("id", -1)) != i + 1:
				printerr("FAIL: slot %d out of canonical order (id=%s arch=%s)" % [i, t.get("id"), lay.get("archetype")])
				_failed = true
				break
		fresh.switch_table(1)
		if int(fresh.table_payout) != 5:
			printerr("FAIL: Brass Windmills slot 1 lost payout (got=%d expected=5)" % fresh.table_payout)
			_failed = true
		if not _failed:
			print("legacy save ordering verified: 12 canonical tables, duplicates merged, active=3 payout=12")

	root.remove_child(fresh)
	fresh.free()
	DirAccess.remove_absolute(test_path)


func _open_table_picker_check() -> void:
	if _main.has_node("HUD/TopBar/LayoutButton"):
		printerr("FAIL: top-right LayoutButton (star) should be removed")
		_failed = true
	var btn_paths := [
		"HUD/TopBar/ResetButton",
		"HUD/TableBar/PrevTableButton",
		"HUD/TableBar/TablePickerButton",
		"HUD/TableBar/NextTableButton",
		"HUD/TablePickerOverlay/ModalPanel/VBox/Header/CloseButton",
	]
	for path in btn_paths:
		var btn: Button = _main.get_node(path)
		if btn.custom_minimum_size.y < 64.0:
			printerr("FAIL: button %s too small for touch (min_y=%.1f < 64)" % [path, btn.custom_minimum_size.y])
			_failed = true
	var overlay: Control = _main.get_node("HUD/TablePickerOverlay")
	_main.open_table_picker()
	if not overlay.visible:
		printerr("FAIL: TablePickerOverlay did not open")
		_failed = true


func _finish_table_picker_check() -> void:
	var overlay: Control = _main.get_node("HUD/TablePickerOverlay")
	var scroll: ScrollContainer = _main.get_node("HUD/TablePickerOverlay/ModalPanel/VBox/Scroll")
	var grid: GridContainer = _main.get_node("HUD/TablePickerOverlay/ModalPanel/VBox/Scroll/TableGrid")
	var expected_cards: int = 12
	if grid.get_child_count() != expected_cards:
		printerr("FAIL: TableGrid card count mismatch (got=%d expected=%d)" % [grid.get_child_count(), expected_cards])
		_failed = true
	for i in grid.get_child_count():
		var card := grid.get_child(i)
		var thumbs := card.find_children("*", "TextureRect", true, false)
		if thumbs.is_empty():
			printerr("FAIL: table card %d missing TextureRect thumbnail" % i)
			_failed = true
			continue
		var tex: Texture2D = (thumbs[0] as TextureRect).texture
		if tex == null or tex.get_width() != 180 or tex.get_height() != 156:
			printerr("FAIL: table card %d has invalid board thumbnail (%s)" % [i, tex])
			_failed = true
	# Simulate a vertical touch drag across the table list: must scroll, NOT switch tables.
	var active_before: int = _main.get_active_table_index()
	_main._picker_begin_drag(Vector2(200.0, 400.0))
	_main._picker_update_drag(Vector2(200.0, 280.0))
	_main._picker_end_drag()
	var scrolled_to: int = scroll.scroll_vertical
	if scrolled_to <= 0:
		printerr("FAIL: TablePicker drag did not scroll (scroll_vertical=%d grid_y=%.1f scroll_y=%.1f max_scroll=%.1f)" % [scrolled_to, grid.size.y, scroll.size.y, _main._picker_max_scroll()])
		_failed = true
	if _main.get_active_table_index() != active_before:
		printerr("FAIL: TablePicker drag accidentally changed active table (%d -> %d)" % [active_before, _main.get_active_table_index()])
		_failed = true
	_main.close_table_picker()
	if overlay.visible:
		printerr("FAIL: TablePickerOverlay did not close")
		_failed = true
	else:
		print("table picker verified: cards=%d touch_btns>=64px drag_scroll=%d (no accidental select) thumb=180x156" % [grid.get_child_count(), scrolled_to])


func _check_low_power_spam_clear() -> void:
	var pb: Node3D = _main.get_node("PinBoard")
	var lane_stuck := 0
	for coin in _main.get_node("Coins").get_children():
		var p: Vector3 = coin.global_position
		var lp: Vector3 = pb.to_local(p)
		if lp.x > 0.79 and lp.z > 0.15 and p.y > 0.34:
			lane_stuck += 1
	if _spam_launches_succeeded < 10:
		printerr("FAIL: low-power spam blocked too aggressively (%d succeeded in 3s)" % _spam_launches_succeeded)
		_failed = true
	if lane_stuck > 0:
		printerr("FAIL: coins stuck in launch lane after low-power spam (%d)" % lane_stuck)
		_failed = true
	var final_ok: bool = _main.launch(0.0)
	if not final_ok:
		printerr("FAIL: final launch after low-power spam settle returned false")
		_failed = true
	if _spam_launches_succeeded >= 10 and lane_stuck == 0 and final_ok:
		print("low-power spam verified: spam_ok=%d lane_stuck=0 final_launch=true" % _spam_launches_succeeded)


func _start_plunger_backstop_test() -> void:
	var pb: Node3D = _main.get_node("PinBoard")
	pb.set_charge(1.0)
	var coin_scene: PackedScene = load("res://scenes/coin.tscn")
	var coin := coin_scene.instantiate() as RigidBody3D
	_main.get_node("Coins").add_child(coin)
	coin.global_transform = Transform3D(pb.global_transform.basis, pb.to_global(Vector3(0.88, 0.012, 0.55)))
	coin.tree_exiting.connect(_main._on_coin_removed)
	_main.live_coins = _main.get_node("Coins").get_child_count()
	_plunger_test_coin = coin


func _finish_plunger_backstop_test() -> void:
	var pb: Node3D = _main.get_node("PinBoard")
	var stop_z := 99.0
	if is_instance_valid(_plunger_test_coin):
		stop_z = pb.to_local(_plunger_test_coin.global_position).z
		if stop_z > 0.65:
			printerr("FAIL: coin dropped with plunger pulled back went past stop (z=%.3f > 0.65)" % stop_z)
			_failed = true
	else:
		printerr("FAIL: plunger backstop test coin disappeared")
		_failed = true
	_plunger_test_fired = _main.launch(0.5)
	if not _plunger_test_fired:
		printerr("FAIL: could not re-fire coin resting against plunger backstop")
		_failed = true
	pb.set_charge(0.0)
	_plunger_test_coin = null
	if _behind_plunger_count > 0:
		printerr("FAIL: coins entered behind plunger during run (%d)" % _behind_plunger_count)
		_failed = true
	else:
		print("plunger backstop verified: stop_z=%.3f behind_plunger=0 refired=%s" % [stop_z, _plunger_test_fired])


func _check_shelf_does_not_block_launch() -> void:
	var pb: Node3D = _main.get_node("PinBoard")
	var coin_scene: PackedScene = load("res://scenes/coin.tscn")
	var shelf_pts := [
		Vector3(0.84, 0.105, -0.35),
		Vector3(0.86, 0.105, -0.28),
		Vector3(0.88, 0.105, -0.20),
	]
	for sp in shelf_pts:
		var c := coin_scene.instantiate() as RigidBody3D
		c.position = sp
		_main.get_node("Coins").add_child(c)
		c.tree_exiting.connect(_main._on_coin_removed)
	_main.live_coins = _main.get_node("Coins").get_child_count()
	var lane: Dictionary = pb.inspect_launch_lane()
	var busy := bool(lane["busy"])
	var resting: Variant = lane["resting_coin"]
	if busy or resting != null:
		printerr("FAIL: right-edge pusher-shelf coins polluted launch lane (busy=%s resting=%s)" % [busy, resting])
		_failed = true
	var before_live: int = _main.live_coins
	_main._launch_cooldown = 0.0
	var launched: bool = _main.launch(0.5)
	var inc_ok: bool = launched and int(_main.live_coins) == before_live + 1
	if not inc_ok:
		printerr("FAIL: launch with crowded right shelf failed to spawn new coin (launched=%s before=%d after=%d)" % [launched, before_live, _main.live_coins])
		_failed = true
	var mmi: MultiMeshInstance3D = _main.get_node_or_null("CoinMultiMesh")
	var mm_vis: int = mmi.multimesh.visible_instance_count if (mmi != null and mmi.multimesh != null) else 0
	if mm_vis <= 0:
		printerr("FAIL: CoinMultiMesh has no visible instances (%d)" % mm_vis)
		_failed = true
	if not busy and resting == null and inc_ok and mm_vis > 0:
		print("shelf launch isolation verified: lane_busy=false resting=null live_incremented=true multimesh_vis=%d" % mm_vis)


func _check_risk_reward_multipliers() -> void:
	var ok := true
	if _main.get_tray_multiplier(-0.75) != 5 \
			or _main.get_tray_multiplier(-0.25) != 3 \
			or _main.get_tray_multiplier(0.25) != 2 \
			or _main.get_tray_multiplier(0.75) != 1:
		printerr("FAIL: tray multiplier gradient mismatch")
		_failed = true
		ok = false
	if not _main.has_node("PinBoard/DrainPocket/EdgeBonusArea"):
		printerr("FAIL: missing PinBoard/DrainPocket/EdgeBonusArea")
		_failed = true
		ok = false
	var coin_scene: PackedScene = load("res://scenes/coin.tscn")
	var test_coin := coin_scene.instantiate() as RigidBody3D
	test_coin.position = Vector3(-0.735, -0.20, 1.05)
	_main.get_node("Coins").add_child(test_coin)
	if not test_coin.make_gilded() or not bool(test_coin.get("gilded")) or int(test_coin.get("bonus_multiplier")) != 2:
		printerr("FAIL: make_gilded() did not apply gilded x2 state")
		_failed = true
		ok = false
	var payout_before: int = int(_main.payout)
	_main._on_payout_area_body_entered(test_coin)
	var delta_pay: int = int(_main.payout) - payout_before
	if delta_pay != 10:
		printerr("FAIL: gilded coin in x5 chute paid %d (expected 10)" % delta_pay)
		_failed = true
		ok = false
	if ok:
		print("risk-reward multipliers verified: tray=(x5|x3|x2|x1) edge_bonus=present gilded_x5=+10")


func _check_max_power_drains() -> void:
	if _max_power_fired < 6:
		printerr("FAIL: max-power drain test fired fewer than 6 shots (%d)" % _max_power_fired)
		_failed = true
	if _max_power_drained < 4:
		printerr("FAIL: max-power shots did not reliably drain into the OUT pocket (%d/%d drained)" % [_max_power_drained, _max_power_fired])
		_failed = true
	else:
		print("max-power drain verified: drained=%d/%d" % [_max_power_drained, _max_power_fired])


func _dump_state() -> void:
	var coins: Node3D = _main.get_node("Coins")
	var on_board := 0
	for coin in coins.get_children():
		if coin.global_position.y > 0.35:
			on_board += 1
	var payout: int = _main.payout
	var live: int = _main.live_coins
	var upper := 0
	var lower_back := 0
	var lower_mid := 0
	var lower_front := 0
	var stacked_high := 0
	for coin in coins.get_children():
		var cp: Vector3 = coin.global_position
		if cp.y > 0.095 and cp.z < 0.28:
			upper += 1
		elif cp.z < 0.26:
			lower_back += 1
		elif cp.z < 0.52:
			lower_mid += 1
		else:
			lower_front += 1
		if cp.y > 0.145 and cp.z < -0.15:
			stacked_high += 1
	print("dist: upper=%d lower_back=%d lower_mid=%d lower_front=%d stacked_high=%d"
		% [upper, lower_back, lower_mid, lower_front, stacked_high])
	print("drops=%d launches=%d/%d payout=%d live=%d still_on_board=%d max_y=%.2f min_x=%.2f max_x=%.2f max_deck_y=%.2f escaped=%d overshot=%d bell=%d gate=%d"
		% [_drops, _launches_succeeded, _launches, payout, live, on_board, _max_y_seen, _min_board_x, _max_board_x, _max_deck_coin_y, _escaped_count, _overshot_count, _bell_hits, _gate_hits])
	if _launches_succeeded != LAUNCHES:
		printerr("FAIL: not all launches succeeded (%d/%d)" % [_launches_succeeded, LAUNCHES])
		_failed = true
	if payout < 40:
		printerr("FAIL: pusher redemption too low (payout=%d < 40)" % payout)
		_failed = true
	if live >= 140:
		printerr("FAIL: coin pile did not reach natural equilibrium (live=%d >= 140)" % live)
		_failed = true
	if _max_y_seen < 1.0:
		printerr("FAIL: launched coins never climbed the pin board (max_y=%.2f)" % _max_y_seen)
		_failed = true
	if _max_board_x < 0.35:
		printerr("FAIL: launched coins never reached the right pin field (max_x=%.2f)" % _max_board_x)
		_failed = true
	if _min_board_x > -0.40:
		printerr("FAIL: launched coins never wrapped to the left pin field (min_x=%.2f)" % _min_board_x)
		_failed = true
	if _max_deck_coin_y >= 0.25:
		printerr("FAIL: deck coin launched too high (max_deck_y=%.2f)" % _max_deck_coin_y)
		_failed = true
	if _escaped_count > 0:
		printerr("FAIL: coins escaped cabinet bounds (%d)" % _escaped_count)
		_failed = true
	if _overshot_count > 0:
		printerr("FAIL: coins overshot directly over the pusher into the tray (%d)" % _overshot_count)
		_failed = true
	if on_board > 3:
		printerr("FAIL: too many coins stuck on the pin board (%d)" % on_board)
		_failed = true
	if _behind_plunger_count > 0:
		printerr("FAIL: coins entered behind plunger during sim (%d)" % _behind_plunger_count)
		_failed = true
	print("FAIL" if _failed else "PASS")
