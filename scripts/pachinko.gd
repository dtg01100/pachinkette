extends Node3D
## Builds a glass-enclosed, warm brass pachinko arch board with a right-side
## spring plunger, semicircular brass outer track, gentle velvet exit baffle +
## velocity damper, and a procedurally generated inner layout containing brass
## pins, a Brass Bell Bumper (3-ring mini coin shower), a static or gliding
## Bonus Gate (heavy token), and kinetic brass clockwork mechanisms.

signal bell_hit(ring_count: int, triggered_shower: bool)
signal bonus_gate_triggered(world_x: float)
signal coin_drained(coin: RigidBody3D)
signal coin_gilded(coin: RigidBody3D)

@export var board_width: float = 1.90
@export var board_length: float = 1.56
@export var lane_width: float = 0.14
@export var rail_height: float = 0.035
@export var pin_height: float = 0.035
@export var pin_radius: float = 0.011
@export var glass_clearance: float = 0.036

const ARCH_CENTER := Vector2(0.0, 0.17)
const ARCH_RADIUS_OUTER: float = 0.95
const INNER_DIVIDER_END_DEG: float = 0.0
const BELL_RADIUS: float = 0.082
const BELL_TRIGGER_RADIUS: float = 0.105
const BELL_EXCLUSION_RADIUS: float = 0.185
const BELL_COOLDOWN: float = 0.28
const GATE_COOLDOWN: float = 0.50
const PLUNGER_MAX_PULL: float = 0.095
const STALL_SPEED: float = 0.015
const STALL_TIMEOUT: float = 1.5
const ENVELOPE_ARCH_RADIUS: float = 0.78
const ENVELOPE_MAX_X: float = 0.68
const ENVELOPE_MIN_Z: float = -0.50
const ENVELOPE_MAX_Z: float = 0.52
const EXCLUSION_GAP: float = 0.02

const ARCHETYPE_NAMES: Array[String] = [
	"Clockwork Parlor",
	"Brass Windmills",
	"Grand Pendulum",
	"Concentric Arch",
	"Kinetic Automaton",
	"Twin Sliders",
	"Apothecary Scales",
	"Pendulum Gallery",
	"Triple Mill",
	"Sliding Vault",
	"Clockmaker's Bench",
	"Grand Salon",
]

const BAIZE_COLORS: Array[Color] = [
	Color(0.11, 0.15, 0.12), # parlor olive
	Color(0.18, 0.09, 0.10), # burgundy velvet
	Color(0.09, 0.14, 0.15), # antique teal
	Color(0.16, 0.11, 0.08), # warm espresso
	Color(0.10, 0.11, 0.16), # midnight brass
	Color(0.20, 0.10, 0.08), # deep mahogany
	Color(0.08, 0.16, 0.11), # forest velvet
	Color(0.15, 0.09, 0.15), # royal plum
	Color(0.11, 0.13, 0.16), # smoked slate
	Color(0.17, 0.13, 0.07), # burnished ochre
	Color(0.07, 0.14, 0.12), # deep emerald
	Color(0.20, 0.08, 0.09), # imperial crimson
]

var _time: float = 0.0
var _charge: float = 0.0
var _plunger_pull: float = 0.0
var _plunger_head: Node3D
var _plunger_rod: Node3D
var _spring_rings: Array[MeshInstance3D] = []
var _spring_base_z: Array[float] = []

var _layout_root: Node3D
var _current_seed: int = -1
var _current_archetype: int = 0
var _last_archetype: int = -1
var _last_palette: int = -1
var _exclusions: Array[Dictionary] = []
var _movers: Array[Dictionary] = []
var _bell_local_pos := Vector2(-0.14, -0.14)

var _bell_rings: int = 0
var _bell_flash: float = 0.0
var _bell_mesh: MeshInstance3D
var _bell_halo_mat: StandardMaterial3D
var _bell_bulbs: Array[StandardMaterial3D] = []
var _bell_cooldowns: Dictionary = {}

var _gate_flash: float = 0.0
var _gate_mat: StandardMaterial3D
var _gate_cooldowns: Dictionary = {}

var _drain_flash: float = 0.0
var _drain_mat: StandardMaterial3D
var _drained_ids: Dictionary = {}

var _edge_flash: float = 0.0
var _edge_mat: StandardMaterial3D
var _gilded_ids: Dictionary = {}

var _stall_timers: Dictionary = {}
var _coins_container: Node3D
var _prune_timer: float = 0.0
var _last_visual_pull: float = -1.0

var _baize_mat: StandardMaterial3D
var _brass_mat: StandardMaterial3D
var _dark_brass_mat: StandardMaterial3D
var _walnut_mat: StandardMaterial3D
var _mover_phys: PhysicsMaterial


func _ready() -> void:
	_create_shared_materials()
	_build_surface()
	_build_front_glass()
	_build_rails_and_arch()
	_build_drain_pocket()
	_build_plunger()
	_build_exit_baffle()
	generate_layout()


func _process(delta: float) -> void:
	# Smooth plunger spring snap-back when released.
	var target_pull := _charge * PLUNGER_MAX_PULL
	if target_pull < _plunger_pull:
		_plunger_pull = move_toward(_plunger_pull, target_pull, delta * 1.9)
	else:
		_plunger_pull = target_pull
	if not is_equal_approx(_plunger_pull, _last_visual_pull):
		_last_visual_pull = _plunger_pull
		_update_plunger_visual()

	# Animate Bell Bumper flash & scale pop.
	if _bell_flash > 0.0:
		_bell_flash = maxf(0.0, _bell_flash - delta * 3.2)
		if _bell_halo_mat:
			_bell_halo_mat.emission_energy_multiplier = 0.4 + _bell_flash * 2.8
		if _bell_mesh:
			var s := 1.0 + _bell_flash * 0.12
			_bell_mesh.scale = Vector3(s, 1.0, s)

	# Animate Bonus Gate jewel flash.
	if _gate_flash > 0.0:
		_gate_flash = maxf(0.0, _gate_flash - delta * 2.4)
		if _gate_mat:
			_gate_mat.emission_energy_multiplier = 0.55 + _gate_flash * 2.6

	# Animate bottom-left Out Pocket flash.
	if _drain_flash > 0.0:
		_drain_flash = maxf(0.0, _drain_flash - delta * 2.5)
		if _drain_mat:
			_drain_mat.emission_energy_multiplier = 0.55 + _drain_flash * 2.2

	# Animate adjacent Edge Bonus (×2 gilded coin) strip flash.
	if _edge_flash > 0.0:
		_edge_flash = maxf(0.0, _edge_flash - delta * 2.5)
		if _edge_mat:
			_edge_mat.emission_energy_multiplier = 0.36 + _edge_flash * 2.2


func _physics_process(delta: float) -> void:
	_time += delta
	_update_movers()
	_prune_timer += delta
	if _prune_timer >= 1.0:
		_prune_timer = 0.0
		_prune_cooldowns()
	_damp_exit_chute_and_check_stalls(delta)


## Registers the main Coins container so per-tick queries avoid group lookups.
func set_coins_container(container: Node3D) -> void:
	_coins_container = container


## Replaces the inner playfield (pins, bell bumper, bonus gate, moving brass
## mechanisms, and subtle baize tint) with a newly generated layout.
func generate_layout(seed_override: int = -1, archetype_override: int = -1) -> Dictionary:
	if _layout_root != null:
		remove_child(_layout_root)
		_layout_root.queue_free()
		_layout_root = null

	_exclusions.clear()
	_movers.clear()
	_bell_mesh = null
	_bell_halo_mat = null
	_bell_bulbs.clear()
	_gate_mat = null
	reset_toys()

	var used_seed := seed_override if seed_override >= 0 else int(Time.get_ticks_usec() & 0x7FFFFFFF)
	_current_seed = used_seed
	var rng := RandomNumberGenerator.new()
	rng.seed = used_seed

	var archetype := archetype_override
	if archetype < 0 or archetype >= ARCHETYPE_NAMES.size():
		archetype = rng.randi_range(0, ARCHETYPE_NAMES.size() - 1)
		if archetype == _last_archetype and ARCHETYPE_NAMES.size() > 1:
			archetype = (archetype + 1 + rng.randi_range(0, ARCHETYPE_NAMES.size() - 2)) % ARCHETYPE_NAMES.size()
	_last_archetype = archetype
	_current_archetype = archetype

	# Use each archetype's signature warm parlor felt color so all 12 tables
	# are immediately distinct in the picker gallery.
	var palette_idx := archetype % BAIZE_COLORS.size()
	_last_palette = palette_idx

	var plan := _compute_layout_plan(used_seed, archetype, palette_idx)
	if _baize_mat:
		_baize_mat.albedo_color = plan["baize_color"]

	_layout_root = Node3D.new()
	_layout_root.name = "LayoutRoot"
	add_child(_layout_root)

	_build_layout_inlay(archetype)

	_bell_local_pos = plan["bell_pos"]
	_build_bell_bumper(_bell_local_pos)

	var gate_spec: Dictionary = plan["gate"]
	_build_bonus_gate(gate_spec["pos"], bool(gate_spec["moving"]), float(gate_spec["travel"]), float(gate_spec["freq"]), float(gate_spec["phase"]))

	for m in plan["movers"]:
		var spec: Dictionary = m
		match spec["kind"]:
			"spinner":
				_spawn_spinner(spec)
			"pendulum":
				_spawn_pendulum(spec)
			"slider":
				_spawn_slider(spec)
			"seesaw":
				_spawn_seesaw(spec)

	var pins: Array[Vector2] = plan["pins"]
	_spawn_pins(pins)
	_update_movers()

	return {
		"name": plan["name"],
		"archetype": archetype,
		"seed": used_seed,
		"moving_count": _movers.size(),
		"moving_gate": bool(gate_spec["moving"]),
		"pin_count": pins.size(),
	}


## Deterministically computes the upper-board layout blueprint without touching
## scene nodes or live state. Shared by generate_layout() and render_layout_thumbnail().
func _compute_layout_plan(used_seed: int, archetype: int, palette_idx: int) -> Dictionary:
	var saved_exclusions := _exclusions
	_exclusions = []

	var rng := RandomNumberGenerator.new()
	rng.seed = used_seed
	if archetype < 0 or archetype >= ARCHETYPE_NAMES.size():
		archetype = rng.randi_range(0, ARCHETYPE_NAMES.size() - 1)
	var pal := archetype % BAIZE_COLORS.size()
	if palette_idx >= 0 and palette_idx < BAIZE_COLORS.size():
		pal = palette_idx

	var bell_pos := Vector2(-0.14, -0.14)
	var gate_spec := {"pos": Vector2(-0.02, 0.42), "moving": false, "travel": 0.0, "freq": 1.0, "phase": 0.0}
	var movers: Array[Dictionary] = []
	var pin_mode := "staggered"

	match archetype:
		0: # Clockwork Parlor
			pin_mode = "staggered"
			bell_pos = _plan_bell(rng, [Vector2(-0.04, -0.32), Vector2(-0.22, -0.28), Vector2(0.14, -0.28)])
			gate_spec = _plan_bonus_gate(rng, false, [Vector2(0.16, 0.42), Vector2(-0.20, 0.42), Vector2(-0.02, 0.42)])
			var sp := _plan_spinner(rng, [Vector2(-0.38, 0.06), Vector2(-0.34, 0.02)], rng.randi_range(3, 4))
			if not sp.is_empty():
				movers.append(sp)
			var pd := _plan_pendulum(rng, [Vector2(0.28, -0.02), Vector2(0.24, -0.06)])
			if not pd.is_empty():
				movers.append(pd)
		1: # Brass Windmills
			pin_mode = "diamond"
			bell_pos = _plan_bell(rng, [Vector2(-0.04, -0.32), Vector2(-0.22, -0.28), Vector2(0.12, -0.28)])
			gate_spec = _plan_bonus_gate(rng, true, [Vector2(-0.04, 0.42), Vector2(-0.02, 0.41)])
			var sp1 := _plan_spinner(rng, [Vector2(-0.38, 0.05), Vector2(-0.34, 0.04)], 4, 1.0)
			if not sp1.is_empty():
				movers.append(sp1)
			var sp2 := _plan_spinner(rng, [Vector2(0.30, 0.05), Vector2(0.26, 0.04)], 3, -1.0)
			if not sp2.is_empty():
				movers.append(sp2)
		2: # Grand Pendulum
			pin_mode = "funnels"
			bell_pos = _plan_bell(rng, [Vector2(-0.04, -0.34), Vector2(0.16, -0.30), Vector2(-0.22, -0.30)])
			gate_spec = _plan_bonus_gate(rng, false, [Vector2(-0.02, 0.42), Vector2(0.16, 0.42), Vector2(-0.20, 0.42)])
			var pd2 := _plan_pendulum(rng, [Vector2(-0.04, -0.04), Vector2(-0.06, -0.08)])
			if not pd2.is_empty():
				movers.append(pd2)
			var ss1 := _plan_seesaw(rng, [Vector2(-0.42, 0.14), Vector2(-0.38, 0.18)])
			if not ss1.is_empty():
				movers.append(ss1)
			var ss2 := _plan_seesaw(rng, [Vector2(0.36, 0.14), Vector2(0.32, 0.18)])
			if not ss2.is_empty():
				movers.append(ss2)
		3: # Concentric Arch
			pin_mode = "concentric"
			bell_pos = _plan_bell(rng, [Vector2(-0.06, -0.32), Vector2(-0.24, -0.28)])
			gate_spec = _plan_bonus_gate(rng, false, [Vector2(0.18, 0.42), Vector2(-0.20, 0.42), Vector2(-0.02, 0.42)])
			var sl := _plan_slider(rng, [Vector2(-0.06, 0.16), Vector2(-0.04, 0.14)])
			if not sl.is_empty():
				movers.append(sl)
			var sp3 := _plan_spinner(rng, [Vector2(0.30, -0.14), Vector2(-0.36, -0.12), Vector2(0.26, -0.16)], 3)
			if not sp3.is_empty():
				movers.append(sp3)
		4: # Kinetic Automaton
			pin_mode = "sparse"
			bell_pos = _plan_bell(rng, [Vector2(-0.04, -0.33), Vector2(-0.22, -0.29), Vector2(0.14, -0.29)])
			gate_spec = _plan_bonus_gate(rng, true, [Vector2(-0.04, 0.42)])
			var pd3 := _plan_pendulum(rng, [Vector2(-0.38, -0.08), Vector2(-0.34, -0.10)])
			if not pd3.is_empty():
				movers.append(pd3)
			var ss3 := _plan_seesaw(rng, [Vector2(0.32, -0.02), Vector2(0.28, -0.04)])
			if not ss3.is_empty():
				movers.append(ss3)
			var sl2 := _plan_slider(rng, [Vector2(-0.04, 0.17), Vector2(-0.06, 0.16)])
			if not sl2.is_empty():
				movers.append(sl2)
		5: # Twin Sliders
			pin_mode = "hourglass"
			bell_pos = _plan_bell(rng, [Vector2(-0.22, -0.33), Vector2(0.18, -0.33)])
			gate_spec = _plan_bonus_gate(rng, false, [Vector2(0.24, 0.43), Vector2(-0.24, 0.43)])
			var s5a := _plan_slider(rng, [Vector2(0.06, -0.06), Vector2(-0.06, -0.02)])
			if not s5a.is_empty():
				movers.append(s5a)
			var s5b := _plan_slider(rng, [Vector2(-0.18, 0.19), Vector2(-0.08, 0.19)])
			if not s5b.is_empty():
				movers.append(s5b)
		6: # Apothecary Scales
			pin_mode = "chevron"
			bell_pos = _plan_bell(rng, [Vector2(-0.04, -0.33), Vector2(0.14, -0.30)])
			gate_spec = _plan_bonus_gate(rng, true, [Vector2(-0.04, 0.42)])
			var ss6a := _plan_seesaw(rng, [Vector2(-0.38, -0.02), Vector2(-0.34, 0.02)])
			if not ss6a.is_empty():
				movers.append(ss6a)
			var ss6b := _plan_seesaw(rng, [Vector2(0.30, -0.02), Vector2(0.26, 0.02)])
			if not ss6b.is_empty():
				movers.append(ss6b)
		7: # Pendulum Gallery
			pin_mode = "staggered"
			bell_pos = _plan_bell(rng, [Vector2(-0.04, -0.33), Vector2(-0.22, -0.29)])
			gate_spec = _plan_bonus_gate(rng, false, [Vector2(-0.02, 0.42), Vector2(0.18, 0.42)])
			var p7a := _plan_pendulum(rng, [Vector2(-0.40, -0.06), Vector2(-0.36, -0.08)])
			if not p7a.is_empty():
				movers.append(p7a)
			var p7b := _plan_pendulum(rng, [Vector2(0.32, -0.06), Vector2(0.28, -0.08)])
			if not p7b.is_empty():
				movers.append(p7b)
			var ss7 := _plan_seesaw(rng, [Vector2(-0.04, 0.18), Vector2(-0.02, 0.14)])
			if not ss7.is_empty():
				movers.append(ss7)
		8: # Triple Mill
			pin_mode = "sparse"
			bell_pos = _plan_bell(rng, [Vector2(-0.04, -0.34), Vector2(-0.20, -0.30)])
			gate_spec = _plan_bonus_gate(rng, false, [Vector2(0.32, 0.41), Vector2(0.26, 0.42)])
			var sp8a := _plan_spinner(rng, [Vector2(-0.40, -0.04), Vector2(-0.36, -0.06)], 4, 1.0)
			if not sp8a.is_empty():
				movers.append(sp8a)
			var sp8b := _plan_spinner(rng, [Vector2(0.34, -0.04), Vector2(0.30, -0.06)], 3, -1.0)
			if not sp8b.is_empty():
				movers.append(sp8b)
			var sp8c := _plan_spinner(rng, [Vector2(-0.03, 0.22), Vector2(-0.06, 0.26)], 3, 1.0)
			if not sp8c.is_empty():
				movers.append(sp8c)
		9: # Sliding Vault
			pin_mode = "corridors"
			bell_pos = _plan_bell(rng, [Vector2(0.22, -0.28), Vector2(0.16, -0.30)])
			gate_spec = _plan_bonus_gate(rng, true, [Vector2(-0.04, 0.42)])
			var sp9 := _plan_spinner(rng, [Vector2(-0.36, -0.10), Vector2(-0.32, -0.06)], 4, 1.0)
			if not sp9.is_empty():
				movers.append(sp9)
			var ss9 := _plan_seesaw(rng, [Vector2(0.30, 0.10), Vector2(0.26, 0.08)])
			if not ss9.is_empty():
				movers.append(ss9)
		10: # Clockmaker's Bench
			pin_mode = "diamond"
			bell_pos = _plan_bell(rng, [Vector2(-0.24, -0.28), Vector2(-0.20, -0.30)])
			gate_spec = _plan_bonus_gate(rng, false, [Vector2(0.20, 0.42), Vector2(0.14, 0.42)])
			var sp10 := _plan_spinner(rng, [Vector2(0.28, -0.14), Vector2(0.24, -0.10)], 3, -1.0)
			if not sp10.is_empty():
				movers.append(sp10)
			var pd10 := _plan_pendulum(rng, [Vector2(-0.42, 0.02), Vector2(-0.38, 0.0)])
			if not pd10.is_empty():
				movers.append(pd10)
			var ss10 := _plan_seesaw(rng, [Vector2(-0.02, 0.24), Vector2(-0.06, 0.20)])
			if not ss10.is_empty():
				movers.append(ss10)
		11: # Grand Salon
			pin_mode = "concentric"
			bell_pos = _plan_bell(rng, [Vector2(-0.04, -0.34), Vector2(-0.18, -0.30)])
			gate_spec = _plan_bonus_gate(rng, true, [Vector2(-0.04, 0.42)])
			var sp11a := _plan_spinner(rng, [Vector2(-0.44, 0.06), Vector2(-0.40, 0.08)], 4, 1.0)
			if not sp11a.is_empty():
				movers.append(sp11a)
			var sp11b := _plan_spinner(rng, [Vector2(0.36, 0.06), Vector2(0.32, 0.08)], 4, -1.0)
			if not sp11b.is_empty():
				movers.append(sp11b)
			var pd11 := _plan_pendulum(rng, [Vector2(-0.04, -0.02), Vector2(-0.04, -0.06)])
			if not pd11.is_empty():
				movers.append(pd11)

	var mover_total := movers.size() + (1 if bool(gate_spec["moving"]) else 0)
	if mover_total < 2:
		var fb := _plan_spinner(rng, [Vector2(-0.38, 0.06), Vector2(0.30, 0.06), Vector2(-0.04, 0.08)], 3)
		if not fb.is_empty():
			movers.append(fb)

	var pins := _compute_pin_positions(pin_mode)
	_exclusions = saved_exclusions

	return {
		"seed": used_seed,
		"archetype": archetype,
		"name": ARCHETYPE_NAMES[clampi(archetype, 0, ARCHETYPE_NAMES.size() - 1)],
		"palette_idx": pal,
		"baize_color": BAIZE_COLORS[clampi(pal, 0, BAIZE_COLORS.size() - 1)],
		"bell_pos": bell_pos,
		"gate": gate_spec,
		"movers": movers,
		"pins": pins,
	}


## Renders a crisp 180x156 board-only blueprint thumbnail directly from a layout
## state dict ({seed, archetype}). No coins, no saved state, no disk I/O.
func render_layout_thumbnail(state: Dictionary) -> ImageTexture:
	var saved_seed := int(state.get("seed", 1))
	var saved_arch := int(state.get("archetype", 0))
	var plan := _compute_layout_plan(saved_seed, clampi(saved_arch, 0, ARCHETYPE_NAMES.size() - 1), -1)

	var w := 180
	var h := 156
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	var walnut := Color(0.18, 0.11, 0.07, 1.0)
	var baize: Color = plan["baize_color"]
	var brass := Color(0.92, 0.72, 0.30, 1.0)
	var dark_brass := Color(0.58, 0.41, 0.17, 1.0)
	var amber := Color(1.0, 0.74, 0.24, 1.0)
	var crimson := Color(0.42, 0.10, 0.09, 1.0)
	img.fill(walnut)

	# Map board local x in [-1.02, 1.02], z in [-0.84, 0.82] into pixel coords.
	var to_px := func(p: Vector2) -> Vector2:
		var u := (p.x + 1.02) / 2.04
		var v := (p.y + 0.84) / 1.66
		return Vector2(u * float(w - 1), v * float(h - 1))

	# Fill baize inside the semicircular arch and straight side walls.
	for py in h:
		var lz := (float(py) / float(h - 1)) * 1.66 - 0.84
		if lz > 0.77:
			continue
		for px in w:
			var lx := (float(px) / float(w - 1)) * 2.04 - 1.02
			if absf(lx) > 0.95:
				continue
			if lz < ARCH_CENTER.y and Vector2(lx, lz).distance_to(ARCH_CENTER) > ARCH_RADIUS_OUTER:
				continue
			img.set_pixel(px, py, baize)

	# Brass outer semicircular arch + straight side walls + launch lane.
	var prev_a := to_px.call(ARCH_CENTER + Vector2(ARCH_RADIUS_OUTER, 0.0)) as Vector2
	for i in range(1, 37):
		var ang := deg_to_rad(float(i) * 180.0 / 36.0)
		var cur_a := to_px.call(ARCH_CENTER + Vector2(cos(ang), -sin(ang)) * ARCH_RADIUS_OUTER) as Vector2
		_thumb_line(img, prev_a, cur_a, brass, 2)
		prev_a = cur_a
	_thumb_line(img, to_px.call(Vector2(-0.95, ARCH_CENTER.y)), to_px.call(Vector2(-0.95, 0.77)), brass, 2)
	_thumb_line(img, to_px.call(Vector2(0.95, ARCH_CENTER.y)), to_px.call(Vector2(0.95, 0.77)), brass, 2)
	_thumb_line(img, to_px.call(Vector2(0.81, ARCH_CENTER.y)), to_px.call(Vector2(0.81, 0.77)), brass, 1)
	_thumb_line(img, to_px.call(Vector2(0.81, 0.76)), to_px.call(Vector2(0.95, 0.76)), dark_brass, 2)
	# Plunger striker inside lane bottom + external right-side brass handle accent.
	_thumb_rect(img, to_px.call(Vector2(0.88, 0.685)), Vector2(8.0, 4.0), brass)
	_thumb_line(img, to_px.call(Vector2(0.95, 0.685)), to_px.call(Vector2(1.01, 0.685)), brass, 2)
	_thumb_disc(img, to_px.call(Vector2(1.00, 0.74)), 3.2, brass)

	# Bottom-left OUT drain pocket ([-0.95, -0.73]) + narrow ×2 Edge Bonus strip ([-0.72, -0.54]).
	_thumb_rect(img, to_px.call(Vector2(-0.84, 0.675)), Vector2(18.0, 15.0), crimson)
	_thumb_rect(img, to_px.call(Vector2(-0.63, 0.675)), Vector2(15.0, 15.0), amber)
	_thumb_line(img, to_px.call(Vector2(-0.73, 0.58)), to_px.call(Vector2(-0.73, 0.77)), dark_brass, 2)
	_thumb_line(img, to_px.call(Vector2(-0.95, 0.77)), to_px.call(Vector2(-0.73, 0.77)), dark_brass, 2)

	# Brass pins.
	for pin_p in plan["pins"]:
		_thumb_disc(img, to_px.call(pin_p), 2.1, brass)

	# Brass Bell Bumper + 3 amber bulb dots.
	var bell_px: Vector2 = to_px.call(plan["bell_pos"])
	_thumb_disc(img, bell_px, 8.5, amber)
	_thumb_disc(img, bell_px, 6.5, brass)
	_thumb_disc(img, bell_px, 2.5, dark_brass)
	for i in 3:
		var bang := deg_to_rad(135.0 - float(i) * 45.0)
		var bulb_p: Vector2 = plan["bell_pos"] + Vector2(cos(bang) * 0.135, -sin(bang) * 0.135)
		_thumb_disc(img, to_px.call(bulb_p), 2.0, amber)

	# Bonus Gate (with horizontal track if moving).
	var gate_spec: Dictionary = plan["gate"]
	var gate_pos: Vector2 = gate_spec["pos"]
	if bool(gate_spec["moving"]):
		var tr := float(gate_spec["travel"])
		_thumb_line(img, to_px.call(gate_pos - Vector2(tr + 0.08, 0.0)), to_px.call(gate_pos + Vector2(tr + 0.08, 0.0)), dark_brass, 2)
	var gate_px: Vector2 = to_px.call(gate_pos)
	_thumb_rect(img, gate_px, Vector2(14.0, 6.0), amber)
	_thumb_line(img, to_px.call(gate_pos + Vector2(-0.085, -0.055)), to_px.call(gate_pos + Vector2(-0.068, 0.055)), brass, 1)
	_thumb_line(img, to_px.call(gate_pos + Vector2(0.085, -0.055)), to_px.call(gate_pos + Vector2(0.068, 0.055)), brass, 1)

	# Moving brass clockwork pieces.
	for m in plan["movers"]:
		var spec: Dictionary = m
		var mp: Vector2 = spec["pos"]
		match spec["kind"]:
			"spinner":
				var count := int(spec["blade_count"])
				var r_len := 0.12
				if count <= 3:
					for i in 3:
						var sang := float(i) * TAU / 3.0 + 0.35
						var tip := mp + Vector2(sin(sang), cos(sang)) * r_len
						_thumb_line(img, to_px.call(mp), to_px.call(tip), brass, 2)
				else:
					for i in 4:
						var sang := float(i) * PI * 0.5 + 0.45
						var tip := mp + Vector2(sin(sang), cos(sang)) * r_len
						_thumb_line(img, to_px.call(mp), to_px.call(tip), brass, 2)
				_thumb_disc(img, to_px.call(mp), 3.0, dark_brass)
			"pendulum":
				var tip := mp + Vector2(0.04, 0.145)
				_thumb_line(img, to_px.call(mp), to_px.call(tip), brass, 2)
				_thumb_disc(img, to_px.call(mp), 2.8, dark_brass)
				_thumb_disc(img, to_px.call(tip), 3.6, brass)
			"slider":
				var tr := float(spec["travel"])
				_thumb_line(img, to_px.call(mp - Vector2(tr + 0.08, 0.0)), to_px.call(mp + Vector2(tr + 0.08, 0.0)), dark_brass, 2)
				_thumb_rect(img, to_px.call(mp), Vector2(15.0, 4.0), brass)
			"seesaw":
				var d := Vector2(0.105, -0.032)
				_thumb_line(img, to_px.call(mp - d), to_px.call(mp + d), brass, 2)
				_thumb_disc(img, to_px.call(mp - d), 2.2, dark_brass)
				_thumb_disc(img, to_px.call(mp + d), 2.2, dark_brass)
				_thumb_disc(img, to_px.call(mp), 2.6, dark_brass)

	return ImageTexture.create_from_image(img)


func _thumb_disc(img: Image, center: Vector2, radius: float, color: Color) -> void:
	var r2 := radius * radius
	var x0 := maxi(0, int(floor(center.x - radius)))
	var x1 := mini(img.get_width() - 1, int(ceil(center.x + radius)))
	var y0 := maxi(0, int(floor(center.y - radius)))
	var y1 := mini(img.get_height() - 1, int(ceil(center.y + radius)))
	for py in range(y0, y1 + 1):
		var dy := float(py) - center.y
		for px in range(x0, x1 + 1):
			var dx := float(px) - center.x
			if dx * dx + dy * dy <= r2:
				img.set_pixel(px, py, color)


func _thumb_rect(img: Image, center: Vector2, size: Vector2, color: Color) -> void:
	var x0 := maxi(0, int(floor(center.x - size.x * 0.5)))
	var x1 := mini(img.get_width() - 1, int(ceil(center.x + size.x * 0.5)))
	var y0 := maxi(0, int(floor(center.y - size.y * 0.5)))
	var y1 := mini(img.get_height() - 1, int(ceil(center.y + size.y * 0.5)))
	for py in range(y0, y1 + 1):
		for px in range(x0, x1 + 1):
			img.set_pixel(px, py, color)


func _thumb_line(img: Image, a: Vector2, b: Vector2, color: Color, thickness: int = 1) -> void:
	var steps := maxi(1, int(ceil(a.distance_to(b) * 1.5)))
	var r := maxf(0.6, float(thickness) * 0.5)
	for i in range(steps + 1):
		var p := a.lerp(b, float(i) / float(steps))
		_thumb_disc(img, p, r, color)


## Returns all active moving clockwork nodes (used by tests to verify live motion).
func get_mover_nodes() -> Array[Node3D]:
	var out: Array[Node3D] = []
	for m in _movers:
		var node: Node3D = m["node"]
		if is_instance_valid(node):
			out.append(node)
	return out


## Returns the total number of curated parlor table archetypes.
func get_archetype_count() -> int:
	return ARCHETYPE_NAMES.size()


## Returns the display name for a given archetype index.
func get_archetype_name(archetype: int) -> String:
	return ARCHETYPE_NAMES[clampi(archetype, 0, ARCHETYPE_NAMES.size() - 1)]


## Returns the display name of the current layout archetype.
func get_layout_name() -> String:
	return ARCHETYPE_NAMES[clampi(_current_archetype, 0, ARCHETYPE_NAMES.size() - 1)]


## Returns the serializable state of the current upper layout and bell bulbs.
func get_layout_state() -> Dictionary:
	return {
		"seed": _current_seed,
		"archetype": _current_archetype,
		"bell_rings": _bell_rings,
	}


## Deterministically restores a saved layout seed, archetype, felt tint, and bell bulbs.
func restore_layout_state(state: Dictionary) -> Dictionary:
	_last_palette = -1
	var saved_seed := int(state.get("seed", -1))
	var saved_arch := int(state.get("archetype", -1))
	var info := generate_layout(saved_seed, saved_arch)
	_bell_rings = clampi(int(state.get("bell_rings", 0)), 0, 2)
	_update_bell_bulbs()
	return info


## Updates the visual compression of the brass spring plunger (0.0 .. 1.0).
func set_charge(amount: float) -> void:
	_charge = clampf(amount, 0.0, 1.0)


## World-space spot right in front of the resting plunger head where launched
## coins spawn.
func cup_position() -> Vector3:
	return global_transform * Vector3(
		board_width * 0.5 - lane_width * 0.5,
		0.012,
		0.62
	)


## Unit vector pointing up the board's slope.
func up_slope() -> Vector3:
	return -global_transform.basis.z.normalized()


## Inspects the straight right-side launch lane so rapid taps never stack
## overlapping coins inside it. Returns {busy: bool, resting_coin: RigidBody3D?}.
func inspect_launch_lane() -> Dictionary:
	var lane_min_x := board_width * 0.5 - lane_width - 0.02
	var lane_max_x := board_width * 0.5 + 0.04
	var lowest_resting: RigidBody3D = null
	var lowest_z := -INF
	var inv_basis := global_transform.basis.inverse()
	var nodes: Array = _coins_container.get_children() if _coins_container != null else get_tree().get_nodes_in_group("coins")
	for node in nodes:
		if not (node is RigidBody3D):
			continue
		var coin := node as RigidBody3D
		if coin.global_position.y < 0.28:
			continue
		var lp := to_local(coin.global_position)
		if lp.x > lane_min_x and lp.x < lane_max_x and lp.z > ARCH_CENTER.y - 0.04 and lp.z < 0.74 and lp.y > -0.02 and lp.y < glass_clearance + 0.04:
			var vl := inv_basis * coin.linear_velocity
			if vl.z < -0.25:
				return {"busy": true, "resting_coin": null}
			if lp.z > lowest_z:
				lowest_z = lp.z
				lowest_resting = coin
	return {"busy": false, "resting_coin": lowest_resting}


## Resets bell bulbs and temporary cooldowns without replacing the layout.
func reset_toys() -> void:
	_bell_rings = 0
	_bell_flash = 0.0
	_gate_flash = 0.0
	_bell_cooldowns.clear()
	_gate_cooldowns.clear()
	_drained_ids.clear()
	_gilded_ids.clear()
	_stall_timers.clear()
	_update_bell_bulbs()


func _update_movers() -> void:
	for m in _movers:
		var node: Node3D = m["node"]
		if not is_instance_valid(node):
			continue
		match m["kind"]:
			"spinner":
				node.rotation.y = float(m["phase"]) + _time * float(m["speed"])
			"pendulum":
				node.rotation.y = sin(_time * float(m["freq"]) + float(m["phase"])) * float(m["max_angle"])
			"seesaw":
				node.rotation.y = sin(_time * float(m["freq"]) + float(m["phase"])) * float(m["max_angle"])
			"slider", "gate_slider":
				var x := float(m["base_x"]) + sin(_time * float(m["freq"]) + float(m["phase"])) * float(m["travel"])
				node.position = Vector3(x, node.position.y, node.position.z)


func _create_shared_materials() -> void:
	_baize_mat = StandardMaterial3D.new()
	_baize_mat.albedo_color = BAIZE_COLORS[0]
	_baize_mat.metallic = 0.05
	_baize_mat.roughness = 0.78

	_brass_mat = StandardMaterial3D.new()
	_brass_mat.albedo_color = Color(0.90, 0.70, 0.28)
	_brass_mat.metallic = 0.88
	_brass_mat.roughness = 0.25

	_dark_brass_mat = StandardMaterial3D.new()
	_dark_brass_mat.albedo_color = Color(0.62, 0.44, 0.18)
	_dark_brass_mat.metallic = 0.85
	_dark_brass_mat.roughness = 0.34

	_walnut_mat = StandardMaterial3D.new()
	_walnut_mat.albedo_color = Color(0.22, 0.14, 0.09)
	_walnut_mat.metallic = 0.05
	_walnut_mat.roughness = 0.62

	_mover_phys = PhysicsMaterial.new()
	_mover_phys.friction = 0.10
	_mover_phys.bounce = 0.30


func _build_surface() -> void:
	var body := StaticBody3D.new()
	body.name = "Surface"
	var phys := PhysicsMaterial.new()
	phys.friction = 0.14
	phys.bounce = 0.05
	phys.absorbent = true
	body.physics_material_override = phys

	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(board_width, 0.04, board_length)
	mesh.mesh = box
	mesh.material_override = _baize_mat
	mesh.position.y = -0.02
	body.add_child(mesh)

	# Decorative walnut outer backing slab behind the board.
	var back_mesh := MeshInstance3D.new()
	var back_box := BoxMesh.new()
	back_box.size = Vector3(board_width + 0.10, 0.03, board_length + 0.08)
	back_mesh.mesh = back_box
	back_mesh.material_override = _walnut_mat
	back_mesh.position = Vector3(0.0, -0.045, 0.0)
	back_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	body.add_child(back_mesh)

	var shape := CollisionShape3D.new()
	var box_shape := BoxShape3D.new()
	box_shape.size = Vector3(board_width, 0.04, board_length)
	shape.shape = box_shape
	shape.position.y = -0.02
	body.add_child(shape)
	add_child(body)


func _build_layout_inlay(archetype: int) -> void:
	match archetype:
		1:
			_add_inlay_ring(Vector2(-0.34, 0.08), 0.21)
			_add_inlay_ring(Vector2(0.28, 0.08), 0.21)
		2:
			_add_inlay_ring(Vector2(-0.04, 0.02), 0.30)
		3:
			_add_inlay_ring(ARCH_CENTER, 0.44)
			_add_inlay_ring(ARCH_CENTER, 0.64)
		4:
			_add_inlay_ring(Vector2(-0.04, -0.02), 0.46)
			_add_inlay_ring(Vector2(-0.04, 0.18), 0.18)
		_:
			_add_inlay_ring(Vector2(-0.04, -0.05), 0.50)


func _add_inlay_ring(center: Vector2, radius: float) -> void:
	var inlay := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = maxf(0.04, radius - 0.012)
	torus.outer_radius = radius
	torus.rings = 32
	torus.ring_segments = 8
	inlay.mesh = torus
	inlay.material_override = _dark_brass_mat
	inlay.scale = Vector3(1.0, 0.15, 1.0)
	inlay.position = Vector3(center.x, 0.001, center.y)
	inlay.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_layout_root.add_child(inlay)


func _build_front_glass() -> void:
	var body := StaticBody3D.new()
	body.name = "FrontGlass"
	var phys := PhysicsMaterial.new()
	phys.friction = 0.05
	phys.bounce = 0.04
	phys.absorbent = true
	body.physics_material_override = phys

	var thickness := 0.02
	var center_y := glass_clearance + thickness * 0.5

	var shape := CollisionShape3D.new()
	var box_shape := BoxShape3D.new()
	box_shape.size = Vector3(board_width + 0.04, thickness, board_length + 0.04)
	shape.shape = box_shape
	shape.position.y = center_y
	body.add_child(shape)

	# Ultra-subtle warm glass shimmer so pins and coins remain crisp.
	var glass_mat := StandardMaterial3D.new()
	glass_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass_mat.albedo_color = Color(1.0, 0.96, 0.88, 0.045)
	glass_mat.metallic = 0.05
	glass_mat.roughness = 0.08
	var mesh := MeshInstance3D.new()
	var box_mesh := BoxMesh.new()
	box_mesh.size = Vector3(board_width, 0.004, board_length)
	mesh.mesh = box_mesh
	mesh.material_override = glass_mat
	mesh.position.y = glass_clearance + 0.002
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(mesh)
	add_child(body)


func _build_rails_and_arch() -> void:
	var body := StaticBody3D.new()
	body.name = "Rails"
	var slick := PhysicsMaterial.new()
	slick.friction = 0.0
	slick.bounce = 0.0
	slick.absorbent = true
	body.physics_material_override = slick

	var h := rail_height
	var y := h * 0.5
	var half_w := board_width * 0.5
	var half_l := board_length * 0.5
	var rail_t := 0.032

	# Straight outer left & right walls up to ARCH_CENTER.y (z = 0.17).
	var straight_len := half_l - ARCH_CENTER.y
	var straight_mid_z := (half_l + ARCH_CENTER.y) * 0.5
	_add_rail(body, Vector3(-half_w - rail_t * 0.5, y, straight_mid_z), Vector3(rail_t, h, straight_len), _brass_mat)
	_add_rail(body, Vector3(half_w + rail_t * 0.5, y, straight_mid_z), Vector3(rail_t, h, straight_len), _brass_mat)

	# Decorative walnut corner trim framing the arch box.
	var top_trim := Vector3(board_width + 0.10, h + 0.012, 0.05)
	_add_visual_box(body, Vector3(0.0, y, -half_l - 0.025), top_trim, _walnut_mat)
	_add_visual_box(body, Vector3(-half_w - 0.04, y, 0.0), Vector3(0.05, h + 0.012, board_length + 0.08), _walnut_mat)
	_add_visual_box(body, Vector3(half_w + 0.04, y, 0.0), Vector3(0.05, h + 0.012, board_length + 0.08), _walnut_mat)

	# Smooth 48-segment semicircular outer brass arch (0° right -> 90° top -> 180° left).
	var outer_segments := 48
	var r_outer := ARCH_RADIUS_OUTER + rail_t * 0.5
	var prev := ARCH_CENTER + Vector2(r_outer, 0.0)
	for i in range(1, outer_segments + 1):
		var a := deg_to_rad(float(i) * 180.0 / float(outer_segments))
		var p := ARCH_CENTER + Vector2(cos(a), -sin(a)) * r_outer
		_add_rail_between(body, Vector3(prev.x, y, prev.y), Vector3(p.x, y, p.y), rail_t, h, _brass_mat)
		prev = p

	# Right-side launch lane inner divider straight section up to the arch tangent.
	var lane_x := half_w - lane_width
	var div_t := 0.024
	_add_rail(body, Vector3(lane_x, y, straight_mid_z), Vector3(div_t, h, straight_len), _brass_mat)
	if INNER_DIVIDER_END_DEG > 0.0:
		var inner_segments := 6
		var r_inner := ARCH_RADIUS_OUTER - lane_width
		var prev_in := ARCH_CENTER + Vector2(r_inner, 0.0)
		for i in range(1, inner_segments + 1):
			var a := deg_to_rad(float(i) * INNER_DIVIDER_END_DEG / float(inner_segments))
			var p := ARCH_CENTER + Vector2(cos(a), -sin(a)) * r_inner
			_add_rail_between(body, Vector3(prev_in.x, y, prev_in.y), Vector3(p.x, y, p.y), div_t, h, _brass_mat)
			prev_in = p

	# Solid invisible stop directly behind the resting striker face (z in [0.670, 0.810])
	# so no coin in the launch lane can ever slip behind the plunger, even when pulled back.
	var lane_mid_x := half_w - lane_width * 0.5
	var lane_stop := CollisionShape3D.new()
	var lane_stop_box := BoxShape3D.new()
	lane_stop_box.size = Vector3(lane_width + 0.03, h, 0.140)
	lane_stop.shape = lane_stop_box
	lane_stop.position = Vector3(lane_mid_x, y, 0.740)
	body.add_child(lane_stop)
	# Recessed walnut striker slot floor and dark-brass end cap.
	_add_visual_box(body, Vector3(lane_mid_x, 0.002, 0.735), Vector3(lane_width - 0.016, 0.004, 0.130), _walnut_mat)
	_add_visual_box(body, Vector3(lane_mid_x, y, 0.802), Vector3(lane_width + 0.03, h, 0.024), _dark_brass_mat)

	# Decorative angled brass one-way wire flap at the shooter lane exit.
	var flap_start := Vector3(lane_x, h - 0.004, ARCH_CENTER.y)
	var flap_end := Vector3(half_w - 0.01, h - 0.004, ARCH_CENTER.y - 0.11)
	var flap_dir := flap_end - flap_start
	var flap_len := flap_dir.length()
	var flap_z := flap_dir / flap_len
	var flap_x := Vector3.UP.cross(flap_z).normalized()
	var flap_basis := Basis(flap_x, flap_z.cross(flap_x).normalized(), flap_z)
	var flap := MeshInstance3D.new()
	var flap_box := BoxMesh.new()
	flap_box.size = Vector3(0.006, 0.008, flap_len)
	flap.mesh = flap_box
	flap.material_override = _dark_brass_mat
	flap.transform = Transform3D(flap_basis, (flap_start + flap_end) * 0.5)
	flap.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(flap)

	add_child(body)


func _build_drain_pocket() -> void:
	# Bottom-left "OUT" pocket catches coins that whip too hard around the arch
	# at max power, preventing risk-free max-power spamming.
	var pocket := StaticBody3D.new()
	pocket.name = "DrainPocket"
	var phys := PhysicsMaterial.new()
	phys.friction = 0.35
	phys.bounce = 0.05
	phys.absorbent = true
	pocket.physics_material_override = phys

	var h := rail_height
	var y := h * 0.5
	# Right divider separating the drain pocket (x in [-0.95, -0.73], 0.22 m wide) from the pusher drop.
	_add_rail(pocket, Vector3(-0.73, y, 0.68), Vector3(0.018, h, 0.20), _dark_brass_mat)
	# Bottom seal so coins that enter the out pocket never spill onto the pusher.
	_add_rail(pocket, Vector3(-0.84, y, 0.77), Vector3(0.23, h, 0.03), _dark_brass_mat)

	_drain_mat = StandardMaterial3D.new()
	_drain_mat.albedo_color = Color(0.18, 0.05, 0.05)
	_drain_mat.emission_enabled = true
	_drain_mat.emission = Color(0.65, 0.14, 0.08)
	_drain_mat.emission_energy_multiplier = 0.55
	_drain_mat.roughness = 0.7

	var pad := MeshInstance3D.new()
	var pad_box := BoxMesh.new()
	pad_box.size = Vector3(0.20, 0.004, 0.18)
	pad.mesh = pad_box
	pad.material_override = _drain_mat
	pad.position = Vector3(-0.84, 0.002, 0.675)
	pad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pocket.add_child(pad)

	# 3 slender dark-brass grate bars across the pocket recess.
	for i in 3:
		var bar := MeshInstance3D.new()
		var bar_box := BoxMesh.new()
		bar_box.size = Vector3(0.19, 0.005, 0.008)
		bar.mesh = bar_box
		bar.material_override = _dark_brass_mat
		bar.position = Vector3(-0.84, 0.005, 0.625 + float(i) * 0.05)
		bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		pocket.add_child(bar)

	var label := Label3D.new()
	label.text = "OUT"
	label.modulate = Color(1.0, 0.76, 0.45)
	label.outline_modulate = Color(0.18, 0.04, 0.04, 0.95)
	label.font_size = 32
	label.outline_size = 6
	label.pixel_size = 0.0022
	label.position = Vector3(-0.84, 0.008, 0.675)
	label.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	pocket.add_child(label)

	var area := Area3D.new()
	area.name = "DrainArea"
	area.position = Vector3(-0.84, y, 0.68)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.195, h + 0.02, 0.17)
	shape.shape = box
	area.add_child(shape)
	area.body_entered.connect(_on_drain_body_entered)
	pocket.add_child(area)

	# Glowing "Edge Bonus" (×2) needle-thread strip (x in [-0.72, -0.54], 0.18 m wide)
	# right beside the OUT divider: coins that thread past OUT turn gilded (×2).
	_edge_mat = StandardMaterial3D.new()
	_edge_mat.albedo_color = Color(0.82, 0.56, 0.14)
	_edge_mat.emission_enabled = true
	_edge_mat.emission = Color(1.0, 0.76, 0.22)
	_edge_mat.emission_energy_multiplier = 0.36
	_edge_mat.metallic = 0.65
	_edge_mat.roughness = 0.26

	var edge_pad := MeshInstance3D.new()
	var edge_box := BoxMesh.new()
	edge_box.size = Vector3(0.17, 0.004, 0.175)
	edge_pad.mesh = edge_box
	edge_pad.material_override = _edge_mat
	edge_pad.position = Vector3(-0.63, 0.002, 0.675)
	edge_pad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pocket.add_child(edge_pad)

	var edge_label := Label3D.new()
	edge_label.text = "×2"
	edge_label.modulate = Color(0.20, 0.10, 0.03)
	edge_label.outline_modulate = Color(1.0, 0.88, 0.45, 0.9)
	edge_label.font_size = 32
	edge_label.outline_size = 7
	edge_label.pixel_size = 0.0022
	edge_label.position = Vector3(-0.63, 0.008, 0.675)
	edge_label.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	pocket.add_child(edge_label)

	var edge_area := Area3D.new()
	edge_area.name = "EdgeBonusArea"
	edge_area.position = Vector3(-0.63, y, 0.68)
	var edge_shape := CollisionShape3D.new()
	var edge_trig := BoxShape3D.new()
	edge_trig.size = Vector3(0.175, h + 0.02, 0.17)
	edge_shape.shape = edge_trig
	edge_area.add_child(edge_shape)
	edge_area.body_entered.connect(_on_edge_bonus_body_entered)
	pocket.add_child(edge_area)

	add_child(pocket)


func _on_edge_bonus_body_entered(body: Node3D) -> void:
	if not (body is RigidBody3D) or not body.is_in_group("coins"):
		return
	if bool(body.get("is_heavy_token")) or bool(body.get("gilded")):
		return
	var id := body.get_instance_id()
	if _gilded_ids.has(id):
		return
	_gilded_ids[id] = _time
	_edge_flash = 1.0
	coin_gilded.emit(body as RigidBody3D)


func _on_drain_body_entered(body: Node3D) -> void:
	if not (body is RigidBody3D) or not body.is_in_group("coins"):
		return
	var id := body.get_instance_id()
	if _drained_ids.has(id):
		return
	_drained_ids[id] = _time
	_drain_flash = 1.0
	coin_drained.emit(body as RigidBody3D)


func _build_plunger() -> void:
	var lane_center_x := board_width * 0.5 - lane_width * 0.5
	var handle_x := board_width * 0.5 + 0.20
	var plunger_root := Node3D.new()
	plunger_root.name = "BrassPlunger"
	plunger_root.position = Vector3(0.0, 0.022, 0.0)
	add_child(plunger_root)

	# Static outer right-cheek escutcheon plate, mounting bracket, and guide collar
	# bolted directly to PinBoard's right walnut frame (outer face at local x = 1.015).
	_add_visual_box(plunger_root, Vector3(1.021, 0.0, 0.745), Vector3(0.014, 0.030, 0.18), _dark_brass_mat)
	_add_visual_box(plunger_root, Vector3(1.0825, 0.0, 0.805), Vector3(0.145, 0.024, 0.026), _dark_brass_mat)
	var guide_mesh := MeshInstance3D.new()
	var guide_cyl := CylinderMesh.new()
	guide_cyl.top_radius = 0.030
	guide_cyl.bottom_radius = 0.030
	guide_cyl.height = 0.026
	guide_mesh.mesh = guide_cyl
	guide_mesh.material_override = _brass_mat
	guide_mesh.rotation_degrees.x = 90.0
	guide_mesh.position = Vector3(handle_x, 0.0, 0.805)
	plunger_root.add_child(guide_mesh)

	# Inner brass striker head linked by a horizontal crossbar to the external rod.
	_plunger_head = Node3D.new()
	_plunger_head.position = Vector3(0.0, 0.0, 0.685)
	var head_mesh := MeshInstance3D.new()
	var head_box := BoxMesh.new()
	head_box.size = Vector3(lane_width - 0.03, 0.026, 0.024)
	head_mesh.mesh = head_box
	head_mesh.material_override = _brass_mat
	head_mesh.position = Vector3(lane_center_x, 0.0, 0.0)
	_plunger_head.add_child(head_mesh)

	var tip_mat := StandardMaterial3D.new()
	tip_mat.albedo_color = Color(0.32, 0.14, 0.08)
	tip_mat.roughness = 0.85
	var tip_mesh := MeshInstance3D.new()
	var tip_box := BoxMesh.new()
	tip_box.size = Vector3(lane_width - 0.034, 0.022, 0.008)
	tip_mesh.mesh = tip_box
	tip_mesh.material_override = tip_mat
	tip_mesh.position = Vector3(lane_center_x, 0.0, -0.013)
	_plunger_head.add_child(tip_mesh)

	var link_mesh := MeshInstance3D.new()
	var link_box := BoxMesh.new()
	link_box.size = Vector3(handle_x - lane_center_x, 0.016, 0.018)
	link_mesh.mesh = link_box
	link_mesh.material_override = _brass_mat
	link_mesh.position = Vector3((lane_center_x + handle_x) * 0.5, 0.0, 0.0)
	_plunger_head.add_child(link_mesh)

	var yoke_mesh := MeshInstance3D.new()
	var yoke_cyl := CylinderMesh.new()
	yoke_cyl.top_radius = 0.028
	yoke_cyl.bottom_radius = 0.028
	yoke_cyl.height = 0.024
	yoke_mesh.mesh = yoke_cyl
	yoke_mesh.material_override = _brass_mat
	yoke_mesh.rotation_degrees.x = 90.0
	yoke_mesh.position = Vector3(handle_x, 0.0, 0.0)
	_plunger_head.add_child(yoke_mesh)
	plunger_root.add_child(_plunger_head)

	# External brass rod + rounded thumb knob mounted completely outside the right wall.
	_plunger_rod = Node3D.new()
	_plunger_rod.position = Vector3(handle_x, 0.0, 0.775)
	var rod_mesh := MeshInstance3D.new()
	var rod_cyl := CylinderMesh.new()
	rod_cyl.top_radius = 0.014
	rod_cyl.bottom_radius = 0.014
	rod_cyl.height = 0.19
	rod_mesh.mesh = rod_cyl
	rod_mesh.material_override = _dark_brass_mat
	rod_mesh.rotation_degrees.x = 90.0
	_plunger_rod.add_child(rod_mesh)

	var knob_mesh := MeshInstance3D.new()
	var knob_sphere := SphereMesh.new()
	knob_sphere.radius = 0.052
	knob_sphere.height = 0.082
	knob_mesh.mesh = knob_sphere
	knob_mesh.material_override = _brass_mat
	knob_mesh.position.z = 0.090
	_plunger_rod.add_child(knob_mesh)
	plunger_root.add_child(_plunger_rod)

	# 5 brass coil spring rings wrapped around the external rod between yoke and bracket.
	_spring_rings.clear()
	_spring_base_z.clear()
	for i in 5:
		var ring := MeshInstance3D.new()
		var torus := TorusMesh.new()
		torus.inner_radius = 0.020
		torus.outer_radius = 0.030
		torus.rings = 16
		torus.ring_segments = 8
		ring.mesh = torus
		ring.material_override = _brass_mat
		ring.rotation_degrees.x = 90.0
		var bz := 0.706 + i * 0.020
		ring.position = Vector3(handle_x, 0.0, bz)
		plunger_root.add_child(ring)
		_spring_rings.append(ring)
		_spring_base_z.append(bz)


func _update_plunger_visual() -> void:
	if _plunger_head == null:
		return
	_plunger_head.position.z = 0.685 + _plunger_pull
	_plunger_rod.position.z = 0.775 + _plunger_pull
	var scale_span := 1.0 - (_plunger_pull / PLUNGER_MAX_PULL) * 0.74
	var fixed_end := 0.798
	for i in _spring_rings.size():
		var dist := fixed_end - _spring_base_z[i]
		_spring_rings[i].position.z = fixed_end - dist * scale_span


# --- Exclusion helpers (keep movers, toys, and pins strictly non-overlapping) ---

func _register_circle_exclusion(pos: Vector2, radius: float) -> void:
	_exclusions.append({"kind": "circle", "pos": pos, "r": radius})


func _register_rect_exclusion(rect: Rect2) -> void:
	_exclusions.append({"kind": "rect", "rect": rect})


func _can_place_circle(pos: Vector2, radius: float) -> bool:
	if pos.distance_to(ARCH_CENTER) + radius > ENVELOPE_ARCH_RADIUS:
		return false
	if pos.x + radius > ENVELOPE_MAX_X:
		return false
	if pos.y - radius < ENVELOPE_MIN_Z or pos.y + radius > ENVELOPE_MAX_Z:
		return false
	for ex in _exclusions:
		if ex["kind"] == "circle":
			if pos.distance_to(ex["pos"]) < radius + float(ex["r"]) + EXCLUSION_GAP:
				return false
		else:
			var rect: Rect2 = ex["rect"]
			var expanded := rect.grow(EXCLUSION_GAP)
			if _circle_hits_rect(pos, radius, expanded):
				return false
	return true


func _can_place_rect(rect: Rect2) -> bool:
	var corners := [
		rect.position,
		Vector2(rect.end.x, rect.position.y),
		Vector2(rect.position.x, rect.end.y),
		rect.end,
	]
	for c in corners:
		if c.distance_to(ARCH_CENTER) > ENVELOPE_ARCH_RADIUS:
			return false
	if rect.end.x > ENVELOPE_MAX_X:
		return false
	if rect.position.y < ENVELOPE_MIN_Z or rect.end.y > ENVELOPE_MAX_Z:
		return false
	for ex in _exclusions:
		if ex["kind"] == "circle":
			var expanded := rect.grow(EXCLUSION_GAP)
			if _circle_hits_rect(ex["pos"], float(ex["r"]), expanded):
				return false
		else:
			var other: Rect2 = ex["rect"]
			if rect.grow(EXCLUSION_GAP).intersects(other):
				return false
	return true


func _point_in_exclusions(p: Vector2) -> bool:
	for ex in _exclusions:
		if ex["kind"] == "circle":
			if p.distance_to(ex["pos"]) < float(ex["r"]):
				return true
		else:
			var rect: Rect2 = ex["rect"]
			if rect.has_point(p):
				return true
	return false


func _circle_hits_rect(center: Vector2, radius: float, rect: Rect2) -> bool:
	var closest := Vector2(
		clampf(center.x, rect.position.x, rect.end.x),
		clampf(center.y, rect.position.y, rect.end.y)
	)
	return center.distance_to(closest) < radius


func _pick_circle_pos(rng: RandomNumberGenerator, anchors: Array, radius: float, jitter: float = 0.045) -> Variant:
	for a in anchors:
		var base: Vector2 = a
		var cand := base + Vector2(rng.randf_range(-jitter, jitter), rng.randf_range(-jitter, jitter))
		if _can_place_circle(cand, radius):
			return cand
		if _can_place_circle(base, radius):
			return base
	return null


func _pick_rect_center(rng: RandomNumberGenerator, anchors: Array, half_size: Vector2, jitter: float = 0.03) -> Variant:
	for a in anchors:
		var base: Vector2 = a
		var cand := base + Vector2(rng.randf_range(-jitter, jitter), rng.randf_range(-jitter, jitter))
		var r := Rect2(cand - half_size, half_size * 2.0)
		if _can_place_rect(r):
			return cand
		var r_base := Rect2(base - half_size, half_size * 2.0)
		if _can_place_rect(r_base):
			return base
	return null


# --- Pin field generators ---

func _compute_pin_positions(mode: String) -> Array[Vector2]:
	var candidates: Array[Vector2] = []
	match mode:
		"diamond":
			var dz := 0.165
			var dx := 0.185
			var row := 0
			var z := -0.50
			while z <= 0.561:
				var stagger := 0.0 if row % 2 == 0 else dx * 0.5
				var x := -0.72 + stagger
				while x <= 0.661:
					candidates.append(Vector2(x, z))
					x += dx
				z += dz
				row += 1
		"funnels":
			# Twin sweeping arc guides plus a light outer pin lattice.
			for side in [-1.0, 1.0]:
				for i in 5:
					var t := float(i) / 4.0
					var x: float = side * lerpf(0.66, 0.24, t) - (0.02 if side > 0.0 else 0.0)
					var z := lerpf(-0.34, 0.04, t)
					candidates.append(Vector2(x, z))
				for i in 4:
					var t := float(i) / 3.0
					var x: float = side * lerpf(0.64, 0.30, t)
					var z := lerpf(0.26, 0.52, t)
					candidates.append(Vector2(x, z))
			var z := -0.50
			while z <= 0.561:
				var x := -0.72
				while x <= 0.661:
					if absf(x) > 0.42 or z < -0.36 or z > 0.42:
						candidates.append(Vector2(x, z))
					x += 0.23
				z += 0.21
		"concentric":
			for r in [0.28, 0.48, 0.68]:
				var count := 6 if r < 0.35 else (10 if r < 0.55 else 14)
				for i in count:
					var a := deg_to_rad(lerpf(12.0, 168.0, float(i) / float(count - 1)))
					candidates.append(ARCH_CENTER + Vector2(cos(a), -sin(a)) * r)
			# Lower apron pins beneath the arch center.
			for x in [-0.62, -0.40, -0.18, 0.04, 0.26, 0.48]:
				candidates.append(Vector2(x, 0.34))
			for x in [-0.52, -0.30, -0.08, 0.14, 0.36, 0.58]:
				candidates.append(Vector2(x, 0.52))
		"hourglass":
			var z := -0.50
			var row := 0
			while z <= 0.561:
				var pinch := 1.0 - absf(z) * 0.65
				var half_span := lerpf(0.46, 0.72, clampf(pinch, 0.0, 1.0))
				var cols := 5 if row % 2 == 0 else 6
				for i in cols:
					var x := lerpf(-half_span, half_span, float(i) / float(maxi(cols - 1, 1)))
					candidates.append(Vector2(x, z))
				z += 0.175
				row += 1
		"chevron":
			for r in 6:
				var base_z := -0.46 + float(r) * 0.19
				for c in 7:
					var t := (float(c) - 3.0) / 3.0
					var x := t * 0.66 - 0.02
					var z := base_z + absf(t) * 0.13
					candidates.append(Vector2(x, z))
		"corridors":
			for col_x in [-0.66, -0.42, -0.18, 0.06, 0.30, 0.54]:
				var start_z := -0.48 if absf(col_x) > 0.25 else -0.40
				var z := start_z
				while z <= 0.561:
					candidates.append(Vector2(col_x, z))
					z += 0.20
			for cross_x in [-0.54, -0.30, -0.06, 0.18, 0.42]:
				candidates.append(Vector2(cross_x, -0.16))
				candidates.append(Vector2(cross_x, 0.24))
		"sparse":
			var dz := 0.23
			var dx := 0.25
			var row := 0
			var z := -0.48
			while z <= 0.561:
				var stagger := 0.0 if row % 2 == 0 else dx * 0.5
				var x := -0.70 + stagger
				while x <= 0.661:
					candidates.append(Vector2(x, z))
					x += dx
				z += dz
				row += 1
		_: # staggered
			var dz := 0.19
			var dx := 0.21
			var row := 0
			var z := -0.52
			while z <= 0.581:
				var stagger := 0.0 if row % 2 == 0 else dx * 0.5
				var x := -0.74 + stagger
				while x <= 0.681:
					candidates.append(Vector2(x, z))
					x += dx
				z += dz
				row += 1

	var positions: Array[Vector2] = []
	for p2 in candidates:
		if p2.distance_to(ARCH_CENTER) > 0.76:
			continue
		if p2.x < -0.76 or p2.x > 0.68 or p2.y < -0.54 or p2.y > 0.58:
			continue
		# Keep the mouth of the bottom-left drain pocket clear.
		if p2.x < -0.60 and p2.y > 0.44:
			continue
		if _point_in_exclusions(p2):
			continue
		var too_close := false
		for existing in positions:
			if existing.distance_to(p2) < 0.13:
				too_close = true
				break
		if too_close:
			continue
		positions.append(p2)
	return positions


func _spawn_pins(pin_positions: Array[Vector2]) -> void:
	var body := StaticBody3D.new()
	body.name = "Pins"
	var pin_physics := PhysicsMaterial.new()
	pin_physics.friction = 0.12
	pin_physics.bounce = 0.45
	body.physics_material_override = pin_physics

	var pin_shape := CylinderShape3D.new()
	pin_shape.radius = pin_radius
	pin_shape.height = pin_height

	var pin_mesh := CylinderMesh.new()
	pin_mesh.top_radius = pin_radius
	pin_mesh.bottom_radius = pin_radius
	pin_mesh.height = pin_height
	pin_mesh.radial_segments = 10
	pin_mesh.rings = 1

	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = pin_mesh
	multimesh.instance_count = pin_positions.size()
	for i in pin_positions.size():
		var p3 := Vector3(pin_positions[i].x, pin_height * 0.5, pin_positions[i].y)
		multimesh.set_instance_transform(i, Transform3D(Basis(), p3))
		var shape := CollisionShape3D.new()
		shape.shape = pin_shape
		shape.position = p3
		body.add_child(shape)

	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = multimesh
	mmi.material_override = _brass_mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(mmi)
	_layout_root.add_child(body)


# --- Moving brass clockwork toys ---

func _plan_spinner(rng: RandomNumberGenerator, anchors: Array, blade_count: int = 4, dir_override: float = 0.0) -> Dictionary:
	var pos: Variant = _pick_circle_pos(rng, anchors, 0.19, 0.03)
	if pos == null:
		return {}
	var p2: Vector2 = pos
	_register_circle_exclusion(p2, 0.19)
	var sign_dir := dir_override if dir_override != 0.0 else (-1.0 if rng.randf() < 0.5 else 1.0)
	return {
		"kind": "spinner",
		"pos": p2,
		"blade_count": blade_count,
		"speed": sign_dir * rng.randf_range(1.3, 2.1),
		"phase": rng.randf() * TAU,
	}


func _spawn_spinner(spec: Dictionary) -> void:
	var p2: Vector2 = spec["pos"]
	var blade_count := int(spec["blade_count"])

	var spinner := AnimatableBody3D.new()
	spinner.name = "BrassWindmill"
	spinner.position = Vector3(p2.x, 0.0, p2.y)
	spinner.physics_material_override = _mover_phys

	var blade_len := 0.24
	var blade_t := 0.016
	var y := rail_height * 0.5
	var blade_shape := BoxShape3D.new()
	blade_shape.size = Vector3(blade_t, rail_height, blade_len)
	var blade_mesh := BoxMesh.new()
	blade_mesh.size = blade_shape.size

	if blade_count <= 3:
		# 3 radial paddles spaced 120° apart.
		var arm_shape := BoxShape3D.new()
		arm_shape.size = Vector3(blade_t, rail_height, blade_len * 0.5)
		var arm_mesh := BoxMesh.new()
		arm_mesh.size = arm_shape.size
		for i in 3:
			var ang := float(i) * TAU / 3.0
			var pivot := Transform3D(Basis(Vector3.UP, ang), Vector3.ZERO)
			var offset := Vector3(0.0, y, blade_len * 0.25)
			var shape := CollisionShape3D.new()
			shape.shape = arm_shape
			shape.transform = pivot * Transform3D(Basis.IDENTITY, offset)
			spinner.add_child(shape)
			var mesh := MeshInstance3D.new()
			mesh.mesh = arm_mesh
			mesh.material_override = _brass_mat
			mesh.transform = shape.transform
			spinner.add_child(mesh)
	else:
		# 2 crossed paddles (4 arms).
		for i in 2:
			var ang := float(i) * PI * 0.5
			var shape := CollisionShape3D.new()
			shape.shape = blade_shape
			shape.position.y = y
			shape.rotation.y = ang
			spinner.add_child(shape)
			var mesh := MeshInstance3D.new()
			mesh.mesh = blade_mesh
			mesh.material_override = _brass_mat
			mesh.position.y = y
			mesh.rotation.y = ang
			spinner.add_child(mesh)

	# Dark-brass center hub cap.
	var hub := MeshInstance3D.new()
	var hub_cyl := CylinderMesh.new()
	hub_cyl.top_radius = 0.026
	hub_cyl.bottom_radius = 0.030
	hub_cyl.height = rail_height + 0.004
	hub.mesh = hub_cyl
	hub.material_override = _dark_brass_mat
	hub.position.y = (rail_height + 0.004) * 0.5
	spinner.add_child(hub)

	_layout_root.add_child(spinner)
	_movers.append({
		"kind": "spinner",
		"node": spinner,
		"speed": float(spec["speed"]),
		"phase": float(spec["phase"]),
	})


func _plan_pendulum(rng: RandomNumberGenerator, anchors: Array) -> Dictionary:
	var arm_len := 0.155
	var excl_r := 0.175
	var chosen_pivot: Variant = null
	for a in anchors:
		var base: Vector2 = a
		var cand := base + Vector2(rng.randf_range(-0.025, 0.025), rng.randf_range(-0.025, 0.025))
		if _can_place_circle(cand + Vector2(0.0, arm_len * 0.5), excl_r):
			chosen_pivot = cand
			break
		if _can_place_circle(base + Vector2(0.0, arm_len * 0.5), excl_r):
			chosen_pivot = base
			break
	if chosen_pivot == null:
		return {}
	var p2: Vector2 = chosen_pivot
	_register_circle_exclusion(p2 + Vector2(0.0, arm_len * 0.5), excl_r)
	return {
		"kind": "pendulum",
		"pos": p2,
		"arm_len": arm_len,
		"freq": rng.randf_range(1.6, 2.1),
		"max_angle": 0.56,
		"phase": rng.randf() * TAU,
	}


func _spawn_pendulum(spec: Dictionary) -> void:
	var p2: Vector2 = spec["pos"]
	var arm_len := float(spec["arm_len"])

	var pend := AnimatableBody3D.new()
	pend.name = "BrassPendulum"
	pend.position = Vector3(p2.x, 0.0, p2.y)
	pend.physics_material_override = _mover_phys

	var y := rail_height * 0.5
	# Top pivot hub.
	var hub_shape := CollisionShape3D.new()
	var hub_cyl_s := CylinderShape3D.new()
	hub_cyl_s.radius = 0.022
	hub_cyl_s.height = rail_height
	hub_shape.shape = hub_cyl_s
	hub_shape.position.y = y
	pend.add_child(hub_shape)

	var hub_mesh := MeshInstance3D.new()
	var hub_cyl := CylinderMesh.new()
	hub_cyl.top_radius = 0.024
	hub_cyl.bottom_radius = 0.026
	hub_cyl.height = rail_height + 0.004
	hub_mesh.mesh = hub_cyl
	hub_mesh.material_override = _dark_brass_mat
	hub_mesh.position.y = (rail_height + 0.004) * 0.5
	pend.add_child(hub_mesh)

	# Slender brass arm extending along +Z.
	var arm_shape := CollisionShape3D.new()
	var arm_box_s := BoxShape3D.new()
	arm_box_s.size = Vector3(0.015, rail_height, arm_len)
	arm_shape.shape = arm_box_s
	arm_shape.position = Vector3(0.0, y, arm_len * 0.5)
	pend.add_child(arm_shape)

	var arm_mesh := MeshInstance3D.new()
	var arm_box := BoxMesh.new()
	arm_box.size = arm_box_s.size
	arm_mesh.mesh = arm_box
	arm_mesh.material_override = _brass_mat
	arm_mesh.position = arm_shape.position
	pend.add_child(arm_mesh)

	# Weighted circular brass bob at the tip.
	var bob_shape := CollisionShape3D.new()
	var bob_cyl_s := CylinderShape3D.new()
	bob_cyl_s.radius = 0.030
	bob_cyl_s.height = rail_height
	bob_shape.shape = bob_cyl_s
	bob_shape.position = Vector3(0.0, y, arm_len)
	pend.add_child(bob_shape)

	var bob_mesh := MeshInstance3D.new()
	var bob_cyl := CylinderMesh.new()
	bob_cyl.top_radius = 0.028
	bob_cyl.bottom_radius = 0.031
	bob_cyl.height = rail_height + 0.002
	bob_mesh.mesh = bob_cyl
	bob_mesh.material_override = _brass_mat
	bob_mesh.position = Vector3(0.0, y, arm_len)
	pend.add_child(bob_mesh)

	_layout_root.add_child(pend)
	_movers.append({
		"kind": "pendulum",
		"node": pend,
		"freq": float(spec["freq"]),
		"max_angle": float(spec["max_angle"]),
		"phase": float(spec["phase"]),
	})


func _plan_slider(rng: RandomNumberGenerator, anchors: Array) -> Dictionary:
	var bar_w := 0.16
	var travel := rng.randf_range(0.14, 0.18)
	var half_size := Vector2(travel + bar_w * 0.5 + 0.06, 0.085)
	var center: Variant = _pick_rect_center(rng, anchors, half_size, 0.02)
	if center == null:
		travel = 0.13
		half_size = Vector2(travel + bar_w * 0.5 + 0.055, 0.08)
		center = _pick_rect_center(rng, anchors, half_size, 0.01)
	if center == null:
		return {}
	var c2: Vector2 = center
	_register_rect_exclusion(Rect2(c2 - half_size, half_size * 2.0))
	return {
		"kind": "slider",
		"pos": c2,
		"bar_w": bar_w,
		"travel": travel,
		"freq": rng.randf_range(1.1, 1.5),
		"phase": rng.randf() * TAU,
	}


func _spawn_slider(spec: Dictionary) -> void:
	var c2: Vector2 = spec["pos"]
	var bar_w := float(spec["bar_w"])
	var bar_t := 0.020
	var travel := float(spec["travel"])

	# Recessed dark-brass track groove on the baize.
	var track := MeshInstance3D.new()
	var track_box := BoxMesh.new()
	track_box.size = Vector3(travel * 2.0 + bar_w, 0.004, 0.028)
	track.mesh = track_box
	track.material_override = _dark_brass_mat
	track.position = Vector3(c2.x, 0.002, c2.y)
	track.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_layout_root.add_child(track)

	var slider := AnimatableBody3D.new()
	slider.name = "BrassSlider"
	slider.position = Vector3(c2.x, 0.0, c2.y)
	slider.physics_material_override = _mover_phys

	var y := rail_height * 0.5
	var bar_shape := CollisionShape3D.new()
	var bar_box_s := BoxShape3D.new()
	bar_box_s.size = Vector3(bar_w, rail_height, bar_t)
	bar_shape.shape = bar_box_s
	bar_shape.position.y = y
	slider.add_child(bar_shape)

	var bar_mesh := MeshInstance3D.new()
	var bar_box := BoxMesh.new()
	bar_box.size = bar_box_s.size
	bar_mesh.mesh = bar_box
	bar_mesh.material_override = _brass_mat
	bar_mesh.position.y = y
	slider.add_child(bar_mesh)

	# Dark-brass end caps.
	for side in [-1.0, 1.0]:
		var cap := MeshInstance3D.new()
		var cap_cyl := CylinderMesh.new()
		cap_cyl.top_radius = 0.015
		cap_cyl.bottom_radius = 0.016
		cap_cyl.height = rail_height + 0.002
		cap.mesh = cap_cyl
		cap.material_override = _dark_brass_mat
		cap.position = Vector3(side * bar_w * 0.5, y, 0.0)
		slider.add_child(cap)

	_layout_root.add_child(slider)
	_movers.append({
		"kind": "slider",
		"node": slider,
		"base_x": c2.x,
		"travel": travel,
		"freq": float(spec["freq"]),
		"phase": float(spec["phase"]),
	})


func _plan_seesaw(rng: RandomNumberGenerator, anchors: Array) -> Dictionary:
	var pos: Variant = _pick_circle_pos(rng, anchors, 0.18, 0.025)
	if pos == null:
		return {}
	var p2: Vector2 = pos
	_register_circle_exclusion(p2, 0.18)
	return {
		"kind": "seesaw",
		"pos": p2,
		"freq": rng.randf_range(1.25, 1.65),
		"max_angle": 0.42,
		"phase": rng.randf() * TAU,
	}


func _spawn_seesaw(spec: Dictionary) -> void:
	var p2: Vector2 = spec["pos"]

	var beam_len := 0.22
	var beam_t := 0.018
	var y := rail_height * 0.5

	var seesaw := AnimatableBody3D.new()
	seesaw.name = "BrassSeesaw"
	seesaw.position = Vector3(p2.x, 0.0, p2.y)
	seesaw.physics_material_override = _mover_phys

	var shape := CollisionShape3D.new()
	var box_s := BoxShape3D.new()
	box_s.size = Vector3(beam_len, rail_height, beam_t)
	shape.shape = box_s
	shape.position.y = y
	seesaw.add_child(shape)

	var mesh := MeshInstance3D.new()
	var box_m := BoxMesh.new()
	box_m.size = box_s.size
	mesh.mesh = box_m
	mesh.material_override = _brass_mat
	mesh.position.y = y
	seesaw.add_child(mesh)

	# Central pivot pin.
	var pivot := MeshInstance3D.new()
	var piv_cyl := CylinderMesh.new()
	piv_cyl.top_radius = 0.020
	piv_cyl.bottom_radius = 0.022
	piv_cyl.height = rail_height + 0.004
	pivot.mesh = piv_cyl
	pivot.material_override = _dark_brass_mat
	pivot.position.y = (rail_height + 0.004) * 0.5
	seesaw.add_child(pivot)

	# Counterweight knobs at both tips.
	for side in [-1.0, 1.0]:
		var knob := MeshInstance3D.new()
		var k_cyl := CylinderMesh.new()
		k_cyl.top_radius = 0.017
		k_cyl.bottom_radius = 0.019
		k_cyl.height = rail_height + 0.002
		knob.mesh = k_cyl
		knob.material_override = _dark_brass_mat
		knob.position = Vector3(side * beam_len * 0.5, y, 0.0)
		seesaw.add_child(knob)

	_layout_root.add_child(seesaw)
	_movers.append({
		"kind": "seesaw",
		"node": seesaw,
		"freq": float(spec["freq"]),
		"max_angle": float(spec["max_angle"]),
		"phase": float(spec["phase"]),
	})


# --- Bell Bumper & Bonus Gate ---

func _plan_bell(rng: RandomNumberGenerator, anchors: Array) -> Vector2:
	var pos: Variant = _pick_circle_pos(rng, anchors, BELL_EXCLUSION_RADIUS, 0.04)
	var b2: Vector2 = pos if pos != null else Vector2(-0.14, -0.14)
	_register_circle_exclusion(b2, BELL_EXCLUSION_RADIUS)
	return b2


func _build_bell_bumper(local_pos: Vector2) -> void:
	var root_node := Node3D.new()
	root_node.name = "BellBumper"
	root_node.position = Vector3(local_pos.x, 0.0, local_pos.y)
	_layout_root.add_child(root_node)

	var bumper := StaticBody3D.new()
	var phys := PhysicsMaterial.new()
	phys.friction = 0.08
	phys.bounce = 0.75
	bumper.physics_material_override = phys

	var shape := CollisionShape3D.new()
	var cyl_shape := CylinderShape3D.new()
	cyl_shape.radius = BELL_RADIUS
	cyl_shape.height = rail_height
	shape.shape = cyl_shape
	shape.position.y = rail_height * 0.5
	bumper.add_child(shape)

	_bell_halo_mat = StandardMaterial3D.new()
	_bell_halo_mat.albedo_color = Color(1.0, 0.76, 0.25)
	_bell_halo_mat.emission_enabled = true
	_bell_halo_mat.emission = Color(1.0, 0.68, 0.16)
	_bell_halo_mat.emission_energy_multiplier = 0.4
	_bell_halo_mat.roughness = 0.25

	var halo := MeshInstance3D.new()
	var halo_cyl := CylinderMesh.new()
	halo_cyl.top_radius = BELL_RADIUS + 0.015
	halo_cyl.bottom_radius = BELL_RADIUS + 0.018
	halo_cyl.height = 0.012
	halo.mesh = halo_cyl
	halo.material_override = _bell_halo_mat
	halo.position.y = 0.008
	bumper.add_child(halo)

	_bell_mesh = MeshInstance3D.new()
	var dome := CylinderMesh.new()
	dome.top_radius = BELL_RADIUS * 0.80
	dome.bottom_radius = BELL_RADIUS
	dome.height = rail_height
	dome.radial_segments = 24
	_bell_mesh.mesh = dome
	_bell_mesh.material_override = _brass_mat
	_bell_mesh.position.y = rail_height * 0.5
	bumper.add_child(_bell_mesh)

	var button := MeshInstance3D.new()
	var btn_mesh := CylinderMesh.new()
	btn_mesh.top_radius = BELL_RADIUS * 0.34
	btn_mesh.bottom_radius = BELL_RADIUS * 0.42
	btn_mesh.height = 0.008
	button.mesh = btn_mesh
	button.material_override = _dark_brass_mat
	button.position.y = rail_height + 0.001
	bumper.add_child(button)
	root_node.add_child(bumper)

	# 3 tiny amber indicator bulbs in an arc just above the bell.
	_bell_bulbs.clear()
	for i in 3:
		var angle := deg_to_rad(135.0 - float(i) * 45.0)
		var bx := cos(angle) * 0.135
		var bz := -sin(angle) * 0.135
		var bezel := MeshInstance3D.new()
		var bez_cyl := CylinderMesh.new()
		bez_cyl.top_radius = 0.020
		bez_cyl.bottom_radius = 0.022
		bez_cyl.height = 0.008
		bezel.mesh = bez_cyl
		bezel.material_override = _dark_brass_mat
		bezel.position = Vector3(bx, 0.004, bz)
		root_node.add_child(bezel)

		var b_mat := StandardMaterial3D.new()
		b_mat.albedo_color = Color(0.28, 0.22, 0.14)
		b_mat.emission_enabled = true
		b_mat.emission = Color(1.0, 0.72, 0.18)
		b_mat.emission_energy_multiplier = 0.0
		var bulb := MeshInstance3D.new()
		var bulb_sph := SphereMesh.new()
		bulb_sph.radius = 0.013
		bulb_sph.height = 0.018
		bulb.mesh = bulb_sph
		bulb.material_override = b_mat
		bulb.position = Vector3(bx, 0.010, bz)
		root_node.add_child(bulb)
		_bell_bulbs.append(b_mat)

	var area := Area3D.new()
	area.name = "BellTrigger"
	var trigger_shape := CollisionShape3D.new()
	var trig_cyl := CylinderShape3D.new()
	trig_cyl.radius = BELL_TRIGGER_RADIUS
	trig_cyl.height = rail_height
	trigger_shape.shape = trig_cyl
	trigger_shape.position.y = rail_height * 0.5
	area.add_child(trigger_shape)
	area.body_entered.connect(_on_bell_body_entered)
	root_node.add_child(area)


func _on_bell_body_entered(body: Node3D) -> void:
	if not (body is RigidBody3D) or not body.is_in_group("coins"):
		return
	var id := body.get_instance_id()
	if _bell_cooldowns.has(id) and _time - float(_bell_cooldowns[id]) < BELL_COOLDOWN:
		return
	_bell_cooldowns[id] = _time

	var local_coin := to_local(body.global_position)
	var radial := Vector2(local_coin.x - _bell_local_pos.x, local_coin.z - _bell_local_pos.y)
	if radial.length() < 0.001:
		radial = Vector2(1.0, 0.0)
	radial = radial.normalized()
	var world_dir := (global_transform.basis * Vector3(radial.x, 0.0, radial.y)).normalized()
	(body as RigidBody3D).apply_central_impulse(world_dir * 0.035)

	_bell_flash = 1.0
	var current_ring := _bell_rings
	_bell_rings = (_bell_rings + 1) % 3
	var triggered_shower := (_bell_rings == 0)
	_update_bell_bulbs()
	bell_hit.emit(current_ring, triggered_shower)


func _update_bell_bulbs() -> void:
	for i in _bell_bulbs.size():
		var lit := i < _bell_rings
		_bell_bulbs[i].albedo_color = Color(1.0, 0.85, 0.42) if lit else Color(0.28, 0.22, 0.14)
		_bell_bulbs[i].emission_energy_multiplier = 2.2 if lit else 0.0


func _plan_bonus_gate(rng: RandomNumberGenerator, moving: bool, anchors: Array) -> Dictionary:
	if moving:
		var travel := rng.randf_range(0.14, 0.18)
		var half_size := Vector2(travel + 0.11, 0.085)
		var center: Variant = _pick_rect_center(rng, anchors, half_size, 0.015)
		if center == null:
			travel = 0.13
			half_size = Vector2(travel + 0.11, 0.085)
			center = _pick_rect_center(rng, anchors, half_size, 0.01)
		if center != null:
			var c2: Vector2 = center
			_register_rect_exclusion(Rect2(c2 - half_size, half_size * 2.0))
			return {
				"pos": c2,
				"moving": true,
				"travel": travel,
				"freq": rng.randf_range(0.85, 1.15),
				"phase": rng.randf() * TAU,
			}
	var static_half := Vector2(0.13, 0.085)
	var static_pos: Variant = _pick_rect_center(rng, anchors, static_half, 0.025)
	var s2: Vector2 = static_pos if static_pos != null else Vector2(-0.02, 0.42)
	_register_rect_exclusion(Rect2(s2 - static_half, static_half * 2.0))
	return {"pos": s2, "moving": false, "travel": 0.0, "freq": 1.0, "phase": 0.0}


func _build_bonus_gate(local_pos: Vector2, moving: bool, travel: float, freq: float, phase: float) -> void:
	if moving:
		var track := MeshInstance3D.new()
		var track_box := BoxMesh.new()
		track_box.size = Vector3(travel * 2.0 + 0.21, 0.004, 0.032)
		track.mesh = track_box
		track.material_override = _dark_brass_mat
		track.position = Vector3(local_pos.x, 0.0015, local_pos.y)
		track.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_layout_root.add_child(track)

	var gate_body: PhysicsBody3D
	if moving:
		var anim := AnimatableBody3D.new()
		anim.name = "BonusGate"
		gate_body = anim
	else:
		var stat := StaticBody3D.new()
		stat.name = "BonusGate"
		gate_body = stat

	gate_body.position = Vector3(local_pos.x, 0.0, local_pos.y)
	var phys := PhysicsMaterial.new()
	phys.friction = 0.08
	phys.bounce = 0.18
	gate_body.physics_material_override = phys
	var y := rail_height * 0.5
	# Two angled brass funnel rails (opening ~0.17m, throat ~0.13m > coin 0.09m).
	_add_rail_between(gate_body, Vector3(-0.095, y, -0.055), Vector3(-0.070, y, 0.055), 0.016, rail_height, _brass_mat)
	_add_rail_between(gate_body, Vector3(0.095, y, -0.055), Vector3(0.070, y, 0.055), 0.016, rail_height, _brass_mat)

	_gate_mat = StandardMaterial3D.new()
	_gate_mat.albedo_color = Color(1.0, 0.72, 0.22)
	_gate_mat.emission_enabled = true
	_gate_mat.emission = Color(1.0, 0.62, 0.12)
	_gate_mat.emission_energy_multiplier = 0.55
	_gate_mat.metallic = 0.4
	_gate_mat.roughness = 0.22

	var bar := MeshInstance3D.new()
	var bar_box := BoxMesh.new()
	bar_box.size = Vector3(0.15, 0.008, 0.024)
	bar.mesh = bar_box
	bar.material_override = _gate_mat
	bar.position = Vector3(0.0, rail_height + 0.002, 0.0)
	bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gate_body.add_child(bar)

	var pad := MeshInstance3D.new()
	var pad_box := BoxMesh.new()
	pad_box.size = Vector3(0.125, 0.003, 0.075)
	pad.mesh = pad_box
	pad.material_override = _gate_mat
	pad.position = Vector3(0.0, 0.0015, 0.0)
	pad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gate_body.add_child(pad)

	var area := Area3D.new()
	area.name = "GateTrigger"
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.12, rail_height, 0.06)
	shape.shape = box
	shape.position.y = y
	area.add_child(shape)
	area.body_entered.connect(_on_gate_body_entered)
	gate_body.add_child(area)

	_layout_root.add_child(gate_body)
	if moving:
		_movers.append({
			"kind": "gate_slider",
			"node": gate_body,
			"base_x": local_pos.x,
			"travel": travel,
			"freq": freq,
			"phase": phase,
		})


func _on_gate_body_entered(body: Node3D) -> void:
	if not (body is RigidBody3D) or not body.is_in_group("coins"):
		return
	var id := body.get_instance_id()
	if _gate_cooldowns.has(id) and _time - float(_gate_cooldowns[id]) < GATE_COOLDOWN:
		return
	_gate_cooldowns[id] = _time
	_gate_flash = 1.0
	bonus_gate_triggered.emit(body.global_position.x)


func _build_exit_baffle() -> void:
	var baffle_body := StaticBody3D.new()
	baffle_body.name = "ExitBaffle"
	baffle_body.top_level = true

	var velvet_phys := PhysicsMaterial.new()
	velvet_phys.friction = 0.65
	velvet_phys.bounce = 0.02
	velvet_phys.absorbent = true
	baffle_body.physics_material_override = velvet_phys

	var velvet_mat := StandardMaterial3D.new()
	velvet_mat.albedo_color = Color(0.24, 0.11, 0.09)
	velvet_mat.roughness = 0.92

	var span_w := 1.88
	var center_x := 0.0
	_add_rail(baffle_body, Vector3(center_x, 0.2675, -0.22), Vector3(span_w, 0.165, 0.02), velvet_mat)
	_add_visual_box(baffle_body, Vector3(center_x, 0.193, -0.209), Vector3(span_w + 0.01, 0.016, 0.008), _brass_mat)
	_add_rail(baffle_body, Vector3(center_x, 0.2425, -0.46), Vector3(span_w, 0.115, 0.02), velvet_mat)

	add_child(baffle_body)
	baffle_body.global_transform = Transform3D.IDENTITY


func _damp_exit_chute_and_check_stalls(delta: float) -> void:
	var inv_basis := global_transform.basis.inverse()
	var gate_min_x := board_width * 0.5 - lane_width - 0.04
	var nodes: Array = _coins_container.get_children() if _coins_container != null else get_tree().get_nodes_in_group("coins")
	for node in nodes:
		if not (node is RigidBody3D):
			continue
		var coin := node as RigidBody3D
		var p := coin.global_position
		if coin.sleeping:
			if coin.continuous_cd and p.y <= 0.14:
				coin.continuous_cd = false
			continue
		if p.y <= 0.14:
			if coin.continuous_cd:
				coin.continuous_cd = false
			continue
		# Smooth analytical outer-arch rail glide.
		var lp := to_local(p)
		if lp.z <= ARCH_CENTER.y + 0.04 and lp.y > -0.02 and lp.y < glass_clearance + 0.02:
			var rel := Vector2(lp.x, lp.z) - ARCH_CENTER
			var r := rel.length()
			var r_track := ARCH_RADIUS_OUTER - 0.056
			if r >= r_track - 0.05 and r <= ARCH_RADIUS_OUTER + 0.02:
				var n_out := rel / r
				var t_ccw := Vector2(n_out.y, -n_out.x)
				var vl := inv_basis * coin.linear_velocity
				var v2 := Vector2(vl.x, vl.z)
				var v_t := v2.dot(t_ccw)
				var g_in := -8.95 * n_out.y
				if v_t > 0.35 and (v_t * v_t / r_track >= g_in - 0.4 or n_out.x > 0.65):
					var snapped_2d := ARCH_CENTER + n_out * r_track
					coin.global_position = to_global(Vector3(snapped_2d.x, lp.y, snapped_2d.y))
					var speed := maxf(v_t, v2.length() * (1.0 - 0.24 * delta))
					var fixed_v2 := t_ccw * speed
					coin.linear_velocity = global_transform.basis * Vector3(fixed_v2.x, 0.0, fixed_v2.y)

		# One-way shooter-lane gate: deflect downward coins near the top of the
		# launch lane leftward into the right pin field so they can never fall back in.
		if lp.x > gate_min_x and lp.z >= ARCH_CENTER.y - 0.16 and lp.z <= ARCH_CENTER.y + 0.02 and lp.y > -0.02 and lp.y < glass_clearance + 0.02:
			var gvl := inv_basis * coin.linear_velocity
			if gvl.z > 0.0:
				gvl.x = minf(gvl.x, -0.75)
				gvl.z = minf(gvl.z, 0.25)
				coin.linear_velocity = global_transform.basis * Vector3(gvl.x, 0.0, gvl.z)

		# Gentle velocity damper inside the exit drop chute.
		if p.y > 0.12 and p.y < 0.34 and p.z > -0.48 and p.z < -0.18:
			var v := coin.linear_velocity
			v.z = clampf(v.z, -0.08, 0.08)
			v.y = maxf(v.y, -0.65)
			v.x = clampf(v.x, -0.35, 0.35)
			if v.length() > 0.72:
				v = v.normalized() * 0.72
			coin.linear_velocity = v
			coin.angular_velocity *= 0.85

		# Safety net: nudge an individual coin ONLY if stalled on the pin board > 1.5s.
		var id := coin.get_instance_id()
		if p.y > 0.38 and coin.linear_velocity.length() < STALL_SPEED:
			var acc := float(_stall_timers.get(id, 0.0)) + delta
			if acc >= STALL_TIMEOUT:
				_stall_timers.erase(id)
				coin.sleeping = false
				coin.apply_central_impulse(Vector3(randf_range(-0.008, 0.008), 0.0, 0.008))
			else:
				_stall_timers[id] = acc
		elif _stall_timers.has(id):
			_stall_timers.erase(id)


func _prune_cooldowns() -> void:
	for dict in [_bell_cooldowns, _gate_cooldowns, _drained_ids, _gilded_ids]:
		var stale: Array = []
		for id in dict:
			if _time - float(dict[id]) > 2.0:
				stale.append(id)
		for id in stale:
			dict.erase(id)


func _add_rail(body: PhysicsBody3D, center: Vector3, size: Vector3, material: StandardMaterial3D) -> void:
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	shape.position = center
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	var box_mesh := BoxMesh.new()
	box_mesh.size = size
	mesh.mesh = box_mesh
	mesh.material_override = material
	mesh.position = center
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(mesh)


func _add_visual_box(parent: Node3D, center: Vector3, size: Vector3, material: StandardMaterial3D) -> void:
	var mesh := MeshInstance3D.new()
	var box_mesh := BoxMesh.new()
	box_mesh.size = size
	mesh.mesh = box_mesh
	mesh.material_override = material
	mesh.position = center
	parent.add_child(mesh)


func _add_rail_between(body: PhysicsBody3D, a: Vector3, b: Vector3, thickness: float, height: float,
		material: StandardMaterial3D) -> void:
	var dir := b - a
	dir.y = 0.0
	var length := dir.length()
	if length < 0.001:
		return
	var z_axis := dir / length
	var x_axis := Vector3.UP.cross(z_axis).normalized()
	var y_axis := z_axis.cross(x_axis).normalized()
	var basis := Basis(x_axis, y_axis, z_axis)
	var center := (a + b) * 0.5
	var size := Vector3(thickness, height, length)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	shape.transform = Transform3D(basis, center)
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	var box_mesh := BoxMesh.new()
	box_mesh.size = size
	mesh.mesh = box_mesh
	mesh.material_override = material
	mesh.transform = Transform3D(basis, center)
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(mesh)
