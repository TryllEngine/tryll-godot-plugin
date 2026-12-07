# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Finds the workflow graph and the owning node of an object shown in the inspector (spec 04 section 7
## intro, Unity [code]TryllGraphIntrospection[/code]).
##
## Godot sub-resources have no parent pointer, so a params object cannot name its graph. This
## context keeps the graphs that are being edited and searches them by [b]identity[/b]:
## [br]- an explicit graph set by whoever drives the editing ([method set_graph] /
## [method set_workflow]; the Workflow Graph dock sets it on node selection);
## [br]- the workflows and graphs the inspector showed most recently ([method note_edited]; the
## inspector plugin calls it when it parses a [TryllWorkflow] or [TryllGraphDescription], which
## happens before the nested node and params inspectors are built);
## [br]- the object the editor inspector edits right now.
## [br][br]
## [method resolve] answers [code]{graph, node, workflow}[/code] for a node description, a params
## object or any sub-table of one (for example a ClassifyAttributesLLM attribute). Without a graph
## every widget degrades as Unity does: a plain value without graph entries.
## [br][br]
## [method mark_embedded] flags objects that an embedded inspector shows (the Workflow Graph's own
## inspector pane), where the [code]Exits[/code] group is hidden and [code]Advanced[/code] starts
## folded. The plugin also detects such inspectors by their [constant EMBEDDED_META] meta.

const Queries := preload("res://addons/tryll/editor/graph_logic/tryll_graph_queries.gd")

## Meta on an [EditorInspector] that shows params inside the Workflow Graph.
const EMBEDDED_META := &"tryll_graph_embedded"
## How many recently inspected workflows and graphs are remembered.
const MAX_RECENT := 8

static var _explicit_graph: WeakRef = null
static var _explicit_workflow: WeakRef = null
static var _recent: Array[WeakRef] = []
static var _embedded_ids: Dictionary = {}


## Makes [param workflow]'s graph the first graph searched (null clears it).
static func set_workflow(workflow: TryllWorkflow) -> void:
	_explicit_workflow = weakref(workflow) if workflow != null else null
	_explicit_graph = weakref(workflow.graph) if workflow != null and workflow.graph != null else null
	if workflow != null:
		note_edited(workflow)


## Makes [param graph] the first graph searched (null clears it). Keeps an explicit workflow only
## when it holds this graph.
static func set_graph(graph: TryllGraphDescription) -> void:
	_explicit_graph = weakref(graph) if graph != null else null
	var workflow := _deref(_explicit_workflow) as TryllWorkflow
	if workflow == null or workflow.graph != graph:
		_explicit_workflow = null
	if graph != null:
		note_edited(graph)


## The explicit graph, or null.
static func get_explicit_graph() -> TryllGraphDescription:
	return _deref(_explicit_graph) as TryllGraphDescription


## Clears the explicit graph and workflow.
static func clear_explicit() -> void:
	_explicit_graph = null
	_explicit_workflow = null


## Forgets everything (plugin unload, tests).
static func reset() -> void:
	clear_explicit()
	_recent.clear()
	_embedded_ids.clear()


## Remembers [param object] (a [TryllWorkflow] or [TryllGraphDescription]) as the most recently
## inspected one. Other objects are ignored.
static func note_edited(object: Object) -> void:
	if not (object is TryllWorkflow or object is TryllGraphDescription):
		return
	var kept: Array[WeakRef] = [weakref(object)]
	for ref: WeakRef in _recent:
		var held: Object = _deref(ref)
		if held != null and held != object and kept.size() < MAX_RECENT:
			kept.append(ref)
	_recent = kept


## The graph of [param object]: a [TryllGraphDescription] itself, a [TryllWorkflow]'s graph, else null.
static func graph_of(object: Object) -> TryllGraphDescription:
	if object is TryllGraphDescription:
		return object as TryllGraphDescription
	if object is TryllWorkflow:
		return (object as TryllWorkflow).graph
	return null


## The graphs searched, in order: explicit, recent, then the inspector's edited object. Duplicates
## are listed once.
static func candidate_graphs() -> Array[TryllGraphDescription]:
	var result: Array[TryllGraphDescription] = []
	_add_graph(result, _deref(_explicit_graph))
	_add_graph(result, graph_of(_deref(_explicit_workflow)))
	for ref: WeakRef in _recent:
		_add_graph(result, graph_of(_deref(ref)))
	_add_graph(result, graph_of(_inspector_object()))
	return result


## The graph that holds [param object] (a node description, params or sub-table), the object itself
## when it is a graph, a workflow's graph, or null.
static func find_graph(object: Object) -> TryllGraphDescription:
	if object == null:
		return null
	var own := graph_of(object)
	if own != null:
		return own
	for graph: TryllGraphDescription in candidate_graphs():
		if _holds(graph, object):
			return graph
	return null


## [code]{graph, node, workflow}[/code] for [param object]. [code]node[/code] is the node description
## itself, or the node whose params hold [param object]; [code]workflow[/code] is the known workflow
## of the graph. Missing parts are null.
static func resolve(object: Object) -> Dictionary:
	var graph := find_graph(object)
	var node: TryllNodeDescription = null
	if graph != null and object != null:
		if object is TryllNodeDescription:
			node = object as TryllNodeDescription if graph.nodes.has(object) else null
		elif not (object is TryllGraphDescription or object is TryllWorkflow):
			node = Queries.owner_node(graph, object)
	return {"graph": graph, "node": node, "workflow": workflow_of(graph)}


## The known [TryllWorkflow] whose graph is [param graph], or null.
static func workflow_of(graph: TryllGraphDescription) -> TryllWorkflow:
	if graph == null:
		return null
	var candidates: Array[Object] = [_deref(_explicit_workflow)]
	for ref: WeakRef in _recent:
		candidates.append(_deref(ref))
	candidates.append(_inspector_object())
	for candidate: Object in candidates:
		if candidate is TryllWorkflow and (candidate as TryllWorkflow).graph == graph:
			return candidate as TryllWorkflow
	return null


## The owning node of [param object] in its graph, or null.
static func owner_node(object: Object) -> TryllNodeDescription:
	return resolve(object)["node"]


## Non-empty node names of [param graph] in authoring order (Unity GetNodeNames).
static func node_names(graph: TryllGraphDescription) -> PackedStringArray:
	return Queries.node_names(graph)


## The objects whose open inspectors must refresh after a node or slot rename: [param first], then
## [param graph] (its [code]start_node[/code] picker) and every node's params (their exit pickers),
## each once. A rename changes the option lists of pickers whose own value did not change.
static func rename_refresh_targets(graph: TryllGraphDescription, first: Array) -> Array:
	var result: Array = []
	for object: Variant in first:
		if object is Object and not result.has(object):
			result.append(object)
	if graph == null:
		return result
	if not result.has(graph):
		result.append(graph)
	for node: TryllNodeDescription in graph.nodes:
		if node != null and node.params != null and not result.has(node.params):
			result.append(node.params)
	return result


## Flags [param object] as shown by an embedded (Workflow Graph) inspector.
static func mark_embedded(object: Object, embedded: bool = true) -> void:
	if object == null:
		return
	if embedded:
		_embedded_ids[object.get_instance_id()] = true
	else:
		_embedded_ids.erase(object.get_instance_id())


## True when [param object] was flagged with [method mark_embedded].
static func is_embedded(object: Object) -> bool:
	return object != null and _embedded_ids.has(object.get_instance_id())


## True when [param control] sits inside an [EditorInspector] that has [constant EMBEDDED_META].
static func is_in_embedded_inspector(control: Node) -> bool:
	var node := control
	while node != null:
		if node is EditorInspector and node.has_meta(EMBEDDED_META) and bool(node.get_meta(EMBEDDED_META)):
			return true
		node = node.get_parent()
	return false


static func _holds(graph: TryllGraphDescription, object: Object) -> bool:
	if graph == null or object == null:
		return false
	if object is TryllNodeDescription:
		return graph.nodes.has(object)
	return Queries.owner_node(graph, object) != null


static func _add_graph(result: Array[TryllGraphDescription], graph: Object) -> void:
	var typed := graph as TryllGraphDescription
	if typed != null and not result.has(typed):
		result.append(typed)


static func _deref(ref: WeakRef) -> Object:
	if ref == null:
		return null
	var held: Variant = ref.get_ref()
	return held as Object if held is Object and is_instance_valid(held) else null


static func _inspector_object() -> Object:
	if not Engine.is_editor_hint():
		return null
	var inspector := EditorInterface.get_inspector()
	return inspector.get_edited_object() if inspector != null else null
