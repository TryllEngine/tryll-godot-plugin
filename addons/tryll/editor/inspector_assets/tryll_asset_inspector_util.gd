# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Shared pieces of the asset and component inspectors (package E-inspector-assets, design 7.4).
##
## Headers and message boxes (Unity [code]LabelField(boldLabel)[/code] / [code]HelpBox[/code]) styled
## through [code]tryll_theme.gd[/code]; stock property editors created by hand
## ([method EditorInspector.instantiate_property_editor]) so a handler can relabel or move a field;
## one-step undo for edits that change several properties ([method commit]); a status store that
## survives the inspector rebuild an edit causes; the [code]tryll_asset_watch.gd[/code] poller; and the
## lookup of an editor-hosted live agent for a [code]TryllAgent[/code] node ([method live_agent_of]).

const TryllTheme := preload("res://addons/tryll/editor/ui/tryll_theme.gd")
const Issue := preload("res://addons/tryll/editor/graph_logic/tryll_validation_issue.gd")
const Undo := preload("res://addons/tryll/editor/inspector/tryll_inspector_undo.gd")
const Watch := preload("res://addons/tryll/editor/inspector_assets/tryll_asset_watch.gd")

## Message box severities (Unity [code]MessageType[/code] Info / Warning / Error).
enum Severity {
	## Neutral information.
	INFO = 0,
	## Something to fix; nothing fails yet.
	WARNING = 1,
	## Something that fails.
	ERROR = 2,
}

## Service that may host an editor-owned agent for a scene node (optional; see [method live_agent_of]).
const LIVE_AGENT_SERVICE := "chat"
## Method of [constant LIVE_AGENT_SERVICE]: [code]live_agent_for_node(node: Node) -> TryllAgentHandle[/code].
const LIVE_AGENT_METHOD := &"live_agent_for_node"
## Tolerance of the float default comparisons (Unity uses 0.0001 for the attribute coercion).
const FLOAT_TOLERANCE := 0.0001
## How many recently inspected agent nodes are remembered.
const MAX_RECENT_AGENTS := 8

## Test seam: when valid, [method live_agent_of] returns [code]debug_live_agent_for_tests.call(node)[/code].
static var debug_live_agent_for_tests: Callable = Callable()

static var _statuses: Dictionary = {}
static var _recent_agents: Array[WeakRef] = []
static var _instantiating: int = 0


# ── Controls ────────────────────────────────────────────────────────────────

## A bold section header (Unity [code]EditorGUILayout.LabelField(text, EditorStyles.boldLabel)[/code])
## named [code]TryllHeader<text without spaces>[/code].
static func header(text: String) -> Label:
	var label := Label.new()
	label.name = "TryllHeader" + text.replace(" ", "").replace("—", "")
	label.text = text
	TryllTheme.style_label(label, TryllTheme.txt(), 0.0, true)
	return label


## A message box (Unity [code]HelpBox[/code]) showing [param text] with [param severity]. Its label is
## the child [code]Text[/code]. Empty text hides the box.
static func message_box(text: String, severity: int, box_name: String = "TryllMessage") -> PanelContainer:
	var box := PanelContainer.new()
	box.name = box_name
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var label := Label.new()
	label.name = "Text"
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(label)
	set_message(box, text, severity)
	return box


## Sets the text and severity of a [method message_box]; empty text hides it.
static func set_message(box: PanelContainer, text: String, severity: int) -> void:
	if box == null or not is_instance_valid(box):
		return
	var label := box.get_node_or_null(^"Text") as Label
	if label == null:
		return
	label.text = text
	box.visible = not text.is_empty()
	box.set_meta(&"tryll_severity", severity)
	var fg: Color
	var fill: Color
	match severity:
		Severity.ERROR:
			fg = TryllTheme.err()
			fill = TryllTheme.err_bg()
		Severity.WARNING:
			fg = TryllTheme.warn()
			fill = TryllTheme.warn_bg()
		_:
			fg = TryllTheme.dim()
			fill = TryllTheme.panel2()
	TryllTheme.style_label(label, fg)
	box.add_theme_stylebox_override(&"panel", TryllTheme.flat_box(fill, TryllTheme.RADIUS_CARD, Color.TRANSPARENT, 0,Vector4(8, 5, 8, 5)))


## The text of a [method message_box] when it is shown, else [code]""[/code].
static func message_text(box: Control) -> String:
	if box == null or not is_instance_valid(box) or not box.visible:
		return ""
	var label := box.get_node_or_null(^"Text") as Label
	return label.text if label != null else ""


## A list of message boxes, one per validation issue (error or warning style).
static func issue_list(issues: Array, list_name: String) -> VBoxContainer:
	var list := VBoxContainer.new()
	list.name = list_name
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fill_issue_list(list, issues)
	return list


## Replaces the boxes of an [method issue_list] with [param issues]. Does nothing when the messages
## are unchanged.
static func fill_issue_list(list: Container, issues: Array) -> void:
	if list == null or not is_instance_valid(list):
		return
	var messages := PackedStringArray()
	for issue: Variant in issues:
		messages.append("%d|%s" % [int(issue.level), str(issue.message)])
	if list.has_meta(&"tryll_messages") and list.get_meta(&"tryll_messages") == messages:
		return
	list.set_meta(&"tryll_messages", messages)
	for child: Node in list.get_children():
		list.remove_child(child)
		child.queue_free()
	for issue: Variant in issues:
		var severity := Severity.ERROR if int(issue.level) == Issue.Level.ERROR else Severity.WARNING
		list.add_child(message_box(str(issue.message), severity, "Issue"))
	list.visible = not issues.is_empty()


## The texts shown by an [method issue_list] (tests).
static func issue_texts(list: Container) -> PackedStringArray:
	var result := PackedStringArray()
	if list == null or not is_instance_valid(list):
		return result
	for child: Node in list.get_children():
		if child.is_queued_for_deletion():
			continue
		var text := message_text(child as Control)
		if not text.is_empty():
			result.append(text)
	return result


## A new [code]tryll_asset_watch.gd[/code] poller.
static func watch(signature: Callable, on_changed: Callable, on_tick: Callable = Callable()) -> Control:
	var watcher: Control = Watch.new()
	watcher.set(&"signature", signature)
	watcher.set(&"on_changed", on_changed)
	watcher.set(&"on_tick", on_tick)
	return watcher


# ── Stock editors ───────────────────────────────────────────────────────────

## The [method Object.get_property_list] entry of [param property] on [param object], or an empty
## dictionary.
static func property_info(object: Object, property: String) -> Dictionary:
	if object == null:
		return {}
	for info: Dictionary in object.get_property_list():
		if str(info.get("name", "")) == property:
			return info
	return {}


## The editor Godot would build for [param property] on [param object], with [param hint] /
## [param hint_text] replacing the declared ones when [param hint] is not -1. Null when the property
## does not exist or this is not the editor.
## [br][br]
## [method EditorInspector.instantiate_property_editor] asks every inspector plugin again, the Tryll
## plugin included, and takes the first control a plugin has added during the current call. So:
## (1) while it runs, [method is_instantiating] is true and every handler of this package returns
## [code]true[/code] from [code]parse_property[/code] without adding anything, which lets the stock
## plugin answer; (2) a handler must create all its stock editors [b]before[/b] it adds any control in
## the same [code]parse_property[/code] / [code]parse_end[/code] call.
static func stock_editor(object: Object, property: String, hint: int = -1, hint_text: String = "") -> EditorProperty:
	if not Engine.is_editor_hint():
		return null
	var info := property_info(object, property)
	if info.is_empty():
		return null
	var used_hint: int = int(info.get("hint", PROPERTY_HINT_NONE)) if hint < 0 else hint
	var used_text: String = str(info.get("hint_string", "")) if hint < 0 else hint_text
	_instantiating += 1
	var editor := EditorInspector.instantiate_property_editor(object, int(info.get("type", TYPE_NIL)) as Variant.Type,
			property, used_hint as PropertyHint, used_text, int(info.get("usage", PROPERTY_USAGE_DEFAULT)), false)
	_instantiating -= 1
	return editor


## True while [method stock_editor] runs (handlers then step aside; see there).
static func is_instantiating() -> bool:
	return _instantiating > 0


## Adds [param editor] (from [method stock_editor]; null is skipped) for [param property] through
## [param plugin] under [param label] ([code]""[/code] = the capitalised property name; always explicit,
## because the inspector would otherwise give a moved editor the label of the property being parsed).
static func add_editor(plugin: Object, property: String, editor: EditorProperty, label: String = "") -> void:
	if editor == null or plugin == null:
		return
	plugin.call(&"add_property_editor", property, editor, false, label if not label.is_empty() else property.capitalize())


# ── Edits ───────────────────────────────────────────────────────────────────

## One entry of a change list for [method commit]: [param object].[param property] from its current
## value to [param new_value]. Applies nothing.
static func change(object: Object, property: String, new_value: Variant) -> Dictionary:
	return {"object": object, "property": property, "old_value": object.get(property), "new_value": new_value}


## Applies [param changes] ([code]{object, property, old_value, new_value}[/code]) as one undo step named
## [param action_name] in the history of [param context]. Each touched object and each of
## [param refresh] gets a deferred [method Object.notify_property_list_changed]. Without an editor
## undo manager the values are only set. Entries whose new value equals the old one are dropped.
## Returns false when nothing changed.
## [br][br]
## One action can only hold objects of one undo history (an unsaved resource belongs to the open
## scene's history, a node outside the edited scene to the global one). When [param context] is in
## another history than the changed objects, the first changed object becomes the context; a refresh
## object of another history is refreshed directly instead of through the action; and changes that
## span two histories are applied without an undo step.
static func commit(action_name: String, changes: Array[Dictionary], context: Object, refresh: Array = []) -> bool:
	var real: Array[Dictionary] = []
	for entry: Dictionary in changes:
		if not _same(entry["old_value"], entry["new_value"]):
			real.append(entry)
	if real.is_empty():
		return false
	var touched: Array[Object] = []
	for entry: Dictionary in real:
		if not touched.has(entry["object"]):
			touched.append(entry["object"])
	var in_action: Array = []
	var outside: Array[Object] = []
	var undoable := Engine.is_editor_hint() and EditorInterface.get_editor_undo_redo() != null
	if undoable:
		var manager := EditorInterface.get_editor_undo_redo()
		var history := manager.get_object_history_id(touched[0])
		for object: Object in touched:
			if manager.get_object_history_id(object) != history:
				undoable = false
		if undoable and (context == null or manager.get_object_history_id(context) != history):
			context = touched[0]
		for object: Variant in refresh:
			if not (object is Object and is_instance_valid(object)) or touched.has(object):
				continue
			if manager.get_object_history_id(object) == history:
				in_action.append(object)
			else:
				outside.append(object)
	for entry: Dictionary in real:
		(entry["object"] as Object).set(entry["property"], entry["new_value"])
	if undoable and Undo.commit(action_name, real, context, in_action):
		for object: Object in outside:
			object.call_deferred(&"notify_property_list_changed")
		return true
	for object: Variant in refresh:
		if object is Object and is_instance_valid(object) and not touched.has(object):
			touched.append(object)
	for object: Object in touched:
		if object is Resource:
			(object as Resource).emit_changed()
		object.call_deferred(&"notify_property_list_changed")
	return true


## True when two floats are equal within [constant FLOAT_TOLERANCE].
static func near(a: float, b: float) -> bool:
	return absf(a - b) <= FLOAT_TOLERANCE


static func _same(a: Variant, b: Variant) -> bool:
	if typeof(a) != typeof(b):
		if (a is int or a is float) and (b is int or b is float):
			return float(a) == float(b)
		return false
	if a is Object or b is Object:
		return is_same(a, b)
	return a == b


# ── Status store ────────────────────────────────────────────────────────────

## Remembers a status line for [param object] under [param key] (it outlives inspector rebuilds).
## Empty text clears it.
static func set_status(object: Object, key: String, text: String, severity: int = Severity.INFO) -> void:
	if object == null:
		return
	var id := "%d:%s" % [object.get_instance_id(), key]
	if text.is_empty():
		_statuses.erase(id)
	else:
		_statuses[id] = {"text": text, "severity": severity}


## The status of [param object] under [param key]: [code]{text, severity}[/code] (text
## [code]""[/code] when none).
static func get_status(object: Object, key: String) -> Dictionary:
	if object == null:
		return {"text": "", "severity": Severity.INFO}
	return _statuses.get("%d:%s" % [object.get_instance_id(), key], {"text": "", "severity": Severity.INFO})


## Forgets every status (tests).
static func clear_statuses() -> void:
	_statuses.clear()


# ── Context ─────────────────────────────────────────────────────────────────

## Remembers [param node] as a recently inspected agent node (owner lookups of override resources).
static func note_agent(node: Object) -> void:
	if node == null:
		return
	var kept: Array[WeakRef] = [weakref(node)]
	for ref: WeakRef in _recent_agents:
		var held: Variant = ref.get_ref()
		if held != null and held != node and kept.size() < MAX_RECENT_AGENTS:
			kept.append(ref)
	_recent_agents = kept


## The agent nodes inspected recently, newest first (freed ones are skipped).
static func recent_agents() -> Array[Object]:
	var result: Array[Object] = []
	for ref: WeakRef in _recent_agents:
		var held: Variant = ref.get_ref()
		if held is Object and is_instance_valid(held):
			result.append(held)
	return result


## The editor context of an inspector [param plugin] ([code]plugin.ctx[/code]), or null.
static func ctx_of(plugin: Object) -> Object:
	if plugin == null:
		return null
	var ctx: Variant = plugin.get(&"ctx")
	return ctx as Object if ctx is Object and is_instance_valid(ctx) else null


## The live agent handle of a [code]TryllAgent[/code] [param node] that this editor hosts, or null.
## A game's agents live in another process, so in the editor this is the node's own agent (only set
## when an editor tool created one on the node) or the agent the optional
## [constant LIVE_AGENT_SERVICE] service reports through [constant LIVE_AGENT_METHOD].
static func live_agent_of(ctx: Object, node: Object) -> Object:
	if node == null or not is_instance_valid(node):
		return null
	if debug_live_agent_for_tests.is_valid():
		var forced: Variant = debug_live_agent_for_tests.call(node)
		return forced as Object if forced is Object and is_instance_valid(forced) else null
	if node.has_method(&"has_agent") and bool(node.call(&"has_agent")):
		var own: Variant = node.call(&"get_agent")
		if own is Object and is_instance_valid(own):
			return own
	if ctx == null or not is_instance_valid(ctx) or not ctx.has_method(&"get_service"):
		return null
	var service: Object = ctx.call(&"get_service", LIVE_AGENT_SERVICE)
	if service == null or not is_instance_valid(service) or not service.has_method(LIVE_AGENT_METHOD):
		return null
	var hosted: Variant = service.call(LIVE_AGENT_METHOD, node)
	if not (hosted is Object and is_instance_valid(hosted)):
		return null
	if (hosted as Object).has_method(&"is_valid") and not bool((hosted as Object).call(&"is_valid")):
		return null
	return hosted
