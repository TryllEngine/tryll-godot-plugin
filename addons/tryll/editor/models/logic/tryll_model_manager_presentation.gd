# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Model Manager presentation core: labels, predicates, formats and the properties-pane view model.
##
## Port of Unity's [code]TryllModelManagerPresentation[/code] plus the pure parts of
## [code]TryllModelManagerWindow[/code] (spec 05 sections 2.1 and 2.2): type, status and registration
## labels, status-dot styles, filter predicates, the list-generation guard, the default-sampling summary,
## the Lingotion button state, banner texts and [method build_properties], which turns one row into the
## ordered section list the properties column draws. Nothing here touches a node or an editor class, so
## the Model Manager dock and the unit tests share it.
## [br][br]
## Rows are the [code]Row[/code] objects of [code]tryll_model_rows.gd[/code]; this file reads them
## duck-typed so that it does not depend on that script.

const Fmt := preload("res://addons/tryll/editor/core/tryll_formatters.gd")
const Contract := preload("res://addons/tryll/editor/core/tryll_editor_ui_contract.gd")
const ConnectionPolicy := preload("res://addons/tryll/editor/core/tryll_editor_connection_policy.gd")
const CatalogFile := preload("res://addons/tryll/editor/graph_logic/tryll_model_catalog_file.gd")

## Catalog model type of a row, in Unity's enum order (also the Type sort order).
enum CatalogType { LANGUAGE, EMBEDDING, STT, TTS, VAD }
## Project registration of a row; the values equal [code]TryllModelManifestEntry.REGISTRATION_*[/code].
enum Registration { NONE = 0, EXPERIMENTAL = 1, PRODUCTION = 2 }
## Sort keys of the list header dropdown, in dropdown order.
enum SortKey { NAME, TYPE, SIZE, STATUS, REGISTRATION }

## [code]ModelStatus[/code] wire values (schema [code]messages.fbs[/code]; equal to
## [code]TryllEnums.MODEL_STATUS_*[/code], checked by the unit test).
const STATUS_ABSENT := 0
## Model status: a user-provided local path; on disk.
const STATUS_LOCAL := 1
## Model status: transfer in progress (also set locally while a download is queued).
const STATUS_DOWNLOADING := 2
## Model status: loaded in memory.
const STATUS_LOADED := 3
## Model status: downloaded from HuggingFace; on disk.
const STATUS_DOWNLOADED := 4
## Model status: some files or a required shared asset are missing.
const STATUS_INCOMPLETE := 5

## [code]MemoryPlacement[/code] wire values (equal to [code]TryllEnums.MEMORY_PLACEMENT_*[/code]).
const PLACEMENT_AUTO := 0
## Memory placement: system memory.
const PLACEMENT_RAM := 1
## Memory placement: device memory.
const PLACEMENT_VRAM := 2

## [code]HotwordBias[/code] wire values (equal to [code]TryllEnums.HOTWORD_BIAS_*[/code]).
const HOTWORDS_DEFAULT := 0
## Hotword bias: off (supplying hotwords is an error).
const HOTWORDS_OFF := 1
## Hotword bias: always on.
const HOTWORDS_ON := 2

## [code]LingotionLicenceStatus[/code] wire values (equal to [code]TryllEnums.LINGOTION_LICENCE_STATUS_*[/code]).
const LINGOTION_LICENCE_NOT_SET := 0
## Lingotion licence: check in flight.
const LINGOTION_LICENCE_PENDING := 1
## Lingotion licence: valid.
const LINGOTION_LICENCE_VALID := 2
## Lingotion licence: rejected by Lingotion.
const LINGOTION_LICENCE_INVALID := 3
## Lingotion licence: could not be checked.
const LINGOTION_LICENCE_UNKNOWN := 4

## The Model type filter values, in filter-list order.
const ALL_TYPES: Array[int] = [
	CatalogType.LANGUAGE, CatalogType.EMBEDDING, CatalogType.STT, CatalogType.TTS, CatalogType.VAD,
]
## The Engine filter values, in filter-list order.
const ALL_ENGINES: Array[String] = ["llama-cpp", "sherpa-onnx", "onnx-runtime", "lingotion"]
## The Download status filter values, in filter-list order (also the Status sort order).
const ALL_STATUSES: Array[int] = [
	STATUS_LOADED, STATUS_DOWNLOADED, STATUS_LOCAL, STATUS_INCOMPLETE, STATUS_ABSENT,
]
## The Project registration filter values, in filter-list order (also the Registration sort order).
const ALL_REGISTRATIONS: Array[int] = [Registration.PRODUCTION, Registration.EXPERIMENTAL, Registration.NONE]
## Sort dropdown labels, indexed by [enum SortKey].
const SORT_LABELS: Array[String] = ["Name", "Type", "Size", "Status", "Registration"]
## Legend under the list: [code][status, label][/code] pairs in display order.
const LEGEND: Array = [
	[STATUS_LOADED, "Loaded"],
	[STATUS_DOWNLOADED, "Downloaded"],
	[STATUS_LOCAL, "Local"],
	[STATUS_INCOMPLETE, "Incomplete"],
	[STATUS_ABSENT, "Not downloaded"],
]

## Engine of every Lingotion voice in the rows (the manifest keeps the real engine).
const LINGOTION_ENGINE := "lingotion"
## [code]provider[/code] value of a voice imported from a [code].lingotion[/code] pack.
const LINGOTION_PROVIDER := "lingotion"

## Toolbar title.
const TOOLBAR_TITLE := "Tryll Model Manager"
## Toolbar note after the title.
const TOOLBAR_NOTE := "live · server-backed"
## Tooltip of the downloads button.
const DOWNLOADS_TOOLTIP := "Show active and recent downloads"
## Text of the Download all button.
const DOWNLOAD_ALL_TEXT := "Download all"
## Tooltip of the Download all button.
const DOWNLOAD_ALL_TOOLTIP := "Download every not-downloaded model in the current list"
## Text of the Refresh button.
const REFRESH_TEXT := "Refresh"
## Header of the filters column.
const FILTERS_HEADER := "FILTERS"
## Header of the properties column.
const PROPERTIES_HEADER := "MODEL PROPERTIES"
## Foldout titles of the filters column with their default open state.
const FILTER_FOLDOUTS: Array = [
	["Model type", true],
	["Engine", true],
	["Download status", false],
	["Project registration", true],
	["Project totals", true],
]
## Text of the Reset filters button.
const RESET_FILTERS_TEXT := "Reset filters"
## Label next to the sort dropdown.
const SORT_LABEL := "Sort"

## Banner text when an action needs a connection and there is none.
const NOT_CONNECTED := "Not connected"
## Text of the Lingotion import button.
const LINGOTION_IMPORT_TEXT := "Import Lingotion voice…"
## Text of the Lingotion import button while an import runs.
const LINGOTION_IMPORTING_TEXT := "Importing…"
## Tooltip while the server has not reported Lingotion as available and gave no reason.
const LINGOTION_WAITING_TOOLTIP := "Waiting for the server to start with Lingotion. Press Refresh."
## Tooltip when Lingotion rejected the licence key (Godot menu wording).
const LINGOTION_LICENCE_REJECTED_TOOLTIP := "Lingotion rejected the licence key. Check it in Project > Tools > Tryll > Settings > Lingotion."

## Hint of the registration segments for Production.
const REGISTRATION_HINT_PRODUCTION := "Shipped: files are copied into the packaged build and survive the build filter."
## Hint of the registration segments for Experimental.
const REGISTRATION_HINT_EXPERIMENTAL := "Dev-only: usable in the editor, but stripped from the final build by the packaging filter."
## Hint of the registration segments for Not registered.
const REGISTRATION_HINT_NONE := "Not part of this project; ignored by the build."
## Placement hint for a TTS model.
const PLACEMENT_HINT_TTS := "Auto keeps TTS on the CPU — measured faster for small voice graphs, where host/device copies cost more than they save. Override only if you have measured otherwise on your target hardware."
## Placement hint for every other placement-capable model.
const PLACEMENT_HINT_DEFAULT := "Auto uses device memory when the player's machine has a usable GPU, system memory otherwise. RAM and VRAM are hints, not guarantees: a machine that cannot honour one loads the model the other way and reports what it did. Whether VRAM means CUDA or Vulkan is the host's decision, not yours."
## Hotword-bias hint (STT only).
const HOTWORD_HINT := "Hotwords bias the recognizer toward names and terms you supply per voice input. Default follows the server's own setting for this model. On and Off decide instead of hinting: biasing needs beam-search decoding, which is chosen when the model loads, so On costs a few percent of decode time and changes this model's transcripts even for voice inputs that supply no hotwords. Off makes supplying them an error rather than a silent no-op."
## Text of the LANGUAGES section when the catalog declares none.
const LANGUAGES_NONE := "Not declared in the model catalog. Tryll will not pass this model a language hint, and it is never treated as blocking a language."
## Text of the LINGOTION VOICE section.
const LINGOTION_VOICE_TEXT := "Imported from a .lingotion file into the Lingotion folder. Voices of one language share its language files, which ship once with any Production voice that needs them: Own files is what this voice adds; Needs (at most) adds its language files, an upper bound when two versions of a language are installed. Licensed per game title."
## First sentence of the Lingotion MEMORY section.
const LINGOTION_MEMORY_WHERE := "Runs on the CPU, so it is held in RAM; there is no GPU placement to choose."


# ── Formats ─────────────────────────────────────────────────────────────────

## Decimal size: [code]—[/code] for zero or less, else [code]1 KB[/code] / [code]1 MB[/code] / [code]1.00 GB[/code].
static func fmt_decimal_bytes(bytes: int) -> String:
	return Fmt.decimal_bytes(bytes)


## Transfer speed: [code]500 B/s[/code], [code]2 KB/s[/code], [code]1.5 MB/s[/code].
static func fmt_speed(bytes_per_second: float) -> String:
	return Fmt.speed(bytes_per_second)


## Time left: [code]—[/code] when unknown, else [code]m:ss[/code] or [code]h:mm:ss[/code].
static func fmt_eta(seconds: float) -> String:
	return Fmt.eta(seconds)


## Caption of an active download: [code]<bytes> / <total> · <speed> · ETA <eta>[/code].
static func format_download_progress(bytes: int, total: int, speed: float, remain_seconds: float) -> String:
	return "%s / %s · %s · ETA %s" % [fmt_decimal_bytes(bytes), fmt_decimal_bytes(total), fmt_speed(speed), fmt_eta(remain_seconds)]


## Caption of a finished download: [code]<size> · done[/code].
static func format_download_done(size: int) -> String:
	return "%s · done" % fmt_decimal_bytes(size)


## Caption of a failed download: [code]Failed — <error>[/code], or [code]Failed[/code] without an error text.
static func format_download_failed(error: String) -> String:
	return "Failed" if error.is_empty() else "Failed — %s" % error


## Progress-bar title for [param percent]: the truncated integer and [code]%[/code] ([code]42.9[/code] -> [code]42%[/code]).
static func progress_title(percent: float) -> String:
	return "%d%%" % int(percent)


## .NET [code]"0.##"[/code] format of a float32 wire value: at most two decimals, trailing zeros dropped,
## rounded half away from zero on the value's shortest float32 spelling ([code]0.7f[/code] -> [code]0.7[/code]).
static func format_hash_hash(value: float) -> String:
	var shortest := _shortest_f32(value)
	var text := Fmt.fixed(shortest, 2)
	if text.contains("."):
		text = text.rstrip("0").rstrip(".")
	if text == "-0":
		text = "0"
	return text


## Compact default-sampling summary of a [code]default_sampling[/code] dictionary: [code]T=<t>[/code], then
## only the non-default [code]top_p[/code] (< 1), [code]top_k[/code] (> 0), [code]min_p[/code] (> 0),
## [code]max_tokens[/code] (> 0) and [code]repeat[/code] (!= 1), joined by [code], [/code].
## [code]""[/code] for [code]null[/code] (the model has no defaults).
static func format_sampling(sampling: Variant) -> String:
	if not sampling is Dictionary:
		return ""
	var s: Dictionary = sampling
	var parts := PackedStringArray()
	parts.append("T=%s" % format_hash_hash(_f32(s.get("temperature", 0.0))))
	var top_p := _f32(s.get("top_p", 0.0))
	if top_p < 1.0:
		parts.append("top_p=%s" % format_hash_hash(top_p))
	var top_k := int(s.get("top_k", 0))
	if top_k > 0:
		parts.append("top_k=%d" % top_k)
	var min_p := _f32(s.get("min_p", 0.0))
	if min_p > 0.0:
		parts.append("min_p=%s" % format_hash_hash(min_p))
	var max_tokens := int(s.get("max_tokens", 0))
	if max_tokens > 0:
		parts.append("max_tokens=%d" % max_tokens)
	var repeat := _f32(s.get("repeat_penalty", 0.0))
	if repeat != 1.0:
		parts.append("repeat=%s" % format_hash_hash(repeat))
	return ", ".join(parts)


# ── Mappings and labels ──────────────────────────────────────────────────────

## [enum CatalogType] of a catalog [code]model_type[/code] string: [code]embedding[/code],
## [code]stt[/code], [code]tts[/code], [code]vad[/code]; anything else is Language.
static func map_model_type(model_type: String) -> int:
	match model_type:
		"embedding":
			return CatalogType.EMBEDDING
		"stt":
			return CatalogType.STT
		"tts":
			return CatalogType.TTS
		"vad":
			return CatalogType.VAD
	return CatalogType.LANGUAGE


## Display label of a [enum CatalogType] (filter list, row meta line, header badge).
static func type_label(catalog_type: int) -> String:
	match catalog_type:
		CatalogType.LANGUAGE:
			return "Language"
		CatalogType.EMBEDDING:
			return "Embedding"
		CatalogType.STT:
			return "Speech-to-text"
		CatalogType.TTS:
			return "Text-to-speech"
		CatalogType.VAD:
			return "Voice activity"
	return str(catalog_type)


## Display label of a model status (filter list and the State row; also [code]Downloading[/code]).
static func status_label(status: int) -> String:
	match status:
		STATUS_LOADED:
			return "Loaded in memory"
		STATUS_DOWNLOADED:
			return "Downloaded"
		STATUS_LOCAL:
			return "Local path"
		STATUS_DOWNLOADING:
			return "Downloading"
		STATUS_INCOMPLETE:
			return "Incomplete (missing shared asset)"
	return "Absent"


## Filter-list label of a registration: [code]● Production[/code], [code]◐ Experimental[/code],
## [code]○ Not registered[/code].
static func registration_label(registration: int) -> String:
	match registration:
		Registration.PRODUCTION:
			return "● Production"
		Registration.EXPERIMENTAL:
			return "◐ Experimental"
	return "○ Not registered"


## Row pill of a registration: [code]{text, role, filled}[/code]. [code]PROD[/code] (role ok),
## [code]EXP[/code] (warn) or [code]—[/code] (dim); [code]filled[/code] is true when registered (the pill
## gets a tinted background).
static func registration_pill(registration: int) -> Dictionary:
	match registration:
		Registration.PRODUCTION:
			return {"text": "PROD", "role": "ok", "filled": true}
		Registration.EXPERIMENTAL:
			return {"text": "EXP", "role": "warn", "filled": true}
	return {"text": "—", "role": "dim", "filled": false}


## Row pill text of a placement: [code]VRAM[/code] or [code]RAM[/code]; [code]""[/code] for Auto (no pill).
static func placement_pill_text(placement: int) -> String:
	match placement:
		PLACEMENT_VRAM:
			return "VRAM"
		PLACEMENT_RAM:
			return "RAM"
	return ""


## Status-dot style of a model status: [code]{role, ring}[/code]. Roles are theme role names: Loaded =
## [code]loaded[/code], Downloaded = [code]accent[/code], Downloading = [code]warn[/code], Local =
## [code]accent[/code] with a ring, Incomplete = [code]warn[/code], anything else = [code]error[/code].
static func status_dot(status: int) -> Dictionary:
	match status:
		STATUS_LOADED:
			return {"role": "loaded", "ring": false}
		STATUS_DOWNLOADED:
			return {"role": "accent", "ring": false}
		STATUS_DOWNLOADING:
			return {"role": "warn", "ring": false}
		STATUS_LOCAL:
			return {"role": "accent", "ring": true}
		STATUS_INCOMPLETE:
			return {"role": "warn", "ring": false}
	return {"role": "error", "ring": false}


## [code](unset)[/code] for an empty audience, else the audience.
static func audience_or_unset(audience: String) -> String:
	return "(unset)" if audience.is_empty() else audience


## Manifest engine ordinal ([code]TryllEnums.INFERENCE_ENGINE_*[/code]) of a catalog engine string.
## An unknown string maps to LlamaCpp, never Mock: Mock is the zero value and a production server
## refuses it, so a wrong default would turn an unknown name into a refused session.
static func parse_engine(engine: String) -> int:
	match engine:
		"mock":
			return TryllEnums.INFERENCE_ENGINE_MOCK
		"llama-cpp":
			return TryllEnums.INFERENCE_ENGINE_LLAMA_CPP
		"onnx-genai":
			return TryllEnums.INFERENCE_ENGINE_ONNX_GEN_AI
		"windows-ml":
			return TryllEnums.INFERENCE_ENGINE_WINDOWS_ML
		"openvino":
			return TryllEnums.INFERENCE_ENGINE_OPEN_VINO
		"tensorrt-llm":
			return TryllEnums.INFERENCE_ENGINE_TENSOR_RT_LLM
		"sherpa-onnx":
			return TryllEnums.INFERENCE_ENGINE_SHERPA_ONNX
		"onnx-runtime":
			return TryllEnums.INFERENCE_ENGINE_ONNX_RUNTIME
	return TryllEnums.INFERENCE_ENGINE_LLAMA_CPP


# ── Predicates ──────────────────────────────────────────────────────────────

## Whether a placement choice can do anything for [param model_type] (a catalog type string): false for
## VAD (case ignored). A VAD detector is built per STT session and pinned to the CPU, so a stored
## placement would never be read.
static func supports_placement(model_type: String) -> bool:
	return model_type.nocasecmp_to("vad") != 0


## Whether the row shows a placement control or pill: registered and placement-capable.
static func shows_placement(is_registered: bool, model_type: String) -> bool:
	return is_registered and supports_placement(model_type)


## Whether hotword biasing means anything for a [enum CatalogType]: STT only.
static func supports_hotword_bias(catalog_type: int) -> bool:
	return catalog_type == CatalogType.STT


## Lower-cased substring match of [param search_lower] on the model name or HuggingFace repo. An empty
## search matches everything.
static func matches_search(model_name: String, huggingface_repo: String, search_lower: String) -> bool:
	if search_lower.is_empty():
		return true
	return model_name.to_lower().contains(search_lower) or huggingface_repo.to_lower().contains(search_lower)


## Dimension match. [param selected] is a set ([Dictionary] keys). With [param empty_means_all] false
## (Unity, and this dock) an empty set matches nothing.
static func included(selected: Dictionary, value: Variant, empty_means_all: bool) -> bool:
	if selected.is_empty():
		return empty_means_all
	return selected.has(value)


## Whether a row passes every dimension and the search.
static func matches_filters(type_ok: bool, engine_ok: bool, status_ok: bool, audience_ok: bool,
		registration_ok: bool, model_name: String, huggingface_repo: String, search_lower: String) -> bool:
	return type_ok and engine_ok and status_ok and audience_ok and registration_ok \
			and matches_search(model_name, huggingface_repo, search_lower)


## Whether a list reply of [param request_generation] may still be applied (stale replies are dropped).
static func should_apply_list_generation(request_generation: int, current_generation: int) -> bool:
	return request_generation == current_generation


## The project registration shown for a row: the stored one when a manifest exists, else None.
static func resolve_registration(has_manifest: bool, stored: int) -> int:
	return stored if has_manifest else Registration.NONE


## Whether a registered model is missing on disk (registered and Absent).
static func is_missing_registered(registration: int, status: int) -> bool:
	return registration != Registration.NONE and status == STATUS_ABSENT


## Whether registering an STT model as [param new_registration] should ask about a VAD row whose
## registration is [param vad_registration] (only an unregistered VAD).
static func should_prompt_vad_companion(catalog_type: int, new_registration: int, vad_registration: int) -> bool:
	return catalog_type == CatalogType.STT and new_registration != Registration.NONE and vad_registration == Registration.NONE


## Row status after a download progress event.
static func status_after_download_progress() -> int:
	return STATUS_DOWNLOADING


## Row status after a download ended (Downloaded on success, Absent on failure).
static func status_after_download_complete(success: bool) -> int:
	return STATUS_DOWNLOADED if success else STATUS_ABSENT


## Whether [param status] means the model's files are on disk (Downloaded, Local or Loaded).
static func is_on_disk(status: int) -> bool:
	return status == STATUS_DOWNLOADED or status == STATUS_LOCAL or status == STATUS_LOADED


# ── Banner texts ─────────────────────────────────────────────────────────────

## Banner after a failed list call.
static func list_failed_text(message: String) -> String:
	return "ListModels failed: %s" % message


## Banner after a failed download: the error text, else the model name.
static func download_failed_text(model_name: String, error: String) -> String:
	return "Download failed: %s" % (model_name if error.is_empty() else error)


## Banner after a failed load.
static func load_failed_text(model_name: String) -> String:
	return "Load failed: %s" % model_name


## Banner after a failed unload.
static func unload_failed_text(model_name: String) -> String:
	return "Unload failed: %s" % model_name


## Banner for a client error, or [code]""[/code] when it must be ignored: a ConnectionFailed while the
## session is still starting and connect retries remain (the owner retries by itself).
static func client_error_text(code: int, message: String, is_starting: bool, retries_remaining: bool) -> String:
	if code == TryllErrorCode.CONNECTION_FAILED and ConnectionPolicy.should_wait_for_owner_retry(is_starting, retries_remaining):
		return ""
	return "Client error: %s" % message


## Count line of the list header: [code]<filtered> of <total> models[/code].
static func list_count_text(filtered: int, total: int) -> String:
	return "%d of %d models" % [filtered, total]


## Meta line under a row's name: [code]<Type label>  ·  <engine>[/code].
static func row_meta_text(catalog_type: int, engine: String) -> String:
	return "%s  ·  %s" % [type_label(catalog_type), engine]


## Size column of a row: [code]—[/code] when Absent, [code]…[/code] while Downloading, else the decimal size.
static func row_size_text(status: int, size_bytes: int) -> String:
	if status == STATUS_ABSENT:
		return "—"
	if status == STATUS_DOWNLOADING:
		return "…"
	return fmt_decimal_bytes(size_bytes)


# ── Lingotion ────────────────────────────────────────────────────────────────

## Memory text of a Lingotion voice: CPU-only, plus an estimate of its loaded size when the footprint
## is known (the files it needs times 1.0 to 1.5).
static func lingotion_memory_text(footprint_bytes: int) -> String:
	if footprint_bytes <= 0:
		return LINGOTION_MEMORY_WHERE
	var high := int(float(footprint_bytes) * 1.5)
	return "%s About %s–%s when loaded (an estimate from its files; Lingotion reads them when the voice first speaks). Voices of one language loaded together share their language files." % [
		LINGOTION_MEMORY_WHERE, fmt_decimal_bytes(footprint_bytes), fmt_decimal_bytes(high)]


## Text of a Lingotion licence status ([code]valid[/code], [code]rejected by Lingotion[/code],
## [code]checking…[/code], [code]could not be checked[/code], [code]no key set[/code]).
static func lingotion_licence_text(licence: int) -> String:
	match licence:
		LINGOTION_LICENCE_VALID:
			return "valid"
		LINGOTION_LICENCE_INVALID:
			return "rejected by Lingotion"
		LINGOTION_LICENCE_PENDING:
			return "checking…"
		LINGOTION_LICENCE_UNKNOWN:
			return "could not be checked"
	return "no key set"


## State of the Lingotion import button: [code]{visible, enabled, text, tooltip}[/code].
## [param enabled_in_settings] is [code]tryll/lingotion/enabled[/code]; [param status] is the
## [code]get_lingotion_status[/code] dictionary ([code]{available, unavailable_reason, folder, licence}[/code])
## or [code]null[/code] / [code]{}[/code] when unknown (an older server: unavailable).
static func lingotion_button(enabled_in_settings: bool, status: Variant, importing: bool) -> Dictionary:
	if not enabled_in_settings:
		return {"visible": false, "enabled": false, "text": LINGOTION_IMPORT_TEXT, "tooltip": ""}
	var s: Dictionary = status if status is Dictionary else {}
	var available := bool(s.get("available", false))
	var licence := int(s.get("licence", LINGOTION_LICENCE_NOT_SET))
	var licence_invalid := licence == LINGOTION_LICENCE_INVALID
	var tooltip := ""
	if not available:
		var reason := str(s.get("unavailable_reason", ""))
		tooltip = LINGOTION_WAITING_TOOLTIP if reason.is_empty() else reason
	elif licence_invalid:
		tooltip = LINGOTION_LICENCE_REJECTED_TOOLTIP
	else:
		tooltip = "Import a .lingotion file into '%s'. Licence: %s." % [str(s.get("folder", "")), lingotion_licence_text(licence)]
	return {
		"visible": true,
		"enabled": available and not licence_invalid and not importing,
		"text": LINGOTION_IMPORTING_TEXT if importing else LINGOTION_IMPORT_TEXT,
		"tooltip": tooltip,
	}


# ── Properties pane ──────────────────────────────────────────────────────────

## Registration hint under the registration segments.
static func registration_hint(registration: int) -> String:
	match registration:
		Registration.PRODUCTION:
			return REGISTRATION_HINT_PRODUCTION
		Registration.EXPERIMENTAL:
			return REGISTRATION_HINT_EXPERIMENTAL
	return REGISTRATION_HINT_NONE


## Placement hint for a [enum CatalogType] (TTS has its own).
static func placement_hint(catalog_type: int) -> String:
	return PLACEMENT_HINT_TTS if catalog_type == CatalogType.TTS else PLACEMENT_HINT_DEFAULT


## The three registration segments: [code][{label, value, selected, role}][/code]. Role is the colour of
## the selected one (dim, warn, ok); unselected segments draw plain.
static func registration_segments(current: int) -> Array[Dictionary]:
	return [
		_segment("Not registered", Registration.NONE, current, "dim"),
		_segment("Experimental", Registration.EXPERIMENTAL, current, "warn"),
		_segment("Production", Registration.PRODUCTION, current, "ok"),
	]


## The three placement segments (Auto reads dim, RAM and VRAM ok).
static func placement_segments(current: int) -> Array[Dictionary]:
	return [
		_segment("Auto", PLACEMENT_AUTO, current, "dim"),
		_segment("RAM", PLACEMENT_RAM, current, "ok"),
		_segment("VRAM", PLACEMENT_VRAM, current, "ok"),
	]


## The three hotword-bias segments (Default reads dim, Off and On ok).
static func hotword_segments(current: int) -> Array[Dictionary]:
	return [
		_segment("Default", HOTWORDS_DEFAULT, current, "dim"),
		_segment("Off", HOTWORDS_OFF, current, "ok"),
		_segment("On", HOTWORDS_ON, current, "ok"),
	]


## The two control buttons of a row: [code][{label, action, enabled}][/code]. Actions are
## [code]download[/code], [code]delete[/code], [code]load[/code], [code]unload[/code] or [code]""[/code]
## (a disabled placeholder). Downloading -> disabled [code]Downloading…[/code] + disabled [code]Load[/code];
## on disk -> [code]Delete files[/code] ([code]Delete voice[/code] for Lingotion) + [code]Unload[/code] when
## Loaded else [code]Load[/code]; otherwise [code]Download[/code] + disabled [code]Load[/code].
static func control_buttons(status: int, is_lingotion: bool) -> Array[Dictionary]:
	if status == STATUS_DOWNLOADING:
		return [
			{"label": "Downloading…", "action": "", "enabled": false},
			{"label": "Load", "action": "", "enabled": false},
		]
	if is_on_disk(status):
		var delete_label := "Delete voice" if is_lingotion else "Delete files"
		if status == STATUS_LOADED:
			return [
				{"label": delete_label, "action": "delete", "enabled": true},
				{"label": "Unload", "action": "unload", "enabled": true},
			]
		return [
			{"label": delete_label, "action": "delete", "enabled": true},
			{"label": "Load", "action": "load", "enabled": true},
		]
	return [
		{"label": "Download", "action": "download", "enabled": true},
		{"label": "Load", "action": "", "enabled": false},
	]


## The properties column of [param row] as an ordered list of section dictionaries; empty for
## [code]null[/code] (the view then shows [constant Contract.MODEL_MANAGER_SELECT]).
## [br][br]
## [param placement] and [param hotwords] are the manifest's current values for the row,
## [param progress] the last download percent (used while Downloading), [param project_locale] the
## [code]tryll/language/locale[/code] setting ([code]""[/code] = none). Every section has [code]id[/code]
## and [code]title[/code] (already upper case; [code]""[/code] for the header). Section ids, in order:
## [br]- [code]header[/code]: [code]name[/code], [code]badges[/code] (type, engine, [code]audience: …[/code]).
## [br]- [code]languages[/code]: [code]chips[/code], [code]empty_text[/code], [code]note[/code]
## ([code]{text, role}[/code] or [code]{}[/code]).
## [br]- [code]status[/code]: [code]rows[/code] ([code][{key, value, url}][/code]), [code]progress[/code]
## (percent, or -1 when no bar), [code]progress_title[/code].
## [br]- [code]lingotion_voice[/code] (Lingotion only): [code]text[/code].
## [br]- [code]registration[/code]: [code]segments[/code], [code]hint[/code].
## [br]- [code]memory[/code] (Lingotion only): [code]text[/code].
## [br]- [code]placement[/code] (registered, not VAD, not Lingotion): [code]segments[/code], [code]hint[/code].
## [br]- [code]hotwords[/code] (registered STT): [code]segments[/code], [code]hint[/code].
## [br]- [code]controls[/code]: [code]buttons[/code] (see [method control_buttons]).
## [br]- [code]variant[/code]: [code]rows[/code] (the Repo row carries [code]url[/code] when it is a link),
## [code]files[/code].
## [br]- [code]licence[/code]: [code]notice[/code], [code]url[/code], [code]missing[/code] (exactly one of
## [code]url[/code] / [code]missing[/code] is non-empty).
## [br]- [code]sampling[/code] (only with default sampling): [code]text[/code].
static func build_properties(row: Object, placement: int, hotwords: int, progress: float, project_locale: String) -> Array[Dictionary]:
	var sections: Array[Dictionary] = []
	if row == null:
		return sections
	var status := int(row.get(&"status"))
	var catalog_type := int(row.get(&"catalog_type"))
	var engine := str(row.get(&"engine"))
	var registration := int(row.get(&"registration"))
	var is_lingotion := bool(row.get(&"is_lingotion"))
	var model_name := str(row.get(&"name"))
	var size_bytes := int(row.get(&"size_bytes"))
	var on_disk := is_on_disk(status)

	sections.append({
		"id": "header",
		"title": "",
		"name": model_name,
		"badges": PackedStringArray([type_label(catalog_type), engine, "audience: %s" % str(row.get(&"audience"))]),
	})

	sections.append(_languages_section(row.get(&"languages"), project_locale))

	var status_rows: Array[Dictionary] = [_kv("State", status_label(status))]
	if is_lingotion:
		var footprint := int(row.get(&"footprint_bytes"))
		status_rows.append(_kv("Own files", fmt_decimal_bytes(size_bytes) if on_disk else "—"))
		status_rows.append(_kv("Needs (at most)", fmt_decimal_bytes(footprint) if on_disk and footprint > 0 else "—"))
	else:
		status_rows.append(_kv("On disk", fmt_decimal_bytes(size_bytes) if on_disk else "—"))
	var local_path := str(row.get(&"local_path"))
	status_rows.append(_kv("Location", "—" if local_path.is_empty() else local_path))
	var downloading := status == STATUS_DOWNLOADING
	var bar := maxf(progress, 0.0) if downloading else -1.0
	sections.append({
		"id": "status",
		"title": "STATUS",
		"rows": status_rows,
		"progress": bar,
		"progress_title": progress_title(bar) if downloading else "",
	})

	if is_lingotion:
		sections.append({"id": "lingotion_voice", "title": "LINGOTION VOICE", "text": LINGOTION_VOICE_TEXT})

	sections.append({
		"id": "registration",
		"title": "BUILD REGISTRATION  (THIS PROJECT)",
		"segments": registration_segments(registration),
		"hint": registration_hint(registration),
	})

	if is_lingotion:
		sections.append({"id": "memory", "title": "MEMORY", "text": lingotion_memory_text(int(row.get(&"footprint_bytes")))})

	if registration != Registration.NONE and catalog_type != CatalogType.VAD and not is_lingotion:
		sections.append({
			"id": "placement",
			"title": "MEMORY PLACEMENT  (THIS PROJECT)",
			"segments": placement_segments(placement),
			"hint": placement_hint(catalog_type),
		})

	if registration != Registration.NONE and supports_hotword_bias(catalog_type):
		sections.append({
			"id": "hotwords",
			"title": "HOTWORD BIASING  (THIS PROJECT)",
			"segments": hotword_segments(hotwords),
			"hint": HOTWORD_HINT,
		})

	sections.append({"id": "controls", "title": "CONTROLS", "buttons": control_buttons(status, is_lingotion)})

	sections.append(_variant_section(row, engine, status))
	sections.append(licence_section(model_name, engine))

	var sampling := str(row.get(&"sampling"))
	if not sampling.is_empty():
		sections.append({"id": "sampling", "title": "DEFAULT SAMPLING", "text": sampling})
	return sections


## The LICENCE section of a model: the local catalog's [code]licence_url[/code] for
## [code](model_name, engine)[/code], else for the model's first variant that declares one (read through
## [code]tryll_model_catalog_file.gd[/code]; the model list does not carry it).
static func licence_section(model_name: String, engine: String) -> Dictionary:
	var url := CatalogFile.try_get_licence_url(model_name, engine)
	if url.is_empty():
		return {"id": "licence", "title": "LICENCE", "notice": "", "url": "", "missing": Contract.MODEL_LICENCE_MISSING}
	return {"id": "licence", "title": "LICENCE", "notice": Contract.MODEL_LICENCE_NOTICE, "url": url, "missing": ""}


## The section with [param id] in a [method build_properties] result, or [code]{}[/code].
static func find_section(sections: Array[Dictionary], id: String) -> Dictionary:
	for section: Dictionary in sections:
		if str(section.get("id", "")) == id:
			return section
	return {}


static func _languages_section(languages_value: Variant, project_locale: String) -> Dictionary:
	var codes := PackedStringArray()
	if languages_value is PackedStringArray:
		codes = languages_value
	elif languages_value is Array:
		for item: Variant in languages_value:
			codes.append(str(item))
	var section := {"id": "languages", "title": "LANGUAGES", "chips": PackedStringArray(), "empty_text": "", "note": {}}
	if codes.is_empty():
		section["empty_text"] = LANGUAGES_NONE
		return section
	var chips := PackedStringArray()
	for code: String in codes:
		chips.append("%s (%s)" % [TryllLanguages.display_name(code), code])
	section["chips"] = chips
	if not project_locale.is_empty():
		var lang := TryllLanguages.language_of(project_locale)
		var lang_name := TryllLanguages.display_name(lang)
		if TryllLanguages.supports({"languages": codes}, project_locale):
			section["note"] = {"text": "Covers the project language: %s (%s)." % [lang_name, lang], "role": "ok"}
		else:
			section["note"] = {
				"text": "Does NOT cover the project language %s (%s). Agents relying on the session locale with this model are rejected at creation." % [lang_name, lang],
				"role": "error",
			}
	return section


static func _variant_section(row: Object, engine: String, status: int) -> Dictionary:
	var repo := str(row.get(&"huggingface_repo"))
	var is_local := status == STATUS_LOCAL or repo.is_empty()
	var rows: Array[Dictionary] = [_kv("Source", "local_path" if is_local else "huggingface_repo")]
	if is_local:
		rows.append(_kv("Repo", "(local path)"))
	else:
		rows.append({"key": "Repo", "value": repo, "url": "https://huggingface.co/%s" % repo})
	var context_size := int(row.get(&"context_size"))
	if context_size > 0:
		rows.append(_kv("context_size", str(context_size)))
	var tool_format := str(row.get(&"tool_format"))
	if not tool_format.is_empty():
		rows.append(_kv("tool_call", tool_format))
	var tool_support := str(row.get(&"tool_support"))
	if not tool_support.is_empty():
		rows.append(_kv("tool_calls", tool_support))
	var files_value: Variant = row.get(&"files")
	var files := PackedStringArray(files_value) if files_value is PackedStringArray or files_value is Array else PackedStringArray()
	return {"id": "variant", "title": ("Variant — %s" % engine).to_upper(), "rows": rows, "files": files}


static func _kv(key: String, value: String) -> Dictionary:
	return {"key": key, "value": value, "url": ""}


static func _segment(label: String, value: int, current: int, role: String) -> Dictionary:
	return {"label": label, "value": value, "selected": value == current, "role": role}


## [param value] stored as a 32-bit float and widened back (the wire's float32 value).
static func _f32(value: Variant) -> float:
	var packed := PackedFloat32Array([float(value)])
	return packed[0]


## The shortest decimal (at most 9 significant digits) that reads back as the same float32 as
## [param value], returned as a double: what .NET formats a [code]float[/code] from.
static func _shortest_f32(value: float) -> float:
	if is_nan(value) or is_inf(value) or value == 0.0:
		return value
	var target := _f32(value)
	for decimals in range(0, 13):
		var candidate := String.num(target, decimals).to_float()
		if _f32(candidate) == target:
			return candidate
	return target
