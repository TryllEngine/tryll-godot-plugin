# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Short-lived cache of text previews for the inspector and the Check texts window (spec 04 7.10,
## Unity [code]TryllTextPreviewCache[/code]).
##
## Providers can be slow (file parsing, table loads) and the inspector refreshes often, so three caches
## keep their values for at most [constant MAX_AGE_SECONDS] seconds:
## [br]- [method evaluate]: [method TryllTextPreview.evaluate] results, key
## [code]providerKey|table|id|locale[/code];
## [br]- [method locales]: a provider's [code]list_locales()[/code], key [code]providerKey[/code];
## [br]- [method text]: a provider's [code]get_text_for_preview(table, id, locale)[/code], key
## [code]providerKey|table|id|locale[/code].
## [br][br]
## An entry is dropped when it is older than [constant MAX_AGE_SECONDS] or when
## [method TryllTextEditorHooks.get_revision] changed since it was stored. A cache that reaches
## [constant MAX_ENTRIES] entries is cleared before the next one is added. The provider key is the
## provider's instance id ([code]"none"[/code] for null).
## [br][br]
## [method provider] is the project text provider ([method TryllSettings.text_provider]); tests replace
## it with [method debug_set_provider_for_tests]. The clock is [method Time.get_ticks_msec] unless
## [member debug_clock] is set.

## Longest time an entry is reused, in seconds.
const MAX_AGE_SECONDS := 2.0
## Entries per cache; a full cache is cleared before the next entry is stored.
const MAX_ENTRIES := 1024
## Provider key of a null provider.
const NO_PROVIDER_KEY := "none"

## Test seam: when valid, [code]debug_clock.call() -> float[/code] gives the time in seconds.
static var debug_clock: Callable = Callable()

static var _results: Dictionary = {}
static var _locales: Dictionary = {}
static var _texts: Dictionary = {}
static var _provider_overridden: bool = false
static var _provider_override: Object = null


## The cached [method TryllTextPreview.evaluate] result of [param id] in [param table] for
## [param locale] with [param provider].
static func evaluate(provider: Object, table: String, id: String, locale: String) -> TryllTextPreview.Result:
	var key := "%s|%s|%s|%s" % [provider_key(provider), table, id, locale]
	var cached: Variant = _lookup(_results, key)
	if cached is TryllTextPreview.Result:
		return cached
	var result := TryllTextPreview.evaluate(provider, table, id, locale)
	_store(_results, key, result)
	return result


## The cached languages of [param provider] ([code]list_locales()[/code]); empty for a provider without
## the editor surface.
static func locales(provider: Object) -> PackedStringArray:
	var key := provider_key(provider)
	var cached: Variant = _lookup(_locales, key)
	if cached is PackedStringArray:
		return cached
	var result := PackedStringArray()
	if TryllTextProvider.has_editor_surface(provider):
		var listed: Variant = provider.call(&"list_locales")
		if listed is PackedStringArray or listed is Array:
			for locale: Variant in listed:
				result.append(str(locale))
	_store(_locales, key, result)
	return result


## The cached preview text of [param id] in [param table] for exactly [param locale]
## ([code]get_text_for_preview[/code]); [code]""[/code] = no entry or no editor surface.
static func text(provider: Object, table: String, id: String, locale: String) -> String:
	var key := "%s|%s|%s|%s" % [provider_key(provider), table, id, locale]
	var cached: Variant = _lookup(_texts, key)
	if cached is String:
		return cached
	var result := ""
	if TryllTextProvider.has_editor_surface(provider):
		var value: Variant = provider.call(&"get_text_for_preview", table, id, locale)
		if value is String or value is StringName:
			result = str(value)
	_store(_texts, key, result)
	return result


## The project text provider ([method TryllSettings.text_provider]), or the test override.
static func provider() -> Object:
	if _provider_overridden:
		return _provider_override if _provider_override != null and is_instance_valid(_provider_override) else null
	return TryllSettings.text_provider()


## Cache key of [param p_provider]: its instance id, or [constant NO_PROVIDER_KEY].
static func provider_key(p_provider: Object) -> String:
	if p_provider == null or not is_instance_valid(p_provider):
		return NO_PROVIDER_KEY
	return str(p_provider.get_instance_id())


## The cache clock in seconds.
static func now() -> float:
	if debug_clock.is_valid():
		return float(debug_clock.call())
	return Time.get_ticks_msec() / 1000.0


## Drops every cached entry.
static func clear() -> void:
	_results.clear()
	_locales.clear()
	_texts.clear()


## Entry counts of the three caches: [code]{results, locales, texts}[/code] (tests).
static func debug_sizes() -> Dictionary:
	return {"results": _results.size(), "locales": _locales.size(), "texts": _texts.size()}


## Test seam: [method provider] returns [param p_provider] (null = no provider) until
## [method debug_clear_provider_for_tests].
static func debug_set_provider_for_tests(p_provider: Object) -> void:
	_provider_overridden = true
	_provider_override = p_provider


## Ends [method debug_set_provider_for_tests]: [method provider] reads the project setting again.
static func debug_clear_provider_for_tests() -> void:
	_provider_overridden = false
	_provider_override = null


# The value stored under [param key] when it is fresh, else null.
static func _lookup(cache: Dictionary, key: String) -> Variant:
	var entry: Variant = cache.get(key)
	if not entry is Dictionary:
		return null
	if int(entry["revision"]) != TryllTextEditorHooks.get_revision():
		return null
	if now() - float(entry["time"]) >= MAX_AGE_SECONDS:
		return null
	return entry["value"]


static func _store(cache: Dictionary, key: String, value: Variant) -> void:
	if cache.size() >= MAX_ENTRIES:
		cache.clear()
	cache[key] = {"value": value, "time": now(), "revision": TryllTextEditorHooks.get_revision()}
