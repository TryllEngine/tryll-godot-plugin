# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends Control
## Horizontal bar that splits a turn's time across the nodes it ran (Dialog Lab cells, Turn Inspector).
##
## Port of Unity's [code]TryllEditorTheme.TimingBar[/code]. Each route node with [code]ms > 0[/code] gets a
## segment as wide as its share of the total, in the colour of its node type
## ([code]TryllTheme.node_color[/code]); the track is ChipBg with radius 2. A route with no time draws one flat
## Line2 bar. Route nodes are dictionaries [code]{name, type, exit, ms}[/code] (or objects with those properties).

const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

var _route: Array = []
var _height: float = 6.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_height()


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(queue_redraw)


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(queue_redraw)


## Sets the route and the bar height (unscaled pixels). Returns the bar.
func setup(route: Array, height: float = 6.0) -> Control:
	_route = route
	_height = height
	_apply_height()
	tooltip_text = _tooltip()
	queue_redraw()
	return self


## The segments as drawn for a bar [param width] pixels wide: [code][{type, ms, x, width, color}][/code].
## Empty for a route with no time.
func segments(width: float) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var total := total_ms(_route)
	if total <= 0:
		return result
	var x := 0.0
	for node: Variant in _route:
		var ms := _ms_of(node)
		if ms <= 0:
			continue
		var w := width * float(ms) / float(total)
		var type := _field(node, "type")
		result.append({"type": type, "ms": ms, "x": x, "width": w, "color": TryllTheme.node_color(type)})
		x += w
	return result


## Sum of the positive [code]ms[/code] values of [param route].
static func total_ms(route: Array) -> int:
	var total := 0
	for node: Variant in route:
		var ms := _ms_of(node)
		if ms > 0:
			total += ms
	return total


func _draw() -> void:
	var rect := Rect2(Vector2.ZERO, size)
	var radius := TryllTheme.pxi(TryllTheme.RADIUS_BAR)
	var track := StyleBoxFlat.new()
	track.bg_color = TryllTheme.chip_bg()
	track.set_corner_radius_all(radius)
	draw_style_box(track, rect)
	var parts := segments(size.x)
	if parts.is_empty():
		var flat := StyleBoxFlat.new()
		flat.bg_color = TryllTheme.line2()
		flat.set_corner_radius_all(radius)
		draw_style_box(flat, rect)
		return
	for part: Dictionary in parts:
		draw_rect(Rect2(float(part["x"]), 0.0, float(part["width"]), size.y), part["color"])


func _apply_height() -> void:
	custom_minimum_size = Vector2(0.0, TryllTheme.px(_height))


func _tooltip() -> String:
	var lines := PackedStringArray()
	for node: Variant in _route:
		var ms := _ms_of(node)
		if ms > 0:
			lines.append("%s · %d ms" % [_field(node, "name"), ms])
	return "\n".join(lines)


static func _ms_of(node: Variant) -> int:
	var value: Variant = null
	if node is Dictionary:
		value = (node as Dictionary).get("ms", 0)
	elif node is Object and is_instance_valid(node) and &"ms" in node:
		value = (node as Object).get(&"ms")
	return int(value) if value is int or value is float else 0


static func _field(node: Variant, key: String) -> String:
	if node is Dictionary:
		return str((node as Dictionary).get(key, ""))
	if node is Object and is_instance_valid(node) and StringName(key) in node:
		return str((node as Object).get(StringName(key)))
	return ""
