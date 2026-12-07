# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Name grammar, uniquify and reference rewriting for node, slot and attribute renames
## (Unity [code]TryllRenamePropagation[/code], spec 04 section 5, spec 06 4.5).
##
## [method propagate_node_rename] rewrites the start node and every exit that named the old node.
## Slot renames ([method propagate_slot_rename], [method propagate_owned_slot_rename],
## [method propagate_attribute_rename]) go through [method apply_slot_renames], which rewrites slot
## input selectors, [code]{{slot.x}}[/code] template tags ([method TryllRefs.rename_slot_refs]) and
## [code]{"slot": "x"}[/code] filter operands ([method TryllRefs.rename_filter_slot_refs]). Every pair
## of one call is applied against the original text, so a name produced by one pair is never
## renamed again by another (no cascade).
## [br][br]
## [method rename_node] and [method rename_slot] are the commit rules of the two rename widgets
## (spec 04 5.1 and 5.2) without the undo step: wrap them between [method capture_state] and
## [method changed_properties] to build one undo action in the editor. Their messages
## have no [code][Tryll][/code] prefix; log them with [method TryllLog.warning].

const Registry := preload("res://addons/tryll/editor/graph_logic/tryll_node_type_registry.gd")
const Slots := preload("res://addons/tryll/editor/graph_logic/tryll_slot_graph_analysis.gd")

## The implicit turn-input slot; no node or slot may take this name.
const RESERVED_USER_MESSAGE := "user_message"
## Class of the ClassifyAttributesLLM params, whose slots are [code]<prefix>_<attribute>[/code].
const CLASSIFY_ATTRIBUTES_CLASS := "TryllClassifyAttributesLLMParams"
## Undo action name of a node rename (inspector field).
const UNDO_RENAME_NODE := "Rename Tryll Node"
## Undo action name of a slot override rename.
const UNDO_RENAME_SLOT := "Rename Tryll Slot"

## [method rename_node] / [method rename_slot] result: nothing to do.
const STATUS_UNCHANGED := "unchanged"
## Result: the requested name was rejected; the old value stays.
const STATUS_INVALID := "invalid"
## Result: no graph context; the raw value was written without propagation.
const STATUS_RAW := "raw"
## Result: renamed and propagated.
const STATUS_RENAMED := "renamed"


## True when [param name] is non-empty and matches [code][A-Za-z_][A-Za-z0-9_]*[/code].
static func is_valid_grammar(name: String) -> bool:
	if name.is_empty():
		return false
	for i in name.length():
		var c := name.unicode_at(i)
		var letter := (c >= 0x41 and c <= 0x5A) or (c >= 0x61 and c <= 0x7A) or c == 0x5F
		var digit := c >= 0x30 and c <= 0x39
		if not letter and not (digit and i > 0):
			return false
	return true


## True when [param name] is the reserved [constant RESERVED_USER_MESSAGE].
static func is_reserved(name: String) -> bool:
	return name == RESERVED_USER_MESSAGE


## [param base_name] when it is empty or not in [param existing_names] (an Array, PackedStringArray or
## set Dictionary); otherwise [code]base_name[/code] plus the smallest number from 2 that is free
## ([code]Foo[/code], [code]Foo2[/code], [code]Foo3[/code]...).
static func uniquify(base_name: String, existing_names: Variant) -> String:
	if base_name.is_empty():
		return base_name
	var existing := _as_set(existing_names)
	if not existing.has(base_name):
		return base_name
	var i := 2
	while existing.has("%s%d" % [base_name, i]):
		i += 1
	return "%s%d" % [base_name, i]


## True when [param node] has a slot-name field and its override is empty, so its slot is its own name.
static func effective_slot_is_node_name(node: TryllNodeDescription) -> bool:
	if node == null or node.params == null:
		return false
	var field := Registry.get_slot_name_field(node.params)
	if field.is_empty():
		return false
	return Registry.read_string(node.params, field).is_empty()


## Rewrites the start node and every exit equal to [param old_name] to [param new_name]. Slot
## references are not touched. No-op when [param old_name] is empty or equals [param new_name].
static func propagate_node_rename(graph: TryllGraphDescription, old_name: String, new_name: String) -> void:
	if graph == null or old_name.is_empty() or old_name == new_name:
		return
	if graph.start_node == old_name:
		graph.start_node = new_name
	for node: TryllNodeDescription in graph.nodes:
		if node == null or node.params == null:
			continue
		for exit_field: Dictionary in Registry.get_exit_fields(node.params):
			if Registry.read_exit(node.params, exit_field["field"]) == old_name:
				Registry.write_exit(node.params, exit_field["field"], new_name)


## Rewrites every reference to slot [param old_slot] so it names [param new_slot]. No-op when
## [param old_slot] is empty or equals [param new_slot].
static func propagate_slot_rename(graph: TryllGraphDescription, old_slot: String, new_slot: String) -> void:
	if old_slot.is_empty() or old_slot == new_slot:
		return
	apply_slot_renames(graph, {old_slot: new_slot})


## Rewrites references after [param node]'s own output prefix changed from [param old_prefix] to
## [param new_prefix]. A ClassifyAttributesLLM node renames [code]<old>_<attribute>[/code] to
## [code]<new>_<attribute>[/code] for every named attribute in one pass; any other node renames the
## bare slot.
static func propagate_owned_slot_rename(graph: TryllGraphDescription, node: TryllNodeDescription, old_prefix: String,
		new_prefix: String) -> void:
	if node != null and node.params != null and node.params.is_class(CLASSIFY_ATTRIBUTES_CLASS):
		var attributes: Variant = node.params.get("attributes")
		if attributes is Array:
			var renames := {}
			for attribute: Variant in attributes:
				if not attribute is Object:
					continue
				var attribute_name := Registry.read_string(attribute, "name")
				if attribute_name.is_empty():
					continue
				var old_slot := old_prefix + "_" + attribute_name
				var new_slot := new_prefix + "_" + attribute_name
				if old_slot != new_slot:
					renames[old_slot] = new_slot
			apply_slot_renames(graph, renames)
			return
	propagate_slot_rename(graph, old_prefix, new_prefix)


## Rewrites references to one attribute slot of the ClassifyAttributesLLM node [param owner] after the
## attribute was renamed from [param old_attribute_name] to [param new_attribute_name]. The prefix is
## the node's [code]output_name[/code], else its name. No-op for other node types, empty or equal names.
static func propagate_attribute_rename(graph: TryllGraphDescription, owner: TryllNodeDescription,
		old_attribute_name: String, new_attribute_name: String) -> void:
	if owner == null or owner.params == null or not owner.params.is_class(CLASSIFY_ATTRIBUTES_CLASS):
		return
	if old_attribute_name.is_empty() or new_attribute_name.is_empty() or old_attribute_name == new_attribute_name:
		return
	var output_name := Registry.read_string(owner.params, "output_name")
	var prefix := owner.node_name if output_name.is_empty() else output_name
	if prefix.is_empty():
		return
	propagate_slot_rename(graph, prefix + "_" + old_attribute_name, prefix + "_" + new_attribute_name)


## Applies every [code]old -> new[/code] pair of [param renames] to every node: slot input fields equal
## to a key, [code]{{slot.x}}[/code] tags in template fields and [code]{"slot": "x"}[/code] operands in
## filter fields. A field is written only when its text changed.
static func apply_slot_renames(graph: TryllGraphDescription, renames: Dictionary) -> void:
	if graph == null or renames.is_empty():
		return
	var lookup := {}
	for key: Variant in renames:
		lookup[str(key)] = str(renames[key])
	for node: TryllNodeDescription in graph.nodes:
		if node == null or node.params == null:
			continue
		var params := node.params
		for field: String in Registry.get_slot_input_fields(params):
			var current := Registry.read_string(params, field)
			if lookup.has(current):
				Registry.write_string(params, field, lookup[current])
		for field: String in Registry.get_template_fields(params):
			var template := Registry.read_string(params, field)
			if template.is_empty():
				continue
			var rewritten := TryllRefs.rename_slot_refs(template, lookup)
			if rewritten != template:
				Registry.write_string(params, field, rewritten)
		for field: String in Registry.get_filter_json_fields(params):
			var filter_json := Registry.read_string(params, field)
			if filter_json.is_empty():
				continue
			var rewritten := TryllRefs.rename_filter_slot_refs(filter_json, lookup)
			if rewritten != filter_json:
				Registry.write_string(params, field, rewritten)


## Warning of the node-name field for a rejected name (spec 04 5.1), without the log prefix.
static func invalid_node_name_message(requested: String, old_name: String) -> String:
	return "Invalid node name '%s': must match [A-Za-z_][A-Za-z0-9_]* and not be the reserved '%s'. Reverted to '%s'." \
			% [requested, RESERVED_USER_MESSAGE, old_name]


## Warning of the Workflow Graph rename popup for a rejected name (spec 06 4.5), without the log prefix.
static func invalid_node_name_popup_message(requested: String) -> String:
	return "Invalid node name '%s': must match [A-Za-z_][A-Za-z0-9_]* and not be the reserved '%s'." \
			% [requested, RESERVED_USER_MESSAGE]


## Warning of the slot-name field for a rejected override (spec 04 5.2), without the log prefix.
static func invalid_slot_name_message(requested: String, old_override: String) -> String:
	return "Invalid slot name '%s': must match [A-Za-z_][A-Za-z0-9_]* and not be the reserved '%s'. Reverted to '%s'." \
			% [requested, RESERVED_USER_MESSAGE, old_override]


## Warning when another node already writes [param slot] (legal; spec 04 5.2), without the log prefix.
static func shared_slot_message(slot: String, other_node_name: String) -> String:
	return "Slot '%s' is also written by node '%s' — legal, but a downstream reader may see whichever write happened last this turn." \
			% [slot, other_node_name]


## Commit rule of the node-name field (spec 04 5.1) for [param node], found by identity in
## [param graph]. Returns [code]{status, name, message}[/code]:
## [br]- [constant STATUS_UNCHANGED]: [param requested] equals the current name.
## [br]- [constant STATUS_RAW]: [param graph] is null or does not hold [param node]; the raw value was written.
## [br]- [constant STATUS_INVALID]: bad grammar, empty or reserved; nothing changed, [code]message[/code]
## is [method invalid_node_name_message].
## [br]- [constant STATUS_RENAMED]: the node is now called [code]name[/code] (uniquified against the
## other nodes), the start node and exits follow, and when its slot was its own name the slot
## references follow too.
static func rename_node(graph: TryllGraphDescription, node: TryllNodeDescription, requested: String) -> Dictionary:
	if node == null:
		return {"status": STATUS_UNCHANGED, "name": "", "message": ""}
	var old_name := node.node_name
	if requested == old_name:
		return {"status": STATUS_UNCHANGED, "name": old_name, "message": ""}
	var owned := false
	if graph != null:
		for candidate: TryllNodeDescription in graph.nodes:
			if candidate == node:
				owned = true
				break
	if not owned:
		node.node_name = requested
		return {"status": STATUS_RAW, "name": requested, "message": ""}
	if not is_valid_grammar(requested) or is_reserved(requested):
		return {"status": STATUS_INVALID, "name": old_name, "message": invalid_node_name_message(requested, old_name)}
	var existing := {}
	for other: TryllNodeDescription in graph.nodes:
		if other != null and other != node and not other.node_name.is_empty():
			existing[other.node_name] = true
	var new_name := uniquify(requested, existing)
	var rewrite_slot := effective_slot_is_node_name(node)
	node.node_name = new_name
	propagate_node_rename(graph, old_name, new_name)
	if rewrite_slot:
		propagate_owned_slot_rename(graph, node, old_name, new_name)
	return {"status": STATUS_RENAMED, "name": new_name, "message": ""}


## Commit rule of the slot-name ([code]output_name[/code]) field (spec 04 5.2) for [param node].
## Returns [code]{status, value, message, warning}[/code]:
## [br]- [constant STATUS_UNCHANGED]: [param requested] equals the current override.
## [br]- [constant STATUS_RAW]: no graph, the node is not in it, or its type has no slot-name field;
## the raw value was written (when the field exists).
## [br]- [constant STATUS_INVALID]: a non-empty override with bad grammar or the reserved name;
## nothing changed, [code]message[/code] is [method invalid_slot_name_message].
## [br]- [constant STATUS_RENAMED]: the override is written (never uniquified); references follow when
## the effective slot changed. [code]warning[/code] is [method shared_slot_message] for the first
## other node that writes the same slot, else [code]""[/code].
static func rename_slot(graph: TryllGraphDescription, node: TryllNodeDescription, requested: String) -> Dictionary:
	var result := {"status": STATUS_UNCHANGED, "value": requested, "message": "", "warning": ""}
	if node == null or node.params == null:
		return result
	var field := Registry.get_slot_name_field(node.params)
	var old_override := Registry.read_string(node.params, field) if not field.is_empty() else ""
	if requested == old_override:
		result["value"] = old_override
		return result
	var owned := false
	if graph != null:
		for candidate: TryllNodeDescription in graph.nodes:
			if candidate == node:
				owned = true
				break
	if not owned or field.is_empty():
		if not field.is_empty():
			Registry.write_string(node.params, field, requested)
		result["status"] = STATUS_RAW
		return result
	if not requested.is_empty():
		if not is_valid_grammar(requested) or is_reserved(requested):
			result["status"] = STATUS_INVALID
			result["value"] = old_override
			result["message"] = invalid_slot_name_message(requested, old_override)
			return result
		for other: TryllNodeDescription in graph.nodes:
			if other == null or other.node_name == node.node_name:
				continue
			if Slots.get_effective_write_slot(other) == requested:
				result["warning"] = shared_slot_message(requested, other.node_name)
				break
	var old_effective := node.node_name if old_override.is_empty() else old_override
	var new_effective := node.node_name if requested.is_empty() else requested
	Registry.write_string(node.params, field, requested)
	if old_effective != new_effective:
		propagate_owned_slot_rename(graph, node, old_effective, new_effective)
	result["status"] = STATUS_RENAMED
	return result


## Snapshot of every property a rename can change in [param graph]: the start node, each node's name,
## and on each node's params the exit, slot-name, slot-input, template and filter fields. Each entry
## is [code]{object, property, value}[/code]; pass the array to [method changed_properties] afterwards.
static func capture_state(graph: TryllGraphDescription) -> Array[Dictionary]:
	var state: Array[Dictionary] = []
	if graph == null:
		return state
	state.append({"object": graph, "property": "start_node", "value": graph.start_node})
	for node: TryllNodeDescription in graph.nodes:
		if node == null:
			continue
		state.append({"object": node, "property": "node_name", "value": node.node_name})
		if node.params == null:
			continue
		var fields := PackedStringArray()
		for exit_field: Dictionary in Registry.get_exit_fields(node.params):
			fields.append(exit_field["field"])
		var slot_field := Registry.get_slot_name_field(node.params)
		if not slot_field.is_empty():
			fields.append(slot_field)
		fields.append_array(Registry.get_slot_input_fields(node.params))
		fields.append_array(Registry.get_template_fields(node.params))
		fields.append_array(Registry.get_filter_json_fields(node.params))
		for field: String in fields:
			state.append({"object": node.params, "property": field, "value": Registry.read_string(node.params, field)})
	return state


## The entries of [param state] (from [method capture_state]) whose property now holds another value,
## as [code]{object, property, old_value, new_value}[/code], in capture order. Use them for the do
## and undo sides of one undo action.
static func changed_properties(state: Array[Dictionary]) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry: Dictionary in state:
		var object: Object = entry["object"]
		if object == null:
			continue
		var now := Registry.read_string(object, entry["property"])
		if now != str(entry["value"]):
			result.append({
				"object": object,
				"property": entry["property"],
				"old_value": entry["value"],
				"new_value": now,
			})
	return result


static func _as_set(names: Variant) -> Dictionary:
	var result := {}
	if names is Dictionary:
		for key: Variant in names:
			result[str(key)] = true
	elif names is Array or names is PackedStringArray:
		for item: Variant in names:
			result[str(item)] = true
	return result
