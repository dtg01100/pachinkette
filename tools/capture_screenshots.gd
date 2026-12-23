extends SceneTree
## Captures 3 portrait in-game screenshots into docs/screenshots/ for README.md.
## Run with:
##   godot --display-driver wayland --rendering-driver opengl3 --audio-driver Dummy --windowed --resolution 720x1280 --path . --fixed-fps 60 --script res://tools/capture_screenshots.gd

var _main: Node3D
var _frames := 0
var _stage := 0
var _stage_frame := 0
var _power_cursor := 0
var _await_save_name := ""


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://docs/screenshots"))
	var scene: PackedScene = load("res://scenes/main.tscn")
	_main = scene.instantiate()
	_main.persistence_enabled = false
	root.add_child(_main)
	_main.balance = 50
	_main.get_node("PinBoard").generate_layout(7, 0)
	RenderingServer.frame_post_draw.connect(_on_frame_post_draw)


func _on_frame_post_draw() -> void:
	if _await_save_name.is_empty():
		return
	var fname := _await_save_name
	_await_save_name = ""
	var img := root.get_texture().get_image()
	if img == null or img.is_empty():
		printerr("FAIL: empty viewport image for %s" % fname)
		quit(1)
		return
	if img.get_width() > 540:
		var new_h := int(round(float(img.get_height()) * (540.0 / float(img.get_width()))))
		img.resize(540, new_h, Image.INTERPOLATE_LANCZOS)
	var out_path := "res://docs/screenshots/%s" % fname
	var err := img.save_png(out_path)
	if err != OK:
		printerr("FAIL: save_png failed for %s (err=%d)" % [out_path, err])
		quit(1)
		return
	print("captured %s (%dx%d)" % [out_path, img.get_width(), img.get_height()])


func _process(_delta: float) -> bool:
	_frames += 1
	_stage_frame += 1
	if not _await_save_name.is_empty():
		return false

	if _stage == 0:
		# Stage 0: Clockwork Parlor active cascade with heavy token, gilded coins, and pulled plunger.
		var powers := [0.05, 0.28, 0.48, 0.62, 0.18, 0.42, 0.55]
		if _stage_frame <= 150 and _stage_frame % 11 == 1:
			_main.launch(float(powers[_power_cursor % powers.size()]))
			_power_cursor += 1
		if _stage_frame == 125:
			var heavy_scene: PackedScene = load("res://scenes/heavy_token.tscn")
			var tok := heavy_scene.instantiate() as RigidBody3D
			tok.position = Vector3(-0.18, 0.14, -0.30)
			_main.get_node("Coins").add_child(tok)
			var gilded_count := 0
			for c in _main.get_node("Coins").get_children():
				if c is RigidBody3D and not bool(c.get("is_heavy_token")) and c.global_position.z > 0.50:
					if c.make_gilded():
						gilded_count += 1
						if gilded_count >= 2:
							break
		if _stage_frame == 156:
			_main.get_node("PinBoard").set_charge(0.65)
			_main.get_node("HUD/ToastLabel").modulate.a = 0.0
		if _stage_frame == 162:
			_await_save_name = "gameplay.png"
			_stage = 1
			_stage_frame = 0
	elif _stage == 1:
		if _stage_frame == 3:
			_main.get_node("PinBoard").set_charge(0.0)
			_main.open_table_picker()
		if _stage_frame == 10:
			_await_save_name = "table-picker.png"
			_stage = 2
			_stage_frame = 0
	elif _stage == 2:
		if _stage_frame == 3:
			_main.close_table_picker()
			_main.switch_table(1) # Brass Windmills (burgundy velvet)
			_power_cursor = 0
		var powers2 := [0.12, 0.36, 0.56, 0.24, 0.48, 0.64]
		if _stage_frame > 4 and _stage_frame <= 136 and _stage_frame % 11 == 5:
			_main.launch(float(powers2[_power_cursor % powers2.size()]))
			_power_cursor += 1
		if _stage_frame == 140:
			_main.get_node("HUD/ToastLabel").modulate.a = 0.0
		if _stage_frame == 146:
			_await_save_name = "windmills.png"
			_stage = 3
			_stage_frame = 0
	elif _stage == 3:
		if _stage_frame >= 4:
			quit(0)
			return true
	return false
