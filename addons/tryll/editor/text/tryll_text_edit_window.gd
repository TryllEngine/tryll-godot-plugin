# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends MarginContainer
## Content of the Text Edit window (spec 05 section 9, Unity [code]TryllTextEditWindow[/code]).
##
## A large wrapped editor for one string property that a Tryll property editor shows (a system prompt,
## a template). The feature registers it as window [code]text_edit[/code] (min 360x240, first open
## 720x560); the [code]text_edit[/code] service opens or retargets the one window with
## [code]open(object, property, field)[/code]. Layout: a 14 px heading with the field name, a dim line
## with the owner's name, then the [TextEdit] filling the window. The window title is
## [code]Edit <field>[/code] ([code]TEXT_EDITOR_TITLE[/code] of the UI contract).
## [br][br]
## Every keystroke writes the property through [member undo_redo] in one action named like the window
## title with [constant UndoRedo.MERGE_ENDS], so a typing burst is one undo step and the inspector sees
## each change. The window pulls the value every [constant PULL_SECONDS] seconds and after every
## [signal EditorUndoRedoManager.version_changed], so edits made in the inspector (or an undo) flow
## back. When the object was freed or the property no longer exists, the editor hides and
## [code]TEXT_EDITOR_GONE[/code] shows instead. The target object is held weakly.
## [br][br]
## Without [member undo_redo] (tests, a missing editor) writes go straight to the object.

const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const TextStyle := preload("res://addons/tryll/editor/text/tryll_text_style.gd")
const Context := preload("res://addons/tryll/editor/inspector/tryll_inspector_context.gd")

## Seconds between two pulls of the property value.
const PULL_SECONDS := 0.25
## Name of the text editor control (tests).
const NAME_TEXT := "TextEditText"
## Name of the "gone" label (tests).
const NAME_GONE := "TextEditGone"

## The [EditorUndoRedoManager] that records the writes; null writes directly.
var undo_redo: Object = null:
	set(value):
		_disconnect_undo()
		undo_redo = value
		_connect_undo()

var _target: WeakRef = null
var _target_id: int = 0
var _path: String = ""
var _field: String = ""
var _heading: Label
var _owner: Label
var _gone: Label
var _text: TextEdit
var _timer: Timer
var _updating: bool = false


func _init() -> void:
	name = "TryllTextEdit"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override(&"margin_left", TryllTheme.pxi(12.0))
	add_theme_constant_override(&"margin_right", TryllTheme.pxi(12.0))
	add_theme_constant_override(&"margin_top", TryllTheme.pxi(10.0))
	add_theme_constant_override(&"margin_bottom", TryllTheme.pxi(10.0))
	var body := VBoxContainer.new()
	body.name = "Body"
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(body)
	_heading = Label.new()
	_heading.name = "Heading"
	body.add_child(_heading)
	_owner = Label.new()
	_owner.name = "Owner"
	_owner.clip_text = true
	body.add_child(_owner)
	_gone = Label.new()
	_gone.name = NAME_GONE
	_gone.text = Contract.TEXT_EDITOR_GONE
	_gone.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_gone.visible = false
	body.add_child(_gone)
	_text = TextEdit.new()
	_text.name = NAME_TEXT
	_text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_text.text_changed.connect(func() -> void: _push(_text.text))
	body.add_child(_text)
	_timer = Timer.new()
	_timer.name = "Pull"
	_timer.wait_time = PULL_SECONDS
	_timer.autostart = true
	_timer.timeout.connect(pull)
	add_child(_timer)
	_restyle()


func _enter_tree() -> void:
	TryllTheme.connect_host_colors(_restyle)
	_connect_undo()
	_restyle()
	pull()


func _exit_tree() -> void:
	TryllTheme.disconnect_host_colors(_restyle)
	_disconnect_undo()


## Window hook: [param args] [code]{object, property, field}[/code] retargets the editor.
func on_window_opened(args: Dictionary) -> void:
	if args.has("object"):
		retarget(args.get("object"), str(args.get("property", "")), str(args.get("field", "")))
	if _text.visible:
		_text.grab_focus()


## Shows [param property_path] of [param object] (a property name, or a [code]a:b[/code] path for
## [method Object.get_indexed]) under the heading [param field] (the nicified property name when empty).
func retarget(object: Object, property_path: String, field: String = "") -> void:
	_target = weakref(object) if object != null else null
	_target_id = object.get_instance_id() if object != null else 0
	_path = property_path
	_field = field if not field.is_empty() else TryllNaming.nicify(property_path.get_slice(":", property_path.get_slice_count(":") - 1))
	pull()
	# A new target starts with an empty local history (pull() only clears when it overwrites).
	_text.clear_undo_history()


## The window title for [param field]: [code]Edit <field>[/code].
static func title_for(field: String) -> String:
	return Contract.TEXT_EDITOR_TITLE.replace("{field}", field)


## The name shown under the heading for [param object]: a node's name, a saved resource's file name, a
## resource name, the owning workflow node's name for params, else the class name.
static func owner_name(object: Object) -> String:
	if object == null:
		return ""
	if object is Node:
		return str((object as Node).name)
	if object is Resource:
		var resource := object as Resource
		if not resource.resource_path.is_empty() and not resource.resource_path.contains("::"):
			return resource.resource_path.get_file().get_basename()
		if not resource.resource_name.is_empty():
			return resource.resource_name
	var node := Context.owner_node(object)
	if node != null and not node.node_name.is_empty():
		return node.node_name
	var script := object.get_script() as Script
	if script != null and not str(script.get_global_name()).is_empty():
		return str(script.get_global_name())
	return object.get_class()


## The edited object, or null when it was freed.
func get_target() -> Object:
	if _target == null:
		return null
	var held: Variant = _target.get_ref()
	return held as Object if held is Object and is_instance_valid(held) else null


## True while the target exists and still has the property.
func is_live() -> bool:
	var object := get_target()
	if object == null or _path.is_empty():
		return false
	var base := _path.get_slice(":", 0)
	for entry: Dictionary in object.get_property_list():
		if str(entry.get("name", "")) == base:
			var value: Variant = object.get_indexed(NodePath(_path))
			return value == null or value is String or value is StringName
	return false


## Reads the property into the editor (and the heading, owner and title).
func pull() -> void:
	if _text == null:
		return
	var live := is_live()
	_heading.text = _field
	var object := get_target()
	_owner.text = owner_name(object)
	_gone.visible = not live
	_text.visible = live
	var parent_window := get_parent() as Window
	if parent_window != null:
		parent_window.title = title_for(_field)
	if not live:
		return
	var value := _value()
	if _text.text != value:
		_updating = true
		var caret_line := _text.get_caret_line()
		var caret_column := _text.get_caret_column()
		_text.text = value
		# Assigning text is an undoable TextEdit step; a pulled value must not be undoable to "" or a stale value.
		_text.clear_undo_history()
		_text.set_caret_line(mini(caret_line, _text.get_line_count() - 1))
		_text.set_caret_column(caret_column)
		_updating = false


func _value() -> String:
	var object := get_target()
	if object == null:
		return ""
	var value: Variant = object.get_indexed(NodePath(_path))
	return "" if value == null else str(value)


func _push(value: String) -> void:
	if _updating or not is_live():
		return
	var object := get_target()
	var old := _value()
	if old == value:
		return
	var ur := undo_redo
	if ur == null or not is_instance_valid(ur):
		object.set_indexed(NodePath(_path), value)
		return
	ur.call(&"create_action", title_for(_field), UndoRedo.MERGE_ENDS)
	if _path.contains(":"):
		ur.call(&"add_do_method", object, &"set_indexed", NodePath(_path), value)
		ur.call(&"add_undo_method", object, &"set_indexed", NodePath(_path), old)
	else:
		ur.call(&"add_do_property", object, StringName(_path), value)
		ur.call(&"add_undo_property", object, StringName(_path), old)
	ur.call(&"commit_action")


func _connect_undo() -> void:
	if undo_redo != null and is_instance_valid(undo_redo) and undo_redo.has_signal(&"version_changed"):
		if not undo_redo.is_connected(&"version_changed", pull):
			undo_redo.connect(&"version_changed", pull)


func _disconnect_undo() -> void:
	if undo_redo != null and is_instance_valid(undo_redo) and undo_redo.has_signal(&"version_changed"):
		if undo_redo.is_connected(&"version_changed", pull):
			undo_redo.disconnect(&"version_changed", pull)


func _restyle() -> void:
	if _heading == null:
		return
	TryllTheme.style_label(_heading, TryllTheme.txt(), TextStyle.HEADING_SIZE, true)
	TryllTheme.style_label(_owner, TryllTheme.dim())
	TryllTheme.style_label(_gone, TryllTheme.dim())
	add_theme_constant_override(&"margin_left", TryllTheme.pxi(12.0))
	add_theme_constant_override(&"margin_right", TryllTheme.pxi(12.0))


# ── Test surface ────────────────────────────────────────────────────────────

## Test view: [code]{heading, owner, gone, text, title, live}[/code].
func debug_snapshot() -> Dictionary:
	return {
		"heading": _heading.text,
		"owner": _owner.text,
		"gone": _gone.visible,
		"text": _text.text if _text.visible else "",
		"title": title_for(_field),
		"live": is_live(),
	}


## The editor's text.
func debug_text() -> String:
	return _text.text


## True while the "gone" text shows.
func debug_gone_visible() -> bool:
	return _gone.visible


## Test hook: what a keystroke does when the editor holds [param value].
func debug_type_for_tests(value: String) -> void:
	_updating = true
	_text.text = value
	_updating = false
	_push(value)


## Test hook: pulls the value now (what the timer does every [constant PULL_SECONDS]).
func debug_pull_for_tests() -> void:
	pull()
