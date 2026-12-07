# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends "res://addons/tryll/editor/inspector/properties/tryll_property_base.gd"
## Localizable text editor (tag [code]localizable[/code] / [code]localizable=multiline[/code]; spec 04 7.10
## and 7.11, Unity [code]TryllLocalizableDrawer[/code] and [code]TryllIndependentTextArea[/code]).
##
## A localizable string [code]<f>[/code] has two siblings on the same object: [code]<f>_localized[/code]
## (the tick) and [code]<f>_text_id[/code] (the Text ID). The inspector plugin hides the siblings and
## shows this one block, titled with the field name:
## [br]1. [constant LOCALIZE_TEXT] tick. A multiline field that is not localized also gets a square
## button that opens the Text Edit window (service [code]text_edit[/code]).
## [br]2. Not localized: the inline text (multiline: a wrapped [TextEdit] five lines high that scrolls on
## its own; the mouse wheel scrolls the inspector while the text does not overflow).
## [br]3. Localized: a [constant TEXT_ID_LABEL] row with a field and a button that lists the provider's
## Text IDs in a searchable popup titled [constant TEXT_IDS_TITLE] (read fresh on every open; the
## current one ends with [constant CURRENT_MARK]); a [constant PREVIEW_LABEL] row with the preview
## language, the status and [constant OPEN_LABEL] (the provider's [code]open_in_editor[/code]); then the
## preview body.
## [br][br]
## The preview comes from [code]TryllTextPreview.evaluate[/code] through
## [code]tryll_text_preview_cache.gd[/code], with the project text provider and the owning workflow's
## text table. Status: found ([constant STATUS_FOUND], or [constant STATUS_FOUND_SOME_MISSING] when some
## languages lack the ID), [constant STATUS_MISSING], [constant STATUS_NO_ID], else
## [constant STATUS_NO_PREVIEW]. A found text is cut to [constant PREVIEW_LINE_LIMIT] lines unless
## [constant SHOW_ALL] is ticked, with [code]{{…}}[/code] spans coloured and everything else literal (no
## BBCode is parsed). The preview language is editor-only state per (object, property).
## [br][br]
## Without the two siblings the editor is a labelled text: a line edit, or the Text Edit button plus the
## wrapped text area for a multiline field. Writes go through [method EditorProperty.emit_changed], so
## the inspector records each one for undo. The block refreshes itself every [constant POLL_SECONDS]
## while it is visible, so a new text revision, an expired preview or a sibling changed elsewhere shows
## up without a click.

const Cache := preload("res://addons/tryll/editor/text/tryll_text_preview_cache.gd")
const TextStyle := preload("res://addons/tryll/editor/text/tryll_text_style.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const Banner := preload("res://addons/tryll/editor/ui/tryll_banner.gd")
const Status := preload("res://addons/tryll/editor/core/tryll_status_presentation.gd")
const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")

## Text of the tick.
const LOCALIZE_TEXT := "Localize text"
## Caption of the Text ID row.
const TEXT_ID_LABEL := "Text ID"
## Caption of the preview row.
const PREVIEW_LABEL := "Preview"
## Button that opens the entry in the provider's editor.
const OPEN_LABEL := "Open"
## Shown instead of the language popup when the provider lists no language.
const NO_LANGUAGES := "No languages"
## Only item of the Text ID menu when the provider has no editor surface.
const NO_EDITOR_PREVIEW := "No editor preview"
## Title of the Text ID popup.
const TEXT_IDS_TITLE := "Text IDs"
## Only item of the Text ID popup when the provider lists no key.
const NO_KEYS := "(no keys)"
## Suffix of the current Text ID in the popup.
const CURRENT_MARK := "  ✓"
## Placeholder of the popup's search field.
const SEARCH_PLACEHOLDER := "Search"
## Status: found in the preview language, and in every language.
const STATUS_FOUND := "✓ found"
## Status: found in the preview language, missing in some other.
const STATUS_FOUND_SOME_MISSING := "✓ found · some missing"
## Status: missing in the preview language.
const STATUS_MISSING := "✗ missing"
## Status: the Text ID is empty.
const STATUS_NO_ID := "✗ no Text ID"
## Status: no preview (no provider, or no editor surface).
const STATUS_NO_PREVIEW := "no preview"
## Toggle text while the preview is cut.
const SHOW_ALL := "Show all"
## Toggle text while the whole preview shows.
const SHOW_LESS := "Show less"
## Prefix of the box that lists the languages without the ID.
const MISSING_IN := "Missing in: "
## Bold caption of the fallback line.
const FALLBACK_CAPTION := "Fallback:"
## Lines of a cut preview.
const PREVIEW_LINE_LIMIT := 5
## Lines of the inline multiline text area.
const INLINE_LINE_COUNT := 5
## Widths of the preview row, unscaled pixels.
const STATUS_WIDTH := 150.0
const PREVIEW_LABEL_WIDTH := 52.0
const LANGUAGE_WIDTH := 72.0
const OPEN_WIDTH := 52.0
## Width of the Text ID list button, unscaled pixels.
const ID_BUTTON_WIDTH := 22.0
## Minimum size of the Text ID popup, unscaled pixels.
const ID_POPUP_MIN_SIZE := Vector2(280, 320)
## Seconds between two self-refreshes while visible.
const POLL_SECONDS := 0.25
## The [code]{{…}}[/code] span pattern (Unity [code]\{\{.*?\}\}[/code]).
const MUSTACHE_PATTERN := "\\{\\{.*?\\}\\}"
## Service that opens the Text Edit window.
const TEXT_EDIT_SERVICE := "text_edit"

static var _preview_locales: Dictionary = {}
static var _show_all: Dictionary = {}
static var _mustache_regex: RegEx = null

var _head: HBoxContainer
var _head_line: LineEdit
var _head_open: Button
var _frame: MarginContainer
var _body: VBoxContainer
var _tick_row: HBoxContainer
var _tick: CheckBox
var _tick_open: Button
var _inline_text: TextEdit
var _inline_line: LineEdit
var _id_row: HBoxContainer
var _id_edit: LineEdit
var _id_button: Button
var _preview_row: HBoxContainer
var _language: OptionButton
var _no_languages: Label
var _status: Label
var _open: Button
var _message: Control
var _preview_text: RichTextLabel
var _show_toggle: CheckBox
var _missing: Control
var _poll: Timer
var _id_popup: PopupPanel
var _id_search: LineEdit
var _id_list: ItemList
var _id_menu: PopupMenu

var _locales := PackedStringArray()
var _language_index: int = -1
var _status_role: StringName = &"dim"
var _signature: Array = []
var _spans: Array[Dictionary] = []
var _id_ids := PackedStringArray()
var _id_entries: Array[Dictionary] = []


# ── Pure rules ──────────────────────────────────────────────────────────────

## Editor-state key of [param property] on [param object]: [code]<instance id>:<property>[/code].
static func state_key(object: Object, property: String) -> String:
	return "%d:%s" % [object.get_instance_id() if object != null else 0, property]


## Status of [param result]: [code]{text, role}[/code], role a [code]tryll_theme.gd[/code] colour role.
static func status_of(result: TryllTextPreview.Result) -> Dictionary:
	if result != null:
		match result.kind:
			TryllTextPreview.Kind.FOUND:
				if not result.missing_locales.is_empty():
					return {"text": STATUS_FOUND_SOME_MISSING, "role": &"warn"}
				return {"text": STATUS_FOUND, "role": &"ok"}
			TryllTextPreview.Kind.MISSING_HERE:
				return {"text": STATUS_MISSING, "role": &"err"}
			TryllTextPreview.Kind.EMPTY_ID:
				return {"text": STATUS_NO_ID, "role": &"err"}
	return {"text": STATUS_NO_PREVIEW, "role": &"dim"}


## [param text] cut to [constant PREVIEW_LINE_LIMIT] lines unless [param show_all]:
## [code]{text, can_expand}[/code]. [code]can_expand[/code] is true when the text has more lines.
static func truncate(text: String, show_all: bool) -> Dictionary:
	var lines := text.replace("\r\n", "\n").split("\n")
	var can_expand := lines.size() > PREVIEW_LINE_LIMIT
	if not can_expand or show_all:
		return {"text": text, "can_expand": can_expand}
	return {"text": "\n".join(lines.slice(0, PREVIEW_LINE_LIMIT)), "can_expand": true}


## [param text] split into [code]{text, mustache}[/code] runs: [code]{{…}}[/code] spans (one line each,
## shortest match) get [code]mustache = true[/code]. Joining the runs gives [param text] back.
static func highlight_spans(text: String) -> Array[Dictionary]:
	var spans: Array[Dictionary] = []
	if text.is_empty():
		return spans
	if _mustache_regex == null:
		_mustache_regex = RegEx.create_from_string(MUSTACHE_PATTERN)
	var at := 0
	for found: RegExMatch in _mustache_regex.search_all(text):
		if found.get_start() > at:
			spans.append({"text": text.substr(at, found.get_start() - at), "mustache": false})
		spans.append({"text": found.get_string(), "mustache": true})
		at = found.get_end()
	if at < text.length():
		spans.append({"text": text.substr(at), "mustache": false})
	return spans


## The preview body of [param result]: [code]{text, can_expand, toggle, message, severity, fallback,
## missing_in}[/code]. [code]text[/code] is the found text (cut unless [param show_all]); [code]toggle[/code]
## the Show all / Show less text ([code]""[/code] when the text fits); [code]message[/code] and
## [code]severity[/code] the box above the text ([code]Status.Severity[/code]); [code]fallback[/code] the
## other language's text after [constant FALLBACK_CAPTION]; [code]missing_in[/code] the warning below.
static func body_of(result: TryllTextPreview.Result, show_all: bool) -> Dictionary:
	var body := {
		"text": "", "can_expand": false, "toggle": "", "message": "",
		"severity": Status.Severity.NEUTRAL, "fallback": "", "missing_in": "",
	}
	if result == null:
		return body
	if result.kind == TryllTextPreview.Kind.FOUND:
		var cut := truncate(result.text, show_all)
		body["text"] = cut["text"]
		body["can_expand"] = cut["can_expand"]
		if bool(cut["can_expand"]):
			body["toggle"] = SHOW_LESS if show_all else SHOW_ALL
		if not result.missing_locales.is_empty():
			body["missing_in"] = MISSING_IN + ", ".join(result.missing_locales)
		return body
	if result.kind == TryllTextPreview.Kind.MISSING_HERE:
		body["message"] = result.message
		body["severity"] = Status.Severity.ERROR
		if result.is_fallback and not result.text.is_empty():
			body["fallback"] = truncate(result.text, show_all)["text"]
		return body
	body["message"] = result.message
	body["severity"] = Status.Severity.ERROR if result.kind == TryllTextPreview.Kind.EMPTY_ID else Status.Severity.NEUTRAL
	return body


## The preview language: [param stored] (the user's pick) or [param current] (the provider's current
## locale), matched case-insensitively against [param locales]; the first language when neither
## matches. [code]{index, locale}[/code]; index -1 (and the wanted locale) when the list is empty.
static func pick_locale(stored: String, current: String, locales: PackedStringArray) -> Dictionary:
	var wanted := stored if not stored.is_empty() else current
	if locales.is_empty():
		return {"index": -1, "locale": wanted}
	var index := 0
	for i in locales.size():
		if locales[i].nocasecmp_to(wanted) == 0:
			index = i
			break
	return {"index": index, "locale": locales[index]}


## The items of the Text ID popup for [param ids], [param current] and the search [param filter]
## (case-insensitive substring): [code][{label, id, disabled}][/code]. No ids gives one disabled
## [constant NO_KEYS] item.
static func id_entries(ids: PackedStringArray, current: String, filter: String = "") -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	if ids.is_empty():
		entries.append({"label": NO_KEYS, "id": "", "disabled": true})
		return entries
	var needle := filter.strip_edges().to_lower()
	for id: String in ids:
		if not needle.is_empty() and not id.to_lower().contains(needle):
			continue
		entries.append({"label": id + CURRENT_MARK if id == current else id, "id": id, "disabled": false})
	return entries


## The text table of the workflow that owns [param object]: the workflow's [code]text_table[/code], else
## its graph's, else [code]""[/code].
static func table_of(object: Object) -> String:
	if object is TryllWorkflow:
		return (object as TryllWorkflow).text_table
	if object is TryllGraphDescription:
		return (object as TryllGraphDescription).text_table
	var found := Context.resolve(object)
	var workflow := found["workflow"] as TryllWorkflow
	if workflow != null:
		return workflow.text_table
	var graph := found["graph"] as TryllGraphDescription
	if graph != null:
		return graph.text_table
	return ""


## The current locale of [param provider] ([code]get_current_locale()[/code]), or [code]""[/code].
static func current_locale_of(provider: Object) -> String:
	if provider == null or not is_instance_valid(provider) or not provider.has_method(&"get_current_locale"):
		return ""
	var value: Variant = provider.call(&"get_current_locale")
	return str(value) if value is String or value is StringName else ""


## True when [param object] has a property called [param property].
static func has_property(object: Object, property: String) -> bool:
	if object == null or property.is_empty():
		return false
	for entry: Dictionary in object.get_property_list():
		if str(entry.get("name", "")) == property:
			return true
	return false


## Forgets the preview languages and Show all ticks of every field (tests).
static func reset_state() -> void:
	_preview_locales.clear()
	_show_all.clear()


# ── Info ────────────────────────────────────────────────────────────────────

## The tick property ([code]info.localized_property[/code], else [code]<f>_localized[/code]).
func localized_property() -> String:
	var named := str(info.get("localized_property", ""))
	return named if not named.is_empty() else str(property_name()) + "_localized"


## The Text ID property ([code]info.text_id_property[/code], else [code]<f>_text_id[/code]).
func text_id_property() -> String:
	var named := str(info.get("text_id_property", ""))
	return named if not named.is_empty() else str(property_name()) + "_text_id"


## True for a multiline field ([code]info.multiline[/code], or the tag argument [code]multiline[/code]).
func is_multiline() -> bool:
	if info.has("multiline"):
		return bool(info["multiline"])
	return str(info.get("arg", "")) == "multiline"


## The field's display name: the inspector label, else the nicified property name.
func display_name() -> String:
	if not label.is_empty():
		return label
	return TryllNaming.nicify(str(property_name()))


## The [code]text_edit[/code] service when it can open a field, else null.
func text_edit_service() -> Object:
	var ctx: Object = info.get("ctx")
	if ctx == null or not is_instance_valid(ctx) or not ctx.has_method(&"get_service"):
		return null
	var service: Object = ctx.call(&"get_service", TEXT_EDIT_SERVICE)
	return service if service != null and service.has_method(&"open") else null


## Opens the Text Edit window on this field. Returns false when the service is missing.
func open_in_window() -> bool:
	var service := text_edit_service()
	var object := get_edited_object()
	if service == null or object == null:
		return false
	service.call(&"open", object, str(property_name()), display_name())
	return true


# ── Build ───────────────────────────────────────────────────────────────────

func _build() -> void:
	_head = HBoxContainer.new()
	_head.name = "Head"
	_head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(_head)
	_head_line = LineEdit.new()
	_head_line.name = "PlainLine"
	_head_line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_head_line.text_changed.connect(_on_inline_changed)
	_head.add_child(_head_line)
	add_focusable(_head_line)
	_head_open = _make_open_window_button("PlainOpenWindow")
	_head.add_child(_head_open)

	_frame = MarginContainer.new()
	_frame.name = "LocalizableBlock"
	_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_frame.add_theme_constant_override(&"margin_left", TryllTheme.pxi(TextStyle.CONTENT_INDENT))
	add_child(_frame)
	set_bottom_editor(_frame)
	_body = VBoxContainer.new()
	_body.name = "Body"
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_frame.add_child(_body)

	_tick_row = HBoxContainer.new()
	_tick_row.name = "TickRow"
	_body.add_child(_tick_row)
	_tick = CheckBox.new()
	_tick.name = "LocalizeText"
	_tick.text = LOCALIZE_TEXT
	_tick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tick.toggled.connect(_on_tick_toggled)
	_tick_row.add_child(_tick)
	add_focusable(_tick)
	_tick_open = _make_open_window_button("OpenWindow")
	_tick_row.add_child(_tick_open)

	_inline_text = TextEdit.new()
	_inline_text.name = "InlineText"
	_inline_text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_inline_text.scroll_fit_content_height = false
	_inline_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_inline_text.custom_minimum_size = Vector2(0, TryllTheme.px(TextStyle.LINE_HEIGHT) * INLINE_LINE_COUNT + TryllTheme.px(8.0))
	_inline_text.text_changed.connect(func() -> void: _on_inline_changed(_inline_text.text))
	_inline_text.gui_input.connect(_on_inline_gui_input)
	_body.add_child(_inline_text)
	add_focusable(_inline_text)
	_inline_line = LineEdit.new()
	_inline_line.name = "InlineLine"
	_inline_line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_inline_line.text_changed.connect(_on_inline_changed)
	_body.add_child(_inline_line)
	add_focusable(_inline_line)

	_id_row = HBoxContainer.new()
	_id_row.name = "TextIdRow"
	_body.add_child(_id_row)
	var id_caption := Label.new()
	id_caption.text = TEXT_ID_LABEL
	_id_row.add_child(id_caption)
	_id_edit = LineEdit.new()
	_id_edit.name = "TextId"
	_id_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_id_edit.text_changed.connect(_on_id_changed)
	_id_row.add_child(_id_edit)
	add_focusable(_id_edit)
	_id_button = Button.new()
	_id_button.name = "TextIdList"
	_id_button.custom_minimum_size = Vector2(TryllTheme.px(ID_BUTTON_WIDTH), 0)
	_id_button.tooltip_text = TEXT_IDS_TITLE
	_id_button.pressed.connect(_on_id_button_pressed)
	_id_row.add_child(_id_button)

	_preview_row = HBoxContainer.new()
	_preview_row.name = "PreviewRow"
	_body.add_child(_preview_row)
	var preview_caption := Label.new()
	preview_caption.text = PREVIEW_LABEL
	preview_caption.custom_minimum_size = Vector2(TryllTheme.px(PREVIEW_LABEL_WIDTH), 0)
	_preview_row.add_child(preview_caption)
	_language = OptionButton.new()
	_language.name = "PreviewLanguage"
	_language.clip_text = true
	_language.fit_to_longest_item = false
	_language.custom_minimum_size = Vector2(TryllTheme.px(LANGUAGE_WIDTH), 0)
	_language.item_selected.connect(_on_language_selected)
	_preview_row.add_child(_language)
	_no_languages = Label.new()
	_no_languages.name = "NoLanguages"
	_no_languages.text = NO_LANGUAGES
	_no_languages.visible = false
	_preview_row.add_child(_no_languages)
	_status = Label.new()
	_status.name = "PreviewStatus"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_status.clip_text = true
	_status.custom_minimum_size = Vector2(TryllTheme.px(STATUS_WIDTH), 0)
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preview_row.add_child(_status)
	_open = Button.new()
	_open.name = "OpenSource"
	_open.text = OPEN_LABEL
	_open.custom_minimum_size = Vector2(TryllTheme.px(OPEN_WIDTH), 0)
	_open.pressed.connect(_on_open_pressed)
	_preview_row.add_child(_open)

	_message = Banner.new()
	_message.name = "PreviewMessage"
	_body.add_child(_message)
	_preview_text = RichTextLabel.new()
	_preview_text.name = "PreviewText"
	_preview_text.bbcode_enabled = false
	_preview_text.fit_content = true
	_preview_text.scroll_active = false
	_preview_text.selection_enabled = true
	_preview_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_preview_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(_preview_text)
	_show_toggle = CheckBox.new()
	_show_toggle.name = "ShowAll"
	_show_toggle.toggled.connect(_on_show_all_toggled)
	_body.add_child(_show_toggle)
	_missing = Banner.new()
	_missing.name = "MissingIn"
	_body.add_child(_missing)

	_poll = Timer.new()
	_poll.name = "Refresh"
	_poll.wait_time = POLL_SECONDS
	_poll.autostart = true
	_poll.timeout.connect(_on_poll)
	add_child(_poll)
	_restyle()


func _make_open_window_button(node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.tooltip_text = Contract.TEXT_EDITOR_OPEN
	button.flat = true
	var side := TryllTheme.px(TextStyle.OPEN_WINDOW_SIZE)
	button.custom_minimum_size = Vector2(side, side)
	button.size_flags_horizontal = Control.SIZE_SHRINK_END
	button.pressed.connect(func() -> void: open_in_window())
	return button


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_restyle)
	_restyle()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_restyle)


func _restyle() -> void:
	if _status == null:
		return
	var icon := _editor_icon(&"DistractionFree")
	for button: Button in [_head_open, _tick_open]:
		button.icon = icon
		button.text = "" if icon != null else "…"
	_id_button.icon = _editor_icon(&"GuiDropdown")
	_id_button.text = "" if _id_button.icon != null else "v"
	TryllTheme.style_label(_status, TryllTheme.color(_status_role), 10.0, true)
	_signature = []


static func _editor_icon(icon_name: StringName) -> Texture2D:
	if not Engine.is_editor_hint():
		return null
	var editor_theme := EditorInterface.get_editor_theme()
	if editor_theme == null or not editor_theme.has_icon(icon_name, &"EditorIcons"):
		return null
	return editor_theme.get_icon(icon_name, &"EditorIcons")


# ── Refresh ─────────────────────────────────────────────────────────────────

func _update_property() -> void:
	_refresh(true)


func _on_poll() -> void:
	if is_visible_in_tree():
		_refresh(false)


func _refresh(force: bool) -> void:
	var object := get_edited_object()
	if object == null or _tick == null:
		return
	_updating = true
	var localized_name := localized_property()
	var has_siblings := has_property(object, localized_name) and has_property(object, text_id_property())
	var multiline := is_multiline()
	var localized := has_siblings and bool(object.get(localized_name))
	var value := read_text()
	var editable := not read_only

	_head.visible = not has_siblings
	_head_line.visible = not has_siblings and not multiline
	_head_open.visible = not has_siblings and multiline
	_set_line(_head_line, value)
	_frame.visible = has_siblings or multiline
	_tick_row.visible = has_siblings
	_tick.set_pressed_no_signal(localized)
	_tick.disabled = not editable
	_tick_open.visible = has_siblings and multiline and not localized
	var can_open := text_edit_service() != null
	_tick_open.disabled = not can_open
	_head_open.disabled = not can_open
	_inline_text.visible = not localized and multiline
	_inline_text.editable = editable
	_inline_line.visible = has_siblings and not localized and not multiline
	_inline_line.editable = editable
	_head_line.editable = editable
	if not _inline_text.has_focus() and _inline_text.text != value:
		_inline_text.text = value
		# Assigning text is an undoable TextEdit step; a refreshed value must not be undoable to "" or a stale value.
		_inline_text.clear_undo_history()
	_set_line(_inline_line, value)

	_id_row.visible = localized
	_preview_row.visible = localized
	if localized:
		_set_line(_id_edit, _text_id_of(object))
		_id_edit.editable = editable
		_id_button.disabled = not editable
		_refresh_preview(object, force)
	else:
		# The preview body is rebuilt in full the next time the field is localized.
		_signature = []
		_message.call(&"dismiss")
		_missing.call(&"dismiss")
		_preview_text.visible = false
		_show_toggle.visible = false
	_updating = false


func _text_id_of(object: Object) -> String:
	var value: Variant = object.get(text_id_property()) if object != null else null
	return "" if value == null else str(value)


func _set_line(line: LineEdit, value: String) -> void:
	if line.text != value and not line.has_focus():
		line.text = value


func _refresh_preview(object: Object, force: bool) -> void:
	var provider := Cache.provider()
	var has_editor := TryllTextProvider.has_editor_surface(provider)
	var key := state_key(object, str(property_name()))
	var locales := Cache.locales(provider) if has_editor else PackedStringArray()
	var picked := pick_locale(str(_preview_locales.get(key, "")), current_locale_of(provider), locales)
	if has_editor and int(picked["index"]) >= 0:
		_preview_locales[key] = picked["locale"]
	var id := _text_id_of(object)
	var table := table_of(object)
	var result := Cache.evaluate(provider, table, id, str(picked["locale"]))
	var show_all := bool(_show_all.get(key, false))
	var signature: Array = [
		has_editor, locales, int(picked["index"]), id, table, result.kind, result.text, result.message,
		result.missing_locales, result.is_fallback, show_all, read_only,
	]
	if not force and signature == _signature:
		return
	_signature = signature
	_locales = locales
	_language_index = int(picked["index"])

	_language.clear()
	for locale: String in locales:
		_language.add_item(locale)
	_language.visible = has_editor and not locales.is_empty()
	_no_languages.visible = has_editor and locales.is_empty()
	if _language_index >= 0:
		_language.select(_language_index)

	var status := status_of(result)
	_status.text = str(status["text"])
	_status_role = status["role"]
	TryllTheme.style_label(_status, TryllTheme.color(_status_role), 10.0, true)
	_open.disabled = not has_editor or id.is_empty()

	var body := body_of(result, show_all)
	_message.call(&"bind", str(body["message"]), int(body["severity"]))
	_render_preview_text(str(body["text"]), str(body["fallback"]))
	var toggle := str(body["toggle"])
	_show_toggle.visible = not toggle.is_empty()
	_show_toggle.text = toggle
	_show_toggle.set_pressed_no_signal(show_all)
	_missing.call(&"bind", str(body["missing_in"]), Status.Severity.WARNING)


func _render_preview_text(text: String, fallback: String) -> void:
	_preview_text.clear()
	_spans = []
	var shown := text
	if not fallback.is_empty():
		_preview_text.push_bold()
		_preview_text.add_text(FALLBACK_CAPTION)
		_preview_text.pop()
		_preview_text.add_text(" ")
		shown = fallback
	_spans = highlight_spans(shown)
	for span: Dictionary in _spans:
		if bool(span["mustache"]):
			_preview_text.push_color(TextStyle.MUSTACHE)
			_preview_text.add_text(str(span["text"]))
			_preview_text.pop()
		else:
			_preview_text.add_text(str(span["text"]))
	_preview_text.visible = not shown.is_empty()


# ── Input ───────────────────────────────────────────────────────────────────

func _on_tick_toggled(on: bool) -> void:
	if _updating:
		return
	emit_changed(StringName(localized_property()), on)
	_refresh.call_deferred(true)


func _on_inline_changed(text: String) -> void:
	if _updating:
		return
	emit_changed(property_name(), text, &"", true)


func _on_id_changed(text: String) -> void:
	if _updating:
		return
	emit_changed(StringName(text_id_property()), text, &"", true)
	_refresh.call_deferred(true)


func _on_language_selected(index: int) -> void:
	if _updating or index < 0 or index >= _locales.size():
		return
	var object := get_edited_object()
	if object == null:
		return
	_preview_locales[state_key(object, str(property_name()))] = _locales[index]
	_refresh(true)


func _on_show_all_toggled(on: bool) -> void:
	if _updating:
		return
	var object := get_edited_object()
	if object == null:
		return
	_show_all[state_key(object, str(property_name()))] = on
	_refresh(true)


func _on_open_pressed() -> void:
	var object := get_edited_object()
	var provider := Cache.provider()
	var id := _text_id_of(object)
	if object == null or not TryllTextProvider.has_editor_surface(provider) or id.is_empty():
		return
	provider.call(&"open_in_editor", table_of(object), id)


# The mouse wheel scrolls the inspector while the inline text does not overflow (spec 04 7.11).
func _on_inline_gui_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button == null or not button.pressed:
		return
	if button.button_index != MOUSE_BUTTON_WHEEL_UP and button.button_index != MOUSE_BUTTON_WHEEL_DOWN:
		return
	if _inline_text.get_v_scroll_bar().visible:
		return
	var node: Node = get_parent()
	while node != null and not node is ScrollContainer:
		node = node.get_parent()
	if node == null:
		return
	var scroll := node as ScrollContainer
	var step := TryllTheme.px(TextStyle.LINE_HEIGHT) * 3.0 * maxf(button.factor, 1.0)
	scroll.scroll_vertical += int(step if button.button_index == MOUSE_BUTTON_WHEEL_DOWN else -step)
	_inline_text.accept_event()


# ── Text ID popup ───────────────────────────────────────────────────────────

func _on_id_button_pressed() -> void:
	var object := get_edited_object()
	if object == null:
		return
	var provider := Cache.provider()
	var editor_scale := TryllTheme.editor_scale()
	var anchor := _id_edit.get_screen_position() + Vector2(0, _id_edit.size.y)
	if not TryllTextProvider.has_editor_surface(provider):
		_id_entries = [{"label": NO_EDITOR_PREVIEW, "id": "", "disabled": true}]
		if _id_menu == null:
			_id_menu = PopupMenu.new()
			_id_menu.name = "TextIdMenu"
			add_child(_id_menu)
		_id_menu.clear()
		_id_menu.add_item(NO_EDITOR_PREVIEW, 0)
		_id_menu.set_item_disabled(0, true)
		_id_menu.popup(Rect2i(Vector2i(anchor), Vector2i.ZERO))
		return
	# Read fresh on every open: a key added a moment ago must be listed.
	var listed: Variant = provider.call(&"list_ids", table_of(object))
	_id_ids = PackedStringArray()
	if listed is PackedStringArray or listed is Array:
		for id: Variant in listed:
			_id_ids.append(str(id))
	_ensure_id_popup()
	_id_search.text = ""
	_fill_id_list("")
	var width := maxf(_id_edit.size.x + _id_button.size.x, ID_POPUP_MIN_SIZE.x * editor_scale)
	_id_popup.popup(Rect2i(Vector2i(anchor), Vector2i(int(width), int(ID_POPUP_MIN_SIZE.y * editor_scale))))
	_id_search.grab_focus()


func _ensure_id_popup() -> void:
	if _id_popup != null:
		return
	var editor_scale := TryllTheme.editor_scale()
	_id_popup = PopupPanel.new()
	_id_popup.name = "TextIdPopup"
	_id_popup.min_size = Vector2i(ID_POPUP_MIN_SIZE * editor_scale)
	add_child(_id_popup)
	var box := VBoxContainer.new()
	_id_popup.add_child(box)
	var title := Label.new()
	title.name = "Title"
	title.text = TEXT_IDS_TITLE
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	TryllTheme.style_label(title, TryllTheme.txt(), 0.0, true)
	box.add_child(title)
	_id_search = LineEdit.new()
	_id_search.name = "Search"
	_id_search.placeholder_text = SEARCH_PLACEHOLDER
	_id_search.clear_button_enabled = true
	_id_search.text_changed.connect(_fill_id_list)
	_id_search.text_submitted.connect(func(_text: String) -> void: _pick_first_id())
	box.add_child(_id_search)
	_id_list = ItemList.new()
	_id_list.name = "Ids"
	_id_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_id_list.item_selected.connect(_on_id_item_selected)
	box.add_child(_id_list)


func _fill_id_list(filter: String) -> void:
	_id_entries = id_entries(_id_ids, _id_edit.text, filter)
	if _id_list == null:
		return
	_id_list.clear()
	for entry: Dictionary in _id_entries:
		var index := _id_list.add_item(str(entry["label"]))
		_id_list.set_item_disabled(index, bool(entry["disabled"]))
		_id_list.set_item_selectable(index, not bool(entry["disabled"]))


func _on_id_item_selected(index: int) -> void:
	if index < 0 or index >= _id_entries.size() or bool(_id_entries[index]["disabled"]):
		return
	_pick_id(str(_id_entries[index]["id"]))


func _pick_first_id() -> void:
	for entry: Dictionary in _id_entries:
		if not bool(entry["disabled"]):
			_pick_id(str(entry["id"]))
			return


func _pick_id(id: String) -> void:
	if _id_popup != null and _id_popup.visible:
		_id_popup.hide()
	if read_only:
		return
	emit_changed(StringName(text_id_property()), id)
	_refresh.call_deferred(true)


# ── Test surface ────────────────────────────────────────────────────────────

## Test view of the block: what each row shows.
func debug_snapshot() -> Dictionary:
	var language := ""
	if _language.visible and _language.selected >= 0:
		language = _language.get_item_text(_language.selected)
	return {
		"has_siblings": _tick_row.visible,
		"localized": _tick.button_pressed,
		"open_window_visible": _tick_open.visible or (_head.visible and _head_open.visible),
		"inline_visible": _inline_text.visible or _inline_line.visible or (_head.visible and _head_line.visible),
		"inline_text": _inline_text.text if _inline_text.visible else (_inline_line.text if _inline_line.visible else _head_line.text),
		"multiline_area": _inline_text.visible,
		"id_row": _id_row.visible,
		"id": _id_edit.text,
		"preview_row": _preview_row.visible,
		"languages": _locales.duplicate() if _language.visible else PackedStringArray(),
		"language": language,
		"no_languages": _no_languages.visible,
		"status": _status.text if _preview_row.visible else "",
		"status_role": _status_role,
		"open_enabled": not _open.disabled,
		"message": str(_message.call(&"debug_text")) if _message.visible else "",
		"preview_text": _preview_text.get_parsed_text() if _preview_text.visible else "",
		"toggle": _show_toggle.text if _show_toggle.visible else "",
		"missing_in": str(_missing.call(&"debug_text")) if _missing.visible else "",
	}


## The [code]{text, mustache}[/code] runs of the preview text as last rendered.
func debug_spans() -> Array[Dictionary]:
	return _spans.duplicate(true)


## Test hook: ticks or unticks [constant LOCALIZE_TEXT] as a user would.
func debug_toggle_tick_for_tests(on: bool) -> void:
	_tick.set_pressed_no_signal(on)
	_on_tick_toggled(on)


## Test hook: types [param text] into the Text ID field.
func debug_type_id_for_tests(text: String) -> void:
	_updating = true
	_id_edit.text = text
	_updating = false
	_on_id_changed(text)


## Test hook: types [param text] into the inline text.
func debug_type_inline_for_tests(text: String) -> void:
	_updating = true
	if _inline_text.visible:
		_inline_text.text = text
	elif _inline_line.visible:
		_inline_line.text = text
	else:
		_head_line.text = text
	_updating = false
	_on_inline_changed(text)


## Test hook: presses the Text ID list button; returns the items shown ([code][{label, id, disabled}][/code]).
func debug_press_id_button_for_tests() -> Array[Dictionary]:
	_on_id_button_pressed()
	return _id_entries.duplicate(true)


## Test hook: types [param text] into the open popup's search field; returns the items shown.
func debug_search_ids_for_tests(text: String) -> Array[Dictionary]:
	if _id_search != null:
		_id_search.text = text
	_fill_id_list(text)
	return _id_entries.duplicate(true)


## Test hook: picks [param id] in the Text ID popup.
func debug_pick_id_for_tests(id: String) -> void:
	for index in _id_entries.size():
		if str(_id_entries[index]["id"]) == id and not bool(_id_entries[index]["disabled"]):
			_on_id_item_selected(index)
			return


## Test hook: true while the Text ID popup or menu is shown.
func debug_id_popup_visible() -> bool:
	return (_id_popup != null and _id_popup.visible) or (_id_menu != null and _id_menu.visible)


## Test hook: picks the preview language [param locale].
func debug_select_language_for_tests(locale: String) -> void:
	var index := _locales.find(locale)
	if index < 0:
		return
	_language.select(index)
	_on_language_selected(index)


## Test hook: ticks or unticks Show all.
func debug_toggle_show_all_for_tests(on: bool) -> void:
	_show_toggle.set_pressed_no_signal(on)
	_on_show_all_toggled(on)


## Test hook: presses [constant OPEN_LABEL].
func debug_press_open_for_tests() -> void:
	if not _open.disabled:
		_on_open_pressed()


## Test hook: presses the "edit in a window" button. Returns false when it is hidden or disabled.
func debug_press_open_window_for_tests() -> bool:
	var button := _tick_open if _tick_open.visible else _head_open
	if not button.is_visible_in_tree() or button.disabled:
		return false
	return open_in_window()


## Test hook: runs one self-refresh now (what the timer does every [constant POLL_SECONDS]).
func debug_poll_for_tests() -> void:
	_refresh(false)
