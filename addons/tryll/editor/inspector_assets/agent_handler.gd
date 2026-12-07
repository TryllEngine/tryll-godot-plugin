# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Object handler for the [code]TryllAgent[/code] node (design 7.4 object table; spec 04 7.14, Unity
## [code]TryllAgentComponentEditor[/code]).
##
## Content, top to bottom: [code]Workflow[/code], with an error box when it is unset
## ([code]TryllAgent.MISSING_WORKFLOW_WARNING[/code]); the [code]Variable Overrides[/code] foldout
## ([code]variable_override_view.gd[/code]); Maintain Dialogue History, Auto Create On Connect, Speaker
## and Voice as stock rows; the [code]Voice Delivery[/code] row ([code]voice_delivery_property.gd[/code],
## replacing [code]override_voice_delivery[/code] and [code]voice_delivery[/code]); the validation boxes
## of [code]tryll_agent_validator.gd[/code]; a [code]Scheduling[/code] header with Workload and Kv Cache
## Initialization; and, when the editor hosts a live agent for this node, [code]Live Agent —
## Variables[/code] with the dirty state and [code]Flush Now[/code]. [code]enable_diagnostics[/code] is
## never shown (the editor's Chat and Agent Log turn diagnostics on by themselves); signals live in the
## Node dock, so Unity's event lists have no counterpart.
## [br][br]
## A watcher rebuilds the inspector when the workflow, its declared variables, the override entries,
## the voice or the presence of a live agent change. On every tick it refreshes in place the
## validation boxes, the live section's Dirty row and Flush Now button, and the Voice Delivery picker
## (when the voice's mode names or the live mode change), so typing never loses focus to a rebuild.

const Util := preload("res://addons/tryll/editor/inspector_assets/tryll_asset_inspector_util.gd")
const OverrideView := preload("res://addons/tryll/editor/inspector_assets/variable_override_view.gd")
const DeliveryProperty := preload("res://addons/tryll/editor/inspector_assets/voice_delivery_property.gd")
const AgentValidator := preload("res://addons/tryll/editor/graph_logic/tryll_agent_validator.gd")

## Header of the scheduling rows.
const SCHEDULING_HEADER := "Scheduling"
## Header of the live section.
const LIVE_HEADER := "Live Agent — Variables"
## Dirty row label.
const DIRTY_LABEL := "Dirty"
## Dirty row value while writes wait.
const DIRTY_YES := "Yes — pending flush"
## Dirty row value with nothing staged.
const DIRTY_NO := "No"
## Flush button text.
const FLUSH_TEXT := "Flush Now"
## Status after a successful flush.
const FLUSH_OK := "Flush succeeded — server has the staged values."
## Status key of the flush result.
const FLUSH_STATUS_KEY := "flush"
## Properties this inspector places itself (moved, combined or hidden); every other exported property
## of the node keeps its stock row.
const PLACED_PROPERTIES: Array[String] = [
	"variable_overrides", "enable_diagnostics", "override_voice_delivery", "voice_delivery", "workload",
	"kv_cache_initialization",
]

var _stack: Array[Dictionary] = []


## Starts one parse of an agent node.
func parse_begin(plugin: Object, object: Object) -> void:
	var state := {"object": object, "validation": null, "live_box": null, "delivery": null, "delivery_key": null}
	_stack.push_back(state)
	if not is_agent(object):
		return
	Util.note_agent(object)
	var ctx := Util.ctx_of(plugin)
	var node := object as Node
	var watcher := Util.watch(
			func() -> Array: return structure_signature(ctx, node),
			func() -> void: node.notify_property_list_changed(),
			func() -> void: _on_tick(state, node, ctx))
	plugin.call(&"add_custom_control", watcher)


## Places the rows this inspector owns.
func parse_property(plugin: Object, object: Object, _type: int, name: String, _hint_type: int,
		_hint_string: String, _usage_flags: int, _wide: bool) -> bool:
	if Util.is_instantiating():
		return true
	if not is_agent(object) or _stack.is_empty():
		return false
	var state: Dictionary = _stack.back()
	var node := object as Node
	match name:
		"variable_overrides":
			if node.get(&"workflow") == null:
				plugin.call(&"add_custom_control", Util.message_box(TryllAgent.MISSING_WORKFLOW_WARNING, Util.Severity.ERROR, "MissingWorkflow"))
			var view: VBoxContainer = OverrideView.new()
			view.call(&"setup", node, Util.ctx_of(plugin))
			plugin.call(&"add_custom_control", view)
			return true
		"enable_diagnostics", "override_voice_delivery", "workload", "kv_cache_initialization":
			return true
		"voice_delivery":
			var editor: EditorProperty = DeliveryProperty.new()
			editor.set(&"ctx", Util.ctx_of(plugin))
			state["delivery"] = editor
			state["delivery_key"] = delivery_key(node, Util.live_agent_of(Util.ctx_of(plugin), node))
			plugin.call(&"add_property_editor_for_multiple_properties", DeliveryProperty.LABEL,
					PackedStringArray(["override_voice_delivery", "voice_delivery"]), editor)
			var validation := Util.issue_list(AgentValidator.validate_agent_component(node), "TryllAgentIssues")
			state["validation"] = validation
			plugin.call(&"add_custom_control", validation)
			return true
	return false


## Adds the scheduling rows and the live section.
func parse_end(plugin: Object, object: Object) -> void:
	if _stack.is_empty():
		return
	# The watcher's closure holds this same dictionary, so what is stored here stays reachable.
	var state: Dictionary = _stack.back()
	_stack.pop_back()
	if not is_agent(object):
		return
	var node := object as Node
	# Stock editors first, then any control (see Util.stock_editor).
	var workload := Util.stock_editor(node, "workload")
	var kv := Util.stock_editor(node, "kv_cache_initialization")
	plugin.call(&"add_custom_control", Util.header(SCHEDULING_HEADER))
	Util.add_editor(plugin, "workload", workload)
	Util.add_editor(plugin, "kv_cache_initialization", kv)
	var live := Util.live_agent_of(Util.ctx_of(plugin), node)
	if live != null:
		var box := live_section(node, live)
		state["live_box"] = box
		plugin.call(&"add_custom_control", box)


## True for a [code]TryllAgent[/code] node (or a subclass).
static func is_agent(object: Object) -> bool:
	return object is TryllAgent


## What forces a rebuild: workflow, declared variables (name, type), override entries (name, enabled,
## type), voice and live agent presence. Values the user types or that change on their own while the
## inspector is open (the voice's mode names, the live agent's dirty flag) are left out, so a rebuild
## never takes the focus of a field being edited; the Voice Delivery row and the live section are
## refreshed in place by the watcher's tick instead.
static func structure_signature(ctx: Object, node: Node) -> Array:
	if node == null or not is_instance_valid(node):
		return []
	var workflow := node.get(&"workflow") as TryllWorkflow
	var declared: Array = []
	if workflow != null:
		for decl: TryllVariableDecl in workflow.variables:
			declared.append([decl.var_name, decl.type] if decl != null else null)
	var entries: Array = []
	var overrides: Variant = node.get(&"variable_overrides")
	if overrides is Array:
		for item: Variant in overrides:
			var entry := item as TryllVariableOverride
			entries.append([entry.var_name, entry.enabled, entry.value.type if entry.value != null else -1] if entry != null else null)
	var voice := node.get(&"voice") as TryllVoiceProfile
	var live := Util.live_agent_of(ctx, node)
	return [workflow.get_instance_id() if workflow != null else 0, declared, entries,
			voice.get_instance_id() if voice != null else 0, live != null]


## What the Voice Delivery row of [param node] shows with live agent [param live] (or null): its
## entries, selection, tick and voice presence. When it changes, the row is refreshed in place.
static func delivery_key(node: Node, live: Object) -> Array:
	if node == null or not is_instance_valid(node):
		return []
	var options := DeliveryProperty.options_for(node, live)
	return [options["labels"], options["selected"], options["enabled"], options["has_voice"]]


## True when the variables of the live agent [param live] hold staged writes.
static func is_dirty(live: Object) -> bool:
	if live == null:
		return false
	var vars: Variant = live.get(&"variables")
	return vars is Object and (vars as Object).has_method(&"is_dirty") and bool((vars as Object).call(&"is_dirty"))


## Updates the Dirty row and the Flush Now button of a [method live_section] [param box] from the live
## agent [param live], without rebuilding anything.
static func refresh_live_section(box: Control, live: Object) -> void:
	if box == null or not is_instance_valid(box) or live == null:
		return
	var dirty := is_dirty(live)
	var value := box.find_child("Dirty", true, false) as Label
	if value != null:
		value.text = DIRTY_YES if dirty else DIRTY_NO
	var button := box.find_child("FlushNow", true, false) as Button
	if button != null:
		button.disabled = not dirty


## The live section for [param node] and its live agent [param live] (Unity
## [code]DrawLiveVariablesFlushSection[/code]).
static func live_section(node: Node, live: Object) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = "TryllLiveAgent"
	box.add_child(Util.header(LIVE_HEADER))
	var vars: Variant = live.get(&"variables")
	var dirty := is_dirty(live)
	var row := HBoxContainer.new()
	row.name = "DirtyRow"
	var label := Label.new()
	label.text = DIRTY_LABEL
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	var value := Label.new()
	value.name = "Dirty"
	value.text = DIRTY_YES if dirty else DIRTY_NO
	value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(value)
	box.add_child(row)
	var button := Button.new()
	button.name = "FlushNow"
	button.text = FLUSH_TEXT
	button.disabled = not dirty
	box.add_child(button)
	var status := Util.get_status(node, FLUSH_STATUS_KEY)
	var status_box := Util.message_box(str(status["text"]), int(status["severity"]), "FlushStatus")
	box.add_child(status_box)
	button.pressed.connect(func() -> void: flush_now(node, vars as Object))
	return box


## Flushes the staged writes of [param vars] (the live agent's variables) and records the status for
## [param node]. Static, so it completes even if the inspector is rebuilt meanwhile. Awaitable.
static func flush_now(node: Node, vars: Object) -> void:
	if vars == null:
		return
	TryllLog.info("VariableOverrides: Flush Now requested.")
	var node_ref := weakref(node)
	var result: Variant = await vars.call(&"flush_if_dirty")
	var err := result as TryllError if result is TryllError else TryllError.ok()
	var held := node_ref.get_ref() as Node
	if err.is_ok():
		TryllLog.info("VariableOverrides: Flush Now succeeded.")
		if held != null:
			Util.set_status(held, FLUSH_STATUS_KEY, FLUSH_OK, Util.Severity.INFO)
	else:
		TryllLog.warning("VariableOverrides: Flush Now failed: %s %s" % [err.get_code_name(), err.message])
		if held != null:
			Util.set_status(held, FLUSH_STATUS_KEY, "Flush failed: %s %s" % [err.get_code_name(), err.message], Util.Severity.ERROR)
	if held != null:
		held.call_deferred(&"notify_property_list_changed")


func _on_tick(state: Dictionary, node: Node, ctx: Object) -> void:
	if node == null or not is_instance_valid(node):
		return
	_refresh_validation(state, node)
	var live := Util.live_agent_of(ctx, node)
	_refresh_live(state, live)
	_refresh_delivery(state, node, live)


func _refresh_validation(state: Dictionary, node: Node) -> void:
	var list: Variant = state.get("validation")
	if list is Container and is_instance_valid(list) and node != null and is_instance_valid(node):
		Util.fill_issue_list(list, AgentValidator.validate_agent_component(node))


func _refresh_live(state: Dictionary, live: Object) -> void:
	var box: Variant = state.get("live_box")
	if box is Control and is_instance_valid(box):
		refresh_live_section(box as Control, live)


# Refreshes only the Voice Delivery picker (update_property) when what it shows changed, for example a
# mode renamed in the nested voice; the field being typed in is left alone.
func _refresh_delivery(state: Dictionary, node: Node, live: Object) -> void:
	var editor: Variant = state.get("delivery")
	if not (editor is EditorProperty and is_instance_valid(editor)):
		return
	var key := delivery_key(node, live)
	if key == state.get("delivery_key"):
		return
	state["delivery_key"] = key
	(editor as EditorProperty).update_property()
