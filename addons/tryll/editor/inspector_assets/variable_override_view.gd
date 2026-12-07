# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends VBoxContainer
## The [code]Variable Overrides[/code] foldout of the agent inspector (spec 04 7.14, Unity
## [code]TryllAgentComponentEditor.DrawVariableOverridesSection[/code]).
##
## One row per named declaration of the node's workflow: [code][checkbox] [name] [value][/code]. An
## unticked row shows the declaration's initial value read-only (a StringSet as comma-joined text, or
## [code](empty set)[/code]); the first tick adds a sparse override seeded from the declaration; a
## ticked row edits the override's value (a StringSet one item per line, on its own row). Existing
## entries are kept in step with their declaration (re-seeded on type drift, name synced) each time the
## view is built; such a sync is committed as its own undo step, so the resource is marked edited and
## the fix is saved. Below, a folded [code]Stale / legacy overrides (n)[/code] section lists the entries
## that match no declaration, each with [code]Remove[/code], plus
## [code]Remove all stale / legacy overrides[/code].
## [br][br]
## Every change is one undo step on the node. After it the row is pushed to the live agent the editor
## hosts for the node ([code]variable_override_list.gd apply_effective_value[/code]) and the status line
## says what happened (or [code]No live agent — override saved for next CreateAgent.[/code]); the
## node's [code]apply_variable_overrides_to_live_agent()[/code] is called as the runtime contract asks.

const Overrides := preload("res://addons/tryll/editor/inspector_assets/variable_override_list.gd")
const Util := preload("res://addons/tryll/editor/inspector_assets/tryll_asset_inspector_util.gd")
const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")

## Foldout title.
const TITLE := "Variable Overrides"
## Foldout tooltip (Unity wording, with "Play Mode" read as a running game).
const TOOLTIP := "Check a variable to override its initial value for this agent instance. While an agent is live (a running game or Tryll Chat), edits update the local mirror and flush before the next Send/Resume/ChangeParams (or use Flush Now)."
## Info when the workflow declares no variables.
const NO_VARIABLES := "No variables declared. Add them on the Workflow."
## Stale foldout title (%d = count).
const STALE_TITLE := "Stale / legacy overrides (%d)"
## Warning inside the stale foldout.
const STALE_WARNING := "These serialized overrides no longer match a declared variable (renamed/removed) or are duplicate names. They are ignored at CreateAgent. Remove them to clean up."
## Per-entry remove button.
const REMOVE_TEXT := "Remove"
## Remove-all button.
const REMOVE_ALL_TEXT := "Remove all stale / legacy overrides"
## Status store key of this view.
const STATUS_KEY := "variable_overrides"
## Width of a row's name column (unscaled px).
const NAME_WIDTH := 120.0
## Lines of a StringSet editor.
const SET_LINES := 3

static var _folds: Dictionary = {}

var _node: Node = null
var _ctx: Object = null
var _body: VBoxContainer = null
var _status: PanelContainer = null
var _header: Button = null


## Builds the view for the agent [param node]; [param ctx] is the editor context (live agent lookup).
func setup(node: Node, ctx: Object) -> void:
	_node = node
	_ctx = ctx
	name = "TryllVariableOverrides"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_header = _fold_button(TITLE, _fold_key("main"), true)
	_header.name = "VariableOverridesFoldout"
	_header.tooltip_text = TOOLTIP
	add_child(_header)
	_body = VBoxContainer.new()
	_body.name = "Body"
	add_child(_body)
	_header.toggled.connect(func(pressed: bool) -> void: _body.visible = pressed)
	_body.visible = _header.button_pressed
	var watcher := Util.watch(_value_signature, _on_values_changed)
	add_child(watcher)
	rebuild()


## Rebuilds the rows from the node's workflow and overrides.
func rebuild() -> void:
	if _body == null:
		return
	for child: Node in _body.get_children():
		_body.remove_child(child)
		child.queue_free()
	var declared := Overrides.resolve_declared(_node)
	var overrides: Array = _overrides()
	var named := 0
	for decl: Variant in declared:
		if not (decl is TryllVariableDecl) or (decl as TryllVariableDecl).var_name.is_empty():
			continue
		named += 1
		var index := Overrides.find_first_override_index(overrides, (decl as TryllVariableDecl).var_name)
		if index >= 0:
			# A committed change (one undo step) marks the resource edited, so the sync is saved; the
			# next rebuild finds nothing to change.
			Util.commit(Overrides.UNDO_SYNC_OVERRIDE, Overrides.sync_changes(overrides[index], decl), _node)
		_body.add_child(_declaration_row(decl, overrides[index] if index >= 0 else null))
	if named == 0:
		_body.add_child(Util.message_box(NO_VARIABLES, Util.Severity.INFO, "NoVariables"))
	_add_stale_section(overrides, declared)
	var status := Util.get_status(_node, STATUS_KEY)
	_status = Util.message_box(str(status["text"]), int(status["severity"]), "OverrideStatus")
	_body.add_child(_status)


## Ticks or unticks the row of [param decl] (creating the seeded entry on the first tick).
func set_enabled(decl: TryllVariableDecl, enabled: bool) -> void:
	var overrides: Array = _overrides()
	var index := Overrides.find_first_override_index(overrides, decl.var_name)
	var entry: TryllVariableOverride = null
	if index < 0:
		if not enabled:
			return
		entry = Overrides.seeded_override(decl)
		entry.enabled = true
		var grown := overrides.duplicate()
		grown.append(entry)
		Util.commit(Overrides.UNDO_EDIT_OVERRIDE, [Util.change(_node, "variable_overrides", grown)], _node, [_node])
	else:
		entry = overrides[index]
		Util.commit(Overrides.UNDO_EDIT_OVERRIDE, [Util.change(entry, "enabled", enabled)], _node, [_node])
	_after_edit(decl, entry)


## Sets [param field] of the value of [param entry] (the override of [param decl]) to [param value].
func set_value(decl: TryllVariableDecl, entry: TryllVariableOverride, field: String, value: Variant) -> void:
	if entry == null or entry.value == null:
		return
	Util.commit(Overrides.UNDO_EDIT_OVERRIDE, [Util.change(entry.value, field, value)], _node, [])
	_after_edit(decl, entry)


## Removes the override at [param index] (the stale foldout's [code]Remove[/code]).
func remove_entry(index: int) -> void:
	var reduced := Overrides.without_indices(_overrides(), PackedInt32Array([index]))
	Util.commit(Overrides.UNDO_REMOVE_STALE, [Util.change(_node, "variable_overrides", reduced)], _node, [_node])


## Removes every stale / legacy override in one undo step.
func remove_all_stale() -> void:
	var overrides := _overrides()
	var legacy := Overrides.collect_legacy_indices(overrides, Overrides.resolve_declared(_node))
	if legacy.is_empty():
		return
	var reduced := Overrides.without_indices(overrides, legacy)
	Util.commit(Overrides.UNDO_REMOVE_STALE, [Util.change(_node, "variable_overrides", reduced)], _node, [_node])


## The status line shown (tests).
func status_text() -> String:
	return Util.message_text(_status)


func _overrides() -> Array:
	var list: Variant = _node.get(&"variable_overrides") if _node != null else null
	return list if list is Array else []


func _after_edit(decl: TryllVariableDecl, entry: TryllVariableOverride) -> void:
	if _node == null or not is_instance_valid(_node):
		return
	if _node.has_method(&"apply_variable_overrides_to_live_agent"):
		_node.call(&"apply_variable_overrides_to_live_agent")
	var live := Util.live_agent_of(_ctx, _node)
	var enabled := entry != null and entry.enabled
	if live == null:
		Util.set_status(_node, STATUS_KEY, Overrides.no_agent_status(), Util.Severity.INFO)
	else:
		var vars: Object = live.get(&"variables")
		var err := Overrides.apply_effective_value(vars, decl, entry.value if entry != null else null, enabled)
		if err.is_ok():
			var preview := Overrides.format_value_preview(entry.value if enabled else decl)
			Util.set_status(_node, STATUS_KEY, Overrides.applied_status(decl.var_name, preview, enabled), Util.Severity.INFO)
			var dirty := vars != null and vars.has_method(&"is_dirty") and bool(vars.call(&"is_dirty"))
			TryllLog.info("VariableOverrides: staged '%s'=%s (enabled=%s, dirty=%s). Flush on next Send/Resume/ChangeParams or Flush Now."
					% [decl.var_name, preview, enabled, dirty])
		else:
			Util.set_status(_node, STATUS_KEY, Overrides.failed_status(err), Util.Severity.ERROR)
			TryllLog.warning("VariableOverrides: apply '%s' failed: %s %s" % [decl.var_name, err.get_code_name(), err.message])
	var status := Util.get_status(_node, STATUS_KEY)
	Util.set_message(_status, str(status["text"]), int(status["severity"]))


# ── Rows ────────────────────────────────────────────────────────────────────

func _declaration_row(decl: TryllVariableDecl, entry: TryllVariableOverride) -> Control:
	var enabled := entry != null and entry.enabled
	var box := VBoxContainer.new()
	box.name = "Row_" + decl.var_name
	var row := HBoxContainer.new()
	row.name = "Line"
	box.add_child(row)
	var check := CheckBox.new()
	check.name = "Enabled"
	check.button_pressed = enabled
	check.toggled.connect(func(pressed: bool) -> void: set_enabled(decl, pressed))
	row.add_child(check)
	var label := Label.new()
	label.name = "VarName"
	label.text = decl.var_name
	label.tooltip_text = "Type: %s" % TryllVariableDecl.type_display_name(decl.type)
	label.mouse_filter = Control.MOUSE_FILTER_STOP
	label.custom_minimum_size.x = TryllTheme.px(NAME_WIDTH)
	label.clip_text = true
	row.add_child(label)
	var source := entry.value if enabled and entry.value != null else decl
	var on_commit := func(field: String, value: Variant) -> void: set_value(decl, entry, field, value)
	var value := _value_control(source, decl.type, enabled, on_commit)
	if decl.type == TryllVariableDecl.TYPE_STRING_SET and enabled:
		box.add_child(value)
	else:
		row.add_child(value)
	return box


## A value control for [param source] of [param type]; editable ones call [param on_commit] with
## [code](field, value)[/code].
static func _value_control(source: TryllVariableDecl, type: int, editable: bool, on_commit: Callable) -> Control:
	var field := Overrides.value_field_of(type)
	match type:
		TryllVariableDecl.TYPE_BOOL:
			var check := CheckBox.new()
			check.name = "Value"
			check.button_pressed = source.bool_value
			check.disabled = not editable
			check.toggled.connect(func(pressed: bool) -> void: on_commit.call(field, pressed))
			return check
		TryllVariableDecl.TYPE_STRING_SET:
			if not editable:
				var preview := Label.new()
				preview.name = "Value"
				preview.text = Overrides.format_string_set_preview(source.string_set_value)
				preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				preview.clip_text = true
				TryllTheme.style_label(preview, TryllTheme.dim())
				return preview
			var text := TextEdit.new()
			text.name = "Value"
			text.text = "\n".join(source.string_set_value)
			text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			text.custom_minimum_size.y = TryllTheme.px(TryllTheme.LINE_H * SET_LINES + 8.0)
			text.focus_exited.connect(func() -> void:
				on_commit.call(field, _set_from_text(text.text)))
			return text
	var edit := LineEdit.new()
	edit.name = "Value"
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.editable = editable
	match type:
		TryllVariableDecl.TYPE_INT:
			edit.text = str(source.int_value)
		TryllVariableDecl.TYPE_FLOAT:
			edit.text = Overrides.VoiceValidator.format_number(source.float_value)
		_:
			edit.text = source.string_value
	var commit_text := func(text: String) -> void:
		match type:
			TryllVariableDecl.TYPE_INT:
				if text.strip_edges().is_valid_int():
					on_commit.call(field, text.strip_edges().to_int())
				else:
					edit.text = str(source.int_value)
			TryllVariableDecl.TYPE_FLOAT:
				if text.strip_edges().is_valid_float():
					on_commit.call(field, text.strip_edges().to_float())
				else:
					edit.text = Overrides.VoiceValidator.format_number(source.float_value)
			_:
				on_commit.call(field, text)
	edit.text_submitted.connect(commit_text)
	edit.focus_exited.connect(func() -> void: commit_text.call(edit.text))
	return edit


## One string per non-empty line of [param text], in order, without duplicates.
static func _set_from_text(text: String) -> PackedStringArray:
	var result := PackedStringArray()
	for line: String in text.split("\n"):
		var item := line.strip_edges()
		if not item.is_empty() and not result.has(item):
			result.append(item)
	return result


# ── Stale entries ───────────────────────────────────────────────────────────

func _add_stale_section(overrides: Array, declared: Array) -> void:
	var legacy := Overrides.collect_legacy_indices(overrides, declared)
	if legacy.is_empty():
		return
	var section := VBoxContainer.new()
	section.name = "StaleOverrides"
	var header := _fold_button(STALE_TITLE % legacy.size(), _fold_key("stale"), false)
	header.name = "StaleFoldout"
	section.add_child(header)
	var content := VBoxContainer.new()
	content.name = "Content"
	content.visible = header.button_pressed
	header.toggled.connect(func(pressed: bool) -> void: content.visible = pressed)
	section.add_child(content)
	content.add_child(Util.message_box(STALE_WARNING, Util.Severity.WARNING, "StaleWarning"))
	for index: int in legacy:
		content.add_child(_stale_row(index, overrides[index] as TryllVariableOverride, declared))
	var remove_all := Button.new()
	remove_all.name = "RemoveAllStale"
	remove_all.text = REMOVE_ALL_TEXT
	remove_all.pressed.connect(remove_all_stale)
	content.add_child(remove_all)
	_body.add_child(section)


func _stale_row(index: int, entry: TryllVariableOverride, declared: Array) -> Control:
	var box := VBoxContainer.new()
	box.name = "StaleEntry%d" % index
	var line := HBoxContainer.new()
	box.add_child(line)
	if entry != null:
		var declared_type := Overrides.declared_type_of(declared, entry.var_name)
		if declared_type >= 0 and entry.value != null and entry.value.type != declared_type:
			Util.commit(Overrides.UNDO_SYNC_TYPE, [Util.change(entry.value, "type", declared_type)], _node)
		var check := CheckBox.new()
		check.name = "Enabled"
		check.button_pressed = entry.enabled
		check.toggled.connect(func(pressed: bool) -> void:
			Util.commit(Overrides.UNDO_EDIT_OVERRIDE, [Util.change(entry, "enabled", pressed)], _node, [_node]))
		line.add_child(check)
		var stale := Overrides.is_stale(entry, declared)
		var label := Label.new()
		label.name = "NameLabel"
		label.text = "Name (stale)" if stale else "Name"
		line.add_child(label)
		var name_edit := LineEdit.new()
		name_edit.name = "VarName"
		name_edit.text = entry.var_name
		name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_edit.text_submitted.connect(func(text: String) -> void:
			Util.commit(Overrides.UNDO_EDIT_OVERRIDE, [Util.change(entry, "var_name", text)], _node, [_node]))
		line.add_child(name_edit)
		if stale:
			label.modulate.a = 0.5
			name_edit.modulate.a = 0.5
		if entry.value != null:
			var type_row := HBoxContainer.new()
			var type_label := Label.new()
			type_label.text = "Type (declared)"
			type_label.custom_minimum_size.x = TryllTheme.px(NAME_WIDTH)
			type_row.add_child(type_label)
			var type_value := Label.new()
			type_value.name = "Type"
			type_value.text = TryllVariableDecl.type_display_name(entry.value.type)
			TryllTheme.style_label(type_value, TryllTheme.dim())
			type_row.add_child(type_value)
			box.add_child(type_row)
			var value_row := HBoxContainer.new()
			var value_label := Label.new()
			value_label.text = "Value"
			value_label.custom_minimum_size.x = TryllTheme.px(NAME_WIDTH)
			value_row.add_child(value_label)
			var value_entry := entry
			value_row.add_child(_value_control(entry.value, entry.value.type, entry.enabled,
					func(field: String, value: Variant) -> void:
						Util.commit(Overrides.UNDO_EDIT_OVERRIDE, [Util.change(value_entry.value, field, value)], _node, [])))
			box.add_child(value_row)
	else:
		var empty := Label.new()
		empty.text = "(empty entry)"
		TryllTheme.style_label(empty, TryllTheme.dim())
		empty.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(empty)
	var remove := Button.new()
	remove.name = "Remove"
	remove.text = REMOVE_TEXT
	remove.pressed.connect(func() -> void: remove_entry(index))
	line.add_child(remove)
	return box


# ── Folding and refresh ─────────────────────────────────────────────────────

func _fold_key(part: String) -> String:
	return "%d:%s" % [_node.get_instance_id() if _node != null else 0, part]


static func _fold_button(text: String, key: String, default_open: bool) -> Button:
	var button := Button.new()
	button.toggle_mode = true
	button.flat = true
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.button_pressed = bool(_folds.get(key, default_open))
	button.text = ("▾ " if button.button_pressed else "▸ ") + text
	button.toggled.connect(func(pressed: bool) -> void:
		_folds[key] = pressed
		button.text = ("▾ " if pressed else "▸ ") + text)
	return button


# Values of every override entry: an undo of a value edit changes it without rebuilding the inspector.
func _value_signature() -> Array:
	var signature: Array = []
	for item: Variant in _overrides():
		var entry := item as TryllVariableOverride
		if entry == null or entry.value == null:
			signature.append(null)
			continue
		signature.append([entry.value.int_value, entry.value.float_value, entry.value.string_value,
				entry.value.bool_value, PackedStringArray(entry.value.string_set_value)])
	return signature


func _on_values_changed() -> void:
	var focus := get_viewport().gui_get_focus_owner() if get_viewport() != null else null
	if focus != null and is_ancestor_of(focus):
		return
	rebuild()


## Test view: [code]{rows: {name: {enabled, value_text, editable}}, stale_count, no_variables, status}[/code].
func debug_snapshot() -> Dictionary:
	var rows := {}
	var stale_count := 0
	var no_variables := false
	for child: Node in _body.get_children():
		if child.is_queued_for_deletion():
			continue
		if child.name.begins_with("Row_"):
			var check := child.find_child("Enabled", true, false) as CheckBox
			var value := child.find_child("Value", true, false)
			rows[str(child.name).trim_prefix("Row_")] = {
				"enabled": check.button_pressed if check != null else false,
				"value_text": _control_text(value),
				"editable": _control_editable(value),
			}
		elif child.name == "StaleOverrides":
			var content := child.get_node_or_null(^"Content")
			if content != null:
				for row: Node in content.get_children():
					if row.name.begins_with("StaleEntry"):
						stale_count += 1
		elif child.name == "NoVariables":
			no_variables = (child as Control).visible
	return {"rows": rows, "stale_count": stale_count, "no_variables": no_variables, "status": status_text()}


static func _control_text(control: Node) -> String:
	if control is LineEdit:
		return (control as LineEdit).text
	if control is TextEdit:
		return (control as TextEdit).text
	if control is Label:
		return (control as Label).text
	if control is CheckBox:
		return "true" if (control as CheckBox).button_pressed else "false"
	return ""


static func _control_editable(control: Node) -> bool:
	if control is LineEdit:
		return (control as LineEdit).editable
	if control is TextEdit:
		return (control as TextEdit).editable
	if control is CheckBox:
		return not (control as CheckBox).disabled
	return false
