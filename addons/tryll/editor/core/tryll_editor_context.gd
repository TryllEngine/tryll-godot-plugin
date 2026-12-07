# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Registry the Tryll editor features plug into (one per editor plugin instance).
##
## [code]plugin.gd[/code] creates the context and passes it to every feature's
## [code]setup(ctx)[/code]. Features register menu items, docks, windows and services
## here instead of talking to the [EditorPlugin] directly, so that one table drives the
## three menu entry points (Project > Tools > Tryll, the toolbar "Tryll" button and the
## command palette) and so that [method dispose] can remove everything on plugin unload.
##
## Docks are [EditorDock]s built lazily: the content factory runs the first time the dock
## becomes visible. The content may implement [code]on_dock_opened()[/code] and
## [code]on_dock_closed()[/code] (sessions start and stop there) and
## [code]on_open_args(args: Dictionary)[/code]. Windows are [Window]s under the editor
## base control; their content may implement [code]on_window_opened(args: Dictionary)[/code]
## and [code]on_window_closed()[/code].

## Fixed order of the menu ids; [code]-[/code] is a separator, [code]developer[/code] the
## Developer submenu. Registered ids that are not listed follow in registration order.
const MENU_ORDER: PackedStringArray = [
	"welcome", "help", "logs", "-",
	"chat", "models", "memory", "knowledge", "agent_log", "dialog_lab", "workflow", "-",
	"settings", "-",
	"developer",
]
## The Developer submenu exists only when this folder exists (it is excluded from releases).
const DEVELOPER_DIR := "res://addons/tryll/editor/developer/"
## Menu ids [code]developer[/code] and [code]developer/<name>[/code] go into the Developer submenu.
const DEVELOPER_ID := "developer"
const DEVELOPER_LABEL := "Developer"
const MENU_TITLE := "Tryll"
const PALETTE_PREFIX := "tryll/"
const PALETTE_LABEL_PREFIX := "Tryll: "
const ICON_PATH := "res://addons/tryll/icons/tryll.svg"
const DOCK_LAYOUT_KEY_PREFIX := "tryll_"
const SESSION_META := &"tryll_editor_session"

## The Tryll [EditorPlugin]: for [method EditorPlugin.get_undo_redo] and the
## [code]add_*_plugin[/code] calls a feature needs beyond the helpers below.
var plugin: EditorPlugin

## Editor-session state shared by all features: survives plugin script reloads, lost on
## editor restart. Stored as an [Engine] meta value.
var session: Dictionary:
	get:
		if not Engine.has_meta(SESSION_META):
			Engine.set_meta(SESSION_META, {})
		return Engine.get_meta(SESSION_META)

var _menu_items: Dictionary = {}       # id -> {label, callable, check, checked, seq}
var _seq_to_id: Dictionary = {}        # popup item id (int) -> menu id
var _next_seq: int = 1
var _tool_popup: PopupMenu = null
var _toolbar_button: MenuButton = null
var _docks: Dictionary = {}            # id -> {dock, title, min_size, factory, content, open}
var _windows: Dictionary = {}          # id -> {window, title, min_size, initial_size, factory, content}
var _services: Dictionary = {}
var _inspector_plugins: Array[EditorInspectorPlugin] = []
var _export_plugins: Array[EditorExportPlugin] = []
var _debugger_plugins: Array[EditorDebuggerPlugin] = []
var _context_menu_plugins: Array[EditorContextMenuPlugin] = []
var _disposed: bool = false


func _init(p_plugin: EditorPlugin) -> void:
	plugin = p_plugin


# ── Menu ─────────────────────────────────────────────────────────────────────

## Adds (or updates) one menu item. It appears in Project > Tools > Tryll, in the
## toolbar "Tryll" menu and in the command palette as [code]Tryll: <label>[/code]
## (key [code]tryll/<id>[/code]). [param callable] takes no arguments. A [param check]
## item shows a check mark that [method set_menu_checked] controls.
func register_menu_item(id: String, label: String, callable: Callable, check: bool = false) -> void:
	if _disposed:
		return
	if id.is_empty() or id == "-":
		push_error("Tryll: invalid menu id '%s'." % id)
		return
	if _menu_items.has(id):
		_remove_palette_command(id)
		var item: Dictionary = _menu_items[id]
		item["label"] = label
		item["callable"] = callable
		item["check"] = check
	else:
		var seq := _next_seq
		_next_seq += 1
		_menu_items[id] = {"label": label, "callable": callable, "check": check, "checked": false, "seq": seq}
		_seq_to_id[seq] = id
	_add_palette_command(id)
	_ensure_menus()
	_rebuild_menus()


## Removes a menu item from all three entry points.
func unregister_menu_item(id: String) -> void:
	if not _menu_items.has(id):
		return
	_remove_palette_command(id)
	var item: Dictionary = _menu_items[id]
	_seq_to_id.erase(item["seq"])
	_menu_items.erase(id)
	_rebuild_menus()


## Sets the check mark of a [code]check[/code] item.
func set_menu_checked(id: String, on: bool) -> void:
	if not _menu_items.has(id):
		return
	var item: Dictionary = _menu_items[id]
	if bool(item["checked"]) == on:
		return
	item["checked"] = on
	_rebuild_menus()


## True when the item exists and is checked.
func is_menu_checked(id: String) -> bool:
	return _menu_items.has(id) and bool(_menu_items[id]["checked"])


# ── Docks ────────────────────────────────────────────────────────────────────

## Registers a lazy [EditorDock] (bottom slot by default, floatable, closable) and its
## menu item. [param factory] returns the content [Control]; it runs once, the first time
## the dock is visible. [param min_size] is in unscaled pixels. [param menu_label]
## defaults to [param title] without a leading "Tryll ".
func register_dock(id: String, title: String, min_size: Vector2, factory: Callable, menu_label: String = "") -> EditorDock:
	if _disposed:
		return null
	if _docks.has(id) or _windows.has(id):
		push_error("Tryll: the tool id '%s' is already registered." % id)
		return _docks[id]["dock"] if _docks.has(id) else null
	var dock := EditorDock.new()
	dock.name = "Tryll_" + id.to_pascal_case()
	dock.title = title
	dock.layout_key = DOCK_LAYOUT_KEY_PREFIX + id
	dock.default_slot = EditorDock.DOCK_SLOT_BOTTOM
	dock.available_layouts = EditorDock.DOCK_LAYOUT_HORIZONTAL | EditorDock.DOCK_LAYOUT_FLOATING
	dock.closable = true
	var icon := _icon()
	if icon != null:
		dock.dock_icon = icon
	_docks[id] = {
		"dock": dock, "title": title, "min_size": min_size, "factory": factory,
		"content": null, "open": false,
	}
	plugin.add_dock(dock)
	dock.visibility_changed.connect(_on_dock_visibility_changed.bind(id))
	dock.closed.connect(_on_dock_closed.bind(id))
	register_menu_item(id, menu_label if not menu_label.is_empty() else _default_menu_label(title), open.bind(id))
	# A dock restored visible by the saved editor layout gets no visibility change.
	_update_dock_state.call_deferred(id)
	return dock


## The [EditorDock] registered under [param id], or null.
func get_dock(id: String) -> EditorDock:
	return _docks[id]["dock"] if _docks.has(id) else null


# ── Windows ──────────────────────────────────────────────────────────────────

## Registers a lazy [Window] under the editor base control: non-exclusive, one instance,
## closing hides it. Sizes are in unscaled pixels; [param initial_size] is the size of the
## first open. [param factory] returns the content [Control]. A non-empty
## [param menu_label] also registers a menu item that opens the window.
func register_window(id: String, title: String, min_size: Vector2, initial_size: Vector2, factory: Callable, menu_label: String = "") -> void:
	if _disposed:
		return
	if _docks.has(id) or _windows.has(id):
		push_error("Tryll: the tool id '%s' is already registered." % id)
		return
	_windows[id] = {
		"window": null, "title": title, "min_size": min_size, "initial_size": initial_size,
		"factory": factory, "content": null,
	}
	if not menu_label.is_empty():
		register_menu_item(id, menu_label, open.bind(id))


# ── Open / close / query ─────────────────────────────────────────────────────

## Opens the dock or window [param id] (building it on first use) and brings it to the
## front. A non-empty [param args] goes to the content's [code]on_open_args(args)[/code]
## (docks) or [code]on_window_opened(args)[/code] (windows).
func open(id: String, args: Dictionary = {}) -> void:
	if _disposed:
		return
	if _docks.has(id):
		var entry: Dictionary = _docks[id]
		var dock: EditorDock = entry["dock"]
		dock.open()
		dock.make_visible()
		_update_dock_state(id)
		var content: Object = entry["content"]
		if not args.is_empty() and content != null and content.has_method(&"on_open_args"):
			content.call(&"on_open_args", args)
	elif _windows.has(id):
		_open_window(id, args)
	else:
		push_error("Tryll: unknown tool '%s'." % id)


## Closes the dock or hides the window [param id].
func close(id: String) -> void:
	if _docks.has(id):
		var dock: EditorDock = _docks[id]["dock"]
		dock.close()
		_update_dock_state(id)
	elif _windows.has(id):
		_close_window(id)


## True while the dock is visible or the window is shown.
func is_open(id: String) -> bool:
	if _docks.has(id):
		return bool(_docks[id]["open"])
	if _windows.has(id):
		var window: Window = _windows[id]["window"]
		return window != null and window.visible
	return false


## The content built by the factory of [param id]; null until it was first opened.
func get_content(id: String) -> Control:
	if _docks.has(id):
		return _docks[id]["content"]
	if _windows.has(id):
		return _windows[id]["content"]
	return null


# ── Services ─────────────────────────────────────────────────────────────────

## Publishes [param object] under [param service_name] for other features (null removes it).
## Names in use: prompts, licence, installer, update_check, install_telemetry, editor_client,
## server_restart, model_guard, welcome, settings, turn_inspector, dialog_lab, text_edit, text_check,
## agent_log_store.
func set_service(service_name: String, object: Object) -> void:
	if object == null:
		_services.erase(service_name)
	else:
		_services[service_name] = object


## The service published under [param service_name], or null. Consumers must accept null.
func get_service(service_name: String) -> Object:
	var object: Object = _services.get(service_name)
	if object != null and not is_instance_valid(object):
		_services.erase(service_name)
		return null
	return object


# ── Tracked editor plugins (removed by dispose) ──────────────────────────────

## Adds an inspector plugin that [method dispose] removes again.
func add_inspector_plugin(inspector_plugin: EditorInspectorPlugin) -> void:
	plugin.add_inspector_plugin(inspector_plugin)
	_inspector_plugins.append(inspector_plugin)


## Adds an export plugin that [method dispose] removes again.
func add_export_plugin(export_plugin: EditorExportPlugin) -> void:
	plugin.add_export_plugin(export_plugin)
	_export_plugins.append(export_plugin)


## Adds a debugger plugin that [method dispose] removes again.
func add_debugger_plugin(debugger_plugin: EditorDebuggerPlugin) -> void:
	plugin.add_debugger_plugin(debugger_plugin)
	_debugger_plugins.append(debugger_plugin)


## Adds a context-menu plugin for [param slot] that [method dispose] removes again.
func add_context_menu_plugin(slot: EditorContextMenuPlugin.ContextMenuSlot, menu_plugin: EditorContextMenuPlugin) -> void:
	plugin.add_context_menu_plugin(slot, menu_plugin)
	_context_menu_plugins.append(menu_plugin)


# ── Environment ──────────────────────────────────────────────────────────────

## True under [code]--headless[/code] (no real display: no modal dialogs, no drawing).
func is_headless() -> bool:
	return DisplayServer.get_name() == "headless"


## The editor display scale; multiply fixed pixel sizes by it.
func editor_scale() -> float:
	return EditorInterface.get_editor_scale()


# ── Teardown ─────────────────────────────────────────────────────────────────

## Removes everything this context registered. Called by plugin.gd after every
## feature's teardown; the context is unusable afterwards.
func dispose() -> void:
	if _disposed:
		return
	_disposed = true

	for id: String in _docks.keys():
		var entry: Dictionary = _docks[id]
		if bool(entry["open"]):
			entry["open"] = false
			_call_content(entry["content"], &"on_dock_closed")
		var dock: EditorDock = entry["dock"]
		if is_instance_valid(dock):
			if dock.visibility_changed.is_connected(_on_dock_visibility_changed):
				dock.visibility_changed.disconnect(_on_dock_visibility_changed)
			plugin.remove_dock(dock)
			dock.queue_free()
	_docks.clear()

	for id: String in _windows.keys():
		var entry: Dictionary = _windows[id]
		var window: Window = entry["window"]
		if window != null and is_instance_valid(window):
			if window.visible:
				window.hide()
				_call_content(entry["content"], &"on_window_closed")
			window.queue_free()
	_windows.clear()

	for id: String in _menu_items.keys():
		_remove_palette_command(id)
	_menu_items.clear()
	_seq_to_id.clear()
	if _tool_popup != null:
		plugin.remove_tool_menu_item(MENU_TITLE)
		if is_instance_valid(_tool_popup):
			_tool_popup.queue_free()
		_tool_popup = null
	if _toolbar_button != null:
		if is_instance_valid(_toolbar_button):
			plugin.remove_control_from_container(EditorPlugin.CONTAINER_TOOLBAR, _toolbar_button)
			_toolbar_button.queue_free()
		_toolbar_button = null

	for p: EditorInspectorPlugin in _inspector_plugins:
		plugin.remove_inspector_plugin(p)
	_inspector_plugins.clear()
	for p: EditorExportPlugin in _export_plugins:
		plugin.remove_export_plugin(p)
	_export_plugins.clear()
	for p: EditorDebuggerPlugin in _debugger_plugins:
		plugin.remove_debugger_plugin(p)
	_debugger_plugins.clear()
	for p: EditorContextMenuPlugin in _context_menu_plugins:
		plugin.remove_context_menu_plugin(p)
	_context_menu_plugins.clear()

	_services.clear()


# ── Internals: menus ─────────────────────────────────────────────────────────

func _ensure_menus() -> void:
	if _tool_popup == null:
		_tool_popup = PopupMenu.new()
		_tool_popup.name = "TryllToolsMenu"
		_tool_popup.id_pressed.connect(_on_menu_id_pressed)
		plugin.add_tool_submenu_item(MENU_TITLE, _tool_popup)
	if _toolbar_button == null:
		_toolbar_button = MenuButton.new()
		_toolbar_button.name = "TryllToolbarMenu"
		_toolbar_button.text = MENU_TITLE
		_toolbar_button.tooltip_text = "Tryll tools"
		_toolbar_button.switch_on_hover = true
		_toolbar_button.flat = true
		var icon := _icon()
		if icon != null:
			_toolbar_button.icon = icon
		_toolbar_button.get_popup().id_pressed.connect(_on_menu_id_pressed)
		plugin.add_control_to_container(EditorPlugin.CONTAINER_TOOLBAR, _toolbar_button)


func _rebuild_menus() -> void:
	if _tool_popup != null and is_instance_valid(_tool_popup):
		_fill_popup(_tool_popup)
	if _toolbar_button != null and is_instance_valid(_toolbar_button):
		_fill_popup(_toolbar_button.get_popup())


func _fill_popup(popup: PopupMenu) -> void:
	popup.clear(true)
	var groups := _menu_groups()
	var developer := _developer_ids()
	var first := true
	for group: PackedStringArray in groups:
		if not first:
			popup.add_separator()
		first = false
		for id: String in group:
			_add_menu_entry(popup, id)
	if not developer.is_empty():
		if not first:
			popup.add_separator()
		var submenu := PopupMenu.new()
		submenu.name = "TryllDeveloperMenu"
		submenu.id_pressed.connect(_on_menu_id_pressed)
		for id: String in developer:
			_add_menu_entry(submenu, id)
		popup.add_submenu_node_item(DEVELOPER_LABEL, submenu)


func _add_menu_entry(popup: PopupMenu, id: String) -> void:
	var item: Dictionary = _menu_items[id]
	var seq: int = item["seq"]
	if bool(item["check"]):
		popup.add_check_item(item["label"], seq)
		popup.set_item_checked(popup.get_item_index(seq), bool(item["checked"]))
	else:
		popup.add_item(item["label"], seq)


## Groups of ids in MENU_ORDER order (separators split groups), then the unlisted ids.
## Empty groups are dropped, so no separator is ever doubled or trailing.
func _menu_groups() -> Array[PackedStringArray]:
	var groups: Array[PackedStringArray] = []
	var current := PackedStringArray()
	var placed: Dictionary = {}
	for token: String in MENU_ORDER:
		if token == "-":
			if not current.is_empty():
				groups.append(current)
			current = PackedStringArray()
		elif token != DEVELOPER_ID and _menu_items.has(token):
			current.append(token)
			placed[token] = true
	if not current.is_empty():
		groups.append(current)
	var extras := PackedStringArray()
	for id: String in _ids_in_registration_order():
		if not placed.has(id) and not _is_developer_id(id):
			extras.append(id)
	if not extras.is_empty():
		groups.append(extras)
	return groups


func _developer_ids() -> PackedStringArray:
	var ids := PackedStringArray()
	if not DirAccess.dir_exists_absolute(DEVELOPER_DIR):
		return ids
	for id: String in _ids_in_registration_order():
		if _is_developer_id(id):
			ids.append(id)
	return ids


func _ids_in_registration_order() -> PackedStringArray:
	var seqs: Array = _seq_to_id.keys()
	seqs.sort()
	var ids := PackedStringArray()
	for seq: int in seqs:
		ids.append(_seq_to_id[seq])
	return ids


func _is_developer_id(id: String) -> bool:
	return id == DEVELOPER_ID or id.begins_with(DEVELOPER_ID + "/")


func _on_menu_id_pressed(seq: int) -> void:
	var id: String = _seq_to_id.get(seq, "")
	if id.is_empty() or not _menu_items.has(id):
		return
	var callable: Callable = _menu_items[id]["callable"]
	if callable.is_valid():
		callable.call()


func _add_palette_command(id: String) -> void:
	var item: Dictionary = _menu_items[id]
	var callable: Callable = item["callable"]
	EditorInterface.get_command_palette().add_command(PALETTE_LABEL_PREFIX + String(item["label"]), PALETTE_PREFIX + id, callable)


func _remove_palette_command(id: String) -> void:
	EditorInterface.get_command_palette().remove_command(PALETTE_PREFIX + id)


func _default_menu_label(title: String) -> String:
	return title.substr(6) if title.begins_with("Tryll ") else title


func _icon() -> Texture2D:
	if ResourceLoader.exists(ICON_PATH):
		return load(ICON_PATH) as Texture2D
	return null


# ── Internals: docks ─────────────────────────────────────────────────────────

func _on_dock_visibility_changed(id: String) -> void:
	_update_dock_state(id)


func _on_dock_closed(id: String) -> void:
	if not _docks.has(id):
		return
	var entry: Dictionary = _docks[id]
	if bool(entry["open"]):
		entry["open"] = false
		_call_content(entry["content"], &"on_dock_closed")


## Calls on_dock_opened / on_dock_closed only on a real change of state.
func _update_dock_state(id: String) -> void:
	if _disposed or not _docks.has(id):
		return
	var entry: Dictionary = _docks[id]
	var dock: EditorDock = entry["dock"]
	if not is_instance_valid(dock):
		return
	var visible := dock.is_visible_in_tree()
	if visible == bool(entry["open"]):
		return
	if visible:
		if entry["content"] == null:
			entry["content"] = _build_content(entry["factory"], entry["min_size"], id)
			if entry["content"] != null:
				dock.add_child(entry["content"])
		entry["open"] = true
		_call_content(entry["content"], &"on_dock_opened")
	else:
		entry["open"] = false
		_call_content(entry["content"], &"on_dock_closed")


# ── Internals: windows ───────────────────────────────────────────────────────

func _open_window(id: String, args: Dictionary) -> void:
	var entry: Dictionary = _windows[id]
	var window: Window = entry["window"]
	if window == null or not is_instance_valid(window):
		window = Window.new()
		window.name = "Tryll_" + id.to_pascal_case()
		window.title = entry["title"]
		window.exclusive = false
		window.transient = true
		window.visible = false
		var scale := editor_scale()
		var min_size: Vector2 = entry["min_size"]
		var initial_size: Vector2 = entry["initial_size"]
		window.min_size = Vector2i(min_size * scale)
		window.size = Vector2i(initial_size.max(min_size) * scale)
		window.close_requested.connect(_close_window.bind(id))
		var content := _build_content(entry["factory"], Vector2.ZERO, id)
		if content != null:
			content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			window.add_child(content)
		entry["window"] = window
		entry["content"] = content
		EditorInterface.get_base_control().add_child(window)
	if window.visible:
		window.grab_focus()
	else:
		window.popup_centered()
	_call_content(entry["content"], &"on_window_opened", [args])


func _close_window(id: String) -> void:
	if not _windows.has(id):
		return
	var entry: Dictionary = _windows[id]
	var window: Window = entry["window"]
	if window == null or not is_instance_valid(window) or not window.visible:
		return
	window.hide()
	_call_content(entry["content"], &"on_window_closed")


# ── Internals: shared ────────────────────────────────────────────────────────

func _build_content(factory: Callable, min_size: Vector2, id: String) -> Control:
	if not factory.is_valid():
		push_error("Tryll: the content factory of '%s' is not valid." % id)
		return null
	var built: Variant = factory.call()
	var content := built as Control
	if content == null:
		push_error("Tryll: the content factory of '%s' did not return a Control." % id)
		if built is Node and is_instance_valid(built):
			(built as Node).queue_free()
		return null
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	if min_size != Vector2.ZERO:
		content.custom_minimum_size = content.custom_minimum_size.max(min_size * editor_scale())
	return content


func _call_content(content: Object, method: StringName, args: Array = []) -> void:
	if content != null and is_instance_valid(content) and content.has_method(method):
		content.callv(method, args)
