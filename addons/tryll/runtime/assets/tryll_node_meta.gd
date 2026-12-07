# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllNodeMeta
extends RefCounted
## Static helpers over the field metadata of the generated params classes.
##
## Every generated [code]Tryll<Type>Params[/code] class (and sub-table class) answers
## [method TryllParamsTable.get_field_meta] with one row per field, in editor order. These helpers
## read that table, so they work at run time and in exported games, where the editor-only
## [code]tryll_node_schema.json[/code] may be missing.
## [br][br]
## Field facts: [method exit_fields] (the fields that name an exit), [method slot_name_field],
## [method slot_input_fields], [method template_fields] (the string field named exactly
## [code]template[/code]), [method filter_json_fields] (string fields named [code]filter[/code] or
## [code]condition[/code]) and [method localizable_fields] (walks sub-tables and arrays).
## [method graph_uses_tts] tells whether a graph needs a voice profile.

## Field names that hold filter JSON (Retrieve and ClassifyIntent filter, Branch condition), in this order.
const FILTER_JSON_FIELD_NAMES: Array[String] = ["filter", "condition"]
## Field name of a Mustache template (Generate, GenerateAndSpeak, Transform, Summarize).
const TEMPLATE_FIELD_NAME := "template"

# Depth guard: generated tables nest at most three levels; this only stops a cyclic hand-built object.
const _MAX_DEPTH := 16


## The metadata row of [param field] on [param params] ([code]{kind, table, enum, structural, ...}[/code]),
## or an empty dictionary when the field or the params do not exist.
static func field_meta(params: TryllParamsTable, field: String) -> Dictionary:
	if params == null:
		return {}
	var meta := params.get_field_meta()
	var row: Variant = meta.get(field)
	return row if row is Dictionary else {}


## The fields of [param params] that name an exit, in editor order, as
## [code][{field: String, exit_name: String}][/code] ([code]exit_name[/code] is the wire exit name,
## the prefix of [code]<exit_name>_exit[/code]). Empty for null params.
static func exit_fields(params: TryllParamsTable) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if params == null:
		return result
	var meta := params.get_field_meta()
	for field: String in meta:
		var exit_name := str(meta[field].get("exit", ""))
		if not exit_name.is_empty():
			result.append({"field": field, "exit_name": exit_name})
	return result


## The field that names the slot this node writes ([code]output_name[/code]), or [code]""[/code] when
## the node produces no named slot. First match wins.
static func slot_name_field(params: TryllParamsTable) -> String:
	if params == null:
		return ""
	var meta := params.get_field_meta()
	for field: String in meta:
		if bool(meta[field].get("slot_name", false)):
			return field
	return ""


## The string fields that reference a slot as input ([code]input[/code]), in editor order.
static func slot_input_fields(params: TryllParamsTable) -> PackedStringArray:
	var result := PackedStringArray()
	if params == null:
		return result
	var meta := params.get_field_meta()
	for field: String in meta:
		if bool(meta[field].get("slot_input", false)):
			result.append(field)
	return result


## The Mustache template fields: exactly the string field named [code]template[/code] (not
## [code]system_prompt[/code] or other text).
static func template_fields(params: TryllParamsTable) -> PackedStringArray:
	var result := PackedStringArray()
	if params == null:
		return result
	var meta := params.get_field_meta()
	var row: Variant = meta.get(TEMPLATE_FIELD_NAME)
	if row is Dictionary and str(row.get("kind", "")) == "string":
		result.append(TEMPLATE_FIELD_NAME)
	return result


## The string fields that hold filter JSON: [code]filter[/code] (Retrieve, ClassifyIntent) and
## [code]condition[/code] (Branch), in that order. ClassifyIntent's [code]gate_filter[/code] is not
## included (parity with Unity).
static func filter_json_fields(params: TryllParamsTable) -> PackedStringArray:
	var result := PackedStringArray()
	if params == null:
		return result
	var meta := params.get_field_meta()
	for field_name: String in FILTER_JSON_FIELD_NAMES:
		var row: Variant = meta.get(field_name)
		if row is Dictionary and str(row.get("kind", "")) == "string":
			result.append(field_name)
	return result


## Every localizable text field of [param params], walking sub-tables and table arrays of the actual
## object (null sub-tables and elements are skipped). Each entry is
## [code]{owner: TryllParamsTable, field: String, path: String, property_path: String, multiline: bool}[/code]:
## [code]owner[/code] holds the field, [code]path[/code] is the Unity-form path used in messages and
## files ([code]Intents[0].Prompt[/code]) and [code]property_path[/code] the snake_case form
## ([code]intents[0].prompt[/code]).
static func localizable_fields(params: TryllParamsTable) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	_collect_localizable(params, "", "", result, 0)
	return result


## True when any node of [param graph] speaks (Speak, GenerateAndSpeak: its params report
## [method TryllNodeParams.is_tts_consumer]), so the agent needs a voice profile. False for null.
static func graph_uses_tts(graph: TryllGraphDescription) -> bool:
	if graph == null:
		return false
	for node: TryllNodeDescription in graph.nodes:
		if node != null and node.params != null and node.params.is_tts_consumer():
			return true
	return false


static func _collect_localizable(table: TryllParamsTable, path: String, property_path: String,
		result: Array[Dictionary], depth: int) -> void:
	if table == null or depth > _MAX_DEPTH:
		return
	var meta := table.get_field_meta()
	for field: String in meta:
		var row: Dictionary = meta[field]
		var unity_name := str(row.get("unity_name", field))
		var child_path := unity_name if path.is_empty() else "%s.%s" % [path, unity_name]
		var child_property := field if property_path.is_empty() else "%s.%s" % [property_path, field]
		match str(row.get("kind", "")):
			"string":
				if bool(row.get("localizable", false)):
					result.append({
						"owner": table,
						"field": field,
						"path": child_path,
						"property_path": child_property,
						"multiline": bool(row.get("multiline", false)),
					})
			"table":
				var sub: Variant = table.get(field)
				if sub is TryllParamsTable:
					_collect_localizable(sub, child_path, child_property, result, depth + 1)
			"table_array":
				var items: Variant = table.get(field)
				if items is Array:
					var index := 0
					for item: Variant in items:
						if item is TryllParamsTable:
							_collect_localizable(item, "%s[%d]" % [child_path, index],
									"%s[%d]" % [child_property, index], result, depth + 1)
						index += 1
