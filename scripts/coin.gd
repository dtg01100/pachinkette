extends RigidBody3D
## A single arcade token (or heavy brass medallion). Applies a warm metallic
## finish, triggers velocity-gated brass clinks on hard contacts, and cleans
## itself up if it ever escapes the cabinet.

signal clinked(speed: float)

@export var payout_value: int = 1
@export var jackpot_value: int = 5
@export var is_heavy_token: bool = false

const CLINK_SPEED_THRESHOLD: float = 0.55
const CLINK_COOLDOWN_MS: int = 50

static var _materials: Array[StandardMaterial3D] = []
static var _heavy_material: StandardMaterial3D
static var _last_clink_ms: int = 0
static var _clink_handler: Callable = Callable()

@onready var _mesh: MeshInstance3D = $Mesh


## Registers a shared clink callback (typically main.gd) for all coins so
## procedural contacts stay rate-limited without per-coin AudioStreamPlayers.
static func set_clink_handler(handler: Callable) -> void:
	_clink_handler = handler


func _ready() -> void:
	if is_heavy_token:
		if _heavy_material == null:
			_heavy_material = _create_heavy_material()
		_mesh.material_override = _heavy_material
	else:
		if _materials.is_empty():
			_materials = _create_materials()
		_mesh.material_override = _materials[randi() % _materials.size()]
	body_entered.connect(_on_body_entered)


func _physics_process(_delta: float) -> void:
	var p := global_position
	if p.y < -2.5 or absf(p.x) > 3.0 or p.z < -3.0 or p.z > 3.0:
		queue_free()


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


static func _create_materials() -> Array[StandardMaterial3D]:
	var specs := [
		[Color(0.95, 0.74, 0.28), 0.26], # warm brass gold
		[Color(0.84, 0.48, 0.26), 0.28], # burnished copper
		[Color(0.86, 0.84, 0.78), 0.25], # champagne silver
	]
	var mats: Array[StandardMaterial3D] = []
	for spec in specs:
		var m := StandardMaterial3D.new()
		m.albedo_color = spec[0]
		m.metallic = 0.88
		m.roughness = spec[1]
		mats.append(m)
	return mats


static func _create_heavy_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(1.0, 0.80, 0.28)
	m.metallic = 0.92
	m.roughness = 0.22
	m.emission_enabled = true
	m.emission = Color(0.25, 0.16, 0.02)
	return m
