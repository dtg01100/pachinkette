extends SceneTree
## Renders the project icon at the sizes Android's launcher wants.
## Run with: godot --headless --path . --script res://tools/export_icon.gd


func _init() -> void:
	var tex: Texture2D = load("res://icon.svg")
	var img := tex.get_image()
	for size in [192, 432]:
		var scaled := img.duplicate() as Image
		scaled.resize(size, size, Image.INTERPOLATE_LANCZOS)
		scaled.save_png("res://icon_%d.png" % size)
		print("saved icon_%d.png" % size)
	quit()
