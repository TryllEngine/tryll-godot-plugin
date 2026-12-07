# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The node fields a Dialog Lab variant may override, and applying overrides to a params copy
## (spec 06 3.3; Unity [code]TryllNodeFieldReflection[/code]).
##
## Fields come from the generated metadata ([method TryllParamsTable.get_field_meta]), in editor order,
## skipping structural fields (ChangeParams rejects them with 3006):
## [br]- the [code]sampling[/code] sub-table ([code]TryllSamplingOverrides[/code]) gives one optional entry per nullable
## int or float sub-field: path [code]Sampling.<Sub>[/code], label [code]Sampling ▸ <Split Pascal>[/code]; blank = unset;
## [br]- the output-filter sub-table ([code]TryllOutputFilterOverrides[/code]) gives one entry per bool or int
## sub-field: path [code]<Field>.<Sub>[/code], label [code]Output Filter ▸ <Split Pascal>[/code];
## [br]- string (multiline when the field is), int, float, bool and enum fields that are not nullable give
## path [code]<Field>[/code] and the split Pascal name as label. Other sub-tables, arrays and nullable
## top-level scalars are not offered, as in Unity.
## [br][br]
## Field paths use the Unity names ([code]SystemPrompt[/code], [code]Sampling.Seed[/code]) because they are stored in
## the persisted variants and the export. Values are text: invariant numbers, [code]true[/code] /
## [code]false[/code] (any case), enum members by their Unity name ([code]Streamed[/code]).

const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")
const TextFormat := preload("res://addons/tryll/editor/dialog_lab/core/lab_text_format.gd")

## Value editor kind of an overridable field.
enum FieldKind { STRING, MULTILINE_STRING, INT, FLOAT, BOOL, ENUM }

## Sub-table class whose nullable scalars are offered one by one.
const SAMPLING_TABLE := "TryllSamplingOverrides"
## Sub-table class whose bool and int fields are offered one by one.
const OUTPUT_FILTER_TABLE := "TryllOutputFilterOverrides"
## Where the editor-only schema JSON with the enum member names lives.
const SCHEMA_JSON_PATH := "res://addons/tryll/generated/tryll_node_schema.json"
## Class holding the generated enum constants.
const ENUMS_CLASS := &"TryllEnums"

static var _fields_by_class: Dictionary = {}
static var _enum_cache: Dictionary = {}
static var _schema_enums: Variant = null


## One field a variant may override.
class OverridableField:
	extends RefCounted
	## Unity-form path ([code]SystemPrompt[/code], [code]Sampling.Seed[/code]).
	var field_path: String = ""
	## Label for people ([code]System Prompt[/code], [code]Sampling ▸ Top P[/code]).
	var display_name: String = ""
	## [enum FieldKind].
	var kind: int = FieldKind.STRING
	## Enum short name ([code]SendAnswer[/code]) for enum fields.
	var enum_name: String = ""
	## Blank value = unset (sampling fields).
	var is_optional: bool = false
	## Lower bound ([float]) or [code]null[/code].
	var min_value: Variant = null
	## Upper bound ([float]) or [code]null[/code].
	var max_value: Variant = null
	## Property holding the sub-table, or [code]""[/code] for a top-level field.
	var table_property: String = ""
	## The property set on the params (or on the sub-table).
	var property: String = ""
	## The [code]override_<field>[/code] switch of a nullable field, or [code]""[/code].
	var override_property: String = ""
	## True for a localizable text field (its [code]<field>_localized[/code] switch is cleared on override).
	var localizable: bool = false


## The overridable fields of a params class ([code]TryllGenerateParams[/code]), cached per class. Empty
## for an unknown class.
static func fields_for_class(params_class: String) -> Array:
	if _fields_by_class.has(params_class):
		return _fields_by_class[params_class]
	var fields: Array = []
	if ClassDB.class_exists(params_class) and ClassDB.can_instantiate(params_class):
		var instance: Object = ClassDB.instantiate(params_class)
		if instance is TryllParamsTable:
			fields = _enumerate(instance as TryllParamsTable)
	_fields_by_class[params_class] = fields
	return fields


## The overridable fields of [param params] ([OverridableField]s). Empty for null.
static func overridable_fields(params: TryllParamsTable) -> Array:
	if params == null:
		return []
	return fields_for_class(params.get_class())


## The field at [param field_path] on a params class, or [code]null[/code].
static func find_field(params_class: String, field_path: String) -> OverridableField:
	for field: OverridableField in fields_for_class(params_class):
		if field.field_path == field_path:
			return field
	return null


## The Unity member names of a generated enum ([code]SendAnswer[/code] -> [code]None, Whole, Streamed[/code]),
## in value order, paired with their values: [code]{names: PackedStringArray, values: PackedInt64Array}[/code].
static func enum_members(enum_name: String) -> Dictionary:
	if _enum_cache.has(enum_name):
		return _enum_cache[enum_name]
	var names := PackedStringArray()
	var values := PackedInt64Array()
	var schema := _schema_enum_values(enum_name)
	if not schema.is_empty():
		for row: Variant in schema:
			if row is Dictionary:
				names.append(str(row.get("name", "")))
				values.append(int(row.get("value", 0)))
	elif ClassDB.class_exists(ENUMS_CLASS):
		var prefix := _upper_snake(enum_name) + "_"
		for constant: String in ClassDB.class_get_enum_constants(ENUMS_CLASS, enum_name, true):
			names.append(TryllNaming.pascal(constant.trim_prefix(prefix)))
			values.append(ClassDB.class_get_integer_constant(ENUMS_CLASS, constant))
	var members := {"names": names, "values": values}
	_enum_cache[enum_name] = members
	return members


## The current value of [param field] on [param params] as override text (blank for an unset
## optional field).
static func get_value(params: TryllParamsTable, field: OverridableField) -> String:
	if params == null or field == null:
		return ""
	var owner := _owner_of(params, field, false)
	if owner == null:
		return ""
	if not field.override_property.is_empty() and not bool(owner.get(field.override_property)):
		return ""
	var value: Variant = owner.get(field.property)
	match field.kind:
		FieldKind.STRING, FieldKind.MULTILINE_STRING:
			return str(value)
		FieldKind.INT:
			return str(int(value))
		FieldKind.FLOAT:
			return TextFormat.shortest_f32(float(value))
		FieldKind.BOOL:
			return "true" if bool(value) else "false"
		FieldKind.ENUM:
			var members := enum_members(field.enum_name)
			var at := (members.values as PackedInt64Array).find(int(value))
			return (members.names as PackedStringArray)[at] if at >= 0 else str(int(value))
	return ""


## Checks [param value] for [param field]. Returns [code]""[/code] when valid, else [code]invalid bool[/code],
## [code]invalid enum value '<v>'[/code], [code]value required[/code], [code]invalid int[/code], [code]invalid float[/code],
## [code]must be ≥ <min>[/code] or [code]must be ≤ <max>[/code].
static func validate_value(field: OverridableField, value: String) -> String:
	match field.kind:
		FieldKind.STRING, FieldKind.MULTILINE_STRING:
			return ""
		FieldKind.BOOL:
			return "" if bool(TextFormat.try_parse_bool(value).ok) else "invalid bool"
		FieldKind.ENUM:
			return "" if (enum_members(field.enum_name).names as PackedStringArray).has(value) \
					else "invalid enum value '%s'" % value
	return _validate_number(field, value, not field.is_optional).error


## Applies [param overrides] ([ParamOverride]s; their node names are not checked) to [param target].
## Returns [code]""[/code] on success, else [code]missing params target[/code], [code]unknown field '<path>'[/code] or
## [code]<path>: <validation message>[/code]; overrides before the failing one stay applied. An overridden
## localizable text has its [code]<field>_localized[/code] switch cleared, so the literal text wins over a
## Text ID. A blank optional value clears the field's [code]override_<field>[/code] switch.
static func try_apply(target: TryllParamsTable, overrides: Array) -> String:
	if target == null:
		return "missing params target"
	var fields: Dictionary = {}
	for field: OverridableField in overridable_fields(target):
		fields[field.field_path] = field
	for o: Variant in overrides:
		if not (o is LabData.ParamOverride):
			continue
		var item := o as LabData.ParamOverride
		var field: OverridableField = fields.get(item.field_path)
		if field == null:
			return "unknown field '%s'" % item.field_path
		var error := _set_value(target, field, item.value)
		if not error.is_empty():
			return "%s: %s" % [item.field_path, error]
	return ""


## Problems of [param overrides] ([ParamOverride]s) against [param graph], without changing anything:
## [code]<node>.<field>: node not in this workflow[/code], [code]<node>.<field>: field not overridable on
## <ParamsClass>[/code], [code]<node>.<field>: <validation message>[/code].
static func collect_override_problems(graph: TryllGraphDescription, overrides: Array) -> PackedStringArray:
	var problems := PackedStringArray()
	var by_name: Dictionary = {}
	if graph != null:
		for node: TryllNodeDescription in graph.nodes:
			if node != null and node.params != null and not by_name.has(node.node_name):
				by_name[node.node_name] = node.params.get_class()
	for o: Variant in overrides:
		if not (o is LabData.ParamOverride):
			continue
		var item := o as LabData.ParamOverride
		var where := "%s.%s" % [item.node_name, item.field_path]
		if not by_name.has(item.node_name):
			problems.append(where + ": node not in this workflow")
			continue
		var params_class := String(by_name[item.node_name])
		var field := find_field(params_class, item.field_path)
		if field == null:
			problems.append("%s: field not overridable on %s" % [where, params_class])
			continue
		var error := validate_value(field, item.value)
		if not error.is_empty():
			problems.append("%s: %s" % [where, error])
	return problems


## Names of the nodes of [param graph] whose params have a [code]sampling[/code] sub-table (the nodes the
## runner seeds through [code]Sampling.Seed[/code]), in order.
static func sampling_node_names(graph: TryllGraphDescription) -> PackedStringArray:
	var names := PackedStringArray()
	if graph == null:
		return names
	for node: TryllNodeDescription in graph.nodes:
		if node != null and node.params != null and has_sampling(node.params):
			names.append(node.node_name)
	return names


## True when [param params] has a sampling sub-table.
static func has_sampling(params: TryllParamsTable) -> bool:
	if params == null:
		return false
	var meta := params.get_field_meta()
	for field_name: String in meta:
		var row: Dictionary = meta[field_name]
		if str(row.get("kind", "")) == "table" and str(row.get("table", "")) == SAMPLING_TABLE:
			return true
	return false


## Unity's label split: a space before every upper-case letter that follows a non-upper-case one
## ([code]TopP[/code] -> [code]Top P[/code], [code]LLMNode[/code] -> [code]LLMNode[/code]).
static func split_pascal_case(text: String) -> String:
	var out := ""
	for i in text.length():
		var c := text[i]
		if i > 0 and _is_upper(c) and not _is_upper(text[i - 1]):
			out += " "
		out += c
	return out


static func _enumerate(params: TryllParamsTable) -> Array:
	var result: Array = []
	var meta := params.get_field_meta()
	for field_name: String in meta:
		var row: Dictionary = meta[field_name]
		if bool(row.get("structural", false)):
			continue
		var unity_name := str(row.get("unity_name", TryllNaming.pascal(field_name)))
		var kind := str(row.get("kind", ""))
		if kind == "table":
			var table := str(row.get("table", ""))
			if table == SAMPLING_TABLE:
				result.append_array(_enumerate_sub_table(field_name, unity_name, table, "Sampling ▸ ", true))
			elif table == OUTPUT_FILTER_TABLE:
				result.append_array(_enumerate_sub_table(field_name, unity_name, table, "Output Filter ▸ ", false))
			continue
		if bool(row.get("nullable", false)):
			continue
		var field := _scalar_field(row, kind)
		if field == null:
			continue
		field.field_path = unity_name
		field.display_name = split_pascal_case(unity_name)
		field.property = field_name
		field.localizable = bool(row.get("localizable", false))
		result.append(field)
	return result


static func _enumerate_sub_table(table_property: String, unity_name: String, table_class: String,
		label_prefix: String, sampling: bool) -> Array:
	var result: Array = []
	if not ClassDB.class_exists(table_class) or not ClassDB.can_instantiate(table_class):
		return result
	var table: Object = ClassDB.instantiate(table_class)
	if not (table is TryllParamsTable):
		return result
	var meta := (table as TryllParamsTable).get_field_meta()
	for sub_name: String in meta:
		var row: Dictionary = meta[sub_name]
		var kind := str(row.get("kind", ""))
		var nullable := bool(row.get("nullable", false))
		var field: OverridableField = null
		if sampling:
			if not nullable or (kind != "int" and kind != "float"):
				continue
			field = _scalar_field(row, kind)
			field.is_optional = true
			field.override_property = "override_" + sub_name
		else:
			if nullable or (kind != "bool" and kind != "int"):
				continue
			field = _scalar_field(row, kind)
		var sub_unity := str(row.get("unity_name", TryllNaming.pascal(sub_name)))
		field.field_path = unity_name + "." + sub_unity
		field.display_name = label_prefix + split_pascal_case(sub_unity)
		field.table_property = table_property
		field.property = sub_name
		result.append(field)
	return result


static func _scalar_field(row: Dictionary, kind: String) -> OverridableField:
	var field := OverridableField.new()
	match kind:
		"string":
			field.kind = FieldKind.MULTILINE_STRING if bool(row.get("multiline", false)) else FieldKind.STRING
		"int":
			field.kind = FieldKind.INT
		"float":
			field.kind = FieldKind.FLOAT
		"bool":
			field.kind = FieldKind.BOOL
		"enum":
			field.kind = FieldKind.ENUM
			field.enum_name = str(row.get("enum", ""))
		_:
			return null
	if field.kind == FieldKind.INT or field.kind == FieldKind.FLOAT:
		var lo: Variant = row.get("range_min")
		var hi: Variant = row.get("range_max")
		field.min_value = float(lo) if lo != null else null
		field.max_value = float(hi) if hi != null else null
	return field


static func _owner_of(params: TryllParamsTable, field: OverridableField, create: bool) -> Object:
	if field.table_property.is_empty():
		return params
	var table: Variant = params.get(field.table_property)
	if table == null and create:
		params.ensure_sub_tables()
		table = params.get(field.table_property)
	return table as Object


static func _set_value(target: TryllParamsTable, field: OverridableField, value: String) -> String:
	var owner := _owner_of(target, field, true)
	if owner == null:
		return "unknown field '%s'" % field.field_path
	var numeric := field.kind == FieldKind.INT or field.kind == FieldKind.FLOAT
	if field.is_optional and numeric and value.strip_edges().is_empty():
		owner.set(field.override_property, false)
		return ""
	var error := validate_value(field, value)
	if not error.is_empty():
		return error
	match field.kind:
		FieldKind.STRING, FieldKind.MULTILINE_STRING:
			owner.set(field.property, value)
			if field.localizable:
				owner.set(field.property + "_localized", false)
		FieldKind.INT:
			owner.set(field.property, int(TextFormat.try_parse_int(value).value))
		FieldKind.FLOAT:
			owner.set(field.property, float(TextFormat.try_parse_float(value).value))
		FieldKind.BOOL:
			owner.set(field.property, bool(TextFormat.try_parse_bool(value).value))
		FieldKind.ENUM:
			var members := enum_members(field.enum_name)
			var at := (members.names as PackedStringArray).find(value)
			owner.set(field.property, (members.values as PackedInt64Array)[at])
	if not field.override_property.is_empty():
		owner.set(field.override_property, true)
	return ""


# Number validation shared by validate_value and the setters: {error, value}.
static func _validate_number(field: OverridableField, value: String, required: bool) -> Dictionary:
	if value.strip_edges().is_empty():
		return {"error": "value required" if required else "", "value": 0.0}
	var parsed := 0.0
	if field.kind == FieldKind.INT:
		var as_int := TextFormat.try_parse_int(value)
		if not bool(as_int.ok):
			return {"error": "invalid int", "value": 0.0}
		parsed = float(as_int.value)
	elif field.kind == FieldKind.FLOAT:
		var as_float := TextFormat.try_parse_float(value)
		if not bool(as_float.ok):
			return {"error": "invalid float", "value": 0.0}
		parsed = TextFormat.to_f32(float(as_float.value))
	else:
		return {"error": "", "value": 0.0}
	if field.min_value != null and parsed < TextFormat.to_f32(float(field.min_value)):
		return {"error": "must be ≥ " + TextFormat.shortest_f32(float(field.min_value)), "value": parsed}
	if field.max_value != null and parsed > TextFormat.to_f32(float(field.max_value)):
		return {"error": "must be ≤ " + TextFormat.shortest_f32(float(field.max_value)), "value": parsed}
	return {"error": "", "value": parsed}


static func _schema_enum_values(enum_name: String) -> Array:
	if _schema_enums == null:
		_schema_enums = {}
		if FileAccess.file_exists(SCHEMA_JSON_PATH):
			var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(SCHEMA_JSON_PATH))
			if parsed is Dictionary and (parsed as Dictionary).get("enums") is Dictionary:
				_schema_enums = (parsed as Dictionary)["enums"]
	var entry: Variant = (_schema_enums as Dictionary).get(enum_name)
	if entry is Dictionary and (entry as Dictionary).get("values") is Array:
		return (entry as Dictionary)["values"]
	return []


static func _upper_snake(pascal_name: String) -> String:
	var out := ""
	for i in pascal_name.length():
		var c := pascal_name[i]
		if i > 0 and _is_upper(c):
			var prev := pascal_name[i - 1]
			var next_lower := i + 1 < pascal_name.length() and not _is_upper(pascal_name[i + 1])
			if not _is_upper(prev) or next_lower:
				out += "_"
		out += c.to_upper()
	return out


static func _is_upper(c: String) -> bool:
	return c != c.to_lower() and c == c.to_upper()
