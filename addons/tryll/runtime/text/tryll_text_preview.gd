# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllTextPreview
extends RefCounted
## Inspector preview of one Text ID, shared by the localizable property editor and the tests.
##
## [method evaluate] asks a provider's optional editor surface (see [TryllTextProvider]) for the text of a
## Text ID in one preview language and returns a [TryllTextPreview.Result]:
## [br]- [constant Kind.NO_EDITOR_SUPPORT]: the provider is null or has no editor surface
## ([code]No preview — <type name or none> has no editor support.[/code]);
## [br]- [constant Kind.EMPTY_ID]: the Text ID is empty ([code]Enter a Text ID[/code]);
## [br]- [constant Kind.MISSING_HERE]: the preview language has no entry; [member Result.text] holds the first
## other language's text as a fallback, and the message names the ID, table and locale, plus the
## provider's diagnosis when it has one;
## [br]- [constant Kind.FOUND]: [member Result.text] is the text in the preview language.
## [br][br]
## [member Result.missing_locales] lists every language of the provider that lacks the ID, for every kind
## that reads the provider.

## What [method evaluate] found.
enum Kind {
	## The preview language has the Text ID.
	FOUND,
	## The preview language has no entry for the Text ID.
	MISSING_HERE,
	## The Text ID is empty.
	EMPTY_ID,
	## The provider is null or has no editor surface.
	NO_EDITOR_SUPPORT,
}

## The outcome of one [method TryllTextPreview.evaluate] call.
class Result:
	extends RefCounted
	## One of [enum TryllTextPreview.Kind].
	var kind: int = Kind.NO_EDITOR_SUPPORT
	## The text to show: the preview language's text, or the fallback text; [code]""[/code] when none.
	var text: String = ""
	## True when [member text] comes from another language.
	var is_fallback: bool = false
	## Status message ([code]""[/code] for [constant Kind.FOUND]).
	var message: String = ""
	## Provider languages that have no entry for the Text ID.
	var missing_locales: PackedStringArray = PackedStringArray()


## Preview of [param id] in [param table] for [param preview_locale] with [param provider] (a
## [TryllTextProvider] or any object with the editor surface). Never awaits.
static func evaluate(provider: Object, table: String, id: String, preview_locale: String) -> Result:
	var result := Result.new()
	if not TryllTextProvider.has_editor_surface(provider):
		result.kind = Kind.NO_EDITOR_SUPPORT
		result.message = "No preview — %s has no editor support." % TryllTextProvider.type_name_of(provider)
		return result

	if id.is_empty():
		result.kind = Kind.EMPTY_ID
		result.message = "Enter a Text ID"
		return result

	var locales: Variant = provider.call("list_locales")
	var missing := PackedStringArray()
	var fallback := ""
	if locales is PackedStringArray or locales is Array:
		for locale_value: Variant in locales:
			var locale := str(locale_value)
			var text := _preview_text(provider, table, id, locale)
			if text.is_empty():
				missing.append(locale)
			elif fallback.is_empty() and locale.to_lower() != preview_locale.to_lower():
				fallback = text

	var exact := _preview_text(provider, table, id, preview_locale)
	if exact.is_empty():
		var problem := ""
		if TryllTextProvider.has_diagnostics(provider):
			var diagnosis: Variant = provider.call("diagnose", table, preview_locale)
			problem = str(diagnosis) if diagnosis is String or diagnosis is StringName else ""
		var message := "`%s` not found in table `%s` (%s)" % [id, table, preview_locale]
		if not problem.is_empty():
			message += " — " + problem
		result.kind = Kind.MISSING_HERE
		result.text = fallback
		result.is_fallback = not fallback.is_empty()
		result.message = message
		result.missing_locales = missing
		return result

	result.kind = Kind.FOUND
	result.text = exact
	result.missing_locales = missing
	return result


static func _preview_text(provider: Object, table: String, id: String, locale: String) -> String:
	var value: Variant = provider.call("get_text_for_preview", table, id, locale)
	if value is String or value is StringName:
		return str(value)
	return ""
