# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllNaming
extends RefCounted
## Name conversions between Godot (snake_case) and Unity (PascalCase) spellings.
##
## Property names of the Godot types equal the schema field names ([code]system_prompt[/code]). Files and
## messages shared with Unity and Unreal use the Unity field names ([code]SystemPrompt[/code]), which
## [method pascal] produces with the same rule as codegen's [code]unity_name[/code]. [method split_pascal]
## and [method nicify] make labels for people ([code]System Prompt[/code]).


## [code]system_prompt[/code] -> [code]SystemPrompt[/code]. Each [code]_[/code]-separated part gets an upper-case
## first letter and lower-case rest (Python [code]str.capitalize[/code], the codegen rule), so
## [code]top_p[/code] -> [code]TopP[/code] and [code]max_tokens[/code] -> [code]MaxTokens[/code].
static func pascal(snake: String) -> String:
	var out := ""
	for part: String in snake.split("_"):
		if part.is_empty():
			continue
		out += part.substr(0, 1).to_upper() + part.substr(1).to_lower()
	return out


## Inserts spaces between the words of a PascalCase or camelCase [param text]:
## [code]SystemPrompt[/code] -> [code]System Prompt[/code], [code]ClassifyIntentLLM[/code] ->
## [code]Classify Intent LLM[/code], [code]LLMNode[/code] -> [code]LLM Node[/code]. Digits stay with the word
## before them ([code]Q8Cache[/code] -> [code]Q8 Cache[/code]). Existing spaces are kept.
static func split_pascal(text: String) -> String:
	var out := ""
	var n := text.length()
	for i in n:
		var c := text[i]
		if i > 0 and _is_upper(c):
			var prev := text[i - 1]
			var next_lower := i + 1 < n and _is_lower(text[i + 1])
			if _is_lower(prev) or _is_digit(prev) or (_is_upper(prev) and next_lower):
				if not out.ends_with(" "):
					out += " "
		out += c
	return out


## A label for a snake_case or PascalCase name, like Unity's nicified field names:
## [code]system_prompt[/code] -> [code]System Prompt[/code], [code]_private_value[/code] ->
## [code]Private Value[/code], [code]SystemPrompt[/code] -> [code]System Prompt[/code].
static func nicify(snake: String) -> String:
	var name := snake.strip_edges()
	if name.begins_with("m_"):
		name = name.substr(2)
	name = name.lstrip("_")
	if name.is_empty():
		return ""
	if name.contains("_"):
		var words := PackedStringArray()
		for part: String in name.split("_"):
			if part.is_empty():
				continue
			words.append(split_pascal(part.substr(0, 1).to_upper() + part.substr(1)))
		return " ".join(words)
	return split_pascal(name.substr(0, 1).to_upper() + name.substr(1))


static func _is_upper(c: String) -> bool:
	return c != c.to_lower() and c == c.to_upper()


static func _is_lower(c: String) -> bool:
	return c != c.to_upper() and c == c.to_lower()


static func _is_digit(c: String) -> bool:
	return c >= "0" and c <= "9"
