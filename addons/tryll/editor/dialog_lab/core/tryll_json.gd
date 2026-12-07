# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Tolerant JSON reading for the Dialog Lab, the Turn Inspector and the Agent Log (spec 06 2.1).
##
## [method parse] reads a document with Godot's [JSON] and adds the two rules the Unity reader has and
## Godot's lacks: a raw control character (below U+0020) inside a string and a trailing comma are
## errors. It never throws; it returns [code]{ok, value, error}[/code]. Values are plain Variants:
## [Dictionary] (keys in document order, a duplicate key keeps the last value), [Array], [String],
## [float] (every JSON number), [bool] and [code]null[/code].
## [br][br]
## The accessors never fail either, so callers chain them like Unity's [code]TryllJsonValue[/code]:
## [code]jstr(jget(jget(node, "diagnostics"), "parameters"), "")[/code]. [method jget] gives [code]null[/code] when the
## value is not an object or the key is missing; [method jstr], [method jnum], [method jint] and
## [method jbool] return the fallback when the kind does not match ([method jnum] also reads a numeric
## string, as Unity's [code]AsDouble[/code] does); [method jarr] and [method jobj] return empty containers.
## [method stringify] writes a value back as compact JSON with the shared escaping.

const TextFormat := preload("res://addons/tryll/editor/dialog_lab/core/lab_text_format.gd")

## Value kinds of [method kind] (Unity [code]TryllJsonKind[/code]).
enum Kind { NULL, BOOL, NUMBER, STRING, ARRAY, OBJECT }

static var _string_re: RegEx = null
static var _control_re: RegEx = null
static var _trailing_comma_re: RegEx = null


## Parses [param text]. Returns [code]{ok: bool, value: Variant, error: String}[/code]: on failure
## [code]value[/code] is [code]null[/code] and [code]error[/code] says why ([code]empty input[/code], the Godot parser's
## message with its line, [code]unescaped control character U+XXXX in a string[/code] or
## [code]trailing comma[/code]).
static func parse(text: String) -> Dictionary:
	if text.is_empty():
		return _result(false, null, "empty input")
	var json := JSON.new()
	var err := json.parse(text)
	if err != OK:
		return _result(false, null, "%s at line %d" % [json.get_error_message(), json.get_error_line()])
	var strictness := _strictness_error(text)
	if not strictness.is_empty():
		return _result(false, null, strictness)
	return _result(true, json.data, "")


## The kind of [param value]: [enum Kind]. Integers count as numbers; any other Variant type
## (an Object, a vector) counts as [constant Kind.NULL].
static func kind(value: Variant) -> Kind:
	match typeof(value):
		TYPE_BOOL:
			return Kind.BOOL
		TYPE_INT, TYPE_FLOAT:
			return Kind.NUMBER
		TYPE_STRING, TYPE_STRING_NAME:
			return Kind.STRING
		TYPE_ARRAY, TYPE_PACKED_STRING_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_INT64_ARRAY:
			return Kind.ARRAY
		TYPE_DICTIONARY:
			return Kind.OBJECT
	return Kind.NULL


## True when [param value] is [code]null[/code] (or anything that is not a JSON value).
static func is_null(value: Variant) -> bool:
	return kind(value) == Kind.NULL


## True when [param value] is a JSON number.
static func is_number(value: Variant) -> bool:
	return kind(value) == Kind.NUMBER


## True when [param value] is an object that has [param key].
static func has_key(value: Variant, key: String) -> bool:
	return value is Dictionary and (value as Dictionary).has(key)


## Child [param key] of an object, or [code]null[/code] when [param value] is not an object or has no such key.
static func jget(value: Variant, key: String) -> Variant:
	if value is Dictionary:
		return (value as Dictionary).get(key)
	return null


## Dotted and indexed lookup ([code]"output.classification.topk[0].intent"[/code]); [code]null[/code] at the first
## missing segment.
static func jpath(value: Variant, path: String) -> Variant:
	var cur: Variant = value
	var i := 0
	var n := path.length()
	while i < n and not is_null(cur):
		var dot := path.find(".", i)
		var bracket := path.find("[", i)
		var seg_end := n if dot < 0 else dot
		if bracket >= 0 and bracket < seg_end:
			seg_end = bracket
		if seg_end > i:
			cur = jget(cur, path.substr(i, seg_end - i))
		i = seg_end
		while i < n and path[i] == "[":
			var close := path.find("]", i)
			if close < 0:
				return null
			var index_text := path.substr(i + 1, close - i - 1)
			if not index_text.is_valid_int():
				return null
			var items := jarr(cur)
			var index := index_text.to_int()
			cur = items[index] if index >= 0 and index < items.size() else null
			i = close + 1
		if i < n and path[i] == ".":
			i += 1
	return cur


## [param value] when it is a string, else [param fallback].
static func jstr(value: Variant, fallback: String = "") -> String:
	if kind(value) == Kind.STRING:
		return String(value)
	return fallback


## [param value] when it is a string, else [code]null[/code] (Unity's [code]AsString(null)[/code]).
static func jstr_or_null(value: Variant) -> Variant:
	if kind(value) == Kind.STRING:
		return String(value)
	return null


## [param value] as a number: a JSON number, or a string that parses as an invariant number; else
## [param fallback].
static func jnum(value: Variant, fallback: float = 0.0) -> float:
	match kind(value):
		Kind.NUMBER:
			return float(value)
		Kind.STRING:
			var parsed := TextFormat.try_parse_float(String(value))
			if bool(parsed.ok):
				return float(parsed.value)
	return fallback


## [param value] as a number, or [code]null[/code] when it is not a JSON number (Unity's [code]ReadDouble[/code]).
static func opt_num(value: Variant) -> Variant:
	if kind(value) == Kind.NUMBER:
		return float(value)
	return null


## [param value] truncated to an integer when it is a JSON number, else [param fallback].
static func jint(value: Variant, fallback: int = 0) -> int:
	if kind(value) == Kind.NUMBER:
		var number := float(value)
		if is_nan(number) or is_inf(number):
			return fallback
		return int(number)
	return fallback


## [param value] when it is a bool, else [param fallback].
static func jbool(value: Variant, fallback: bool = false) -> bool:
	if kind(value) == Kind.BOOL:
		return bool(value)
	return fallback


## [param value] when it is an array (as an [Array]), else an empty array.
static func jarr(value: Variant) -> Array:
	if value is Array:
		return value
	if kind(value) == Kind.ARRAY:
		return Array(value)
	return []


## [param value] when it is an object, else an empty dictionary.
static func jobj(value: Variant) -> Dictionary:
	if value is Dictionary:
		return value
	return {}


## A JSON number as text (the [code]number_text[/code] rule of [code]lab_text_format.gd[/code]): integer form
## for whole values below 1e15, else the shortest round-trip text.
static func number_text(x: float) -> String:
	return TextFormat.number_text(x)


## [param value] as compact JSON: objects keep their key order, strings use the shared escaping,
## numbers [method number_text]. A non-JSON Variant is written as [code]null[/code].
static func stringify(value: Variant) -> String:
	var parts := PackedStringArray()
	_write(value, parts)
	return "".join(parts)


static func _write(value: Variant, parts: PackedStringArray) -> void:
	match kind(value):
		Kind.BOOL:
			parts.append("true" if bool(value) else "false")
		Kind.NUMBER:
			var number := float(value)
			if is_nan(number) or is_inf(number):
				parts.append(TextFormat.quote(TextFormat.shortest(number)))
			else:
				parts.append(number_text(number))
		Kind.STRING:
			parts.append(TextFormat.quote(String(value)))
		Kind.ARRAY:
			parts.append("[")
			var first := true
			for item: Variant in jarr(value):
				if not first:
					parts.append(",")
				first = false
				_write(item, parts)
			parts.append("]")
		Kind.OBJECT:
			parts.append("{")
			var first_key := true
			var dict: Dictionary = value
			for key: Variant in dict:
				if not first_key:
					parts.append(",")
				first_key = false
				parts.append(TextFormat.quote(str(key)))
				parts.append(":")
				_write(dict[key], parts)
			parts.append("}")
		_:
			parts.append("null")


# The rules Godot's parser does not enforce: no raw control character inside a string literal and
# no trailing comma before ']' or '}'. String literals are tokenized first, so text inside a string
# never counts as a trailing comma.
static func _strictness_error(text: String) -> String:
	if _string_re == null:
		_string_re = RegEx.new()
		_string_re.compile("\"(?:[^\"\\\\]|\\\\.)*\"", false)
		_control_re = RegEx.new()
		_control_re.compile("[\\x00-\\x1f]", false)
		_trailing_comma_re = RegEx.new()
		_trailing_comma_re.compile(",\\s*[\\]}]", false)
	var has_control := _control_re.search(text) != null
	var has_comma_close := _trailing_comma_re.search(text) != null
	if not has_control and not has_comma_close:
		return ""
	var outside := PackedStringArray()
	var last := 0
	for m: RegExMatch in _string_re.search_all(text):
		var literal := m.get_string()
		var bad := _control_re.search(literal)
		if bad != null:
			return "unescaped control character U+%04X in a string" % bad.get_string().unicode_at(0)
		outside.append(text.substr(last, m.get_start() - last))
		outside.append("\"\"")
		last = m.get_end()
	outside.append(text.substr(last))
	if has_comma_close and _trailing_comma_re.search("".join(outside)) != null:
		return "trailing comma"
	return ""


static func _result(ok: bool, value: Variant, error: String) -> Dictionary:
	return {"ok": ok, "value": value, "error": error}
