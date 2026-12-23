extends AnimatableBody3D
## Slides the upper brass pusher shelf forward and back like a cam-driven
## two-tier coin pusher plate. Coins deposited on top ride forward and spill
## onto the lower deck while its front face shoves the lower pile toward the edge.

@export var back_z: float = -0.77
@export var front_z: float = -0.01
@export var cycle_time: float = 3.0

var _time: float = 0.0
var _base: Vector3
var _initialized: bool = false


func _ready() -> void:
	_base = position
	_initialized = true


func _physics_process(delta: float) -> void:
	_time = fmod(_time + delta, cycle_time)
	_apply_position()


## Returns the current cam cycle phase in seconds.
func get_cycle_phase() -> float:
	return _time


## Restores the cam cycle phase and immediately snaps the plate position.
func set_cycle_phase(t: float) -> void:
	if not _initialized:
		_base = position
		_initialized = true
	_time = fposmod(t, cycle_time)
	_apply_position()


func _apply_position() -> void:
	var half := cycle_time * 0.5
	var u := _time / half
	if u > 1.0:
		u = 2.0 - u
	# Ease in/out at both ends, like a cam-driven plate.
	u = smoothstep(0.0, 1.0, u)
	position = Vector3(_base.x, _base.y, lerpf(back_z, front_z, u))
