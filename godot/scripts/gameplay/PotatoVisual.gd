extends Node2D
class_name PotatoVisual

# Procedurally drawn potato — no image assets. Every variety has its own
# silhouette, flesh and skin texture (the "look" block in potatoes.json), so
# you can tell which cut is coming while it is still falling. Animations:
# drop-in with a landing squash, slicing into real slabs with the flesh
# showing, a peel that follows the gauge, rolling off the board on a miss and
# the drop into the bin.

enum State { IDLE, SPLIT, BINNED, ROLLED, GONE }

const ANIM_LEN = 0.9
const SPAWN_LEN = 0.55  # drop-in plus landing squash
const GROUND_Y = 97.0   # where the ground shadow sits below the node

var body_color: Color = Color(0.72, 0.45, 0.2)
var flesh_color: Color = Color(0.97, 0.91, 0.7)
var is_golden: bool = false
var is_rotten: bool = false
var skin: String = "smooth"   # smooth | netted | blotched | knobbly | rotten
var body_w: float = 105.0     # horizontal radius
var body_h: float = 75.0      # vertical radius
var peel: float = 0.0         # 0..1, how much skin is off (Peel drives this)
var state: State = State.GONE
var anim_t: float = 0.0
var bob_t: float = 0.0
var spawn_t: float = 99.0
# when true the idle bob hops on every beat of the music
var beat_sync: bool = false

var _pts := PackedVector2Array()   # outline of the whole potato
var _marks: Array = []             # skin texture: {p, r, a}
var _pieces := 2

func setup(potato: Dictionary):
	var look: Dictionary = potato.get("look", {})
	body_color = Color(potato.get("color", "#b87333"))
	flesh_color = Color(look.get("flesh", "#f8e8b2"))
	skin = look.get("skin", "smooth")
	body_w = float(look.get("w", 105))
	body_h = float(look.get("h", 75))
	is_golden = potato.get("rare", false)
	is_rotten = potato.get("rotten", false)
	state = State.IDLE
	anim_t = 0.0
	spawn_t = 0.0
	peel = 0.0
	# no two potatoes of a variety are quite the same shape
	var bumps := [0.05, 0.035, 0.012]
	if skin == "knobbly":
		bumps = [0.03, 0.05, 0.045]
	elif skin == "rotten":
		bumps = [0.07, 0.06, 0.035]
	_pts = blob(body_w, body_h, bumps, [randf() * TAU, randf() * TAU, randf() * TAU])
	_marks.clear()
	for i in {"netted": 26, "knobbly": 11, "rotten": 9}.get(skin, 7):
		var a := randf() * TAU
		var r := sqrt(randf()) * 0.78
		_marks.append({"p": Vector2(cos(a) * r * body_w, sin(a) * r * body_h), "r": randf_range(0.6, 1.2), "a": randf() * TAU})
	queue_redraw()

func split(pieces: int = 2):
	_pieces = maxi(2, pieces)
	state = State.SPLIT
	anim_t = 0.0

func bin():
	state = State.BINNED
	anim_t = 0.0

func roll_off():
	state = State.ROLLED
	anim_t = 0.0

func _process(delta):
	bob_t += delta
	spawn_t += delta
	if state != State.IDLE and state != State.GONE:
		anim_t += delta
		if anim_t > ANIM_LEN:
			state = State.GONE
	queue_redraw()

# ────────────────────────────────────────────────────────
#  Shared shapes (the boss is built from these too)
# ────────────────────────────────────────────────────────

# A lumpy ellipse: `amps` are the sizes of its 2-, 3- and 5-lobed bumps.
static func blob(w: float, h: float, amps: Array, phases: Array) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in 48:
		var a := TAU * i / 48.0
		var r := 1.0
		for k in 3:
			r += float(amps[k]) * sin(a * [2.0, 3.0, 5.0][k] + float(phases[k]))
		pts.append(Vector2(cos(a) * w, sin(a) * h) * r)
	return pts

# Fill a blob with soft shading (lit from the top left) and an outline.
static func paint_blob(ci: CanvasItem, pts: PackedVector2Array, col: Color, line: float = 3.0):
	ci.draw_colored_polygon(pts, col.darkened(0.16))
	var h := 0.0
	for p in pts:
		h = maxf(h, p.y)
	for k in 3:
		var f: float = [0.9, 0.7, 0.44][k]
		var lit := PackedVector2Array()
		for p in pts:
			lit.append(p * f + Vector2(-h * 0.1, -h * 0.14) * (1.0 - f) * 2.2)
		ci.draw_colored_polygon(lit, col.lightened(0.07 * k))
	var edge := pts.duplicate()
	edge.append(pts[0])
	ci.draw_polyline(edge, col.darkened(0.55), line, true)

# ────────────────────────────────────────────────────────
#  Drawing
# ────────────────────────────────────────────────────────

func _draw():
	if state == State.GONE or _pts.is_empty():
		return
	match state:
		State.IDLE:
			_draw_idle()
		State.SPLIT:
			_draw_pieces()
		State.BINNED:
			var k := anim_t / 0.6
			if k < 1.0:
				_draw_whole(Vector2(k * 330.0, -260.0 * k + 520.0 * k * k), k * 5.0, Vector2.ONE * (1.0 - k * 0.65))
		State.ROLLED:
			var x := anim_t * 260.0 + anim_t * anim_t * 520.0
			var fall := maxf(0.0, x - 260.0) / 260.0
			_draw_shadow(x, 1.0 - clampf(fall, 0.0, 1.0))
			_draw_whole(Vector2(x, GROUND_Y - 22.0 - body_h + fall * fall * 260.0), x / body_w * 0.9, Vector2.ONE)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

func _draw_shadow(x: float, strength: float):
	draw_set_transform(Vector2(x, GROUND_Y - 14.0), 0.0, Vector2(1.0, 0.2))
	draw_circle(Vector2.ZERO, body_w * (0.6 + 0.35 * strength), Color(0, 0, 0, 0.26 * strength))

func _draw_idle():
	# drop in from above, squash on landing, then settle into the bob
	var rest := GROUND_Y - 18.0 - body_h   # small potatoes sit on the board, not above it
	var hop := absf(sin(bob_t * 2.2)) * 5.0
	var sc := Vector2.ONE
	var beat := AudioManager.music_beat() if beat_sync else -1.0
	if beat >= 0.0:
		hop = absf(sin(beat * PI)) * 7.0
		var thump := exp(-fposmod(beat, 1.0) * 9.0)
		sc = Vector2(1.0 + 0.05 * thump, 1.0 - 0.05 * thump)
	if spawn_t < 0.3:
		var f := spawn_t / 0.3
		hop = 320.0 * (1.0 - f * f)
		sc = Vector2(0.92, 1.12)  # stretched while falling
	elif spawn_t < SPAWN_LEN:
		var k := (spawn_t - 0.3) / (SPAWN_LEN - 0.3)
		var squash := (1.0 - k) * sin(k * PI)
		hop = 0.0
		sc = Vector2(1.0 + 0.28 * squash, 1.0 - 0.24 * squash)
	_draw_shadow(0.0, clampf(1.0 - hop / 320.0, 0.2, 1.0))

	if is_golden:
		draw_set_transform(Vector2(0, rest - hop), 0.0, Vector2.ONE)
		for i in 10:   # turning rays instead of a flat halo
			var a := bob_t * 0.5 + TAU * i / 10.0
			var reach := body_w * (1.7 + 0.12 * sin(bob_t * 4.0 + i))
			draw_colored_polygon(PackedVector2Array([Vector2.ZERO, Vector2.from_angle(a - 0.13) * reach,
				Vector2.from_angle(a + 0.13) * reach]), Color(1.0, 0.88, 0.35, 0.24))
	_draw_whole(Vector2(0, rest - hop), 0.0, sc)
	if is_golden:
		for i in 4:
			var tw := fposmod(bob_t * 0.8 + i * 0.27, 1.0)
			_star(Vector2.from_angle(i * 1.9 + 0.6) * Vector2(body_w, body_h) * 0.85, 13.0 * sin(tw * PI))
	if is_rotten:
		draw_set_transform(Vector2(0, rest - hop), 0.0, Vector2.ONE)
		for i in 3:   # stink
			var line := PackedVector2Array()
			for k in 9:
				line.append(Vector2(-34.0 + i * 34.0 + sin(k * 0.9 + bob_t * 5.0 + i) * 6.0, -body_h - 8.0 - k * 5.0))
			draw_polyline(line, Color(0.45, 0.66, 0.2, 0.75), 3.0, true)
		for i in 2:   # flies
			var fa := bob_t * (3.1 + i) + i * 2.4
			var fp := Vector2(cos(fa) * body_w * 1.1, sin(fa * 1.7) * 30.0 - body_h * 0.7)
			draw_circle(fp + Vector2(-3, -3), 3.0, Color(1, 1, 1, 0.55))
			draw_circle(fp + Vector2(3, -3), 3.0, Color(1, 1, 1, 0.55))
			draw_circle(fp, 3.2, Color(0.1, 0.1, 0.08))

func _star(p: Vector2, r: float):
	if r > 1.0:
		draw_colored_polygon(PackedVector2Array([p + Vector2(0, -r), p + Vector2(r * 0.2, -r * 0.2), p + Vector2(r, 0),
			p + Vector2(r * 0.2, r * 0.2), p + Vector2(0, r), p + Vector2(-r * 0.2, r * 0.2), p + Vector2(-r, 0),
			p + Vector2(-r * 0.2, -r * 0.2)]), Color(1, 1, 0.92, 0.95))

func _draw_whole(offset: Vector2, rot: float, sc: Vector2):
	draw_set_transform(offset, rot, sc)
	paint_blob(self, _pts, body_color)
	_draw_skin()
	if peel > 0.0:
		_draw_peeled()
	# specular glint
	var g := Vector2(-body_w * 0.42, -body_h * 0.5)
	draw_line(g, g + Vector2(body_w * 0.2, -body_h * 0.1), Color(1, 1, 1, 0.35), body_h * 0.11, true)

func _draw_skin():
	var dark := body_color.darkened(0.38)
	match skin:
		"netted":     # russet: fine corky netting
			for m in _marks:
				draw_arc(m.p, 6.0 * m.r, m.a, m.a + 2.2, 6, Color(dark.r, dark.g, dark.b, 0.55), 1.6, true)
		"blotched":   # King Edward: pink cheeks around the eyes
			for e in [Vector2(-0.55, -0.1), Vector2(0.5, 0.28), Vector2(0.28, -0.5)]:
				_ellipse(Vector2(e.x * body_w, e.y * body_h), body_w * 0.24, body_h * 0.24, Color(0.86, 0.36, 0.42, 0.42))
			_draw_eyes(dark)
		"rotten":     # fuzzy mould over bruises
			for i in _marks.size():
				var m: Dictionary = _marks[i]
				if i < 5:
					_ellipse(m.p, 15.0 * m.r, 11.0 * m.r, Color(0.12, 0.13, 0.07, 0.45))
				else:
					for k in 6:
						draw_circle(m.p + Vector2.from_angle(k * TAU / 6.0) * 7.0, 5.0 * m.r, Color(0.66, 0.78, 0.55, 0.5))
			for e in [-0.3, 0.3]:   # crossed-out eyes: do not eat
				var c := Vector2(e * body_w, -body_h * 0.1)
				for d in [Vector2(8, 8), Vector2(8, -8)]:
					draw_line(c - d, c + d, Color(0.85, 0.95, 0.6), 4.0, true)
		_:
			_draw_eyes(dark)

# potato eyes: a dimple with a lit lower lip
func _draw_eyes(dark: Color):
	for m in _marks:
		draw_arc(m.p, 5.0 * m.r, PI * 1.1, PI * 1.9, 7, dark, 2.4, true)
		draw_arc(m.p + Vector2(0, 2), 5.0 * m.r, PI * 0.2, PI * 0.8, 7, Color(1, 1, 1, 0.2), 1.8, true)

# the skin comes off from the top down, following the gauge
func _draw_peeled():
	var y := lerpf(-body_h * 1.15, body_h * 1.15, clampf(peel, 0.0, 1.0))
	var box := PackedVector2Array([Vector2(-300, -300), Vector2(300, -300), Vector2(300, y), Vector2(-300, y)])
	for poly in Geometry2D.intersect_polygons(_pts, box):
		draw_colored_polygon(poly, flesh_color)
		var edge: PackedVector2Array = poly
		edge.append(poly[0])
		draw_polyline(edge, flesh_color.darkened(0.3), 2.5, true)
	# the ribbon curling away from the blade
	var half := body_w * sqrt(maxf(0.0, 1.0 - pow(y / (body_h * 1.05), 2.0)))
	if half > 8.0:
		draw_arc(Vector2(half + 6.0, y + 13.0), 13.0, -PI * 0.7, PI * (0.5 + 0.2 * sin(bob_t * 8.0)), 14, body_color, 7.0, true)

func _ellipse(c: Vector2, rx: float, ry: float, col: Color):
	var p := PackedVector2Array()
	for i in 20:
		p.append(c + Vector2(cos(TAU * i / 20.0) * rx, sin(TAU * i / 20.0) * ry))
	draw_colored_polygon(p, col)

# Cut into slabs: each one is the real outline between two knife lines, with
# the cut face turning toward you as it tips over.
func _draw_pieces():
	var fade := clampf((ANIM_LEN - anim_t) / 0.3, 0.0, 1.0)
	var pop := 1.0 - pow(1.0 - minf(1.0, anim_t / 0.18), 3.0)
	var rest := GROUND_Y - 18.0 - body_h
	var w := body_w * 1.15
	_draw_shadow(0.0, fade * 0.8)
	for i in _pieces:
		var side := (i + 0.5) / _pieces * 2.0 - 1.0   # -1 .. 1, left to right
		var x0 := lerpf(-w, w, float(i) / _pieces)
		var x1 := lerpf(-w, w, float(i + 1) / _pieces)
		var mid := (x0 + x1) * 0.5
		var spread := side * (34.0 * pop + anim_t * 170.0)
		var y := rest - 90.0 * anim_t * absf(side) + 330.0 * anim_t * anim_t
		draw_set_transform(Vector2(mid + spread, y), side * anim_t * 1.1, Vector2.ONE)
		var slab := PackedVector2Array([Vector2(x0, -300), Vector2(x1, -300), Vector2(x1, 300), Vector2(x0, 300)])
		var shift := Transform2D(0.0, Vector2(-mid, 0))
		var col := Color(body_color, fade).lerp(Color(flesh_color, fade), clampf(peel, 0.0, 1.0))
		for poly in Geometry2D.intersect_polygons(_pts, slab):
			draw_colored_polygon(shift * poly, col.darkened(0.08))
		# the cut face, on the side facing the middle
		var cut_x := x1 if side < 0.0 else x0
		var fh := body_h * sqrt(maxf(0.05, 1.0 - pow(cut_x / w, 2.0)))
		var fw := 8.0 + 26.0 * pop
		_ellipse(Vector2(cut_x - mid, 0), fw + 3.0, fh + 2.0, Color(body_color.darkened(0.45), fade))
		_ellipse(Vector2(cut_x - mid, 0), fw, fh - 1.0, Color(flesh_color, fade))
		_ellipse(Vector2(cut_x - mid, 0), fw * 0.62, fh * 0.7, Color(flesh_color.lightened(0.35), fade * 0.7))
