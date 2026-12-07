# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The single place the editor reads node-params structure from (Unity [code]TryllNodeTypeRegistry[/code]).
##
## Field facts come from [method TryllParamsTable.get_field_meta] of the generated params classes,
## so they hold in every tree that has the native library. The editor-only
## [code]tryll_node_schema.json[/code] ([constant SCHEMA_PATH]) adds the type order, display names,
## docs and the group list when it exists; without it the types come from [ClassDB].
## [br][br]
## A [i]type[/i] argument is a params object ([TryllParamsTable]), a class name
## ([code]"TryllGenerateParams"[/code]), a short node type name ([code]"Generate"[/code]) or a builder
## name ([code]"add_generate"[/code]). Field metadata is cached per class.
## [br][br]
## [method is_write_conditional] mirrors the server's [code]writeIsConditional[/code]: true for
## IntentToInstruction (writes only on a storage hit) and for ToolCall in CallOrAnswer mode (writes
## only when the model answers instead of calling a tool).

## Editor copy of the node schema written by the codegen [code]godot[/code] target.
const SCHEMA_PATH := "res://addons/tryll/generated/tryll_node_schema.json"
## Native base class of every node-params class.
const PARAMS_BASE_CLASS := "TryllNodeParams"
## Display name of a missing type (Unity).
const NULL_DISPLAY_NAME := "<null>"
## Field name of a Mustache template (Generate, GenerateAndSpeak, Transform, Summarize).
const TEMPLATE_FIELD := "template"
## Field names that hold filter JSON, in this order: Retrieve / ClassifyIntent filter, Branch condition.
const FILTER_JSON_FIELDS: Array[String] = ["filter", "condition"]
## Group that the graph inspector folds by default.
const GROUP_ADVANCED := "Advanced"
## Group the graph canvas edits through ports (hidden in the graph inspector).
const GROUP_EXITS := "Exits"
## Section order used when the schema file is missing (spec 04 section 2).
const DEFAULT_GROUPS: Array[String] = ["Input", "Model", "Prompt", "Storage", "Behavior", "Output", "Advanced", "Exits"]
## Class of the ToolCall params (conditional write in CallOrAnswer mode).
const TOOL_CALL_CLASS := "TryllToolCallParams"
## Class of the IntentToInstruction params (always a conditional write).
const INTENT_TO_INSTRUCTION_CLASS := "TryllIntentToInstructionParams"

static var _meta_by_class: Dictionary = {}
static var _schema: Dictionary = {}
static var _schema_stamp: int = -2
static var _fallback_types: PackedStringArray = PackedStringArray()


## The parsed node schema ([constant SCHEMA_PATH]), or an empty dictionary when the file is
## missing or invalid. Re-read when the file's modification time changes.
static func schema() -> Dictionary:
	if not FileAccess.file_exists(SCHEMA_PATH):
		_schema = {}
		_schema_stamp = -2
		return _schema
	var stamp := FileAccess.get_modified_time(SCHEMA_PATH)
	if stamp == _schema_stamp:
		return _schema
	_schema_stamp = stamp
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(SCHEMA_PATH))
	_schema = parsed if parsed is Dictionary else {}
	return _schema


## Every concrete node-params class name, in union order (Generate first).
static func node_param_types() -> PackedStringArray:
	var result := PackedStringArray()
	for entry: Variant in schema().get("nodes", []):
		if entry is Dictionary and ClassDB.class_exists(str(entry.get("class", ""))):
			result.append(str(entry["class"]))
	if not result.is_empty():
		return result
	if _fallback_types.is_empty():
		_fallback_types = _types_from_class_db()
	return _fallback_types


## Every short node type name ([code]Generate[/code], [code]ToolCall[/code], ...), in union order.
static func node_type_names() -> PackedStringArray:
	var result := PackedStringArray()
	for cls: String in node_param_types():
		result.append(display_name(cls))
	return result


## Node-params class names sorted by display name (ordinal), for an "Add Node" menu.
static func types_by_display_name() -> PackedStringArray:
	var classes: Array = Array(node_param_types())
	classes.sort_custom(func(a: String, b: String) -> bool: return display_name(a) < display_name(b))
	return PackedStringArray(classes)


## The params class name of [param type] (see the class description for accepted forms), or
## [code]""[/code] when it names no params class.
static func class_of(type: Variant) -> String:
	if type == null:
		return ""
	if type is Object:
		return (type as Object).get_class()
	var text := str(type)
	if text.is_empty():
		return ""
	if ClassDB.class_exists(text) and ClassDB.is_parent_class(text, "TryllParamsTable"):
		return text
	for entry: Variant in schema().get("nodes", []):
		if entry is Dictionary and (str(entry.get("type_name", "")) == text or str(entry.get("builder_name", "")) == text):
			return str(entry.get("class", ""))
	var guess := "Tryll%sParams" % text
	if ClassDB.class_exists(guess):
		return guess
	return ""


## The schema entry of the node type [param type] ([code]{type_name, class, docs, docs_url, exits, fields, ...}[/code]),
## or an empty dictionary.
static func schema_node(type: Variant) -> Dictionary:
	var cls := class_of(type)
	if cls.is_empty():
		return {}
	for entry: Variant in schema().get("nodes", []):
		if entry is Dictionary and str(entry.get("class", "")) == cls:
			return entry
	return {}


## Inspector display name: the short node type name ([code]Generate[/code]); a class that is not a
## node type keeps its class name; [constant NULL_DISPLAY_NAME] for null or an unknown name.
static func display_name(type: Variant) -> String:
	var cls := class_of(type)
	if cls.is_empty():
		return NULL_DISPLAY_NAME
	var entry := schema_node(cls)
	if not entry.is_empty():
		return str(entry.get("type_name", cls))
	if ClassDB.is_parent_class(cls, PARAMS_BASE_CLASS) and ClassDB.can_instantiate(cls):
		var params := ClassDB.instantiate(cls) as TryllNodeParams
		if params != null:
			var type_name := params.get_node_type_name()
			if not type_name.is_empty():
				return type_name
	return cls


## Documentation URL of the node type, or [code]""[/code].
static func docs_url(type: Variant) -> String:
	if type is TryllNodeParams:
		return (type as TryllNodeParams).get_docs_url()
	var entry := schema_node(type)
	if not entry.is_empty():
		return str(entry.get("docs_url", ""))
	var cls := class_of(type)
	if not cls.is_empty() and ClassDB.is_parent_class(cls, PARAMS_BASE_CLASS) and ClassDB.can_instantiate(cls):
		var params := ClassDB.instantiate(cls) as TryllNodeParams
		return params.get_docs_url() if params != null else ""
	return ""


## Section order of the params inspector ([constant DEFAULT_GROUPS] without the schema file).
static func groups() -> PackedStringArray:
	var listed: Variant = schema().get("groups", [])
	if listed is Array and not (listed as Array).is_empty():
		return PackedStringArray(listed)
	return PackedStringArray(DEFAULT_GROUPS)


## A new params object of [param type] with its sub-tables allocated (what "Add Node" creates),
## or [code]null[/code] when the type is unknown.
static func new_params(type: Variant) -> TryllNodeParams:
	var cls := class_of(type)
	if cls.is_empty() or not ClassDB.is_parent_class(cls, PARAMS_BASE_CLASS) or not ClassDB.can_instantiate(cls):
		return null
	var params := ClassDB.instantiate(cls) as TryllNodeParams
	if params != null:
		params.ensure_sub_tables()
	return params


## The field metadata of [param type] ([method TryllParamsTable.get_field_meta]), cached per class.
## Empty for an unknown type.
static func field_meta(type: Variant) -> Dictionary:
	var cls := class_of(type)
	if cls.is_empty():
		return {}
	if _meta_by_class.has(cls):
		return _meta_by_class[cls]
	var meta: Dictionary = {}
	if type is TryllParamsTable:
		meta = (type as TryllParamsTable).get_field_meta()
	elif ClassDB.can_instantiate(cls):
		var table := ClassDB.instantiate(cls) as TryllParamsTable
		if table != null:
			meta = table.get_field_meta()
	_meta_by_class[cls] = meta
	return meta


## The fields that name an exit, in editor order: [code][{field: String, exit_name: String}][/code]
## ([code]exit_name[/code] is the wire exit name, the prefix of [code]<exit_name>_exit[/code]).
static func get_exit_fields(type: Variant) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var meta := field_meta(type)
	for field: String in meta:
		var exit_name := str(meta[field].get("exit", ""))
		if not exit_name.is_empty():
			result.append({"field": field, "exit_name": exit_name})
	return result


## The exit target in [param field] of [param params] ([code]""[/code] = END, also for null).
static func read_exit(params: Object, field: String) -> String:
	return read_string(params, field)


## Sets the exit [param field] of [param params] to [param target] (null is stored as [code]""[/code]).
static func write_exit(params: Object, field: String, target: Variant) -> void:
	write_string(params, field, target)


## The single field that names the slot the node writes ([code]output_name[/code]), or [code]""[/code]
## when the type produces no named slot. First match wins.
static func get_slot_name_field(type: Variant) -> String:
	var meta := field_meta(type)
	for field: String in meta:
		if bool(meta[field].get("slot_name", false)):
			return field
	return ""


## The string fields that select an input slot ([code]input[/code]), in editor order.
static func get_slot_input_fields(type: Variant) -> PackedStringArray:
	var result := PackedStringArray()
	var meta := field_meta(type)
	for field: String in meta:
		if bool(meta[field].get("slot_input", false)):
			result.append(field)
	return result


## The Mustache template fields: exactly the string field named [constant TEMPLATE_FIELD], never
## [code]system_prompt[/code] or other text.
static func get_template_fields(type: Variant) -> PackedStringArray:
	var result := PackedStringArray()
	var row: Variant = field_meta(type).get(TEMPLATE_FIELD)
	if row is Dictionary and str(row.get("kind", "")) == "string":
		result.append(TEMPLATE_FIELD)
	return result


## The filter-JSON fields: the string fields named [code]filter[/code] and [code]condition[/code], in
## that order.
static func get_filter_json_fields(type: Variant) -> PackedStringArray:
	var result := PackedStringArray()
	var meta := field_meta(type)
	for field_name: String in FILTER_JSON_FIELDS:
		var row: Variant = meta.get(field_name)
		if row is Dictionary and str(row.get("kind", "")) == "string":
			result.append(field_name)
	return result


## The model-name fields: [code][{field, unity_name, model_kind}][/code] in editor order
## ([code]model_kind[/code] is [code]language[/code], [code]embedding[/code], [code]stt[/code],
## [code]tts[/code] or [code]vad[/code]).
static func get_model_fields(type: Variant) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var meta := field_meta(type)
	for field: String in meta:
		var row: Dictionary = meta[field]
		var kind := str(row.get("model_kind", ""))
		if not kind.is_empty() and str(row.get("kind", "")) == "string":
			result.append({"field": field, "unity_name": str(row.get("unity_name", TryllNaming.pascal(field))), "model_kind": kind})
	return result


## The storage file-picker fields declared on [param type] itself (not on sub-tables):
## [code][{field, unity_name, file_picker}][/code] ([code]file_picker[/code] is [code]plain[/code] or
## [code]embedded[/code]).
static func get_file_picker_fields(type: Variant) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var meta := field_meta(type)
	for field: String in meta:
		var row: Dictionary = meta[field]
		var picker := str(row.get("file_picker", ""))
		if not picker.is_empty() and str(row.get("kind", "")) == "string":
			result.append({"field": field, "unity_name": str(row.get("unity_name", TryllNaming.pascal(field))), "file_picker": picker})
	return result


## True when the node's slot write does not happen on every execution: IntentToInstruction always,
## ToolCall when its mode is CallOrAnswer. Hard-coded per type, as on the server.
static func is_write_conditional(node: TryllNodeDescription) -> bool:
	if node == null or node.params == null:
		return false
	if node.params.is_class(INTENT_TO_INSTRUCTION_CLASS):
		return true
	return is_tool_call_or_answer(node.params)


## True when [param params] is a ToolCall in CallOrAnswer mode.
static func is_tool_call_or_answer(params: Object) -> bool:
	return params != null and params.is_class(TOOL_CALL_CLASS) \
			and int(params.get("mode")) == TryllEnums.TOOL_CALL_MODE_CALL_OR_ANSWER


## The string value of [param field] on [param object]; [code]""[/code] for null objects and values.
static func read_string(object: Object, field: String) -> String:
	if object == null:
		return ""
	var value: Variant = object.get(field)
	return "" if value == null else str(value)


## Writes [param value] (null becomes [code]""[/code]) to [param field] of [param object].
static func write_string(object: Object, field: String, value: Variant) -> void:
	if object == null:
		return
	object.set(field, "" if value == null else str(value))


static func _types_from_class_db() -> PackedStringArray:
	var by_ordinal: Array = []
	for cls: String in ClassDB.get_inheriters_from_class(PARAMS_BASE_CLASS):
		if not ClassDB.can_instantiate(cls):
			continue
		var params := ClassDB.instantiate(cls) as TryllNodeParams
		if params != null:
			by_ordinal.append([params.get_node_type(), cls])
	by_ordinal.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) < int(b[0]))
	var result := PackedStringArray()
	for pair: Array in by_ordinal:
		result.append(str(pair[1]))
	return result
