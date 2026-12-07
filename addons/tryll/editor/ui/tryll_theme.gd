# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Colour roles, sizes and small control builders of the Tryll editor tools (spec 05 section 0.4).
##
## Port of Unity's [code]TryllEditorTheme.cs[/code]. All static: [code]const TryllTheme := preload(...)[/code],
## then [code]TryllTheme.ok()[/code], [code]TryllTheme.chip("text", TryllTheme.warn())[/code].
## [br][br]
## [b]Semantic[/b] colours (ok, warn, error, accent, loaded, diff, user bubble) are fixed sRGB, the same in light
## and dark editor themes; this file is the only place their RGB is written. [b]Host[/b] colours (bg, panel,
## panel2, line, line2, txt, dim, faint, code_bg) come from the editor theme, with Unity's formula fallbacks
## when the editor gives nothing (unit tests, [code]--script[/code]). [b]Derived[/b] roles mix the two.
## [br][br]
## [method refresh_host_colors] re-reads the editor theme ([code]editor/core/feature.gd[/code] calls it on theme
## and editor-settings changes) and emits [signal _Events.host_colors_changed] on [method events] only when a
## resolved colour actually changed. Docks connect in [code]_enter_tree[/code], disconnect in
## [code]_exit_tree[/code], and only restyle in the handler (never restart a session or drop a selection).
## Status always carries a text or glyph cue as well as colour.
## [br][br]
## Sizes passed to the builders are unscaled pixels; they are multiplied by the editor scale here.

# ── Semantic (authored sRGB; this file only) ────────────────────────────────

const ACCENT := Color(0.306, 0.631, 1.000)
const OK := Color(0.306, 0.769, 0.478)
const WARN := Color(0.878, 0.663, 0.235)
const ERR := Color(0.878, 0.396, 0.369)
const LOADED := Color(0.690, 0.420, 1.000)
const DIFF_ADDED := Color(0.620, 0.906, 0.722)
const DIFF_REMOVED := Color(0.950, 0.650, 0.620)
const DIFF_SAME := Color(0.784, 0.800, 0.831)
## User chat bubble fill (a component role, not a host surface).
const USER_BUB := Color(0.220, 0.400, 0.620)

# ── Sizes (unscaled pixels) ─────────────────────────────────────────────────

const LINE_H := 17.0
const GAP := 8.0
const RADIUS_CHIP := 8.0
const RADIUS_BAND := 8.0
const RADIUS_CELL := 6.0
const RADIUS_CARD := 4.0
const RADIUS_HEADER := 3.0
const RADIUS_DOT := 3.0
const RADIUS_BAR := 2.0

## Fallback text colour of a dark host (Unity's constructor-safe default).
const FALLBACK_TXT_DARK := Color(0.82, 0.82, 0.82)
const FALLBACK_TXT_LIGHT := Color(0.15, 0.15, 0.15)
const FALLBACK_DIM_DARK := Color(0.65, 0.65, 0.65)
const FALLBACK_DIM_LIGHT := Color(0.35, 0.35, 0.35)

## Variant identity colours by position (blue, violet, magenta, orange, aqua); no green or amber, so a
## variant never reads as a verdict next to pass/fail tints. They repeat after five.
const VARIANT_CYCLE: Array[Color] = [
	Color(0.224, 0.529, 0.898),
	Color(0.565, 0.522, 0.914),
	Color(0.835, 0.318, 0.506),
	Color(0.851, 0.349, 0.149),
	Color(0.098, 0.620, 0.439),
]

## Colour of each workflow node type (contract node names), used by timing bars and the graph.
const NODE_COLORS: Dictionary = {
	"RetrieveNode": Color(0.306, 0.631, 1.000),
	"TransformNode": Color(0.420, 0.440, 0.475),
	"GenerateNode": Color(0.690, 0.420, 1.000),
	"CannedResponseNode": Color(0.306, 0.769, 0.478),
	"BranchNode": Color(0.700, 0.620, 0.180),
	"GenerateAndSpeakNode": Color(0.831, 0.451, 0.925),
	"ToolCallNode": Color(0.235, 0.706, 0.729),
	"RegexGuardrailNode": Color(0.906, 0.541, 0.318),
	"ClassifyIntentNode": Color(0.478, 0.549, 0.902),
	"ClassifyIntentLLMNode": Color(0.612, 0.510, 0.929),
	"ClassifyAttributesLLMNode": Color(0.545, 0.455, 0.835),
	"IntentToInstructionNode": Color(0.400, 0.635, 0.851),
	"InstructionNode": Color(0.541, 0.667, 0.549),
	"SpeakNode": Color(0.851, 0.400, 0.612),
	"PauseNode": Color(0.514, 0.514, 0.565),
}

const TIMING_BAR_SCRIPT := "res://addons/tryll/editor/ui/tryll_timing_bar.gd"

# ── Host colours (resolved; fallbacks until the editor theme is read) ───────

static var _dark: bool = true
static var _txt: Color = FALLBACK_TXT_DARK
static var _dim: Color = FALLBACK_DIM_DARK
static var _bg: Color = Color.BLACK.lerp(FALLBACK_TXT_DARK, 0.14)
static var _panel: Color = Color.BLACK.lerp(FALLBACK_TXT_DARK, 0.14).lerp(FALLBACK_TXT_DARK, 0.06)
static var _panel2: Color = Color.BLACK.lerp(FALLBACK_TXT_DARK, 0.14).lerp(FALLBACK_TXT_DARK, 0.12)
static var _line: Color = Color(FALLBACK_TXT_DARK, 0.22)
static var _line2: Color = Color(FALLBACK_TXT_DARK, 0.34)
static var _faint: Color = FALLBACK_TXT_DARK.lerp(Color.BLACK.lerp(FALLBACK_TXT_DARK, 0.14), 0.55)
static var _code_bg: Color = Color.BLACK.lerp(FALLBACK_TXT_DARK, 0.14).lerp(Color.BLACK, 0.18)
static var _resolved_from_editor: bool = false
static var _notified: Array = []
static var _events: _Events = null


## The object that carries [signal _Events.host_colors_changed] (one per editor run).
static func events() -> _Events:
	if _events == null:
		_events = _Events.new()
	return _events


## Connects [param callable] to the host-colour change signal (once).
static func connect_host_colors(callable: Callable) -> void:
	if not events().host_colors_changed.is_connected(callable):
		events().host_colors_changed.connect(callable)


## Disconnects [param callable] from the host-colour change signal.
static func disconnect_host_colors(callable: Callable) -> void:
	if events().host_colors_changed.is_connected(callable):
		events().host_colors_changed.disconnect(callable)


# ── Host roles ──────────────────────────────────────────────────────────────

## True for a dark editor theme (picks artwork with one variant per skin).
static func is_dark() -> bool:
	return _dark
static func bg() -> Color:
	return _bg
static func panel() -> Color:
	return _panel
static func panel2() -> Color:
	return _panel2
static func line() -> Color:
	return _line
static func line2() -> Color:
	return _line2
static func txt() -> Color:
	return _txt
static func dim() -> Color:
	return _dim
static func faint() -> Color:
	return _faint
static func code_bg() -> Color:
	return _code_bg


# ── Semantic roles (functions too, so callers never mix the two kinds) ──────

static func accent() -> Color:
	return ACCENT
static func ok() -> Color:
	return OK
static func warn() -> Color:
	return WARN
static func err() -> Color:
	return ERR
static func loaded() -> Color:
	return LOADED
static func diff_added() -> Color:
	return DIFF_ADDED
static func diff_removed() -> Color:
	return DIFF_REMOVED
static func diff_same() -> Color:
	return DIFF_SAME
static func user_bub() -> Color:
	return USER_BUB
## Microphone-active tint (the error colour).
static func mic_active() -> Color:
	return ERR


# ── Derived roles ───────────────────────────────────────────────────────────

## Assistant bubble fill, lifted off the window so the card reads as a surface.
static func asst_bub() -> Color:
	return _bg.lerp(_txt, 0.14 if _dark else 0.08)
static func sel_bub() -> Color:
	return asst_bub().lerp(ACCENT, 0.22 if _dark else 0.16)
static func ok_bg() -> Color:
	return wash(OK, 0.18)
static func warn_bg() -> Color:
	return wash(WARN, 0.18)
static func err_bg() -> Color:
	return wash(ERR, 0.18)
static func err_cell() -> Color:
	return wash(ERR, 0.22)
static func skip_cell() -> Color:
	return wash(_faint, 0.20)
static func ok_border() -> Color:
	return wash(OK, 0.45)
static func warn_border() -> Color:
	return wash(WARN, 0.45)
static func err_border() -> Color:
	return wash(ERR, 0.45)
static func chip_bg() -> Color:
	return Color(0.0, 0.0, 0.0, 0.22 if _dark else 0.08)
static func segment_on_bg() -> Color:
	return _panel2.lerp(ACCENT, 0.45 if _dark else 0.28)
static func segment_on_text() -> Color:
	return Color.WHITE.lerp(ACCENT, 0.12)
static func cell_body() -> Color:
	return _txt
static func band_text() -> Color:
	return Color.WHITE.lerp(USER_BUB, 0.12)
static func summary_user() -> Color:
	return Color.WHITE.lerp(USER_BUB, 0.22)
static func section_header() -> Color:
	return _panel
static func section_body() -> Color:
	return _bg
static func hairline() -> Color:
	return Color(0.0, 0.0, 0.0, 0.30 if _dark else 0.15)
static func panel_tint() -> Color:
	return Color(1.0, 1.0, 1.0, 0.03) if _dark else Color(0.0, 0.0, 0.0, 0.03)
static func header_bg() -> Color:
	return Color(1.0, 1.0, 1.0, 0.05) if _dark else Color(0.0, 0.0, 0.0, 0.05)
static func track_bg() -> Color:
	return Color(1.0, 1.0, 1.0, 0.10) if _dark else Color(0.0, 0.0, 0.0, 0.10)
static func sel_bg() -> Color:
	return _panel.lerp(ACCENT, 0.35 if _dark else 0.22)
## Call-to-action button fill (Welcome, Help & Community).
static func primary_bg() -> Color:
	return ACCENT
static func primary_hover_bg() -> Color:
	return ACCENT.lerp(Color.WHITE, 0.15)
static func primary_text() -> Color:
	return segment_on_text()
static func chip_hover_bg() -> Color:
	return _panel2.lerp(_txt, 0.10 if _dark else 0.06)


## [param fg] with alpha [param alpha] (Unity's [code]Wash[/code]).
static func wash(fg: Color, alpha: float) -> Color:
	return Color(fg.r, fg.g, fg.b, alpha)


## The colour of role [param role] by name ([code]&"warn"[/code], [code]&"dim"[/code], [code]&"ok_bg"[/code], ...): any
## role function of this file without arguments. Unknown names give [method dim]. Lets a widget keep a
## role instead of a colour, so it restyles itself when the host colours change.
static func color(role: StringName) -> Color:
	match role:
		&"bg": return _bg
		&"panel": return _panel
		&"panel2": return _panel2
		&"line": return _line
		&"line2": return _line2
		&"txt": return _txt
		&"dim": return _dim
		&"faint": return _faint
		&"code_bg": return _code_bg
		&"accent": return ACCENT
		&"ok": return OK
		&"warn": return WARN
		&"err", &"error": return ERR
		&"loaded": return LOADED
		&"diff_added": return DIFF_ADDED
		&"diff_removed": return DIFF_REMOVED
		&"diff_same": return DIFF_SAME
		&"user_bub": return USER_BUB
		&"mic_active": return ERR
		&"asst_bub": return asst_bub()
		&"sel_bub": return sel_bub()
		&"ok_bg": return ok_bg()
		&"warn_bg": return warn_bg()
		&"err_bg": return err_bg()
		&"err_cell": return err_cell()
		&"skip_cell": return skip_cell()
		&"ok_border": return ok_border()
		&"warn_border": return warn_border()
		&"err_border": return err_border()
		&"chip_bg": return chip_bg()
		&"segment_on_bg": return segment_on_bg()
		&"segment_on_text": return segment_on_text()
		&"cell_body": return cell_body()
		&"band_text": return band_text()
		&"summary_user": return summary_user()
		&"section_header": return section_header()
		&"section_body": return section_body()
		&"hairline": return hairline()
		&"panel_tint": return panel_tint()
		&"header_bg": return header_bg()
		&"track_bg": return track_bg()
		&"sel_bg": return sel_bg()
		&"primary_bg": return primary_bg()
		&"primary_hover_bg": return primary_hover_bg()
		&"primary_text": return primary_text()
		&"chip_hover_bg": return chip_hover_bg()
	return _dim


## Colour of workflow node type [param type] ([code]"GenerateNode"[/code]; the short form [code]"Generate"[/code]
## also works). Unknown types give [method line2].
static func node_color(type: String) -> Color:
	var key := type if type.ends_with("Node") else type + "Node"
	if NODE_COLORS.has(key):
		return NODE_COLORS[key]
	return _line2


## Identity colour of variant number [param index] (cycles after five).
static func variant_swatch(index: int) -> Color:
	return VARIANT_CYCLE[posmod(index, VARIANT_CYCLE.size())]


# ── Host colour resolution ──────────────────────────────────────────────────

## Re-reads the host colours from the editor theme and emits the change signal when they changed.
## Without an editor theme it keeps the colours it has (Unity's fallbacks until the first resolve).
static func refresh_host_colors() -> void:
	var editor_theme := _editor_theme()
	if editor_theme == null:
		if not _resolved_from_editor:
			_apply_fallback(_dark)
		return
	var txt_color := _theme_color(editor_theme, "font_color", "Editor",
		_theme_color(editor_theme, "font_color", "Label", FALLBACK_TXT_DARK))
	var has_bg := editor_theme.has_color("base_color", "Editor")
	var bg_color := _theme_color(editor_theme, "base_color", "Editor", Color.BLACK)
	var dark := bg_color.get_luminance() < 0.5 if has_bg else txt_color.get_luminance() > 0.5
	_dark = dark
	_txt = txt_color
	_apply_surfaces(dark, txt_color)
	if has_bg:
		_bg = bg_color
		_panel = _theme_color(editor_theme, "dark_color_2", "Editor", _bg.lerp(txt_color, 0.06))
		_panel2 = _theme_color(editor_theme, "dark_color_1", "Editor", _bg.lerp(txt_color, 0.12))
		_code_bg = _bg.lerp(Color.BLACK if dark else Color.WHITE, 0.18 if dark else 0.06)
		_faint = txt_color.lerp(_bg, 0.55)
	var dim_fallback := FALLBACK_DIM_DARK if dark else FALLBACK_DIM_LIGHT
	var dim_color := _theme_color(editor_theme, "font_readonly_color", "Editor",
		_theme_color(editor_theme, "font_disabled_color", "Editor", dim_fallback))
	# Disabled/readonly font colours are often translucent: composite them over the background.
	_dim = _bg.blend(dim_color) if dim_color.a < 1.0 else dim_color
	_resolved_from_editor = true
	_notify_if_changed()


## Test hook: paints a synthetic host palette (Unity's DebugApplyResolvedHostColorsForTests) and emits
## the change signal only when the values change.
static func debug_apply_host_colors(txt_color: Color, bg_color: Color, dark: bool) -> void:
	_dark = dark
	_txt = txt_color
	_dim = txt_color.lerp(bg_color, 0.35)
	_bg = bg_color
	_panel = bg_color.lerp(txt_color, 0.06)
	_panel2 = bg_color.lerp(txt_color, 0.12)
	_line = Color(txt_color, 0.22)
	_line2 = Color(txt_color, 0.34)
	_faint = txt_color.lerp(bg_color, 0.55)
	_code_bg = bg_color.lerp(Color.BLACK if dark else Color.WHITE, 0.18 if dark else 0.06)
	_resolved_from_editor = true
	_notify_if_changed()


## Test hook: forgets the resolved colours and resolves again (from the editor theme when there is one).
static func debug_reset_host_colors() -> void:
	_resolved_from_editor = false
	refresh_host_colors()


static func _apply_fallback(dark: bool) -> void:
	var txt_color := FALLBACK_TXT_DARK if dark else FALLBACK_TXT_LIGHT
	_txt = txt_color
	_dim = FALLBACK_DIM_DARK if dark else FALLBACK_DIM_LIGHT
	_apply_surfaces(dark, txt_color)
	_notify_if_changed()


static func _apply_surfaces(dark: bool, txt_color: Color) -> void:
	_bg = Color.BLACK.lerp(txt_color, 0.14) if dark else Color.WHITE.lerp(txt_color, 0.08)
	_panel = _bg.lerp(txt_color, 0.06)
	_panel2 = _bg.lerp(txt_color, 0.12)
	_line = Color(txt_color, 0.22)
	_line2 = Color(txt_color, 0.34)
	_faint = txt_color.lerp(_bg, 0.55)
	_code_bg = _bg.lerp(Color.BLACK if dark else Color.WHITE, 0.18 if dark else 0.06)


static func _snapshot() -> Array:
	return [_dark, _bg, _panel, _panel2, _line, _line2, _txt, _dim, _faint, _code_bg]


static func _notify_if_changed() -> void:
	var now := _snapshot()
	if now == _notified:
		return
	_notified = now
	events().host_colors_changed.emit()


static func _theme_color(editor_theme: Theme, color_name: String, type: String, fallback: Color) -> Color:
	if editor_theme.has_color(color_name, type):
		return editor_theme.get_color(color_name, type)
	return fallback


static func _editor_interface() -> Object:
	# EditorInterface exists only in the editor process (not in --script runs or games).
	if not Engine.is_editor_hint() or not Engine.has_singleton(&"EditorInterface"):
		return null
	return Engine.get_singleton(&"EditorInterface")


static func _editor_theme() -> Theme:
	var editor_interface := _editor_interface()
	if editor_interface == null:
		return null
	return editor_interface.call(&"get_editor_theme") as Theme


# ── Scale and fonts ─────────────────────────────────────────────────────────

## The editor display scale (1.0 outside the editor).
static func editor_scale() -> float:
	var editor_interface := _editor_interface()
	if editor_interface == null:
		return 1.0
	return float(editor_interface.call(&"get_editor_scale"))


## [param value] unscaled pixels in screen pixels.
static func px(value: float) -> float:
	return value * editor_scale()


## [param value] unscaled pixels in whole screen pixels (font sizes, margins).
static func pxi(value: float) -> int:
	return maxi(1, roundi(value * editor_scale())) if value > 0.0 else 0


## The editor's bold font, or null outside the editor.
static func bold_font() -> Font:
	return _editor_font("bold")


## The editor's code font, or null outside the editor.
static func mono_font() -> Font:
	return _editor_font("source")


static func _editor_font(font_name: String) -> Font:
	var editor_theme := _editor_theme()
	if editor_theme != null and editor_theme.has_font(font_name, "EditorFonts"):
		return editor_theme.get_font(font_name, "EditorFonts")
	return null


# ── Style helpers ───────────────────────────────────────────────────────────

## A flat box: [param fill], corner [param radius], optional border and padding (all unscaled pixels;
## padding order left, top, right, bottom).
static func flat_box(fill: Color, radius: float = 0.0, border: Color = Color(0, 0, 0, 0), border_width: int = 0, padding: Vector4 = Vector4.ZERO) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = fill
	box.set_corner_radius_all(pxi(radius))
	if border_width > 0:
		box.border_color = border
		box.set_border_width_all(pxi(border_width))
	box.content_margin_left = px(padding.x)
	box.content_margin_top = px(padding.y)
	box.content_margin_right = px(padding.z)
	box.content_margin_bottom = px(padding.w)
	return box


## A box with only a bottom border of [param border] colour (hairline headers and section boxes).
static func bottom_line_box(fill: Color, border: Color, padding: Vector4 = Vector4.ZERO) -> StyleBoxFlat:
	var box := flat_box(fill, 0.0, Color(0, 0, 0, 0), 0, padding)
	box.border_color = border
	box.border_width_bottom = pxi(1.0)
	return box


## Sets the colour, size (unscaled px; 0 keeps the theme size) and optionally the bold font of [param label].
static func style_label(label: Label, fg: Color, size: float = 0.0, bold: bool = false) -> void:
	label.add_theme_color_override(&"font_color", fg)
	if size > 0.0:
		label.add_theme_font_size_override(&"font_size", pxi(size))
	if bold:
		var font := bold_font()
		if font != null:
			label.add_theme_font_override(&"font", font)


## Gives [param button] a flat look: [param fill] / [param hover] boxes, [param fg] text, optional border.
static func style_button(button: Button, fill: Color, hover: Color, fg: Color, border: Color = Color(0, 0, 0, 0), radius: float = 0.0, padding: Vector4 = Vector4(6, 2, 6, 2)) -> void:
	var border_width := 1 if border.a > 0.0 else 0
	var normal := flat_box(fill, radius, border, border_width, padding)
	var hovered := flat_box(hover, radius, border, border_width, padding)
	button.add_theme_stylebox_override(&"normal", normal)
	button.add_theme_stylebox_override(&"hover", hovered)
	button.add_theme_stylebox_override(&"pressed", hovered)
	button.add_theme_stylebox_override(&"hover_pressed", hovered)
	button.add_theme_stylebox_override(&"focus", StyleBoxEmpty.new())
	for state: StringName in [&"font_color", &"font_hover_color", &"font_pressed_color", &"font_focus_color", &"font_hover_pressed_color"]:
		button.add_theme_color_override(state, fg)


# ── Builders (Unity's Chip, Muted, Placeholder, Heading, SectionBox, PanelHeader, Swatch, TimingBar) ─

## A chip: 10 px text in [param fg] on [code]fg @ 0.14[/code], 1 px border [code]fg @ 0.45[/code], radius 8.
## Pass [param fill] / [param border] to override the washes.
static func chip(text: String, fg: Color, fill: Color = Color(0, 0, 0, 0), border: Color = Color(0, 0, 0, 0)) -> Label:
	var label := Label.new()
	label.text = text
	apply_chip_style(label, fg, fill, border)
	return label


## Styles an existing [param label] as a chip (see [method chip]).
static func apply_chip_style(label: Label, fg: Color, fill: Color = Color(0, 0, 0, 0), border: Color = Color(0, 0, 0, 0)) -> void:
	var chip_fill := fill if fill.a > 0.0 else wash(fg, 0.14)
	var chip_border := border if border.a > 0.0 else wash(fg, 0.45)
	style_label(label, fg, 10.0)
	label.add_theme_stylebox_override(&"normal", flat_box(chip_fill, RADIUS_CHIP, chip_border, 1, Vector4(5, 0, 5, 1)))
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER


## Secondary text: faint, 11 px, wraps.
static func muted(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	style_label(label, _faint, 11.0)
	return label


## Empty-state text: faint, centred, wraps, 60 px from the top. Returns the margin box; the label is its
## child [code]Label[/code].
static func placeholder(text: String) -> MarginContainer:
	var box := MarginContainer.new()
	box.add_theme_constant_override(&"margin_top", pxi(60.0))
	var label := Label.new()
	label.name = "Label"
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	style_label(label, _faint)
	box.add_child(label)
	return box


## A bold 13 px heading with 14 px below it. Returns the box; the label is its child [code]Label[/code].
static func heading(title: String) -> MarginContainer:
	var box := MarginContainer.new()
	box.add_theme_constant_override(&"margin_bottom", pxi(14.0))
	var label := Label.new()
	label.name = "Label"
	label.text = title
	style_label(label, _txt, 13.0, true)
	box.add_child(label)
	return box


## A section: padding 16/12, bottom hairline, optional UPPERCASE 10 px bold dim title. Returns the panel;
## add content to its child [code]Body[/code] ([VBoxContainer]).
static func section_box(title: String = "") -> PanelContainer:
	var panel_box := PanelContainer.new()
	panel_box.add_theme_stylebox_override(&"panel", bottom_line_box(Color(0, 0, 0, 0), hairline(), Vector4(16, 12, 16, 12)))
	var body := VBoxContainer.new()
	body.name = "Body"
	panel_box.add_child(body)
	if not title.is_empty():
		var label := Label.new()
		label.name = "Title"
		label.text = title.to_upper()
		style_label(label, _dim, 10.0, true)
		body.add_child(label)
	return panel_box


## A pane header: UPPERCASE 10 px bold dim text, padding 12/7, bottom hairline.
static func panel_header(text: String) -> PanelContainer:
	var panel_box := PanelContainer.new()
	panel_box.add_theme_stylebox_override(&"panel", bottom_line_box(Color(0, 0, 0, 0), hairline(), Vector4(12, 7, 12, 7)))
	var label := Label.new()
	label.name = "Label"
	label.text = text.to_upper()
	style_label(label, _dim, 10.0, true)
	panel_box.add_child(label)
	return panel_box


## An 8x8 rounded colour square.
static func swatch(fill: Color) -> Panel:
	var square := Panel.new()
	square.custom_minimum_size = Vector2(px(8.0), px(8.0))
	square.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	square.add_theme_stylebox_override(&"panel", flat_box(fill, RADIUS_BAR))
	return square


## A timing bar ([code]editor/ui/tryll_timing_bar.gd[/code]) for [param route] (route nodes
## [code]{name, type, exit, ms}[/code]) and [param height] unscaled pixels.
static func timing_bar(route: Array, height: float) -> Control:
	var script := load(TIMING_BAR_SCRIPT) as Script
	var bar: Control = script.new()
	bar.call(&"setup", route, height)
	return bar


## Carrier of the host-colour change signal (static scripts cannot own signals).
class _Events extends RefCounted:
	## Emitted after the resolved host colours changed.
	signal host_colors_changed
