# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Texts and rules of the Tryll Settings window (Unity's [code]Project Settings > Tryll Client[/code] page), with no UI.
##
## Port of the logic in Unity's [code]TryllRuntimeSettingsProvider[/code] (spec 05 section 11, spec 04 section 18):
## every user string of the page with the Godot menu wording (design section 7), the Llama Cpp Backend choices,
## the storage and Lingotion folder checks, the dynamic Locale options and the language notes. The window
## ([code]tryll_settings_dialog.gd[/code]) and the settings watcher ([code]tryll_settings_watcher.gd[/code]) use
## these functions, so the rules are tested without building controls.
## [br][br]
## Writes go through [method write_setting]: [method ProjectSettings.set_setting] and then
## [method ProjectSettings.save] (no undo, as in Unity). Tests replace the save with [member debug_save_override].

# -- Restart reasons (the "what" of server_restart.restart; Unity's strings) ----

## Restart reason after the storage data folder changed.
const REASON_STORAGE := "Storage data folder"
## Restart reason after Lingotion was turned on or off.
const REASON_LINGOTION_SETTING := "Lingotion setting"
## Restart reason after the Lingotion folder changed while Lingotion is on.
const REASON_LINGOTION_FOLDER := "Lingotion folder"
## Restart reason after a new Lingotion licence key was saved.
const REASON_LINGOTION_KEY := "Lingotion licence key"

# -- Section titles -------------------------------------------------------------

const SECTION_SERVER := "Server Process"
const SECTION_CUSTOM_MODELS := "Custom Models"
## Unity's "Play Mode (Editor)" in Godot terms: the check runs before a game is run from the editor.
const SECTION_RUN_GUARD := "Run Guard (Editor)"
const SECTION_CONNECTION := "Connection Defaults"
const SECTION_ENGINES := "Inference Engines"
const SECTION_TELEMETRY := "Telemetry"
const SECTION_STORAGE := "Storage"
const SECTION_LANGUAGE := "Language"
const SECTION_LINGOTION := "Lingotion"

# -- Field labels -----------------------------------------------------------------

const LABEL_AUTO_LAUNCH := "Auto Launch Server"
const LABEL_LLAMA_BACKEND := "Llama Cpp Backend"
const LABEL_BUILD_VARIANT := "Server Build Variant"
const LABEL_CATALOG := "Catalog"
const LABEL_RUN_GUARD := "Enable Run Model Guard"
const LABEL_HOST := "Server Host"
const LABEL_PORT := "Server Port"
const LABEL_CONNECT_ATTEMPTS := "Connect Max Attempts"
const LABEL_RETRY_DELAY := "Connect Retry Delay Seconds"
const LABEL_GAME_NAME := "Game Name"
const LABEL_TELEMETRY_LEVEL := "Telemetry Level"
const LABEL_STORAGE_FOLDER := "Storage Data Folder"
const LABEL_SAVE_FOLDER := "Save Data Folder"
const LABEL_LOCALE := "Locale"
const LABEL_TEXT_PROVIDER := "Text Provider"
const LABEL_LINGOTION_ENABLED := "Enable Lingotion"
const LABEL_LINGOTION_FOLDER := "Folder"
const LABEL_LINGOTION_KEY := "Licence Key"
const BUTTON_BROWSE := "Browse"
const BUTTON_MOVE_STORAGE := "Move to TryllStorage"
const BUTTON_SAVE := "Save"

## Choices of the Llama Cpp Backend popup on Windows, in [enum TryllSettings.LlamaCppBackend] order.
const LLAMA_BACKEND_CHOICES: PackedStringArray = ["Vulkan", "Auto"]
## Choices of the Server Build Variant popup, in [enum TryllSettings.ServerBuild] order.
const BUILD_VARIANT_CHOICES: PackedStringArray = ["Default", "Release"]
## Choices of the Telemetry Level popup, in [enum TryllSettings.TelemetryLevel] order.
const TELEMETRY_LEVEL_CHOICES: PackedStringArray = ["Basic", "Turns", "Full"]

# -- Tooltips that are not the setting's own doc text -----------------------------

const TOOLTIP_LLAMA_BACKEND := "llama.cpp GPU plugin for the auto-launched server. Vulkan is portable. Auto uses CUDA on NVIDIA when the CUDA files were staged. Ignored when Auto Launch Server is off."
const TOOLTIP_LINGOTION_ENABLED := "Lingotion voices, imported from .lingotion files in Project > Tools > Tryll > Model Manager."
const TOOLTIP_LINGOTION_FOLDER := "Folder inside the storage root for Lingotion voices."
const TOOLTIP_LINGOTION_KEY := "Your Lingotion project licence key."

# -- Help texts -------------------------------------------------------------------

const SERVER_BUNDLED_INFO := "The server is bundled with the addon (.Server/) and launched automatically — no path configuration required."
const SERVER_INSTALLED_INFO := "The server is installed once per version from Project > Tools > Tryll > Welcome and launched automatically — no path configuration required."
const CUSTOM_MODELS_HELP := "Optional. Point at a models catalog JSON inside this project — any file name, any folder. Leave the field empty if you are not adding models. The path is stored relative to the project and cannot point outside it. The next auto-launch loads it. From code, set it in a before_auto_launch handler of the TryllClient, or call TryllSettings.try_set_user_models_catalog_path to restart a server that is already running. An export copies the saved file to Server/data/user-catalog/."
const ENGINES_INFO := "Derived from the models you register in Project > Tools > Tryll > Model Manager — there is nothing to choose here. Each model's catalog entry already states which engine runs it. The session sends the engines your registered models need only as a warm-up hint, so they start at session creation instead of at first use. With no model registered the hint is empty, which is fine."
const GAME_NAME_HELP := "Game Name is sent as --project-name and as the session game_name when set. When empty, application/config/name is used."
const TELEMETRY_HELP := "Basic is the default: hardware, session, graph shape, and lifetime stats. No conversation text.\nTurns adds per-turn timings and counts. No conversation text.\nFull adds prompts, outputs, and error text.\nThe running server keeps its current level until the next launch."
const STORAGE_INFO := "Process-wide storage root for KBs, voices, and Client Dev model downloads. Must be a folder of its own inside the project, not under addons/ (default TryllStorage/); the editor keeps a .gdignore file in it so Godot never imports its files. The auto-launched server receives it as --storage-root. An export copies it to Tryll/ next to the game (Production models only)."
const TEXT_PROVIDER_HELP := "A Text Provider resolves Localized prompt fields (Text IDs) and, when set, its current language is the session language. create_session(locale) still wins. Clear the provider to use the Locale field above."
const LINGOTION_INFO := "Import voices with \"Import Lingotion voice…\" in Project > Tools > Tryll > Model Manager. They are kept in the folder below, inside the storage root. Like other models, a voice ships only when you register it as Production in the Model Manager. Voices are licensed per game title from Lingotion. The licence key is saved in res://.tryll/Tryll.Lingotion.license (shared through version control, never in an exported game) and checked by the editor's server."
const LINGOTION_FOLDER_HELP := "Changing the folder does not move voices you already imported: they stay in the old folder, and the Model Manager lists the voices of the new one. Move the folder in Explorer first if you want to keep them."

# -- Validation texts -------------------------------------------------------------

## Fallback when the storage check gives no message.
const STORAGE_INVALID_FALLBACK := "Invalid storage data folder."
## Logged by the watcher after an invalid storage folder was stored (appended to the check's message).
const STORAGE_INVALID_HINT := "Open Project > Tools > Tryll > Settings and use Move to TryllStorage."
## Title of the dialog after a failed move.
const MOVE_TITLE := "Move to TryllStorage"
## Fallback of that dialog when the move gives no message.
const MOVE_FAILED_FALLBACK := "Move failed."
## Logged after a successful move (TryllLog adds the [code][Tryll][/code] prefix).
const MOVED_LOG := "Moved storage folder to TryllStorage/."
## Error under an invalid Lingotion folder.
const LINGOTION_FOLDER_ERROR := "The Lingotion folder must be a relative folder inside the storage root (not empty, no drive letter, no '..', not under models/)."
## Title of the Lingotion folder picker.
const LINGOTION_DIALOG_TITLE := "Lingotion folder (inside the storage root)"
## Title of the dialog after an invalid Lingotion folder pick.
const LINGOTION_NOTIFY_TITLE := "Lingotion folder"
## Title of the catalog picker and of the dialog after an invalid pick.
const CATALOG_DIALOG_TITLE := "Custom models catalog"
## Extension of the catalog picker.
const CATALOG_EXTENSION := "json"
## Logged when a text provider without a file is picked (the setting stores a path).
const TEXT_PROVIDER_UNSAVED := "Text Provider: save the resource to a file first; the setting stores its path."

# -- Language texts ---------------------------------------------------------------

## First Locale option: no session language.
const LOCALE_NONE_LABEL := "(none — no session language)"
const NO_MANIFEST_INFO := "No model manifest in this project yet. Open Project ▸ Tools ▸ Tryll ▸ Model Manager and register the models you ship; the languages they declare become the choices here."
const NO_LANGUAGES_INFO := "None of the registered models declare their languages. Re-register them in the Model Manager while connected to a server so Tryll can cache what they support."
const NO_LOCALE_NOTE := "No language selected. Voice output uses each model's own default, storage paths resolve unlocalized, and locale template keys are absent."
## Format: catalog models declaring the language, catalog model count.
const LOCALE_COUNT_FORMAT := "%d of %d catalog models declare this language."
## Format: count, model names. Shown when registered TTS/STT models lack the selected language.
const VOICE_MISMATCH_FORMAT := "%d registered voice model(s) cannot do this language: %s.\n\nThis matters only when TTS or STT relies on the session locale. An explicit lang on a voice profile exempts that voice; STT has no per-input override. Incompatible voices or voice inputs are rejected when they are created."
## Model types whose language support the voice warning checks.
const VOICE_MODEL_TYPES: PackedStringArray = ["tts", "stt"]

## Test seam: when valid, called with no arguments instead of [method ProjectSettings.save] by [method write_setting]
## (must return an [enum Error]).
static var debug_save_override: Callable = Callable()


## Stores [param value] under [param key] and saves [code]project.godot[/code] (no undo, as in Unity). Returns the
## save result; a failed save is logged.
static func write_setting(key: String, value: Variant) -> Error:
	ProjectSettings.set_setting(key, value)
	var saved: Error = OK
	if debug_save_override.is_valid():
		saved = debug_save_override.call() as Error
	else:
		saved = ProjectSettings.save()
	if saved != OK:
		TryllLog.warning("'%s' was set but project.godot could not be saved (%s)." % [key, error_string(saved)])
	return saved


## The Llama Cpp Backend popup index for the stored [param value]: the choice that launches the same CLI backend
## ([method TryllSettings.llama_backend_cli_value]), so a value set elsewhere shows as what it launches.
static func llama_backend_index(value: int) -> int:
	return 1 if TryllSettings.llama_backend_cli_value(value) == "auto" else 0


## The stored value of Llama Cpp Backend popup [param index] ([enum TryllSettings.LlamaCppBackend]).
static func llama_backend_value(index: int) -> int:
	return TryllSettings.LlamaCppBackend.AUTO if index == 1 else TryllSettings.LlamaCppBackend.VULKAN


## True when the Server Build Variant option shows: more than one variant folder of [param variants] (the folders
## that hold a server exe) exists.
static func shows_build_variant(variants: PackedStringArray) -> bool:
	return variants.size() > 1


## The info box of the Server Process section for [param bundled] (the addon carries a [code].Server/[/code] layout).
static func server_info(bundled: bool) -> String:
	return SERVER_BUNDLED_INFO if bundled else SERVER_INSTALLED_INFO


## The storage folder check of [param configured] against [param project_root]: [code]{ok, relative, error}[/code].
## [code]error[/code] is the message the error box shows ([constant STORAGE_INVALID_FALLBACK] when the check has
## none); [code]relative[/code] is the canonical value to store when [code]ok[/code].
static func check_storage_folder(project_root: String, configured: String) -> Dictionary:
	var result := TryllPathUtil.normalize_storage_data_folder(project_root, configured)
	var error := str(result.get("error", ""))
	if not bool(result["ok"]) and error.is_empty():
		error = STORAGE_INVALID_FALLBACK
	return {"ok": bool(result["ok"]), "relative": str(result.get("relative", "")), "error": error}


## The Lingotion folder value to store for the typed [param text], or [code]""[/code] when it is invalid (the error
## box then shows [constant LINGOTION_FOLDER_ERROR] and nothing is stored). Blank is invalid too.
static func normalized_lingotion_folder(text: String) -> String:
	var normalized: Variant = TryllPathUtil.normalize_lingotion_folder(text)
	return "" if normalized == null else str(normalized)


## The Locale popup for the [param codes] the manifest declares, the catalog [param counts]
## ([method TryllModelCatalogFile.counts_by_language]) and the stored [param current] locale. Returns
## [code]{labels: PackedStringArray, values: PackedStringArray, index: int}[/code]: the none entry first, then
## [code]<Display name> (<code>)[/code] with [code]  —  1 model[/code] / [code]  —  <n> models[/code] when the catalog
## counts the code, then a stale entry when [param current] is not exactly one of the codes (case ignored):
## [code]<current>  (uses <code> model capability)[/code] when its language is offered, else
## [code]<current>  (not offered by any registered model)[/code]. A stored value is never rewritten silently.
static func locale_options(codes: PackedStringArray, counts: Dictionary, current: String) -> Dictionary:
	var labels := PackedStringArray([LOCALE_NONE_LABEL])
	var values := PackedStringArray([""])
	for code: String in codes:
		var label := "%s (%s)" % [TryllLanguages.display_name(code), code]
		var n := count_for(counts, code)
		if n >= 0:
			label += "  —  1 model" if n == 1 else "  —  %d models" % n
		labels.append(label)
		values.append(code)
	var index := 0
	var language := TryllLanguages.language_of(current)
	if not language.is_empty():
		var found := codes.find(language)
		if found >= 0 and current.nocasecmp_to(codes[found]) == 0:
			index = found + 1
		else:
			if found >= 0:
				labels.append("%s  (uses %s model capability)" % [current, codes[found]])
			else:
				labels.append("%s  (not offered by any registered model)" % current)
			values.append(current)
			index = labels.size() - 1
	return {"labels": labels, "values": values, "index": index}


## The catalog count of [param code] in [param counts] (keys compared without case, as Unity's dictionary does), or
## -1 when the catalog does not list it.
static func count_for(counts: Dictionary, code: String) -> int:
	for key: Variant in counts:
		if str(key).nocasecmp_to(code) == 0:
			return int(counts[key])
	return -1


## The mini label under the Locale popup: [constant LOCALE_COUNT_FORMAT] for the language of [param locale]
## ([code]0[/code] when the catalog does not list it).
static func locale_count_text(counts: Dictionary, model_count: int, locale: String) -> String:
	var n := maxi(0, count_for(counts, TryllLanguages.language_of(locale)))
	return LOCALE_COUNT_FORMAT % [n, model_count]


## The warning for registered voice models [param missing] that cannot do the selected language, or
## [code]""[/code] when there are none.
static func voice_mismatch_text(missing: PackedStringArray) -> String:
	if missing.is_empty():
		return ""
	return VOICE_MISMATCH_FORMAT % [missing.size(), ", ".join(missing)]


## The whole language state for the window: [param manifest] (a [TryllModelManifest] or null), whether the catalog
## [param catalog_available] is readable, its [param counts] and [param model_count], and the stored
## [param current] locale. Returns [code]{info, options, count_text, note, warning}[/code]: [code]info[/code] is the
## info box above the popup ([constant NO_MANIFEST_INFO] / [constant NO_LANGUAGES_INFO] / [code]""[/code]),
## [code]options[/code] the [method locale_options] result, [code]count_text[/code] the mini label
## ([code]""[/code] when hidden), [code]note[/code] the no-language note and [code]warning[/code] the voice warning.
static func language_state(manifest: TryllModelManifest, catalog_available: bool, counts: Dictionary, model_count: int, current: String) -> Dictionary:
	var state := {"info": "", "options": {}, "count_text": "", "note": "", "warning": ""}
	if manifest == null:
		state["info"] = NO_MANIFEST_INFO
		state["options"] = locale_options(PackedStringArray(), counts, current)
		return state
	var codes := manifest.declared_languages()
	state["options"] = locale_options(codes, counts, current)
	if codes.is_empty():
		state["info"] = NO_LANGUAGES_INFO
		return state
	if not current.is_empty() and catalog_available:
		state["count_text"] = locale_count_text(counts, model_count, current)
	if current.is_empty():
		state["note"] = NO_LOCALE_NOTE
		return state
	state["warning"] = voice_mismatch_text(manifest.models_missing_language(TryllLanguages.language_of(current), VOICE_MODEL_TYPES))
	return state
