extends SceneTree
## Traces a single launch on an empty board (plus optional power arg).
## Reports peak board height, horizontal spread while on the board, entry speed
## onto the upper pusher shelf, whether the coin escaped, and final resting spot.
## Run with:
##   godot --headless --path . --fixed-fps 60 --script res://tests/launch_probe.gd -- 0.5

var _main: Node3D
var _frames := 0
var _power := 1.0
var _max_y := 0.0
var _min_board_x := 100.0
var _max_board_x := -100.0
var _entered_pins := false
var _max_entry_speed := 0.0
var _escaped := false
var _overshot_to_tray := false
var _payout_at_start := 0
var _drained := false


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_power = args[0].to_float()
	var scene: PackedScene = load("res://scenes/main.tscn")
	_main = scene.instantiate()
	_main.persistence_enabled = false
	root.add_child(_main)
	_main.balance = 1000
	_main.get_node("PinBoard").coin_drained.connect(func(_c: RigidBody3D) -> void: _drained = true)


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 10:
		var coins := _main.get_node("Coins")
		for coin in coins.get_children():
			coins.remove_child(coin)
			coin.queue_free()
		_payout_at_start = _main.payout
		_main.launch(_power)
	if _frames > 10:
		var coins := _main.get_node("Coins")
		for coin in coins.get_children():
			var p: Vector3 = coin.global_position
			var v: Vector3 = coin.linear_velocity
			_max_y = maxf(_max_y, p.y)
			if p.y > 0.35 and p.x < 0.78:
				_entered_pins = true
				_min_board_x = minf(_min_board_x, p.x)
				_max_board_x = maxf(_max_board_x, p.x)
			if p.y > 0.35 and _frames % 12 == 0:
				print("f=%d pos=(%.2f, %.2f, %.2f) vel=(%.2f, %.2f, %.2f)" % [_frames, p.x, p.y, p.z, v.x, v.y, v.z])
			if _entered_pins and p.y < 0.25 and p.y > 0.08:
				_max_entry_speed = maxf(_max_entry_speed, v.length())
			if absf(p.x) > 1.10 or p.y > 2.1 or p.z < -1.30 or p.z > 1.50:
				_escaped = true
			if p.z > 0.76 and _frames < 220:
				_overshot_to_tray = true
		if _main.payout > _payout_at_start and _frames < 220:
			_overshot_to_tray = true
	if _frames == 320:
		var coins := _main.get_node("Coins")
		var final_str := "none"
		if coins.get_child_count() > 0:
			var p: Vector3 = coins.get_child(0).global_position
			final_str = "(%.2f, %.2f, %.2f)" % [p.x, p.y, p.z]
		print("POWER=%.2f max_y=%.2f entered=%s min_x=%.2f max_x=%.2f max_entry_spd=%.2f drained=%s escaped=%s overshot=%s payout_delta=%d final=%s"
			% [_power, _max_y, _entered_pins, _min_board_x, _max_board_x, _max_entry_speed, _drained, _escaped, _overshot_to_tray, _main.payout - _payout_at_start, final_str])
		quit()
		return true
	return false
