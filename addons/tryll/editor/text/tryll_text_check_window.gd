# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends MarginContainer
## Content of the Check texts window (spec 04 section 16, spec 05 section 10, Unity
## [code]TryllTextCheckWindow[/code]).
##
## Lists every Localized field (Text ID) of one workflow against every language the project's text
## provider lists. Language fallback is not applied. Layout, top to bottom:
## [br]- [constant WORKFLOW_LABEL]: an [EditorResourcePicker] for a [TryllWorkflow]. None selected:
## [constant SELECT_WORKFLOW].
## [br]- A provider without the editor surface: a box [code]No preview — <type or none> has no editor
## support.[/code] and nothing else.
## [br]- [constant TABLE_LABEL]: the workflow's text table, or [constant NO_TABLE].
## [br]- A [Tree] with the columns [constant COLUMNS]. One row per field, [code]<node> · <field path>[/code]
## in bold, with child rows: an empty id gives [constant ENTER_TEXT_ID] (error); else
## [constant TEXT_ID_LABEL] and the id, then [constant NO_LANGUAGES] (warning) when the provider lists no
## language, else one row per language with the first line of its text (cut at
## [constant FIRST_LINE_LIMIT] characters plus [code]…[/code]) or, in the error colour,
## [code]<locale>: missing[/code] / [code]<locale>: missing — <diagnosis>[/code]. No field:
## [constant NO_FIELDS].
## [br][br]
## [method build_model] holds all of these rules and needs no editor class. The view rebuilds itself
## every [constant POLL_SECONDS] seconds when the model changed: texts come from
## [code]tryll_text_preview_cache.gd[/code], so a revision bump (a text file changed, an undo) or an
## edit of the workflow shows within a moment. The feature registers it as window
## [code]text_check[/code]; [method on_window_opened] takes [code]{workflow}[/code].

const Cache := preload("res://addons/tryll/editor/text/tryll_text_preview_cache.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const Banner := preload("res://addons/tryll/editor/ui/tryll_banner.gd")
const Status := preload("res://addons/tryll/editor/core/tryll_status_presentation.gd")

## Window title.
const TITLE := "Check texts"
## Caption of the workflow picker.
const WORKFLOW_LABEL := "Workflow"
## Shown when no workflow is selected.
const SELECT_WORKFLOW := "Select a workflow asset."
## Caption of the table row.
const TABLE_LABEL := "Table"
## Table value when the workflow has none.
const NO_TABLE := "(none)"
## Shown when the workflow has no ticked localizable field.
const NO_FIELDS := "This workflow has no Localized fields."
## Error of a field whose Text ID is empty.
const ENTER_TEXT_ID := "Enter a Text ID"
## Caption of the Text ID row.
const TEXT_ID_LABEL := "Text ID"
## Warning when the provider lists no language.
const NO_LANGUAGES := "The provider lists no languages."
## Tree column titles.
const COLUMNS: PackedStringArray = ["Field", "Locale", "Text"]
## Longest first line shown, in characters.
const FIRST_LINE_LIMIT := 80
## Seconds between two refreshes while visible.
const POLL_SECONDS := 0.25

## Row kinds of the model (see [method rows_of]).
const ROW_FIELD := "field"
const ROW_ID := "id"
const ROW_TEXT := "text"
const ROW_MISSING := "missing"
const ROW_NO_ID := "no_id"
const ROW_NO_LANGUAGES := "no_languages"

var _workflow: TryllWorkflow = null
var _picker: EditorResourcePicker
var _select: Label
var _banner: Control
var _table_row: HBoxContainer
var _table_value: Label
var _empty: Label
var _tree: Tree
var _timer: Timer
var _model: Dictionary = {}


func _init() -> void:
	name = "TryllTextCheck"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	var body := VBoxContainer.new()
	body.name = "Body"
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(body)
	var picker_row := HBoxContainer.new()
	picker_row.name = "WorkflowRow"
	body.add_child(picker_row)
	var picker_caption := Label.new()
	picker_caption.text = WORKFLOW_LABEL
	picker_row.add_child(picker_caption)
	_picker = EditorResourcePicker.new()
	_picker.name = "WorkflowPicker"
	_picker.base_type = "TryllWorkflow"
	_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_picker.resource_changed.connect(func(resource: Resource) -> void: set_workflow(resource as TryllWorkflow))
	picker_row.add_child(_picker)
	_select = Label.new()
	_select.name = "SelectWorkflow"
	_select.text = SELECT_WORKFLOW
	body.add_child(_select)
	_banner = Banner.new()
	_banner.name = "NoPreview"
	body.add_child(_banner)
	_table_row = HBoxContainer.new()
	_table_row.name = "TableRow"
	body.add_child(_table_row)
	var table_caption := Label.new()
	table_caption.text = TABLE_LABEL
	_table_row.add_child(table_caption)
	_table_value = Label.new()
	_table_value.name = "TableValue"
	_table_value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_table_row.add_child(_table_value)
	_empty = Label.new()
	_empty.name = "NoFields"
	_empty.text = NO_FIELDS
	body.add_child(_empty)
	_tree = Tree.new()
	_tree.name = "Texts"
	_tree.columns = COLUMNS.size()
	_tree.hide_root = true
	_tree.column_titles_visible = true
	_tree.select_mode = Tree.SELECT_ROW
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for i in COLUMNS.size():
		_tree.set_column_title(i, COLUMNS[i])
		_tree.set_column_expand(i, i != 1)
	body.add_child(_tree)
	_timer = Timer.new()
	_timer.name = "Refresh"
	_timer.wait_time = POLL_SECONDS
	_timer.autostart = true
	_timer.timeout.connect(_on_poll)
	add_child(_timer)
	add_theme_constant_override(&"margin_left", TryllTheme.pxi(8.0))
	add_theme_constant_override(&"margin_right", TryllTheme.pxi(8.0))
	add_theme_constant_override(&"margin_top", TryllTheme.pxi(8.0))
	add_theme_constant_override(&"margin_bottom", TryllTheme.pxi(8.0))
	refresh(true)


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_on_host_colors)
	refresh(true)


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_on_host_colors)


## Window hook: [param args] [code]{workflow}[/code] selects the workflow.
func on_window_opened(args: Dictionary) -> void:
	if args.has("workflow"):
		set_workflow(args.get("workflow") as TryllWorkflow)
	else:
		refresh(true)


## Shows [param workflow] (null shows [constant SELECT_WORKFLOW]).
func set_workflow(workflow: TryllWorkflow) -> void:
	_workflow = workflow
	if _picker.edited_resource != workflow:
		_picker.edited_resource = workflow
	refresh(true)


## The workflow shown, or null.
func get_workflow() -> TryllWorkflow:
	return _workflow


# ── Model (pure) ────────────────────────────────────────────────────────────

## The check of [param workflow] with [param provider]:
## [code]{state, message, table, rows}[/code]. [code]state[/code] is [code]"no_workflow"[/code],
## [code]"no_editor"[/code] (message = the no-preview text) or [code]"ok"[/code]; [code]table[/code] is the
## table caption value; [code]rows[/code] lists [code]{kind, field, locale, text}[/code] in display order
## (kinds [constant ROW_FIELD], [constant ROW_NO_ID], [constant ROW_ID], [constant ROW_NO_LANGUAGES],
## [constant ROW_TEXT], [constant ROW_MISSING]).
static func build_model(workflow: TryllWorkflow, provider: Object) -> Dictionary:
	var model := {"state": "no_workflow", "message": SELECT_WORKFLOW, "table": "", "rows": []}
	if workflow == null:
		return model
	if not TryllTextProvider.has_editor_surface(provider):
		model["state"] = "no_editor"
		model["message"] = "No preview — %s has no editor support." % TryllTextProvider.type_name_of(provider)
		return model
	model["state"] = "ok"
	model["message"] = ""
	var table := workflow.text_table
	model["table"] = NO_TABLE if table.is_empty() else table
	var locales := Cache.locales(provider)
	var rows: Array[Dictionary] = []
	for entry: Dictionary in TryllTextResolver.collect_text_ids(workflow.graph):
		var title := "%s · %s" % [str(entry.get("node_name", "")), str(entry.get("field_path", ""))]
		rows.append({"kind": ROW_FIELD, "field": title, "locale": "", "text": ""})
		var id := str(entry.get("id", ""))
		if id.is_empty():
			rows.append({"kind": ROW_NO_ID, "field": title, "locale": "", "text": ENTER_TEXT_ID})
			continue
		rows.append({"kind": ROW_ID, "field": title, "locale": TEXT_ID_LABEL, "text": id})
		if locales.is_empty():
			rows.append({"kind": ROW_NO_LANGUAGES, "field": title, "locale": "", "text": NO_LANGUAGES})
			continue
		for locale: String in locales:
			var text := Cache.text(provider, table, id, locale)
			if text.is_empty():
				rows.append({"kind": ROW_MISSING, "field": title, "locale": locale, "text": missing_text(provider, table, locale)})
			else:
				rows.append({"kind": ROW_TEXT, "field": title, "locale": locale, "text": first_line(text)})
	model["rows"] = rows
	return model


## The first line of [param text], cut at [constant FIRST_LINE_LIMIT] characters plus [code]…[/code].
static func first_line(text: String) -> String:
	if text.is_empty():
		return ""
	var cut := text.find("\n")
	var line := text if cut < 0 else text.substr(0, cut)
	return line.substr(0, FIRST_LINE_LIMIT) + "…" if line.length() > FIRST_LINE_LIMIT else line


## [code]<locale>: missing[/code], or [code]<locale>: missing — <diagnosis>[/code] when the provider
## explains it.
static func missing_text(provider: Object, table: String, locale: String) -> String:
	var problem := ""
	if TryllTextProvider.has_diagnostics(provider):
		var diagnosis: Variant = provider.call(&"diagnose", table, locale)
		problem = str(diagnosis) if diagnosis is String or diagnosis is StringName else ""
	return locale + ": missing" if problem.is_empty() else locale + ": missing — " + problem


# ── View ────────────────────────────────────────────────────────────────────

## Rebuilds the view when the model changed (always with [param force]).
func refresh(force: bool = false) -> void:
	var model := build_model(_workflow, Cache.provider())
	if not force and model == _model:
		return
	_model = model
	var state := str(model["state"])
	_select.visible = state == "no_workflow"
	_banner.call(&"bind", str(model["message"]) if state == "no_editor" else "", Status.Severity.NEUTRAL)
	_table_row.visible = state == "ok"
	_table_value.text = str(model["table"])
	var rows: Array = model["rows"]
	_empty.visible = state == "ok" and rows.is_empty()
	_tree.visible = state == "ok" and not rows.is_empty()
	_render_tree(rows)


func _render_tree(rows: Array) -> void:
	_tree.clear()
	var root := _tree.create_item()
	var field_item: TreeItem = null
	var bold := TryllTheme.bold_font()
	for row: Dictionary in rows:
		var kind := str(row["kind"])
		if kind == ROW_FIELD:
			field_item = _tree.create_item(root)
			field_item.set_text(0, str(row["field"]))
			if bold != null:
				field_item.set_custom_font(0, bold)
			continue
		var item := _tree.create_item(field_item if field_item != null else root)
		item.set_text(1, str(row["locale"]))
		item.set_text(2, str(row["text"]))
		item.set_tooltip_text(2, str(row["text"]))
		match kind:
			ROW_NO_ID, ROW_MISSING:
				item.set_custom_color(2, TryllTheme.err())
			ROW_NO_LANGUAGES:
				item.set_custom_color(2, TryllTheme.warn())


func _on_poll() -> void:
	if is_visible_in_tree():
		refresh(false)


func _on_host_colors() -> void:
	refresh(true)


# ── Test surface ────────────────────────────────────────────────────────────

## Test view: [code]{select, message, table, empty, rows}[/code], rows as
## [code][field, locale, text, kind][/code] in display order.
func debug_snapshot() -> Dictionary:
	var rows: Array = []
	for row: Dictionary in _model.get("rows", []):
		rows.append([str(row["field"]), str(row["locale"]), str(row["text"]), str(row["kind"])])
	return {
		"select": _select.visible,
		"message": str(_banner.call(&"debug_text")),
		"table": _table_value.text if _table_row.visible else "",
		"empty": _empty.visible,
		"rows": rows,
	}


## The tree as shown: one [code][column 0, column 1, column 2][/code] array per item, depth first.
func debug_tree_rows() -> Array:
	var result: Array = []
	var root := _tree.get_root()
	if root == null:
		return result
	var item := root.get_first_child()
	while item != null:
		result.append([item.get_text(0), item.get_text(1), item.get_text(2)])
		var child := item.get_first_child()
		while child != null:
			result.append([child.get_text(0), child.get_text(1), child.get_text(2)])
			child = child.get_next()
		item = item.get_next()
	return result


## Test hook: refreshes now (what the timer does every [constant POLL_SECONDS]).
func debug_refresh_for_tests() -> void:
	refresh(false)
