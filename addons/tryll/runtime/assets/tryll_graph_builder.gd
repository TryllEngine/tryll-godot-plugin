# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllGraphBuilder
extends RefCounted
## Builds a [TryllGraphDescription] in code.
##
## Two ways to add a node:
## [br]- [method add] takes a params object you made yourself
## ([code]TryllGenerateParams.new()[/code], ...).
## [br]- [method add_node] makes the params for you from a node type and a dictionary of property
## values, and returns them for further edits.
## [codeblock]
## var builder := TryllGraphBuilder.new()
## builder.add_node("Generate", "reply", {
##     "model_name": "my-model",
##     "system_prompt": "You are a helpful innkeeper.",
##     "sampling.temperature": 0.7,
## })
## var graph := builder.set_start_node("reply").build()
## [/codeblock]
## [method add_node] accepts the short node type or the builder name, for example [code]Generate[/code]
## or [code]add_generate[/code] (the class name [code]TryllGenerateParams[/code] also works). The 17
## types: Generate, RegexGuardrail, CannedResponse, ToolCall, Retrieve, Instruction, ClassifyIntent,
## IntentToInstruction, ClassifyIntentLLM, GenerateAndSpeak, Speak, Pause, Transform, Branch,
## WriteToMemory, Summarize, ClassifyAttributesLLM. The params class is found through [ClassDB], so
## no editor file is needed and it works in exported games.
## [br][br]
## A [code]props[/code] key is a property name ([code]model_name[/code]) or a dotted path into
## sub-tables ([code]sampling.temperature[/code]); an element of a table array is addressed with an
## index ([code]intents[0].label[/code]). A sub-table or table-array value may also be given as a
## dictionary of the same form ([code]{"intents": [{"label": "greet"}]}[/code]). Setting an optional
## (nullable) field also turns on its [code]override_<field>[/code] switch, unless [code]props[/code]
## sets that switch itself. Numbers convert between int and float; an array of strings is accepted for
## a [PackedStringArray] field.
## [br][br]
## Wiring lives on the params: set the [code]<exit>_exit[/code] fields to the next node's name (empty =
## end the turn). An unknown type, property or path, a wrong value type, an empty or duplicate node
## name pushes one error, records it in [method get_errors] and adds nothing; [method build] then
## returns [code]null[/code].

var _graph: TryllGraphDescription = TryllGraphDescription.new()
var _errors: PackedStringArray = PackedStringArray()

# Node types found in ClassDB: rows {class: StringName, type_name: String, builder_name: String, ordinal: int}
# in union order, and a lookup from every accepted spelling to its row.
static var _type_rows: Array[Dictionary] = []
static var _type_lookup: Dictionary = {}


## Sets the node each turn starts at. Returns this builder.
func set_start_node(node_name: String) -> TryllGraphBuilder:
	_graph.start_node = node_name
	return self


## Sets the fallback model name for nodes without their own model_name. Returns this builder.
func set_default_model_name(model_name: String) -> TryllGraphBuilder:
	_graph.default_model_name = model_name
	return self


## Adds a node with params you made yourself. An empty or duplicate [param node_name] or null
## [param params] records an error and adds nothing. Returns this builder.
func add(node_name: String, params: TryllNodeParams) -> TryllGraphBuilder:
	var problem := _check_node_name(node_name)
	if problem.is_empty() and params == null:
		problem = "params must not be null"
	if not problem.is_empty():
		_record_error("add('%s'): %s" % [node_name, problem])
		return self
	_append(node_name, params)
	return self


## Adds a node of [param type_name] ([code]Generate[/code] or [code]add_generate[/code]) called
## [param node_name], with the values of [param props] set (keys: property names or dotted paths,
## see the class description). Returns the new params for further edits, or [code]null[/code] (and
## adds nothing) after recording one error.
func add_node(type_name: String, node_name: String, props: Dictionary = {}) -> TryllNodeParams:
	var params_class := resolve_params_class(type_name)
	if params_class == &"":
		_record_error("add_node: unknown node type '%s'. Known types: %s" % [type_name, ", ".join(node_type_names())])
		return null
	var problem := _check_node_name(node_name)
	if not problem.is_empty():
		_record_error("add_node('%s'): %s" % [node_name, problem])
		return null
	var params := ClassDB.instantiate(params_class) as TryllNodeParams
	if params == null:
		_record_error("add_node('%s'): cannot instantiate %s" % [node_name, params_class])
		return null
	params.ensure_sub_tables()
	problem = apply_properties(params, props)
	if not problem.is_empty():
		_record_error("add_node('%s'): %s" % [node_name, problem])
		return null
	_append(node_name, params)
	return params


## The finished graph, or [code]null[/code] when [method get_errors] is not empty.
func build() -> TryllGraphDescription:
	if not _errors.is_empty():
		return null
	return _graph


## Every error recorded so far, in order (without the [code][Tryll][/code] log prefix).
func get_errors() -> PackedStringArray:
	return PackedStringArray(_errors)


## True when an error was recorded.
func has_errors() -> bool:
	return not _errors.is_empty()


## The 17 short node type names in NodeParams union order, as registered in [ClassDB].
static func node_type_names() -> PackedStringArray:
	_ensure_types()
	var result := PackedStringArray()
	for row: Dictionary in _type_rows:
		result.append(row["type_name"])
	return result


## The params class ([code]&"TryllGenerateParams"[/code]) for a short type name, a builder name or
## a class name; [code]&""[/code] when unknown.
static func resolve_params_class(type_name: String) -> StringName:
	_ensure_types()
	var row: Variant = _type_lookup.get(type_name.strip_edges())
	return row["class"] if row is Dictionary else &""


## The builder name of a short node type ([code]ClassifyIntentLLM[/code] ->
## [code]add_classify_intent_llm[/code]).
static func builder_name_of(type_name: String) -> String:
	return "add_" + _snake_case(type_name)


## Sets every entry of [param props] on [param target] (a params object or sub-table) with the rules
## of [method add_node]. Stops at the first problem and returns its text; [code]""[/code] = all set.
## Optional-field switches given explicitly ([code]override_<field>[/code]) are applied after the
## values, so they win over the automatic switch.
static func apply_properties(target: TryllParamsTable, props: Dictionary) -> String:
	if target == null:
		return "the target is null"
	var later: Array = []
	for key: Variant in props:
		var path := str(key)
		if _last_segment(path).begins_with("override_"):
			later.append(key)
			continue
		var problem := set_property_path(target, path, props[key], true)
		if not problem.is_empty():
			return problem
	for key: Variant in later:
		var problem := set_property_path(target, str(key), props[key], false)
		if not problem.is_empty():
			return problem
	return ""


## Sets one value on [param target] by property name or dotted path ([code]sampling.temperature[/code],
## [code]intents[0].label[/code]). With [param auto_override] an optional (nullable) field also turns
## on its [code]override_<field>[/code] switch. Returns the problem text, or [code]""[/code] on success.
static func set_property_path(target: TryllParamsTable, path: String, value: Variant, auto_override: bool = true) -> String:
	if target == null:
		return "the target is null"
	var segments := path.split(".")
	for segment: String in segments:
		if segment.strip_edges().is_empty():
			return "invalid property path '%s'" % path
	var current: TryllParamsTable = target
	for i in segments.size() - 1:
		var parsed := _parse_segment(segments[i])
		if parsed.is_empty():
			return "invalid property path '%s'" % path
		var field: String = parsed["name"]
		var index: int = parsed["index"]
		var row := _meta_row(current, field)
		if row.is_empty():
			return "%s has no property '%s' (path '%s')" % [current.get_class(), field, path]
		var kind := str(row.get("kind", ""))
		if index < 0:
			if kind != "table":
				return "'%s' in path '%s' is not a sub-table of %s" % [field, path, current.get_class()]
			var sub := current.get(field) as TryllParamsTable
			if sub == null:
				sub = _new_table(str(row.get("table", "")))
				if sub == null:
					return "cannot create the sub-table '%s' of %s (path '%s')" % [field, current.get_class(), path]
				current.set(field, sub)
			current = sub
		else:
			if kind != "table_array":
				return "'%s' in path '%s' is not a table array of %s" % [field, path, current.get_class()]
			var items: Array = current.get(field)
			if index >= items.size():
				return "index %d is out of range in path '%s' (%s.%s has %d element(s))" % [index, path, current.get_class(), field, items.size()]
			var element := items[index] as TryllParamsTable
			if element == null:
				return "element %d of '%s' is null (path '%s')" % [index, field, path]
			current = element
	var leaf := segments[segments.size() - 1]
	if leaf.contains("["):
		return "a property path must end with a property name, not an index ('%s')" % path
	return _set_leaf(current, leaf, value, auto_override, path)


# -- Internals ------------------------------------------------------------------------------------

func _record_error(message: String) -> void:
	_errors.append(message)
	push_error("[Tryll] TryllGraphBuilder." + message)


func _check_node_name(node_name: String) -> String:
	if node_name.strip_edges().is_empty():
		return "the node name must not be empty"
	if _graph.has_node(node_name):
		return "a node named '%s' already exists" % node_name
	return ""


func _append(node_name: String, params: TryllNodeParams) -> void:
	var node := TryllNodeDescription.new()
	node.node_name = node_name
	node.params = params
	_graph.nodes.append(node)


static func _ensure_types() -> void:
	if not _type_rows.is_empty():
		return
	var rows: Array[Dictionary] = []
	for class_text: String in ClassDB.get_inheriters_from_class(&"TryllNodeParams"):
		var cls := StringName(class_text)
		if not ClassDB.can_instantiate(cls):
			continue
		var probe := ClassDB.instantiate(cls) as TryllNodeParams
		if probe == null:
			continue
		var type_name := probe.get_node_type_name()
		if type_name.is_empty():
			continue
		rows.append({
			"class": cls,
			"type_name": type_name,
			"builder_name": builder_name_of(type_name),
			"ordinal": probe.get_node_type(),
		})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["ordinal"]) < int(b["ordinal"]))
	var lookup := {}
	for row: Dictionary in rows:
		lookup[row["type_name"]] = row
		lookup[row["builder_name"]] = row
		lookup[String(row["class"])] = row
	_type_rows = rows
	_type_lookup = lookup


static func _snake_case(text: String) -> String:
	var result := ""
	var count := text.length()
	for i in count:
		var ch := text[i]
		var upper := _is_upper(ch)
		if upper and i > 0:
			var prev := text[i - 1]
			var next_lower := i + 1 < count and _is_lower(text[i + 1])
			if _is_lower(prev) or _is_digit(prev) or (_is_upper(prev) and next_lower):
				result += "_"
		result += ch.to_lower() if upper else ch
	return result


static func _is_upper(ch: String) -> bool:
	return ch >= "A" and ch <= "Z"


static func _is_lower(ch: String) -> bool:
	return ch >= "a" and ch <= "z"


static func _is_digit(ch: String) -> bool:
	return ch >= "0" and ch <= "9"


static func _last_segment(path: String) -> String:
	var dot := path.rfind(".")
	return path.substr(dot + 1) if dot >= 0 else path


# "name" -> {name, index: -1}; "name[3]" -> {name, index: 3}; malformed -> {}.
static func _parse_segment(segment: String) -> Dictionary:
	var open := segment.find("[")
	if open < 0:
		return {"name": segment, "index": -1}
	if not segment.ends_with("]") or open == 0:
		return {}
	var number := segment.substr(open + 1, segment.length() - open - 2)
	if not number.is_valid_int() or number.to_int() < 0:
		return {}
	return {"name": segment.substr(0, open), "index": number.to_int()}


static func _meta_row(table: TryllParamsTable, field: String) -> Dictionary:
	var row: Variant = table.get_field_meta().get(field)
	return row if row is Dictionary else {}


static func _new_table(cls: String) -> TryllParamsTable:
	if cls.is_empty() or not ClassDB.can_instantiate(cls):
		return null
	var table := ClassDB.instantiate(cls) as TryllParamsTable
	if table != null:
		table.ensure_sub_tables()
	return table


# The settable properties of a params object: stored script-visible properties, without the
# Resource built-ins. name -> property info dictionary.
static func _settable_properties(target: Object) -> Dictionary:
	var result := {}
	for info: Dictionary in target.get_property_list():
		var prop_name := str(info["name"])
		if (int(info["usage"]) & PROPERTY_USAGE_STORAGE) == 0:
			continue
		if prop_name == "script" or prop_name.begins_with("resource_") or prop_name.begins_with("metadata/"):
			continue
		result[prop_name] = info
	return result


static func _set_leaf(target: TryllParamsTable, prop_name: String, value: Variant, auto_override: bool, path: String) -> String:
	var properties := _settable_properties(target)
	if not properties.has(prop_name):
		if path == prop_name:
			return "%s has no property '%s'" % [target.get_class(), prop_name]
		return "%s has no property '%s' (path '%s')" % [target.get_class(), prop_name, path]
	var info: Dictionary = properties[prop_name]
	var row := _meta_row(target, prop_name)
	var converted := _convert(value, info, row, path)
	if converted.has("error"):
		return converted["error"]
	target.set(prop_name, converted["value"])
	if auto_override and bool(row.get("nullable", false)):
		var switch_name := "override_" + prop_name
		if properties.has(switch_name):
			target.set(switch_name, true)
	return ""


# {value} or {error} for a value bound for the property described by info (property list entry)
# and row (field meta; empty for helper properties such as override_* and *_text_id).
static func _convert(value: Variant, info: Dictionary, row: Dictionary, path: String) -> Dictionary:
	var kind := typeof(value)
	match int(info["type"]):
		TYPE_STRING:
			if kind == TYPE_STRING or kind == TYPE_STRING_NAME:
				return {"value": str(value)}
			return _type_error(path, "a String", value)
		TYPE_BOOL:
			if kind == TYPE_BOOL:
				return {"value": value}
			return _type_error(path, "a bool", value)
		TYPE_INT:
			if kind == TYPE_INT:
				return {"value": value}
			if kind == TYPE_FLOAT and is_equal_approx(float(value), roundf(float(value))):
				return {"value": int(value)}
			return _type_error(path, "an int", value)
		TYPE_FLOAT:
			if kind == TYPE_FLOAT or kind == TYPE_INT:
				return {"value": float(value)}
			return _type_error(path, "a float", value)
		TYPE_PACKED_STRING_ARRAY:
			if kind == TYPE_PACKED_STRING_ARRAY:
				return {"value": PackedStringArray(value)}
			if kind == TYPE_ARRAY:
				var strings := PackedStringArray()
				for item: Variant in value:
					if typeof(item) != TYPE_STRING and typeof(item) != TYPE_STRING_NAME:
						return _type_error(path, "an array of String", value)
					strings.append(str(item))
				return {"value": strings}
			return _type_error(path, "a PackedStringArray", value)
		TYPE_OBJECT:
			var table_class := str(row.get("table", "")) if not row.is_empty() else str(info.get("hint_string", ""))
			return _convert_table(value, table_class, path)
		TYPE_ARRAY:
			var element_class := str(row.get("table", ""))
			if element_class.is_empty():
				return _type_error(path, "a supported value", value)
			if kind != TYPE_ARRAY:
				return _type_error(path, "an Array of %s or of Dictionary" % element_class, value)
			var elements: Array = []
			var index := 0
			for item: Variant in value:
				var element := _convert_table(item, element_class, "%s[%d]" % [path, index])
				if element.has("error"):
					return element
				if element["value"] == null:
					return {"error": "'%s[%d]' must not be null" % [path, index]}
				elements.append(element["value"])
				index += 1
			return {"value": _typed_resource_array(element_class, elements)}
	return _type_error(path, "a supported value", value)


static func _convert_table(value: Variant, table_class: String, path: String) -> Dictionary:
	if value is Dictionary:
		var table := _new_table(table_class)
		if table == null:
			return {"error": "cannot create a %s for '%s'" % [table_class, path]}
		var problem := apply_properties(table, value)
		if not problem.is_empty():
			return {"error": "%s (in '%s')" % [problem, path]}
		return {"value": table}
	if value is Object and value != null and (value as Object).is_class(table_class):
		return {"value": value}
	return _type_error(path, "a %s or a Dictionary" % table_class, value)


static func _typed_resource_array(element_class: String, elements: Array) -> Array:
	var typed := Array([], TYPE_OBJECT, StringName(element_class), null)
	typed.append_array(elements)
	return typed


static func _type_error(path: String, expected: String, value: Variant) -> Dictionary:
	var got := type_string(typeof(value))
	if value is Object and value != null:
		got = (value as Object).get_class()
	return {"error": "'%s' expects %s, got %s" % [path, expected, got]}
