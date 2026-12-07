# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllFlatJson
extends RefCounted
## Parses a flat JSON object of strings, [code]{ "id": "text" }[/code], with the error texts of the Unity plugin.
##
## Used by the JSON text provider. Only string keys and string values are accepted; escapes are
## [code]\" \\ \/ \b \f \n \r \t \uXXXX[/code] (surrogate pairs are joined). A duplicate key keeps the last value.
## Errors name the position: [code]expected ':' at line 2, column 7[/code]. Messages:
## [code]empty JSON[/code], [code]expected '{'[/code], [code]expected a string key[/code], [code]expected ':'[/code],
## [code]expected a string value[/code], [code]expected ',' or '}'[/code] (each with the position) and
## [code]unterminated object[/code].


## Parses [param text]. Returns [code]{ok: bool, map: Dictionary, error: String}[/code]; [code]map[/code] holds
## what was read (String -> String) and [code]error[/code] is empty on success.
static func parse_object(text: String) -> Dictionary:
	var map: Dictionary = {}
	if _is_blank(text):
		return _result(false, map, "empty JSON")
	var state := {"i": 0}
	_skip(text, state)
	if not _eat(text, state, "{"):
		return _result(false, map, "expected '{'" + _at(text, state.i))
	_skip(text, state)
	if _eat(text, state, "}"):
		return _result(true, map, "")
	while int(state.i) < text.length():
		_skip(text, state)
		var key: Variant = _read_string(text, state)
		if key == null:
			return _result(false, map, "expected a string key" + _at(text, state.i))
		_skip(text, state)
		if not _eat(text, state, ":"):
			return _result(false, map, "expected ':'" + _at(text, state.i))
		_skip(text, state)
		var value: Variant = _read_string(text, state)
		if value == null:
			return _result(false, map, "expected a string value" + _at(text, state.i))
		map[key] = value
		_skip(text, state)
		if _eat(text, state, "}"):
			return _result(true, map, "")
		if not _eat(text, state, ","):
			return _result(false, map, "expected ',' or '}'" + _at(text, state.i))
	return _result(false, map, "unterminated object")


# " at line L, column C" for an error at index i (columns count characters; line starts at 1).
static func _at(text: String, i: int) -> String:
	var line := 1
	var column := 1
	var k := 0
	while k < i and k < text.length():
		if text[k] == "\n":
			line += 1
			column = 1
		else:
			column += 1
		k += 1
	return " at line %d, column %d" % [line, column]


static func _is_white(c: int) -> bool:
	return (c >= 0x09 and c <= 0x0D) or c == 0x20 or c == 0x85 or c == 0xA0 or c == 0x1680 \
		or (c >= 0x2000 and c <= 0x200A) or c == 0x2028 or c == 0x2029 or c == 0x202F \
		or c == 0x205F or c == 0x3000


static func _is_blank(text: String) -> bool:
	for i in text.length():
		if not _is_white(text.unicode_at(i)):
			return false
	return true


static func _skip(text: String, state: Dictionary) -> void:
	var i: int = state.i
	while i < text.length() and _is_white(text.unicode_at(i)):
		i += 1
	state.i = i


static func _eat(text: String, state: Dictionary, c: String) -> bool:
	var i: int = state.i
	if i < text.length() and text[i] == c:
		state.i = i + 1
		return true
	return false


# The string at state.i (which must be '"'), or null; advances state.i past what was read.
static func _read_string(text: String, state: Dictionary) -> Variant:
	var i: int = state.i
	var n := text.length()
	if i >= n or text[i] != "\"":
		return null
	i += 1
	var out := ""
	var pending_high := -1
	while i < n:
		var c := text[i]
		i += 1
		if c == "\"":
			if pending_high >= 0:
				out += char(0xFFFD)
			state.i = i
			return out
		if c != "\\":
			if pending_high >= 0:
				out += char(0xFFFD)
				pending_high = -1
			out += c
			continue
		if i >= n:
			state.i = i
			return null
		var e := text[i]
		i += 1
		var piece := ""
		match e:
			"\"", "\\", "/":
				piece = e
			"b":
				piece = char(0x08)
			"f":
				piece = char(0x0C)
			"n":
				piece = "\n"
			"r":
				piece = "\r"
			"t":
				piece = "\t"
			"u":
				if i + 4 > n:
					state.i = i
					return null
				var hex := text.substr(i, 4)
				if not _is_hex4(hex):
					state.i = i
					return null
				i += 4
				var cp := hex.hex_to_int()
				if cp >= 0xD800 and cp <= 0xDBFF:
					if pending_high >= 0:
						out += char(0xFFFD)
					pending_high = cp
					continue
				if cp >= 0xDC00 and cp <= 0xDFFF:
					if pending_high >= 0:
						out += char(0x10000 + ((pending_high - 0xD800) << 10) + (cp - 0xDC00))
						pending_high = -1
					else:
						out += char(0xFFFD)
					continue
				piece = char(cp)
			_:
				state.i = i
				return null
		if pending_high >= 0:
			out += char(0xFFFD)
			pending_high = -1
		out += piece
	state.i = i
	return null


static func _is_hex4(s: String) -> bool:
	if s.length() != 4:
		return false
	for k in 4:
		var c := s.unicode_at(k)
		var digit := c >= 0x30 and c <= 0x39
		var lower := c >= 0x61 and c <= 0x66
		var upper := c >= 0x41 and c <= 0x46
		if not (digit or lower or upper):
			return false
	return true


static func _result(ok: bool, map: Dictionary, error: String) -> Dictionary:
	return {"ok": ok, "map": map, "error": error}
