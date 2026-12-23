extends SceneTree
## Brutal rapid-fire coin spam stress test across three sustained regimes.
## Measures launch availability, peak coin counts, shelf/chute/lane jamming,
## escapes, and per-frame CPU timing.
## Run with:
##   godot --headless --path . --fixed-fps 60 --script res://tests/stress_test.gd

const PHASES := [
	{"name": "rapid_low", "spam_frames": 1200, "settle_frames": 300, "powers": [0.0]},
	{"name": "rapid_mid", "spam_frames": 1800, "settle_frames": 300, "powers": [0.45]},
	{"name": "rapid_sweep", "spam_frames": 1800, "settle_frames": 300, "powers": [0.0, 0.25, 0.50, 0.72, 0.84]},
]

var _scene: PackedScene
var _main: Node3D
var _phase_idx := -1
var _phase_frame := 0
var _failed := false

var _launched := 0
var _spawned_new := 0
var _refired_lane := 0
var _consec_blocked := 0
var _max_consec_blocked := 0
var _peak_live := 0
var _max_deck_y := 0.0
var _escaped := 0
var _overshot := 0
var _behind_plunger := 0
var _power_cursor := 0
var _last_tick_usec := 0
var _frame_times_ms: Array[float] = []
var _cooldown_override: float = -1.0


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_cooldown_override = maxf(0.0, args[0].to_float())
	_scene = load("res://scenes/main.tscn")
	_start_next_phase()


func _start_next_phase() -> void:
	if _main != null:
		root.remove_child(_main)
		_main.free()
		_main = null

	_phase_idx += 1
	if _phase_idx >= PHASES.size():
		print("\nSTRESS TEST %s" % ("FAIL" if _failed else "PASS"))
		quit(1 if _failed else 0)
		return

	var cfg: Dictionary = PHASES[_phase_idx]
	_main = _scene.instantiate()
	_main.persistence_enabled = false
	root.add_child(_main)
	_main.balance = 100000
	if _cooldown_override >= 0.0:
		_main.launch_cooldown = _cooldown_override
	_main.get_node("PinBoard").generate_layout(7, 0)

	_phase_frame = 0
	_launched = 0
	_spawned_new = 0
	_refired_lane = 0
	_consec_blocked = 0
	_max_consec_blocked = 0
	_peak_live = int(_main.live_coins)
	_max_deck_y = 0.0
	_escaped = 0
	_overshot = 0
	_behind_plunger = 0
	_power_cursor = 0
	_frame_times_ms.clear()
	_last_tick_usec = Time.get_ticks_usec()
	print("\n=== Phase %d: %s (spam=%df settle=%df cooldown=%.3fs powers=%s) ===" % [
		_phase_idx + 1, cfg["name"], cfg["spam_frames"], cfg["settle_frames"], _main.launch_cooldown, cfg["powers"]
	])


func _process(_delta: float) -> bool:
	if _main == null:
		return false

	var now_usec := Time.get_ticks_usec()
	if _phase_frame > 0:
		_frame_times_ms.append(float(now_usec - _last_tick_usec) / 1000.0)
	_last_tick_usec = now_usec

	_phase_frame += 1
	var cfg: Dictionary = PHASES[_phase_idx]
	var spam_frames := int(cfg["spam_frames"])
	var settle_frames := int(cfg["settle_frames"])
	var total_frames := spam_frames + settle_frames

	if _phase_frame <= spam_frames:
		var powers: Array = cfg["powers"]
		var power: float = float(powers[_power_cursor % powers.size()])
		var before_live: int = int(_main.live_coins)
		var cd_ready: bool = float(_main._launch_cooldown) <= 0.0
		var ok: bool = _main.launch(power)
		if ok:
			_launched += 1
			_power_cursor += 1
			_consec_blocked = 0
			if int(_main.live_coins) > before_live:
				_spawned_new += 1
			else:
				_refired_lane += 1
		elif cd_ready:
			_consec_blocked += 1
			_max_consec_blocked = maxi(_max_consec_blocked, _consec_blocked)

	var pb: Node3D = _main.get_node("PinBoard")
	var coins_node: Node3D = _main.get_node("Coins")
	var live_now: int = coins_node.get_child_count()
	_peak_live = maxi(_peak_live, live_now)

	for child in coins_node.get_children():
		if not (child is RigidBody3D):
			continue
		var p: Vector3 = child.global_position
		if _phase_frame > 60 and p.z > 0.15 and p.z < 0.76 and p.y < 0.35:
			_max_deck_y = maxf(_max_deck_y, p.y)
		if absf(p.x) > 1.15 or p.y > 2.2 or p.z < -1.35 or p.z > 1.55:
			if _escaped < 3:
				print("  ESCAPE [%s] f=%d pos=%s vel=%s" % [cfg["name"], _phase_frame, p, child.linear_velocity])
			_escaped += 1
		if p.z > 0.76 and p.y > 0.25:
			_overshot += 1
		var lp: Vector3 = pb.to_local(p)
		if lp.x > 0.79 and lp.z > 0.66 and lp.z < 0.82 and lp.y > -0.02 and lp.y < 0.08 and p.y > 0.20:
			_behind_plunger += 1

	if _phase_frame % 300 == 0 and _phase_frame < total_frames:
		print("  t=%2ds live=%3d peak=%3d payout=%3d launched=%3d (new=%3d refire=%2d) max_blk=%2df max_deck_y=%.2f esc=%d" % [
			_phase_frame / 60, live_now, _peak_live, _main.payout, _launched, _spawned_new, _refired_lane, _max_consec_blocked, _max_deck_y, _escaped
		])

	if _phase_frame >= total_frames:
		_finish_phase(cfg)
		_start_next_phase()
		return false

	return false


func _finish_phase(cfg: Dictionary) -> void:
	var pb: Node3D = _main.get_node("PinBoard")
	var coins_node: Node3D = _main.get_node("Coins")
	var live_end: int = coins_node.get_child_count()
	var on_board := 0
	var in_lane := 0
	var upper_shelf := 0
	var stacked_high := 0
	for child in coins_node.get_children():
		if not (child is RigidBody3D):
			continue
		var p: Vector3 = child.global_position
		var lp: Vector3 = pb.to_local(p)
		if p.y > 0.35:
			on_board += 1
		if lp.x > 0.79 and lp.z > 0.13 and lp.z < 0.74 and p.y > 0.28:
			in_lane += 1
		if p.y > 0.095 and p.z < 0.28:
			upper_shelf += 1
		if p.y > 0.20 and p.z < -0.10:
			stacked_high += 1

	var avg_ms := 0.0
	var p95_ms := 0.0
	var max_ms := 0.0
	if not _frame_times_ms.is_empty():
		var sorted := _frame_times_ms.duplicate()
		sorted.sort()
		var sum := 0.0
		for v in sorted:
			sum += v
		avg_ms = sum / float(sorted.size())
		p95_ms = sorted[clampi(int(float(sorted.size()) * 0.95), 0, sorted.size() - 1)]
		max_ms = sorted[sorted.size() - 1]

	var name_str: String = str(cfg["name"])
	print("  SUMMARY %s: launched=%d (new=%d refire=%d) max_blk=%df peak_live=%d live=%d payout=%d" % [
		name_str, _launched, _spawned_new, _refired_lane, _max_consec_blocked, _peak_live, live_end, _main.payout
	])
	print("  STATE   %s: on_board=%d in_lane=%d behind_plunger=%d upper_shelf=%d stacked_high=%d max_deck_y=%.2f escaped=%d overshot=%d" % [
		name_str, on_board, in_lane, _behind_plunger, upper_shelf, stacked_high, _max_deck_y, _escaped, _overshot
	])
	print("  TIMING  %s: avg=%.2fms p95=%.2fms max=%.2fms" % [name_str, avg_ms, p95_ms, max_ms])

	var phase_fail := false
	if _escaped > 0:
		printerr("FAIL [%s]: escaped=%d" % [name_str, _escaped])
		phase_fail = true
	if _overshot > 0:
		printerr("FAIL [%s]: overshot=%d" % [name_str, _overshot])
		phase_fail = true
	if _behind_plunger > 0:
		printerr("FAIL [%s]: behind_plunger=%d" % [name_str, _behind_plunger])
		phase_fail = true
	if in_lane > 0:
		printerr("FAIL [%s]: in_lane=%d after settle" % [name_str, in_lane])
		phase_fail = true
	if _max_consec_blocked > 120:
		printerr("FAIL [%s]: launch blocked for %d consecutive frames (>120)" % [name_str, _max_consec_blocked])
		phase_fail = true
	if _launched < 40:
		printerr("FAIL [%s]: too few launches (%d < 40)" % [name_str, _launched])
		phase_fail = true
	if phase_fail:
		_failed = true
