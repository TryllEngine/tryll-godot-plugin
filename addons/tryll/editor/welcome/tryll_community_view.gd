# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Shared building blocks of the Welcome, Help & Community and licence windows: brand header, cards, step cards,
## pills, buttons, link chips and text.
##
## Port of Unity's [code]TryllCommunityView[/code] (spec 05 sections 6-8). Composition only, no base window
## type (editor-window checklist). All static: [code]const CommunityView := preload(...)[/code]. Colours are
## theme roles of [code]editor/ui/tryll_theme.gd[/code], so a window rebuilds these controls when the host colours
## change. Sizes passed in are unscaled pixels; they are multiplied by the editor scale here.
## [br][br]
## Buttons: primary = Accent fill, PrimaryText, bold; secondary = Panel2 fill with a 1 px Line2 border; both radius
## 4, padding 14/3, at least 24 px high, hover colour swap. A text button has no fill or border and Accent text
## (PrimaryHover on hover). A disabled action is faded to 0.45 opacity ([method set_action_enabled]), because the
## inline colours hide the host's disabled look. Every outside link goes through
## [code]editor/ui/tryll_link.gd[/code] [code]open_url[/code] (docs-URL pinning plus the test seam).

const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const Ui := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const Link := preload("res://addons/tryll/editor/ui/tryll_link.gd")
const Links := preload("res://addons/tryll/editor/install/tryll_community_links.gd")
const VersionLookup := preload("res://addons/tryll/editor/install/tryll_version_lookup.gd")

## Colour tone of a pill and of a step's status.
enum Tone { OK, WARN, NEUTRAL }

## Logo for a dark editor theme (light text). 2x artwork: 480x129 px, shown 240 px wide.
const LOGO_ON_DARK_PATH := "res://addons/tryll/editor/welcome/images/TryllLogoOnDark.png"
## Logo for a light editor theme (dark text).
const LOGO_ON_LIGHT_PATH := "res://addons/tryll/editor/welcome/images/TryllLogoOnLight.png"
## Shown width of the logo, in unscaled pixels (the height keeps the aspect).
const LOGO_WIDTH := 240.0
## Corner radius of buttons.
const RADIUS_BUTTON := 4.0
## Opacity of a disabled action.
const DISABLED_ALPHA := 0.45
## Window body padding: left, top, right, bottom (unscaled pixels).
const BODY_PADDING := Vector4(16, 14, 16, 12)

## Test seam for [method open_file]: receives the absolute path instead of the OS file handler.
static var debug_open_file_for_tests: Callable = Callable()
static var _logo_cache: Dictionary = {}     # path -> Texture2D (or null when the file did not load)


# -- Links --------------------------------------------------------------------


## [code][label, url][/code] pairs for every social channel, in Unity's order; empty URLs are dropped.
static func community_links() -> Array:
	return _filled([
		[Ui.LINK_DISCORD, Links.DISCORD],
		[Ui.LINK_YOUTUBE, Links.YOUTUBE],
		[Ui.LINK_LINKEDIN, Links.LINKEDIN],
		[Ui.LINK_INSTAGRAM, Links.INSTAGRAM],
		[Ui.LINK_TIKTOK, Links.TIKTOK],
		[Ui.LINK_X, Links.X],
		[Ui.LINK_GITHUB, Links.GITHUB],
		[Ui.LINK_WEBSITE, Links.WEBSITE],
	])


## [code][label, url][/code] pairs for docs and support; empty URLs are dropped. Discord is the window's main
## button and is in [method community_links], so it is not repeated here.
static func help_links() -> Array:
	return _filled([
		[Ui.LINK_DOCS, Links.docs()],
		[Ui.WELCOME_GET_STARTED, Links.getting_started()],
		[Ui.LINK_EMAIL, Links.EMAIL],
		[Ui.LINK_REPORT_ISSUE, Links.REPORT_ISSUE],
	])


## Opens an outside link (docs links are pinned first). Returns the address that was opened.
static func open_url(url: String) -> String:
	return Link.open_url(url)


## Opens the local file [param path] ([code]res://[/code] or absolute) with the OS handler. An empty or missing
## path does nothing. Returns the absolute path that was opened, or [code]""[/code].
static func open_file(path: String) -> String:
	if path.is_empty():
		return ""
	var absolute := ProjectSettings.globalize_path(path)
	if not FileAccess.file_exists(absolute):
		return ""
	if debug_open_file_for_tests.is_valid():
		debug_open_file_for_tests.call(absolute)
	else:
		var error := OS.shell_open(absolute)
		if error != OK:
			push_warning("[Tryll] Could not open %s (%s)." % [absolute, error_string(error)])
	return absolute


## The address a tooltip shows for [param url]: pinned, with [code]mailto:[/code] removed.
static func tooltip_for(url: String) -> String:
	var shown := Link.shown_url(url)
	return shown.trim_prefix("mailto:") if shown.begins_with("mailto:") else shown


## The "Join our Discord" call to action, or null while there is no invite link. Its tooltip is the URL.
static func discord_button(primary: bool) -> Button:
	if Links.DISCORD.is_empty():
		return null
	var open := func() -> void: open_url(Links.DISCORD)
	var button := primary_button(Ui.WELCOME_JOIN_DISCORD, open) if primary else secondary_button(Ui.WELCOME_JOIN_DISCORD, open)
	button.tooltip_text = Links.DISCORD
	return button


## A wrapping row of link chips named [param element_name], one per [code][label, url][/code] pair.
static func link_row(element_name: String, links: Array) -> HFlowContainer:
	var row := flow_row()
	row.name = element_name
	for pair: Array in links:
		var chip: Control = Link.new()
		chip.call(&"setup", str(pair[0]), str(pair[1]))
		row.add_child(chip)
	return row


static func _filled(pairs: Array) -> Array:
	var filled: Array = []
	for pair: Array in pairs:
		if not str(pair[1]).is_empty():
			filled.append(pair)
	return filled


# -- Buttons ------------------------------------------------------------------


## Filled accent button for the one main action in a group.
static func primary_button(text: String, on_click: Callable, element_name: String = "") -> Button:
	var button := _new_button(text, on_click, element_name)
	_style(button, TryllTheme.primary_bg(), TryllTheme.primary_hover_bg(), TryllTheme.primary_text(), TryllTheme.primary_bg())
	var font := TryllTheme.bold_font()
	if font != null:
		button.add_theme_font_override(&"font", font)
	return button


## Outlined button for every other action.
static func secondary_button(text: String, on_click: Callable, element_name: String = "") -> Button:
	var button := _new_button(text, on_click, element_name)
	_style(button, TryllTheme.panel2(), TryllTheme.chip_hover_bg(), TryllTheme.txt(), TryllTheme.line2())
	return button


## Button drawn as an accent-coloured link: small, low-weight actions.
static func text_button(text: String, on_click: Callable, element_name: String = "") -> Button:
	var button := _new_button(text, on_click, element_name)
	var clear := Color(0, 0, 0, 0)
	TryllTheme.style_button(button, clear, clear, TryllTheme.accent(), clear, 0.0, Vector4(4, 2, 4, 2))
	for state: StringName in [&"font_hover_color", &"font_pressed_color", &"font_hover_pressed_color"]:
		button.add_theme_color_override(state, TryllTheme.primary_hover_bg())
	button.add_theme_stylebox_override(&"disabled", button.get_theme_stylebox(&"normal"))
	button.add_theme_color_override(&"font_disabled_color", TryllTheme.accent())
	return button


## Enables or disables a styled button; a disabled one is faded to [constant DISABLED_ALPHA].
static func set_action_enabled(button: Button, enabled: bool) -> void:
	button.disabled = not enabled
	button.modulate.a = 1.0 if enabled else DISABLED_ALPHA


static func _new_button(text: String, on_click: Callable, element_name: String) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if not element_name.is_empty():
		button.name = element_name
	if on_click.is_valid():
		button.pressed.connect(on_click)
	return button


static func _style(button: Button, fill: Color, hover: Color, fg: Color, border: Color) -> void:
	TryllTheme.style_button(button, fill, hover, fg, border, RADIUS_BUTTON, Vector4(14, 3, 14, 3))
	button.add_theme_stylebox_override(&"disabled", button.get_theme_stylebox(&"normal"))
	button.add_theme_color_override(&"font_disabled_color", fg)
	button.custom_minimum_size.y = TryllTheme.px(24.0)


# -- Surfaces -----------------------------------------------------------------


## The logo on a soft band (HeaderBg, radius 6, padding 14/12), with a neutral version pill on the right.
static func brand_header(logo_element_name: String, chip: String) -> PanelContainer:
	var band := PanelContainer.new()
	band.name = "BrandHeader"
	band.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.header_bg(), TryllTheme.RADIUS_CELL, Color(0, 0, 0, 0), 0, Vector4(14, 12, 14, 12)))
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_BEGIN
	band.add_child(row)
	row.add_child(logo(logo_element_name))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	if not chip.is_empty():
		var version_pill := pill(chip, Tone.NEUTRAL)
		version_pill.name = "VersionPill"
		row.add_child(version_pill)
	return band


## A plain card (Panel fill, 1 px Line border, radius 6, padding 14/10/14/6) with an optional 13 px header.
## Returns the card; add content to its child [code]Body[/code] ([VBoxContainer]).
static func card(header: String) -> PanelContainer:
	var box := PanelContainer.new()
	box.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(TryllTheme.panel(), TryllTheme.RADIUS_CELL, TryllTheme.line(), 1, Vector4(14, 10, 14, 6)))
	var body := VBoxContainer.new()
	body.name = "Body"
	body.add_theme_constant_override(&"separation", TryllTheme.pxi(4.0))
	box.add_child(body)
	if not header.is_empty():
		body.add_child(heading(header, 13.0))
	return box


## The parts of one setup step card that change with its state ([method set_step]).
class StepChrome:
	extends RefCounted
	## The outer box; its fill is the 3 px coloured left edge.
	var edge: PanelContainer
	## The round number badge.
	var badge: Label
	## The status pill on the right.
	var status_pill: Label
	## The tone of the pill.
	var tone: int = 2
	## True when the step is done (Ok edge and badge), else Accent.
	var done: bool = false


## A step card: a 3 px left edge, a 20 px number badge, a 13 px title and a status pill on the right. Returns
## [code]{card, body, chrome}[/code]: add content to [code]body[/code]; pass [code]chrome[/code] to
## [method set_step].
static func step_card(number: int, header: String) -> Dictionary:
	var edge := PanelContainer.new()
	var inner := PanelContainer.new()
	inner.name = "Card"
	edge.add_child(inner)
	var body := VBoxContainer.new()
	body.name = "Body"
	body.add_theme_constant_override(&"separation", TryllTheme.pxi(4.0))
	inner.add_child(body)

	var top := HBoxContainer.new()
	top.name = "Top"
	top.add_theme_constant_override(&"separation", TryllTheme.pxi(8.0))
	body.add_child(top)
	var badge := Label.new()
	badge.name = "Badge"
	badge.text = str(number)
	badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	badge.custom_minimum_size = Vector2(TryllTheme.px(20.0), TryllTheme.px(20.0))
	badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top.add_child(badge)
	var title := heading(header, 13.0)
	title.name = "Title"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top.add_child(title)
	var status := pill("", Tone.NEUTRAL)
	status.name = "Pill"
	top.add_child(status)

	var chrome := StepChrome.new()
	chrome.edge = edge
	chrome.badge = badge
	chrome.status_pill = status
	_paint_step_inner(inner)
	set_step(chrome, false, "", Tone.NEUTRAL)
	return {"card": edge, "body": body, "chrome": chrome}


## Shows a step's state: the edge and badge are Ok when [param done], else Accent; the pill shows
## [param pill_text] in [param tone].
static func set_step(chrome: StepChrome, done: bool, pill_text: String, tone: Tone) -> void:
	chrome.done = done
	chrome.tone = tone
	var edge_color := TryllTheme.ok() if done else TryllTheme.accent()
	var edge_box := TryllTheme.flat_box(edge_color, TryllTheme.RADIUS_CELL)
	edge_box.content_margin_left = TryllTheme.px(3.0)
	chrome.edge.add_theme_stylebox_override(&"panel", edge_box)
	var badge_box := TryllTheme.flat_box(edge_color, 10.0)
	chrome.badge.add_theme_stylebox_override(&"normal", badge_box)
	TryllTheme.style_label(chrome.badge, TryllTheme.primary_text(), 11.0, true)
	chrome.status_pill.text = pill_text
	paint_pill(chrome.status_pill, tone)


# The card face inside the edge: Panel fill, Line border on the top, right and bottom, rounded right corners.
static func _paint_step_inner(inner: PanelContainer) -> void:
	var box := TryllTheme.flat_box(TryllTheme.panel(), 0.0, TryllTheme.line(), 1, Vector4(11, 10, 14, 6))
	box.border_width_left = 0
	box.corner_radius_top_right = TryllTheme.pxi(TryllTheme.RADIUS_CELL)
	box.corner_radius_bottom_right = TryllTheme.pxi(TryllTheme.RADIUS_CELL)
	inner.add_theme_stylebox_override(&"panel", box)


## Small rounded status label (11 px bold, padding 8/2, radius 10).
static func pill(text: String, tone: Tone) -> Label:
	var label := Label.new()
	label.text = text
	label.size_flags_horizontal = Control.SIZE_SHRINK_END
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	paint_pill(label, tone)
	return label


## Colours [param label] as a pill of [param tone]: Ok on OkBg, Warn on WarnBg, else Dim on ChipBg.
static func paint_pill(label: Label, tone: Tone) -> void:
	var fg: Color
	var fill: Color
	match tone:
		Tone.OK:
			fg = TryllTheme.ok()
			fill = TryllTheme.ok_bg()
		Tone.WARN:
			fg = TryllTheme.warn()
			fill = TryllTheme.warn_bg()
		_:
			fg = TryllTheme.dim()
			fill = TryllTheme.chip_bg()
	TryllTheme.style_label(label, fg, 11.0, true)
	label.add_theme_stylebox_override(&"normal", TryllTheme.flat_box(fill, TryllTheme.RADIUS_CHIP + 2.0, Color(0, 0, 0, 0), 0, Vector4(8, 2, 8, 2)))


# -- Text and layout ----------------------------------------------------------


## A bold heading of [param size] unscaled pixels in Txt.
static func heading(text: String, size: float) -> Label:
	var label := Label.new()
	label.text = text
	TryllTheme.style_label(label, TryllTheme.txt(), size, true)
	return label


## A wrapping paragraph in Txt, or Dim when [param dim].
static func paragraph(text: String, dim: bool = false) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.custom_minimum_size.x = TryllTheme.px(40.0)
	TryllTheme.style_label(label, TryllTheme.dim() if dim else TryllTheme.txt())
	return label


## Small bold Dim label above a group of cards (11 px).
static func section_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	TryllTheme.style_label(label, TryllTheme.dim(), 11.0, true)
	return label


## A row whose children wrap onto the next line.
static func flow_row() -> HFlowContainer:
	var row := HFlowContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override(&"h_separation", TryllTheme.pxi(6.0))
	row.add_theme_constant_override(&"v_separation", TryllTheme.pxi(6.0))
	return row


## A flexible spacer for an [HBoxContainer].
static func spacer() -> Control:
	var space := Control.new()
	space.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	space.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return space


## The scrolling window body: returns [code]{root, body}[/code]. [code]root[/code] is the window content (a
## [PanelContainer] painted Bg holding a vertical [ScrollContainer]); add rows to [code]body[/code]
## ([VBoxContainer] inside the [constant BODY_PADDING] margins).
static func scroll_body() -> Dictionary:
	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var margin := padded(BODY_PADDING)
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(margin)
	var body := VBoxContainer.new()
	body.name = "Body"
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override(&"separation", TryllTheme.pxi(8.0))
	margin.add_child(body)
	return {"root": scroll, "body": body}


## A [MarginContainer] with [param padding] (left, top, right, bottom; unscaled pixels).
static func padded(padding: Vector4) -> MarginContainer:
	var margin := MarginContainer.new()
	margin.add_theme_constant_override(&"margin_left", TryllTheme.pxi(padding.x))
	margin.add_theme_constant_override(&"margin_top", TryllTheme.pxi(padding.y))
	margin.add_theme_constant_override(&"margin_right", TryllTheme.pxi(padding.z))
	margin.add_theme_constant_override(&"margin_bottom", TryllTheme.pxi(padding.w))
	return margin


## The Bg panel box of a window's root.
static func window_background() -> StyleBoxFlat:
	return TryllTheme.flat_box(TryllTheme.bg())


## The Tryll client version for header pills, e.g. [code]v0.10.0[/code].
static func client_version_chip() -> String:
	return "v" + VersionLookup.client()


## Shows or hides [param control] (null is ignored).
static func show(control: Control, visible: bool) -> void:
	if control != null:
		control.visible = visible


# -- Logo ---------------------------------------------------------------------


## The logo path for the current editor theme (light text on a dark theme).
static func logo_path() -> String:
	return LOGO_ON_DARK_PATH if TryllTheme.is_dark() else LOGO_ON_LIGHT_PATH


## The logo texture for the current editor theme, or null when the image cannot be read. An imported PNG is
## loaded as a resource; before the first import the file is read directly.
static func logo_texture() -> Texture2D:
	var path := logo_path()
	if _logo_cache.has(path):
		return _logo_cache[path]
	var texture: Texture2D = null
	if ResourceLoader.exists(path):
		texture = load(path) as Texture2D
	if texture == null:
		var absolute := ProjectSettings.globalize_path(path)
		if FileAccess.file_exists(absolute):
			var image := Image.load_from_file(absolute)
			if image != null and not image.is_empty():
				texture = ImageTexture.create_from_image(image)
	if texture != null:
		_logo_cache[path] = texture
	return texture


## The logo as a header image named [param element_name], 240 px wide with its aspect kept. A missing texture
## leaves an empty, zero-size image, so the window still builds.
static func logo(element_name: String) -> TextureRect:
	var image := TextureRect.new()
	image.name = element_name
	image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	image.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var texture := logo_texture()
	image.texture = texture
	if texture != null and texture.get_width() > 0:
		var width := TryllTheme.px(LOGO_WIDTH)
		image.custom_minimum_size = Vector2(width, width * float(texture.get_height()) / float(texture.get_width()))
	return image
