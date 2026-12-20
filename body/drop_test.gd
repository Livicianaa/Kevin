extends RefCounted

const CASES := [
	{"name": "drop_vy_-60_scr0", "vel": Vector3(0.0, -60.0, 0.0), "tilt": 0.0, "scr": 0, "hard_fall": false},
	{"name": "drop_vy_-150_scr0", "vel": Vector3(0.0, -150.0, 0.0), "tilt": 0.0, "scr": 0, "hard_fall": false},
	{"name": "drop_vy_-150_tilted_scr0", "vel": Vector3(8.0, -150.0, 0.0), "tilt": 0.3, "scr": 0, "hard_fall": false},
	{"name": "drop_vy_-60_hardfall_scr0", "vel": Vector3(0.0, -60.0, 0.0), "tilt": 0.0, "scr": 0, "hard_fall": true},
	{"name": "drop_vy_-150_tilted_scr1", "vel": Vector3(0.0, -150.0, 0.0), "tilt": 0.3, "scr": 1, "hard_fall": false},
]

const PHYSICS_WAIT := 3.0
const STAND_WAIT := 6.0
const STAND_SETTLE := 0.3
const TOL := 0.05

var case_idx := -1
var phase := 0
var timer := 0.0
var stand_timer := 0.0
var min_pos_y := INF
var min_bot_y := INF
var failed := false
var case_failed_3s := false
var case_report_3s := ""
var vel_applied := false


func step(main: Node3D, delta: float) -> void:
	if case_idx < 0:
		main.character.emote_factor = 0.0
		main.character.walk_factor = 0.0
		_start_next(main)
		return
	var ch: Node3D = main.character
	var c: Dictionary = CASES[case_idx]
	if not vel_applied:
		vel_applied = true
		for rb in ch.bodies.values():
			rb.linear_velocity = c.vel
			rb.angular_velocity = Vector3.ZERO
	var gy: float = ch.ground_y
	for part_name in ch.bodies:
		var rb: RigidBody3D = ch.bodies[part_name]
		min_pos_y = minf(min_pos_y, rb.global_position.y)
		min_bot_y = minf(min_bot_y, ch._part_bottom(part_name))

	timer += delta
	if phase == 0:
		if timer >= PHYSICS_WAIT:
			var bad_parts := _bad_parts(ch, gy)
			case_failed_3s = not bad_parts.is_empty()
			case_report_3s = "t=3s mode=%d gy=%.2f min_pos=%.2f min_bot=%.2f bad=%s" % [
				ch.mode, gy, min_pos_y, min_bot_y, str(bad_parts)
			]
			phase = 1
			timer = 0.0
			stand_timer = 0.0
	elif phase == 1:
		if int(ch.mode) == 0:
			stand_timer += delta
			if stand_timer >= STAND_SETTLE:
				_finish_case(main, false)
		elif timer >= STAND_WAIT:
			_finish_case(main, true)


func _bad_parts(ch: Node3D, gy: float) -> Array:
	var bad := []
	for part_name in ch.bodies:
		var rb: RigidBody3D = ch.bodies[part_name]
		var py: float = rb.global_position.y
		var by: float = ch._part_bottom(part_name)
		if py < gy - TOL or by < gy - TOL:
			bad.append("%s(pos=%.2f,bot=%.2f)" % [part_name, py, by])
	return bad


func _start_next(main: Node3D) -> void:
	case_idx += 1
	if case_idx >= CASES.size():
		print("[drop-test] SONUC: %s" % ("FAIL" if failed else "PASS"))
		main.get_tree().quit(1 if failed else 0)
		return

	var c: Dictionary = CASES[case_idx]
	var ch: Node3D = main.character
	var si: int = mini(int(c.scr), main.screens.size() - 1)
	var scr: Rect2i = main.screens[si]
	var floor_y: float = (main.desk_rect.end.y - scr.end.y) / main.PX_PER_UNIT
	var ceil_y: float = (main.desk_rect.end.y - scr.position.y) / main.PX_PER_UNIT
	var start_x: float = scr.get_center().x / main.PX_PER_UNIT
	var start_y: float = maxf(floor_y + 4.0, ceil_y - 1.5)

	ch.ground_y = floor_y
	ch.root_x = start_x
	ch.hard_fall = c.hard_fall
	ch.start_ragdoll()
	var xf := Transform3D(Basis(Vector3.RIGHT, c.tilt), Vector3(start_x, start_y, 0.0))
	ch._apply_pose(ch._animated_pose(0.0), xf)
	for rb in ch.bodies.values():
		rb.linear_velocity = c.vel
		rb.angular_velocity = Vector3.ZERO
	vel_applied = false
	phase = 0
	timer = 0.0
	stand_timer = 0.0
	min_pos_y = INF
	min_bot_y = INF
	case_failed_3s = false
	case_report_3s = ""


func _finish_case(main: Node3D, timed_out: bool) -> void:
	var c: Dictionary = CASES[case_idx]
	var ch: Node3D = main.character
	var gy: float = ch.ground_y
	var bad_stand := _bad_parts(ch, gy)
	var body_y: float = ch.bodies["body"].global_position.y
	var unfrozen := []
	for part_name in ch.bodies:
		if not ch.bodies[part_name].freeze:
			unfrozen.append(part_name)
	var ok: bool = (not case_failed_3s) and (not timed_out) and int(ch.mode) == 0 and bad_stand.is_empty() and body_y >= gy + 0.8 and unfrozen.is_empty()
	if not ok:
		failed = true
	print("[drop-test] %s: %s | %s | stand(timeout=%s mode=%d body_y=%.2f gy=%.2f bad=%s unfrozen=%s)" % [
		c.name, "PASS" if ok else "FAIL", case_report_3s, str(timed_out), ch.mode, body_y, gy, str(bad_stand), str(unfrozen)
	])
	_start_next(main)
