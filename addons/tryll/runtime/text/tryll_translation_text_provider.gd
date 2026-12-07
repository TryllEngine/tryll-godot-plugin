# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_text_provider.svg")
class_name TryllTranslationTextProvider
extends TryllTextProvider
## Text provider backed by Godot's [TranslationServer] (CSV, PO and [Translation] resources).
##
## The Text ID is the message key and the workflow's text table is the translation context. A message
## stored without a context also matches, so CSV translations (which usually have no context column) work
## with any table name. The raw translated text is returned; nothing is formatted.
## [br][br]
## Language: [method TranslationServer.get_locale], reported as a BCP-47 tag ([code]de_DE[/code] ->
## [code]de-DE[/code]). Lookup order, the player's language first as in Godot's own [method Object.tr]:
## the current locale, its language-only form, then every other loaded translation of the current language,
## best match first ([method TranslationServer.compare_locales], so [code]de_AT[/code] finds
## [code]de_DE[/code]); only then the project's fallback locale
## ([code]internationalization/locale/fallback[/code]) and its language-only form. [method set_locale] changes
## the server's locale; a change made
## anywhere else (for example [code]TranslationServer.set_locale("de")[/code]) is noticed on the next
## frame. Both emit [signal TryllTextProvider.locale_changed].
## [br][br]
## Editor surface: [method list_locales] and [method get_text_for_preview] read the loaded translations.
## [method list_ids] cannot list keys of compressed translations ([OptimizedTranslation], the CSV import
## default); turn compression off in the CSV import options to see them.

const _FALLBACK_SETTING := "internationalization/locale/fallback"

var _watched_locale: String = ""
var _watching: bool = false


func _init() -> void:
	_ensure_watch()


## The server's locale as a BCP-47 tag ([code]"de-DE"[/code]), or [code]""[/code] when unset.
func get_current_locale() -> String:
	_ensure_watch()
	return to_bcp47(TranslationServer.get_locale())


## Sets [method TranslationServer.set_locale] to [param new_locale] (a BCP-47 tag or a Godot locale) and
## emits [signal TryllTextProvider.locale_changed] at once.
func set_locale(new_locale: String) -> void:
	_ensure_watch()
	TranslationServer.set_locale(to_godot_locale(new_locale))
	_watched_locale = TranslationServer.get_locale()
	raise_locale_changed()


## Text for [param id] with [param table] as context, in the lookup order of the class description;
## [code]""[/code] when no loaded translation has it.
func get_text(table: String, id: String) -> String:
	_ensure_watch()
	if id.is_empty():
		return ""
	var current := TranslationServer.get_locale()
	var current_chain := _current_chain(current)
	for chain_locale: String in current_chain:
		var text := _message_in(TranslationServer.find_translations(chain_locale, true), table, id)
		if not text.is_empty():
			return text
	if not current.is_empty():
		var text := _message_in(_best_first(current, TranslationServer.find_translations(current, false)), table, id)
		if not text.is_empty():
			return text
	for chain_locale: String in _fallback_chain(current_chain):
		var text := _message_in(TranslationServer.find_translations(chain_locale, true), table, id)
		if not text.is_empty():
			return text
	return ""


## Locales of the loaded translations as BCP-47 tags, without duplicates, in load order.
func list_locales() -> PackedStringArray:
	var result := PackedStringArray()
	for translation: Translation in TranslationServer.get_translations():
		var tag := to_bcp47(translation.get_locale())
		if not tag.is_empty() and not result.has(tag):
			result.append(tag)
	return result


## Message keys of every loaded translation, without duplicates, sorted (ordinal). Contexts are not
## separated, so [param table] is ignored. Compressed translations list nothing.
func list_ids(table: String) -> PackedStringArray:
	var seen: Dictionary = {}
	var result := PackedStringArray()
	for translation: Translation in TranslationServer.get_translations():
		for key: String in translation.get_message_list():
			if not key.is_empty() and not seen.has(key):
				seen[key] = true
				result.append(key)
	result.sort()
	return result


## Text for [param id] in exactly [param preview_locale] (no fallback), or [code]""[/code] when that
## locale has no entry.
func get_text_for_preview(table: String, id: String, preview_locale: String) -> String:
	if id.is_empty() or preview_locale.is_empty():
		return ""
	return _message_in(TranslationServer.find_translations(to_godot_locale(preview_locale), true), table, id)


## Asks the editor to show the entry (through [method TryllTextEditorHooks.request_open]).
func open_in_editor(table: String, id: String) -> void:
	TryllTextEditorHooks.request_open(self, table, id)


## Why a lookup in [param diagnose_locale] fails: [code]"no translation is loaded for '<locale>'"[/code]
## when the server has none for that language, else [code]""[/code].
func diagnose(table: String, diagnose_locale: String) -> String:
	if diagnose_locale.is_empty():
		return ""
	if TranslationServer.has_translation_for_locale(to_godot_locale(diagnose_locale), false):
		return ""
	return "no translation is loaded for '%s'" % diagnose_locale


## Godot locale ([code]de_DE[/code]) -> BCP-47 tag ([code]de-DE[/code]).
static func to_bcp47(godot_locale: String) -> String:
	return godot_locale.strip_edges().replace("_", "-")


## BCP-47 tag ([code]de-DE[/code]) -> Godot locale ([code]de_DE[/code]).
static func to_godot_locale(tag: String) -> String:
	return tag.strip_edges().replace("-", "_")


# Exact-match steps in the current language: the locale and its language-only form.
func _current_chain(current: String) -> PackedStringArray:
	var chain := PackedStringArray()
	for candidate: String in [current, _language_of(current)]:
		if not candidate.is_empty() and not chain.has(candidate):
			chain.append(candidate)
	return chain


# Exact-match steps for the project fallback locale and its language-only form, minus those in already_tried.
func _fallback_chain(already_tried: PackedStringArray) -> PackedStringArray:
	var chain := PackedStringArray()
	var fallback := str(ProjectSettings.get_setting(_FALLBACK_SETTING, "en")).strip_edges()
	for candidate: String in [fallback, _language_of(fallback)]:
		if not candidate.is_empty() and not chain.has(candidate) and not already_tried.has(candidate):
			chain.append(candidate)
	return chain


# translations sorted by TranslationServer.compare_locales(locale, its locale), best first; ties keep load order.
static func _best_first(locale: String, translations: Array) -> Array:
	var ranked: Array = []
	for index: int in translations.size():
		var translation := translations[index] as Translation
		if translation == null:
			continue
		ranked.append([TranslationServer.compare_locales(locale, translation.get_locale()), index, translation])
	ranked.sort_custom(func(a: Array, b: Array) -> bool:
		return int(a[0]) > int(b[0]) or (int(a[0]) == int(b[0]) and int(a[1]) < int(b[1])))
	var result: Array = []
	for entry: Array in ranked:
		result.append(entry[2])
	return result


# The first non-empty message for id among translations: with the table as context, then without one.
func _message_in(translations: Array, table: String, id: String) -> String:
	for translation: Variant in translations:
		if not (translation is Translation):
			continue
		var text := str((translation as Translation).get_message(id, table))
		if not text.is_empty():
			return text
	if table.is_empty():
		return ""
	for translation: Variant in translations:
		if not (translation is Translation):
			continue
		var text := str((translation as Translation).get_message(id, ""))
		if not text.is_empty():
			return text
	return ""


func _ensure_watch() -> void:
	if _watching:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	_watching = true
	_watched_locale = TranslationServer.get_locale()
	tree.process_frame.connect(_check_locale)


func _check_locale() -> void:
	var current := TranslationServer.get_locale()
	if current == _watched_locale:
		return
	_watched_locale = current
	raise_locale_changed()


static func _language_of(godot_locale: String) -> String:
	var cut := godot_locale.find("_")
	if cut < 0:
		cut = godot_locale.find("-")
	return godot_locale if cut < 0 else godot_locale.substr(0, cut)
