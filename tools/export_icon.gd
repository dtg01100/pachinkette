extends SceneTree
## Renders the standalone icon and Android adaptive launcher layers from SVGs.
## Run with: godot --headless --path . --script res://tools/export_icon.gd


func _init() -> void:
	var targets := [
		{"src": "res://icon.svg", "dst": "res://icon_192.png", "size": 192},
		{"src": "res://icon_fg.svg", "dst": "res://icon_fg_432.png", "size": 432},
		{"src": "res://icon_bg.svg", "dst": "res://icon_bg_432.png", "size": 432},
	]
	for t in targets:
		var bytes := FileAccess.get_file_as_bytes(str(t["src"]))
		if bytes.is_empty():
			printerr("FAIL: could not read %s" % t["src"])
			quit(1)
			return
		var img := Image.new()
		var size := int(t["size"])
		var err := img.load_svg_from_buffer(bytes, float(size) / 512.0)
		if err != OK:
			printerr("FAIL: load_svg_from_buffer failed for %s (err=%d)" % [t["src"], err])
			quit(1)
			return
		if img.get_width() != size or img.get_height() != size:
			img.resize(size, size, Image.INTERPOLATE_LANCZOS)
		img.save_png(str(t["dst"]))
		print("saved %s (%dx%d)" % [t["dst"], img.get_width(), img.get_height()])
	quit(0)
