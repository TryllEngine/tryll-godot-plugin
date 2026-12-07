# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@abstract
@icon("res://addons/tryll/icons/tryll_text_provider.svg")
class_name TryllTextProvider
extends Resource
## Game-owned lookup for the Text IDs of a workflow. Tryll does not own a string table.
##
## A localizable prompt field (for example [code]system_prompt[/code]) has two sibling properties,
## [code]<field>_localized[/code] and [code]<field>_text_id[/code]. When the tick is on, the client asks the
## text provider for the Text ID and sends the returned text instead of the inline text. Assign a
## provider in Project Settings ([code]tryll/language/text_provider[/code]) or on the client's
## [code]text_provider[/code] property.
## [br][br]
## Built-in providers: [TryllJsonTextProvider] (one JSON file per language) and
## [TryllTranslationTextProvider] (Godot's [TranslationServer]). A custom provider extends this class and
## implements [method get_text] (it may [code]await[/code]) and [method get_current_locale], and emits
## [signal locale_changed] (or calls [method raise_locale_changed]) when the game's language changes.
## [br][br]
## [b]Optional editor surface.[/b] The inspector preview and the Check texts window use these methods when
## the provider has them (they are detected with [method Object.has_method], so this base class does not
## declare them):
## [br]- [code]list_locales() -> PackedStringArray[/code]: languages that have text (BCP-47 tags);
## [br]- [code]list_ids(table: String) -> PackedStringArray[/code]: keys of the table (a provider may ignore the table);
## [br]- [code]get_text_for_preview(table: String, id: String, locale: String) -> String[/code]: text for that locale
## only, without another language's fallback ([code]""[/code] = no entry);
## [br]- [code]open_in_editor(table: String, id: String)[/code]: jump to the entry (usually through
## [method TryllTextEditorHooks.request_open]);
## [br]- [code]diagnose(table: String, locale: String) -> String[/code]: why a lookup fails, or [code]""[/code].
## [br][br]
## A provider set only from code at run time can leave them out; the inspector then shows no preview.

## Emitted after the game's language changed. Tryll re-resolves the localized prompts of live agents.
signal locale_changed


## Text for [param id] in [param table], in the provider's current language, after the provider's own
## fallback. Returns [code]""[/code] when the ID is unknown in the current language and every fallback.
## Implementations may [code]await[/code]; callers always [code]await[/code] this method.
@abstract func get_text(table: String, id: String) -> String


## BCP-47 tag of the game's current language, for example [code]"de-DE"[/code]. [code]""[/code] = unset.
@abstract func get_current_locale() -> String


## Emits [signal locale_changed]. For subclasses, mirrors Unity's [code]RaiseLocaleChanged()[/code].
func raise_locale_changed() -> void:
	locale_changed.emit()


## True when [param provider] has the optional editor surface ([code]list_locales[/code],
## [code]list_ids[/code], [code]get_text_for_preview[/code] and [code]open_in_editor[/code]).
static func has_editor_surface(provider: Object) -> bool:
	if provider == null or not is_instance_valid(provider):
		return false
	for method: String in ["list_locales", "list_ids", "get_text_for_preview", "open_in_editor"]:
		if not provider.has_method(method):
			return false
	return true


## True when [param provider] can explain a failed lookup ([code]diagnose(table, locale)[/code]).
static func has_diagnostics(provider: Object) -> bool:
	return provider != null and is_instance_valid(provider) and provider.has_method("diagnose")


## Type name of [param provider] for messages: the script's [code]class_name[/code], else the script file
## name without extension, else the native class name; [code]"none"[/code] for null.
static func type_name_of(provider: Object) -> String:
	if provider == null or not is_instance_valid(provider):
		return "none"
	var script: Variant = provider.get_script()
	if script is Script:
		var global_name := str((script as Script).get_global_name())
		if not global_name.is_empty():
			return global_name
		var path := (script as Script).resource_path
		if not path.is_empty() and not path.contains("::"):
			return path.get_file().get_basename()
	return provider.get_class()
