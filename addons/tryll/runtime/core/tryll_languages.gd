# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllLanguages
extends RefCounted
## Works out which languages your game can offer, from the models it uses.
##
## The rule is an intersection: a language is offerable only when [i]every[/i] model in the pipeline covers it.
## A game with a 31-language voice but an English-only recognizer can offer one language for hands-free play,
## and this helper tells you so from the catalog instead of from a bug report.
## [br][br]
## A model is a row of [code]list_models()[/code]: a [Dictionary] with [code]name[/code] and
## [code]languages[/code] (lowercase primary subtags; empty = the catalog did not say). An object with
## [code]name[/code] / [code]languages[/code] properties works too.
## [codeblock]
## var reply: TryllReply = await TryllClientNode.get_instance().request_list_models()
## var codes := TryllLanguages.offerable_named(reply.value, ["Supertonic 3 (int8)", "Whisper Base Multilingual (int8)"])
## for code in codes:
##     option_button.add_item(TryllLanguages.display_name(code))
## [/codeblock]

## English names by code. Mirrors kLanguageNames in tryll/server/workflow/src/SessionLocale.cpp; keep both in sync.
const NAMES := {
	"ar": "Arabic", "bg": "Bulgarian", "bn": "Bengali",
	"ca": "Catalan", "cs": "Czech", "da": "Danish",
	"de": "German", "el": "Greek", "en": "English",
	"es": "Spanish", "et": "Estonian", "fa": "Persian",
	"fi": "Finnish", "fr": "French", "he": "Hebrew",
	"hi": "Hindi", "hr": "Croatian", "hu": "Hungarian",
	"id": "Indonesian", "it": "Italian", "ja": "Japanese",
	"ko": "Korean", "lt": "Lithuanian", "lv": "Latvian",
	"ms": "Malay", "nl": "Dutch", "no": "Norwegian",
	"pl": "Polish", "pt": "Portuguese", "ro": "Romanian",
	"ru": "Russian", "sk": "Slovak", "sl": "Slovenian",
	"sr": "Serbian", "sv": "Swedish", "ta": "Tamil",
	"th": "Thai", "tr": "Turkish", "uk": "Ukrainian",
	"ur": "Urdu", "vi": "Vietnamese", "yue": "Cantonese",
	"zh": "Chinese", "zu": "Zulu",
}


## Languages every one of [param models] declares, sorted (ordinal). A model that declares nothing is
## skipped, not treated as restrictive. An empty result means the declared sets do not overlap, or nothing
## declared anything; [method has_language_info] tells the two apart.
static func offerable(models: Array) -> PackedStringArray:
	var intersection: Dictionary = {}
	var started := false
	for model: Variant in models:
		var langs := languages_of(model)
		if langs.is_empty():
			continue
		var declared: Dictionary = {}
		for code: String in langs:
			if not code.is_empty() and not declared.has(code.to_lower()):
				declared[code.to_lower()] = code
		if not started:
			intersection = declared
			started = true
		else:
			for key: String in intersection.keys():
				if not declared.has(key):
					intersection.erase(key)
	var result := PackedStringArray(intersection.values())
	result.sort()
	return result


## Same as [method offerable], with the models picked out of [param all_models] by name. Names that are not
## present are ignored (a model you have not downloaded yet should not empty the menu).
static func offerable_named(all_models: Array, model_names: PackedStringArray) -> PackedStringArray:
	if model_names.is_empty():
		return PackedStringArray()
	var picked: Array = []
	for model: Variant in all_models:
		if model_names.has(name_of(model)):
			picked.append(model)
	return offerable(picked)


## True when at least one model declared its languages.
static func has_language_info(models: Array) -> bool:
	for model: Variant in models:
		if not languages_of(model).is_empty():
			return true
	return false


## Whether [param model] covers [param locale] ([code]"de-DE"[/code] or [code]"de"[/code]). True for a model that
## declares nothing, as on the server.
static func supports(model: Variant, locale: String) -> bool:
	var langs := languages_of(model)
	if langs.is_empty():
		return true
	var code := language_of(locale)
	if code.is_empty():
		return false
	for declared: String in langs:
		if declared.to_lower() == code:
			return true
	return false


## Primary language subtag of [param locale], lowercase: [code]"pt-BR"[/code] -> [code]"pt"[/code],
## [code]"zh_Hant"[/code] -> [code]"zh"[/code].
static func language_of(locale: String) -> String:
	if locale.is_empty():
		return ""
	var cut := locale.length()
	for i in locale.length():
		if locale[i] == "-" or locale[i] == "_":
			cut = i
			break
	return locale.substr(0, cut).to_lower()


## English name of a language code ([code]"de"[/code] -> [code]"German"[/code], [code]"de-AT"[/code] ->
## [code]"German"[/code]). An unknown code comes back unchanged, so a menu entry is never blank.
static func display_name(code: String) -> String:
	var key := language_of(code)
	if NAMES.has(key):
		return NAMES[key]
	return code


## The declared languages of one model row (empty when absent).
static func languages_of(model: Variant) -> PackedStringArray:
	var value: Variant = null
	if model is Dictionary:
		value = (model as Dictionary).get("languages", null)
	elif model is Object and model != null:
		value = (model as Object).get(&"languages")
	if value is PackedStringArray:
		return value
	if value is Array:
		var out := PackedStringArray()
		for item: Variant in value:
			out.append(str(item))
		return out
	return PackedStringArray()


## The name of one model row ([code]""[/code] when absent).
static func name_of(model: Variant) -> String:
	if model is Dictionary:
		return str((model as Dictionary).get("name", ""))
	if model is Object and model != null:
		var value: Variant = (model as Object).get(&"name")
		return "" if value == null else str(value)
	return ""
