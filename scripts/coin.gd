extends RigidBody3D
## A single arcade token (or heavy brass medallion). Standard coins store a
## warm metallic vertex color for instanced MultiMesh rendering in main.gd;
## heavy tokens keep their own rimmed mesh. Triggers velocity-gated clinks.

signal clinked(speed: float)

@export var payout_value: int = 1
@export var jackpot_value: int = 5
@export var is_heavy_token: bool = false

const CLINK_SPEED_THRESHOLD: float = 0.55
const CLINK_COOLDOWN_MS: int = 50
const GILDED_COLOR: Color = Color(1.38, 1.15, 0.42)
const COIN_COLORS: Array[Color] = [
	Color(0.95, 0.74, 0.28), # warm brass gold
	Color(0.84, 0.48, 0.26), # burnished copper
	Color(0.86, 0.84, 0.78), # champagne silver
]

static var _heavy_material: StandardMaterial3D
static var _last_clink_ms: int = 0
static var _clink_handler: Callable = Callable()

var coin_color: Color = COIN_COLORS[0]
var gilded: bool = false
var bonus_multiplier: int = 1


## Upgrades a standard coin into a glowing gilded coin (×2 payout, stacking
## with the tray chute multiplier). Returns false if heavy or already gilded.
func make_gilded() -> bool:
	if is_heavy_token or gilded:
		return false
	gilded = true
	bonus_multiplier = 2
	coin_color = GILDED_COLOR
	return true


## Registers a shared clink callback (typically main.gd) for all coins so
## procedural contacts stay rate-limited without per-coin AudioStreamPlayers.
static func set_clink_handler(handler: Callable) -> void:
	_clink_handler = handler


func _ready() -> void:
	if is_heavy_token:
		var mesh_node := get_node_or_null("Mesh") as MeshInstance3D
		if mesh_node != null:
			if _heavy_material == null:
				_heavy_material = _create_heavy_material()
			mesh_node.material_override = _heavy_material
	else:
		coin_color = COIN_COLORS[randi() % COIN_COLORS.size()]
	body_entered.connect(_on_body_entered)


func _on_body_entered(_body: Node) -> void:
	var speed := linear_velocity.length()
	if speed < CLINK_SPEED_THRESHOLD:
		return
	var now := Time.get_ticks_msec()
	if now - _last_clink_ms < CLINK_COOLDOWN_MS:
		return
	_last_clink_ms = now
	clinked.emit(speed)
	if _clink_handler.is_valid():
		_clink_handler.call(speed)


static func _create_heavy_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(1.0, 0.80, 0.28)
	m.metallic = 0.92
	m.roughness = 0.22
	m.emission_enabled = true
	m.emission = Color(0.25, 0.16, 0.02)
	return m
