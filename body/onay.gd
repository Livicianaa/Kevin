extends Control

signal decided(req_id: String, onay: bool)

const I18n := preload("res://i18n.gd")

const C_PAPER := Color("f4eee2")
const C_CARD := Color("faf6ee")
const C_LINE := Color("d9cdb6")
const C_INK := Color("262019")
const C_MUTED := Color("8a7d6b")
const C_RED := Color("b8261f")

const CARD_W := 340.0
const MIN_CARD_H := 152.0
const MAX_CARD_H := 256.0
const DOUBLE_ENTER_WINDOW := 0.6
const DEFAULT_DURATION := 20.0

const GRAIN_SHADER := """
shader_type canvas_item;
float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
void fragment() {
	vec2 px = FRAGCOORD.xy;
	float g = hash(floor(px)) * 0.6 + hash(floor(px * 0.5) + 7.0) * 0.4;
	COLOR = vec4(0.45, 0.38, 0.28, g * 0.11);
}
"""

var request_id := ""
var lang := "tr"
var duration := DEFAULT_DURATION
var remaining := DEFAULT_DURATION
var enter_window := 0.0
var resolved := false
var card_h := MIN_CARD_H
var last_sec := -1
var placed := false
var slide_y := 8.0

var card_root: Control
var card_bg: CardBg
var sec_lbl: Label
var hint_lbl: Label
var _fonts := {}


class CardBg:
	extends Control
	var progress := 1.0
	var armed := false

	func _draw() -> void:
		var sb := StyleBoxFlat.new()
		sb.bg_color = C_PAPER
		sb.border_color = C_RED if armed else C_LINE
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(6)
		sb.shadow_color = Color(0, 0, 0, 0.22)
		sb.shadow_size = 10
		sb.shadow_offset = Vector2(0, 3)
		sb.anti_aliasing = true
		draw_style_box(sb, Rect2(Vector2.ZERO, size))
		draw_rect(Rect2(1.0, 14.0, 3.0, maxf(10.0, size.y - 30.0)), C_RED)
		var bar_y := size.y - 5.0
		var bar_w := maxf(0.0, size.x - 10.0)
		draw_rect(Rect2(5.0, bar_y, bar_w, 3.0), Color(C_LINE, 0.85))
		draw_rect(Rect2(5.0, bar_y, bar_w * clampf(progress, 0.0, 1.0), 3.0), C_RED)


func _font(serif: bool, weight := 400, spacing := 0.0) -> Font:
	var key := "%s/%d/%d" % [serif, weight, roundi(spacing)]
	if _fonts.has(key):
		return _fonts[key]
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["Noto Serif", "DejaVu Serif", "Liberation Serif"] if serif else ["Noto Sans", "DejaVu Sans", "Liberation Sans"])
	f.font_weight = weight
	var out: Font = f
	if roundi(spacing) != 0:
		var v := FontVariation.new()
		v.base_font = f
		v.spacing_glyph = roundi(spacing)
		out = v
	_fonts[key] = out
	return out


func _tx(key: String) -> String:
	return I18n.get_text(key, lang)


func _label(t: String, font_size: int, color: Color, serif := false, weight := 400, spacing := 0.0, wrap := false, max_w := 0.0) -> Label:
	var l := Label.new()
	l.text = t
	var sp := 0.0 if lang in ["ar", "hi", "ur"] else spacing
	l.add_theme_font_override("font", _font(serif, weight, sp))
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if max_w > 0.0:
			l.custom_minimum_size.x = max_w
	return l


func build(msg: Dictionary, lang_code: String) -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	lang = lang_code
	request_id = str(msg.get("id", ""))
	duration = maxf(1.0, float(msg.get("sure", DEFAULT_DURATION)))
	remaining = duration
	enter_window = 0.0
	resolved = false
	placed = false
	slide_y = 8.0

	var baslik := str(msg.get("baslik", "")).strip_edges()
	if baslik == "":
		baslik = _tx("onay_default_title")
	var detay := str(msg.get("detay", "")).strip_edges()

	var inner_w := CARD_W - 40.0
	var title_font := _font(true, 600)
	var detail_font := _font(false, 400)
	var title_h := title_font.get_multiline_string_size(baslik, HORIZONTAL_ALIGNMENT_LEFT, inner_w, 16).y
	var detail_h := (detail_font.get_multiline_string_size(detay, HORIZONTAL_ALIGNMENT_LEFT, inner_w, 12).y + 6.0) if detay != "" else 0.0
	card_h = clampf(ceilf(14.0 + 18.0 + 10.0 + title_h + detail_h + 10.0 + 1.0 + 10.0 + 22.0 + 22.0), MIN_CARD_H, MAX_CARD_H)

	card_root = Control.new()
	card_root.size = Vector2(CARD_W, card_h)
	card_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(card_root)

	card_bg = CardBg.new()
	card_bg.size = Vector2(CARD_W, card_h)
	card_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card_root.add_child(card_bg)

	var grain := ColorRect.new()
	grain.position = Vector2(4.0, 4.0)
	grain.size = Vector2(CARD_W - 8.0, card_h - 10.0)
	grain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = GRAIN_SHADER
	grain.material = mat
	card_root.add_child(grain)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 22)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 18)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card_root.add_child(margin)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(box)

	var top := HBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(top)

	var cap := _label(_tx("onay_caption"), 11, C_RED, false, 600, 2.6)
	cap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(cap)

	sec_lbl = _label("", 11, C_MUTED, false, 500)
	sec_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	top.add_child(sec_lbl)
	_update_sec_label()

	var title_lbl := _label(baslik, 16, C_INK, true, 600, 0.0, true, inner_w)
	box.add_child(title_lbl)

	if detay != "":
		var detail_lbl := _label(detay, 12, C_MUTED, false, 400, 0.0, true, inner_w)
		box.add_child(detail_lbl)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(spacer)

	var rule := ColorRect.new()
	rule.color = Color(C_LINE, 0.9)
	rule.custom_minimum_size.y = 1
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(rule)

	hint_lbl = _label(_tx("onay_hint"), 12, C_MUTED, false, 500, 0.0, true, inner_w)
	box.add_child(hint_lbl)


func card_size() -> Vector2:
	return Vector2(CARD_W, card_h)


func place(pos: Vector2) -> void:
	if card_root == null:
		return
	if not placed:
		placed = true
		card_root.position = pos + Vector2(0, slide_y)
		card_root.modulate.a = 0.0
		var tw := create_tween().set_parallel(true)
		tw.tween_property(self, "slide_y", 0.0, 0.16).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tw.tween_property(card_root, "modulate:a", 1.0, 0.16)
	else:
		card_root.position = pos + Vector2(0, slide_y)


func handle_input(event: InputEvent) -> bool:
	if resolved or not (event is InputEventKey):
		return false
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return false
	if key.keycode == KEY_ESCAPE:
		_finish(false)
		return true
	if key.keycode == KEY_ENTER or key.keycode == KEY_KP_ENTER:
		if enter_window > 0.0:
			_finish(true)
		else:
			enter_window = DOUBLE_ENTER_WINDOW
			_refresh_hint()
		return true
	return false


func _refresh_hint() -> void:
	var armed := enter_window > 0.0
	if card_bg:
		card_bg.armed = armed
		card_bg.queue_redraw()
	if hint_lbl:
		hint_lbl.text = _tx("onay_enter_again") if armed else _tx("onay_hint")
		hint_lbl.add_theme_font_override("font", _font(false, 600 if armed else 500))
		hint_lbl.add_theme_color_override("font_color", C_RED if armed else C_MUTED)


func _update_sec_label() -> void:
	var s := maxi(0, ceili(remaining))
	if s != last_sec:
		last_sec = s
		if sec_lbl:
			sec_lbl.text = "%d %s" % [s, _tx("sec")]


func _finish(approved: bool) -> void:
	if resolved:
		return
	resolved = true
	decided.emit(request_id, approved)


func _process(delta: float) -> void:
	if resolved:
		return
	if enter_window > 0.0:
		enter_window = maxf(0.0, enter_window - delta)
		if enter_window <= 0.0:
			_refresh_hint()
	remaining = maxf(0.0, remaining - delta)
	_update_sec_label()
	if card_bg:
		card_bg.progress = clampf(remaining / duration, 0.0, 1.0)
		card_bg.queue_redraw()
	if remaining <= 0.0:
		_finish(false)
