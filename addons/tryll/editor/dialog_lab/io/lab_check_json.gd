# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## JSON form of typed Dialog Lab checks and their outcomes in the JSONL export, format 4 (spec 06 3.7).
##
## A check is written as [code]{"type":"must_contain","enabled":true,"note":"","text":"...","case_sensitive":false}[/code]:
## [code]type[/code] is [method TryllDialogCheck.get_type_id], never a script or class name, then
## [code]enabled[/code] and [code]note[/code], then the fields of that type in a fixed order (see [method write]). An
## outcome is [code]{"scope","index","type","kind","passed","arg","actual"?,"label"}[/code], with [code]actual[/code] only
## when it is non-empty. Writing and reading live together so they cannot drift, and every byte matches
## Unity's [code]TryllDialogCheckJson[/code]: lines are built by concatenation with the shared escaping
## ([code]lab_text_format.gd[/code] [code]quote[/code]), never with [method JSON.stringify].
## [br][br]
## Reading is tolerant like Unity's reader: a missing or mistyped field takes its default, and only an
## unknown or missing [code]type[/code] is an error ([code]unknown check type "<type>"[/code]).

const LabData := preload("res://addons/tryll/editor/dialog_lab/core/lab_data.gd")
const Json := preload("res://addons/tryll/editor/dialog_lab/core/tryll_json.gd")
const TextFormat := preload("res://addons/tryll/editor/dialog_lab/core/lab_text_format.gd")


## One check as a compact JSON object. Field order after [code]type, enabled, note[/code]:
## contain checks [code]text, case_sensitive[/code]; regex checks [code]pattern[/code]; word count
## [code]min, max[/code] (integers); intent is [code]node, intent[/code]; intent not found / unsure [code]node[/code];
## attribute equals [code]node, name, value[/code]; attribute in range [code]node, name, min, max[/code] (32-bit
## floats in their shortest round-trip text, [code]0.25[/code], [code]1[/code]); calls tool [code]tool_name[/code];
## calls no tool nothing more. A null check writes [code]null[/code].
static func write(check: TryllDialogCheck) -> String:
	if check == null:
		return "null"
	var parts := PackedStringArray()
	parts.append("{")
	parts.append(_kv_str("type", check.get_type_id(), true))
	parts.append(_kv_bool("enabled", check.enabled))
	parts.append(_kv_str("note", check.note))
	match check.get_type_id():
		TryllDialogCheck.TYPE_MUST_CONTAIN, TryllDialogCheck.TYPE_MUST_NOT_CONTAIN:
			parts.append(_kv_str("text", _field_str(check, "text")))
			parts.append(_kv_bool("case_sensitive", bool(check.get("case_sensitive"))))
		TryllDialogCheck.TYPE_REGEX_FORBID, TryllDialogCheck.TYPE_REGEX_MATCH:
			parts.append(_kv_str("pattern", _field_str(check, "pattern")))
		TryllDialogCheck.TYPE_WORD_COUNT:
			parts.append(_kv_int("min", int(check.get("min"))))
			parts.append(_kv_int("max", int(check.get("max"))))
		TryllDialogCheck.TYPE_INTENT_IS:
			parts.append(_kv_str("node", _field_str(check, "node")))
			parts.append(_kv_str("intent", _field_str(check, "intent")))
		TryllDialogCheck.TYPE_INTENT_NOT_FOUND, TryllDialogCheck.TYPE_INTENT_UNSURE:
			parts.append(_kv_str("node", _field_str(check, "node")))
		TryllDialogCheck.TYPE_ATTRIBUTE_EQUALS:
			parts.append(_kv_str("node", _field_str(check, "node")))
			parts.append(_kv_str("name", _field_str(check, "name")))
			parts.append(_kv_str("value", _field_str(check, "value")))
		TryllDialogCheck.TYPE_ATTRIBUTE_IN_RANGE:
			parts.append(_kv_str("node", _field_str(check, "node")))
			parts.append(_kv_str("name", _field_str(check, "name")))
			parts.append(_kv_float("min", float(check.get("min"))))
			parts.append(_kv_float("max", float(check.get("max"))))
		TryllDialogCheck.TYPE_CALLS_TOOL:
			parts.append(_kv_str("tool_name", _field_str(check, "tool_name")))
	parts.append("}")
	return "".join(parts)


## A list of checks as a JSON array ([code][][/code] for an empty list). Entries that are not
## [TryllDialogCheck]s are written as [code]null[/code], as Unity writes a null slot.
static func write_list(checks: Array) -> String:
	var items := PackedStringArray()
	for check: Variant in checks:
		items.append(write(check) if check is TryllDialogCheck else "null")
	return "[" + ",".join(items) + "]"


## Reads one check from a parsed JSON value. Returns [code]{check: TryllDialogCheck or null, error: String}[/code]:
## [code]error[/code] is [code]unknown check type "<type>"[/code] (no trailing period) for an unknown or missing type,
## else [code]""[/code]. Missing fields take the defaults ([code]enabled[/code] true, attribute range 0 to 1).
static func read(obj: Variant) -> Dictionary:
	var type_id := Json.jstr(Json.jget(obj, "type"), "")
	var check := TryllDialogCheck.create(type_id)
	if check == null:
		return {"check": null, "error": "unknown check type \"%s\"" % type_id}
	check.enabled = Json.jbool(Json.jget(obj, "enabled"), true)
	check.note = Json.jstr(Json.jget(obj, "note"), "")
	match type_id:
		TryllDialogCheck.TYPE_MUST_CONTAIN, TryllDialogCheck.TYPE_MUST_NOT_CONTAIN:
			check.set("text", _str(obj, "text"))
			check.set("case_sensitive", Json.jbool(Json.jget(obj, "case_sensitive"), false))
		TryllDialogCheck.TYPE_REGEX_FORBID, TryllDialogCheck.TYPE_REGEX_MATCH:
			check.set("pattern", _str(obj, "pattern"))
		TryllDialogCheck.TYPE_WORD_COUNT:
			check.set("min", Json.jint(Json.jget(obj, "min"), 0))
			check.set("max", Json.jint(Json.jget(obj, "max"), 0))
		TryllDialogCheck.TYPE_INTENT_IS:
			check.set("node", _str(obj, "node"))
			check.set("intent", _str(obj, "intent"))
		TryllDialogCheck.TYPE_INTENT_NOT_FOUND, TryllDialogCheck.TYPE_INTENT_UNSURE:
			check.set("node", _str(obj, "node"))
		TryllDialogCheck.TYPE_ATTRIBUTE_EQUALS:
			check.set("node", _str(obj, "node"))
			check.set("name", _str(obj, "name"))
			check.set("value", _str(obj, "value"))
		TryllDialogCheck.TYPE_ATTRIBUTE_IN_RANGE:
			check.set("node", _str(obj, "node"))
			check.set("name", _str(obj, "name"))
			# Unity stores the bounds as 32-bit floats.
			check.set("min", TextFormat.to_f32(Json.jnum(Json.jget(obj, "min"), 0.0)))
			check.set("max", TextFormat.to_f32(Json.jnum(Json.jget(obj, "max"), 1.0)))
		TryllDialogCheck.TYPE_CALLS_TOOL:
			check.set("tool_name", _str(obj, "tool_name"))
	return {"check": check, "error": ""}


## Reads every entry of the JSON array [param arr] (a non-array reads as empty) and appends the checks
## to [param into]. Stops at the first unknown type and returns its error text; returns [code]""[/code] on
## success. Checks read before the failing entry stay in [param into].
static func try_read_list(arr: Variant, into: Array) -> String:
	for item: Variant in Json.jarr(arr):
		var result := read(item)
		if result.check == null:
			return String(result.error)
		into.append(result.check)
	return ""


## Check outcomes ([code]lab_data.gd[/code] [code]CheckOutcome[/code]s) as a JSON array, passes included.
static func write_outcomes(outcomes: Array) -> String:
	var items := PackedStringArray()
	for item: Variant in outcomes:
		if not (item is LabData.CheckOutcome):
			continue
		var o: LabData.CheckOutcome = item
		var parts := PackedStringArray()
		parts.append("{")
		parts.append(_kv_str("scope", LabData.scope_name(o.scope), true))
		parts.append(_kv_int("index", o.index))
		parts.append(_kv_str("type", o.check_type))
		parts.append(_kv_str("kind", o.kind))
		parts.append(_kv_bool("passed", o.passed))
		parts.append(_kv_str("arg", o.arg))
		if not o.actual.is_empty():
			parts.append(_kv_str("actual", o.actual))
		parts.append(_kv_str("label", o.label))
		parts.append("}")
		items.append("".join(parts))
	return "[" + ",".join(items) + "]"


## Reads outcomes from a parsed JSON array (a non-array reads as empty). Defaults: scope [code]step[/code],
## index -1, [code]passed[/code] false, missing strings [code]""[/code].
static func read_outcomes(arr: Variant) -> Array:
	var result: Array = []
	for item: Variant in Json.jarr(arr):
		var o := LabData.CheckOutcome.new()
		o.scope = LabData.parse_scope(Json.jstr(Json.jget(item, "scope"), "step"))
		o.index = Json.jint(Json.jget(item, "index"), -1)
		o.check_type = Json.jstr(Json.jget(item, "type"), "")
		o.kind = Json.jstr(Json.jget(item, "kind"), "")
		o.passed = Json.jbool(Json.jget(item, "passed"), false)
		o.arg = Json.jstr(Json.jget(item, "arg"), "")
		o.actual = Json.jstr(Json.jget(item, "actual"), "") if Json.has_key(item, "actual") else ""
		o.label = Json.jstr(Json.jget(item, "label"), "")
		result.append(o)
	return result


static func _field_str(check: TryllDialogCheck, field: String) -> String:
	var value: Variant = check.get(field)
	return "" if value == null else str(value)


static func _str(obj: Variant, key: String) -> String:
	return Json.jstr(Json.jget(obj, key), "")


static func _kv_str(key: String, value: String, first: bool = false) -> String:
	return ("" if first else ",") + TextFormat.quote(key) + ":" + TextFormat.quote(value)


static func _kv_bool(key: String, value: bool) -> String:
	return "," + TextFormat.quote(key) + ":" + ("true" if value else "false")


static func _kv_int(key: String, value: int) -> String:
	return "," + TextFormat.quote(key) + ":" + str(value)


static func _kv_float(key: String, value: float) -> String:
	return "," + TextFormat.quote(key) + ":" + TextFormat.shortest_f32(value)
