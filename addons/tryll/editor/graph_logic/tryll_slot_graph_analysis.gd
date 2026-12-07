# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Client-side slot reachability over a [TryllGraphDescription] (Unity [code]TryllSlotGraphAnalysis[/code]).
##
## Drives the [code]input[/code] slot picker (every producer slot listed, unavailable ones disabled
## with a reason) and the validator's slot checks. All name comparisons are ordinal and
## case-sensitive.
## [br][br]
## [method get_effective_write_slots] is what a node writes: its [code]output_name[/code] override or
## its own name; ToolCall only in CallOrAnswer mode (its own name); ClassifyAttributesLLM one slot
## per named attribute, [code]<prefix>_<attribute>[/code]. [method is_must_available] is a cut check:
## a slot is guaranteed before a node when no path from the start node reaches that node while
## avoiding every unconditional producer. [method classify_slots] labels each producer slot with
## [enum SlotAvailability]; [method short_reason] and [method long_reason] give the texts.

const Registry := preload("res://addons/tryll/editor/graph_logic/tryll_node_type_registry.gd")

## The implicit turn-input slot; always available.
const USER_MESSAGE := "user_message"
## Class of the ClassifyAttributesLLM params (one slot per attribute).
const CLASSIFY_ATTRIBUTES_CLASS := "TryllClassifyAttributesLLMParams"

## Availability of one producer slot relative to a target node.
enum SlotAvailability {
	AVAILABLE = 0, ## Every path from the start node to the target writes the slot first.
	BRANCH_DEPENDENT = 1, ## Some, not all, paths to the target write the slot first.
	NOT_UPSTREAM = 2, ## The producer does not run before the target.
	START_UNSET = 3, ## The producer is an ancestor, but the start node is empty.
	START_UNREACHABLE = 4, ## The producer is an ancestor, but the start node cannot reach it.
	SELF = 5, ## The slot is the target's own output.
	MISSING = 6, ## The value matches no producer slot in the graph.
}

## Unity names of [enum SlotAvailability], indexed by value.
const AVAILABILITY_NAMES: Array[String] = [
	"Available", "BranchDependent", "NotUpstream", "StartUnset", "StartUnreachable", "Self", "Missing",
]


## One picker entry: a slot value and its [enum SlotAvailability].
class SlotOption:
	extends RefCounted

	## Slot name.
	var value: String = ""
	## A [enum SlotAvailability] value.
	var availability: int = 0

	func _init(p_value: String = "", p_availability: int = 0) -> void:
		value = p_value
		availability = p_availability

	## True for Available and BranchDependent.
	func is_enabled() -> bool:
		return availability == SlotAvailability.AVAILABLE or availability == SlotAvailability.BRANCH_DEPENDENT

	## Inline label suffix, e.g. [code](branch-dependent)[/code]; empty for Available.
	func short_reason() -> String:
		match availability:
			SlotAvailability.BRANCH_DEPENDENT:
				return "(branch-dependent)"
			SlotAvailability.NOT_UPSTREAM:
				return "(not upstream)"
			SlotAvailability.START_UNSET:
				return "(Start Node not set)"
			SlotAvailability.START_UNREACHABLE:
				return "(unreachable from Start)"
			SlotAvailability.SELF:
				return "(this node)"
			SlotAvailability.MISSING:
				return "(not in graph)"
		return ""

	## Tooltip text for this option relative to [param target_node_name].
	func long_reason(target_node_name: String) -> String:
		match availability:
			SlotAvailability.AVAILABLE:
				return "Always available: every path to '%s' writes '%s' first." % [target_node_name, value]
			SlotAvailability.BRANCH_DEPENDENT:
				return "May be empty: '%s' is only written on some paths to '%s'." % [value, target_node_name]
			SlotAvailability.NOT_UPSTREAM:
				return "Unavailable: the producer of '%s' does not run before '%s'." % [value, target_node_name]
			SlotAvailability.START_UNSET:
				return "Set Graph > Start Node so upstream slots resolve."
			SlotAvailability.START_UNREACHABLE:
				return "Unavailable: the graph's Start Node can't reach the producer of '%s'." % value
			SlotAvailability.SELF:
				return "A node can't read its own output slot."
			SlotAvailability.MISSING:
				return "'%s' does not match any producer slot in this graph (stale after a rename/rewire, or authored out-of-band)." % value
		return ""

	func _to_string() -> String:
		return "%s (%s)" % [value, AVAILABILITY_NAMES[availability]]


## Inline label suffix of [param availability] (empty for Available).
static func short_reason_of(availability: int) -> String:
	return SlotOption.new("", availability).short_reason()


## Long explanation of [param availability] for slot [param slot] read by [param target_node_name].
static func long_reason_of(availability: int, slot: String, target_node_name: String) -> String:
	return SlotOption.new(slot, availability).long_reason(target_node_name)


## Sort rank used when several nodes write one slot: lower is more available.
static func availability_rank(availability: int) -> int:
	match availability:
		SlotAvailability.AVAILABLE:
			return 0
		SlotAvailability.BRANCH_DEPENDENT:
			return 1
		SlotAvailability.START_UNREACHABLE:
			return 2
		SlotAvailability.START_UNSET:
			return 3
		SlotAvailability.NOT_UPSTREAM:
			return 4
		SlotAvailability.SELF:
			return 5
		SlotAvailability.MISSING:
			return 6
	return 7


## The single slot [param node] writes, or [code]""[/code] when it writes none: null params give
## [code]""[/code]; a ToolCall writes its own name only in CallOrAnswer mode; a type without a
## slot-name field writes nothing; otherwise the override when set, else the node name.
static func get_effective_write_slot(node: TryllNodeDescription) -> String:
	if node == null or node.params == null:
		return ""
	if node.params.is_class(Registry.TOOL_CALL_CLASS):
		return node.node_name if Registry.is_tool_call_or_answer(node.params) else ""
	var field := Registry.get_slot_name_field(node.params)
	if field.is_empty():
		return ""
	var override_name := Registry.read_string(node.params, field)
	return node.node_name if override_name.is_empty() else override_name


## Every slot [param node] writes. ClassifyAttributesLLM writes [code]<prefix>_<attribute>[/code] for each
## attribute with a name (prefix = [code]output_name[/code], else the node name; no bare prefix slot).
## Other nodes write [method get_effective_write_slot] when it is not empty.
static func get_effective_write_slots(node: TryllNodeDescription) -> PackedStringArray:
	var result := PackedStringArray()
	if node == null or node.params == null:
		return result
	if node.params.is_class(CLASSIFY_ATTRIBUTES_CLASS):
		var output_name := Registry.read_string(node.params, "output_name")
		var prefix := node.node_name if output_name.is_empty() else output_name
		var attributes: Variant = node.params.get("attributes")
		if attributes is Array:
			for attribute: Variant in attributes:
				if attribute is Object:
					var attribute_name := Registry.read_string(attribute, "name")
					if not attribute_name.is_empty():
						result.append(prefix + "_" + attribute_name)
		return result
	var single := get_effective_write_slot(node)
	if not single.is_empty():
		result.append(single)
	return result


## Forward edges: [code]{node name: PackedStringArray of targets}[/code]. Vertices are the nodes with
## a non-empty name (duplicates collapse); an edge exists for every exit whose target names an
## existing node. Dangling exits are ignored.
static func build_forward_adjacency(graph: TryllGraphDescription) -> Dictionary:
	var adjacency := {}
	if graph == null:
		return adjacency
	for node: TryllNodeDescription in graph.nodes:
		if node != null and not node.node_name.is_empty() and not adjacency.has(node.node_name):
			adjacency[node.node_name] = PackedStringArray()
	for node: TryllNodeDescription in graph.nodes:
		if node == null or node.node_name.is_empty() or node.params == null:
			continue
		var targets: PackedStringArray = adjacency[node.node_name]
		for exit_field: Dictionary in Registry.get_exit_fields(node.params):
			var target := Registry.read_exit(node.params, exit_field["field"])
			if not target.is_empty() and adjacency.has(target):
				targets.append(target)
		adjacency[node.node_name] = targets
	return adjacency


## Every vertex reachable from [param start], including [param start], as a set
## ([code]{name: true}[/code]). Empty when [param start] is empty or not a vertex.
static func reachable_from(start: String, adjacency: Dictionary) -> Dictionary:
	var visited := {}
	if start.is_empty() or not adjacency.has(start):
		return visited
	var queue: Array[String] = [start]
	visited[start] = true
	while not queue.is_empty():
		var current: String = queue.pop_front()
		for next: String in adjacency[current]:
			if not visited.has(next):
				visited[next] = true
				queue.append(next)
	return visited


## Every ancestor of [param target] as a set: a breadth-first walk over reversed edges from the
## target's direct predecessors. The target itself is included only when it lies on a cycle.
static func ancestors_of(target: String, adjacency: Dictionary) -> Dictionary:
	var reverse := {}
	for source: String in adjacency:
		for to: String in adjacency[source]:
			if not reverse.has(to):
				reverse[to] = PackedStringArray()
			var preds: PackedStringArray = reverse[to]
			preds.append(source)
			reverse[to] = preds
	var visited := {}
	if target.is_empty() or not reverse.has(target):
		return visited
	var queue: Array[String] = []
	for pred: String in reverse[target]:
		if not visited.has(pred):
			visited[pred] = true
			queue.append(pred)
	while not queue.is_empty():
		var current: String = queue.pop_front()
		if reverse.has(current):
			for pred: String in reverse[current]:
				if not visited.has(pred):
					visited[pred] = true
					queue.append(pred)
	return visited


## True when [param slot_name] is written before [param target_node_name] on every path from the start
## node. [code]user_message[/code] is always available. False for a null graph, an empty slot, a slot
## with no unconditional producer, or an empty / unknown start node. A target that the start node
## cannot reach at all also gives true: callers check ancestors and reachability first.
static func is_must_available(graph: TryllGraphDescription, target_node_name: String, slot_name: String) -> bool:
	if slot_name == USER_MESSAGE:
		return true
	if graph == null or slot_name.is_empty():
		return false
	return _is_must_available(graph, build_forward_adjacency(graph), target_node_name, slot_name)


## Every distinct producer slot of [param graph] classified against [param target_node_name], as
## [SlotOption]s in authoring order. When several nodes write one slot the most available label wins
## ([method availability_rank]). A non-empty [param current_value] that is not
## [code]user_message[/code] and matches no producer is appended as Missing. The implicit
## [code]user_message[/code] entry is not included.
static func classify_slots(graph: TryllGraphDescription, target_node_name: String, current_value: String = "") -> Array[SlotOption]:
	var result: Array[SlotOption] = []
	if graph == null:
		return result
	var adjacency := build_forward_adjacency(graph)
	var start_set := not graph.start_node.is_empty()
	var reachable := reachable_from(graph.start_node, adjacency)
	var ancestors := ancestors_of(target_node_name, adjacency)
	var by_slot := {}
	var order: Array[String] = []
	for node: TryllNodeDescription in graph.nodes:
		if node == null or node.node_name.is_empty():
			continue
		for slot: String in get_effective_write_slots(node):
			if slot.is_empty():
				continue
			var availability: int
			if node.node_name == target_node_name:
				availability = SlotAvailability.SELF
			elif not ancestors.has(node.node_name):
				availability = SlotAvailability.NOT_UPSTREAM
			elif not start_set:
				availability = SlotAvailability.START_UNSET
			elif not reachable.has(node.node_name):
				availability = SlotAvailability.START_UNREACHABLE
			elif _is_must_available(graph, adjacency, target_node_name, slot):
				availability = SlotAvailability.AVAILABLE
			else:
				availability = SlotAvailability.BRANCH_DEPENDENT
			if by_slot.has(slot):
				if availability_rank(availability) < availability_rank(by_slot[slot]):
					by_slot[slot] = availability
			else:
				by_slot[slot] = availability
				order.append(slot)
	for slot: String in order:
		result.append(SlotOption.new(slot, by_slot[slot]))
	if not current_value.is_empty() and current_value != USER_MESSAGE and not by_slot.has(current_value):
		result.append(SlotOption.new(current_value, SlotAvailability.MISSING))
	return result


## [code]user_message[/code] followed by every enabled slot of [method classify_slots], in order.
static func get_upstream_slots(graph: TryllGraphDescription, target_node_name: String) -> PackedStringArray:
	var result := PackedStringArray([USER_MESSAGE])
	for option: SlotOption in classify_slots(graph, target_node_name):
		if option.is_enabled():
			result.append(option.value)
	return result


static func _is_must_available(graph: TryllGraphDescription, adjacency: Dictionary, target_node_name: String,
		slot_name: String) -> bool:
	if slot_name == USER_MESSAGE:
		return true
	# Conditional producers are left out of the cut set: such a producer may not write the slot on a
	# path through it, so it can only make the slot "may", never "must".
	var producers := {}
	for node: TryllNodeDescription in graph.nodes:
		if node != null and get_effective_write_slots(node).has(slot_name) and not Registry.is_write_conditional(node):
			producers[node.node_name] = true
	if producers.is_empty():
		return false
	if graph.start_node.is_empty() or not adjacency.has(graph.start_node):
		return false
	var visited := {graph.start_node: true}
	var queue: Array[String] = [graph.start_node]
	while not queue.is_empty():
		var current: String = queue.pop_front()
		if producers.has(current):
			continue
		for next: String in adjacency[current]:
			if not visited.has(next):
				visited[next] = true
				queue.append(next)
	return not visited.has(target_node_name)
