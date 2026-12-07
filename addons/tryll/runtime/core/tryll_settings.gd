# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllSettings
extends RefCounted
## Project settings of the Tryll addon: the [code]tryll/[/code] keys of [ProjectSettings] and what is derived from them.
##
## [constant DEFS] is the single table of keys, defaults and property hints. [method define_all] (called by the
## editor plugin on every editor start) registers them so they show in Project Settings. Every getter reads
## [code]ProjectSettings.get_setting(key, default)[/code] with the table default, so a game never depends on that
## registration. The keys are the contract between the runtime, the editor and the export plugin.
## [br][br]
## Paths depend on the process kind ([method TryllPathUtil.is_packaged]): the editor and a game run from the
## editor resolve them against the project folder; an exported game uses the folders next to its executable
## ([code]Tryll/[/code] storage, [code]Server/[/code] server payload) and its user data folder.
## [br][br]
## Test and tooling overrides, read but never written: env [code]TRYLL_GODOT_TEST_PORT[/code] and
## [member port_override] ([method connection_port]), env [code]TRYLL_GODOT_NO_NETWORK[/code]
## ([method network_allowed]). The user folder override [code]TRYLL_GODOT_USER_DIR[/code] is read by [TryllUserStore].

# -- Keys ---------------------------------------------------------------------

## Spawn the server on startup (the Welcome-installed one for this version, or the addon's .Server/ in a dev checkout).
const KEY_AUTO_LAUNCH := "tryll/server/auto_launch"
## llama.cpp backend of an auto-launched server ([enum LlamaCppBackend]).
const KEY_LLAMA_CPP_BACKEND := "tryll/server/llama_cpp_backend"
## Which of the addon's own [code].Server/[/code] builds to launch ([enum ServerBuild]); development setups only.
const KEY_BUILD_VARIANT := "tryll/server/build_variant"
## The game's client starts a session on its own.
const KEY_AUTO_START_SESSION := "tryll/runtime/auto_start_session"
## The editor checks required models before a run.
const KEY_RUN_MODEL_GUARD := "tryll/editor/run_model_guard"
## Server host.
const KEY_HOST := "tryll/connection/host"
## Server port (the known port).
const KEY_PORT := "tryll/connection/port"
## Seconds to wait for ConnectionReady after the TCP connect.
const KEY_READY_TIMEOUT_SECONDS := "tryll/connection/ready_timeout_seconds"
## Editor connect attempts.
const KEY_CONNECT_MAX_ATTEMPTS := "tryll/connection/connect_max_attempts"
## Seconds between editor connect attempts.
const KEY_CONNECT_RETRY_DELAY_SECONDS := "tryll/connection/connect_retry_delay_seconds"
## Telemetry group identifier, also the project name.
const KEY_GAME_NAME := "tryll/telemetry/game_name"
## Telemetry detail of an editor server ([enum TelemetryLevel]).
const KEY_TELEMETRY_LEVEL := "tryll/telemetry/level"
## Hidden 32-hex project lineage id.
const KEY_PROJECT_ID := "tryll/project/id"
## Project-relative storage root.
const KEY_STORAGE_DATA_FOLDER := "tryll/storage/data_folder"
## Save folder passed as --save-root.
const KEY_SAVE_FOLDER := "tryll/storage/save_folder"
## Project-relative custom models catalog.
const KEY_USER_CATALOG_PATH := "tryll/models/user_catalog_path"
## Session language (BCP-47).
const KEY_LOCALE := "tryll/language/locale"
## res:// path of the text provider resource.
const KEY_TEXT_PROVIDER := "tryll/language/text_provider"
## Turns Lingotion voices on.
const KEY_LINGOTION_ENABLED := "tryll/lingotion/enabled"
## Lingotion folder inside the storage root.
const KEY_LINGOTION_FOLDER := "tryll/lingotion/folder"

# -- Enums and constants ------------------------------------------------------

## Values of [constant KEY_LLAMA_CPP_BACKEND].
enum LlamaCppBackend {
	VULKAN = 0,
	AUTO = 1,
}

## Values of [constant KEY_BUILD_VARIANT].
enum ServerBuild {
	DEFAULT = 0,
	RELEASE = 1,
}

## Values of [constant KEY_TELEMETRY_LEVEL].
enum TelemetryLevel {
	BASIC = 0,
	TURNS = 1,
	FULL = 2,
}

## Default storage folder, relative to the project.
const DEFAULT_STORAGE_DATA_FOLDER := "TryllStorage"
## Default Lingotion folder, inside the storage root.
const DEFAULT_LINGOTION_FOLDER := "lingotion"
## Default session language.
const DEFAULT_LOCALE := "en"
## Default (known) server port.
const DEFAULT_PORT := 9100
## Folder under the server payload where an export places the custom catalog.
const STAGED_USER_CATALOG_DIRECTORY := "data/user-catalog"
## Longest server command line, in UTF-16 code units.
const MAX_WINDOWS_LAUNCH_CODE_UNITS := 30000
## Folder next to an exported game's executable that holds the server payload.
const PACKAGED_SERVER_FOLDER := "Server"
## Folder next to an exported game's executable that holds the storage root.
const PACKAGED_STORAGE_FOLDER := "Tryll"
## Lingotion licence key file (a dot folder: not scanned by Godot, not exported).
const LINGOTION_LICENCE_KEY_PATH := "res://.tryll/Tryll.Lingotion.license"
## Env: a port that replaces [constant KEY_PORT] in processes with the editor feature.
const ENV_TEST_PORT := "TRYLL_GODOT_TEST_PORT"
## Env: [code]1[/code] turns off every network use of the editor tools.
const ENV_NO_NETWORK := "TRYLL_GODOT_NO_NETWORK"

## The settings table: one Dictionary per key with [code]key, default, type, hint, hint_string, basic, internal[/code]
## and [code]doc[/code] (the help text the Settings window shows).
const DEFS := [
	{"key": KEY_AUTO_LAUNCH, "default": true, "type": TYPE_BOOL, "hint": PROPERTY_HINT_NONE, "hint_string": "", "basic": true, "internal": false,
		"doc": "Spawn the Tryll server automatically on startup (Windows x64). An installed addon uses the server the Welcome window installed for this version (%LOCALAPPDATA%/Tryll/server/<version>); a development checkout uses the addon's .Server/ folder; an exported game uses Server/ next to it."},
	{"key": KEY_LLAMA_CPP_BACKEND, "default": LlamaCppBackend.VULKAN, "type": TYPE_INT, "hint": PROPERTY_HINT_ENUM, "hint_string": "Vulkan:0,Auto:1", "basic": false, "internal": false,
		"doc": "llama.cpp GPU plugin for the auto-launched server. Vulkan is portable. Auto uses CUDA on NVIDIA when the CUDA files were staged. Ignored when Auto Launch is off."},
	{"key": KEY_BUILD_VARIANT, "default": ServerBuild.DEFAULT, "type": TYPE_INT, "hint": PROPERTY_HINT_ENUM, "hint_string": "Default:0,Release:1", "basic": false, "internal": false,
		"doc": "Development setups only: which of the addon's own .Server/ builds to launch (Default/Release) when both contain tryll_server.exe. An installed addon has no .Server/ folder and ignores this."},
	{"key": KEY_AUTO_START_SESSION, "default": false, "type": TYPE_BOOL, "hint": PROPERTY_HINT_NONE, "hint_string": "", "basic": true, "internal": false,
		"doc": "Start a session automatically when a game starts."},
	{"key": KEY_RUN_MODEL_GUARD, "default": true, "type": TYPE_BOOL, "hint": PROPERTY_HINT_NONE, "hint_string": "", "basic": false, "internal": false,
		"doc": "Verify required models are downloaded before a game runs from the editor (editor only)."},
	{"key": KEY_HOST, "default": "127.0.0.1", "type": TYPE_STRING, "hint": PROPERTY_HINT_NONE, "hint_string": "", "basic": true, "internal": false,
		"doc": "Host name or IP address of the Tryll server."},
	{"key": KEY_PORT, "default": DEFAULT_PORT, "type": TYPE_INT, "hint": PROPERTY_HINT_RANGE, "hint_string": "1,65535", "basic": true, "internal": false,
		"doc": "TCP port the Tryll server is listening on."},
	{"key": KEY_READY_TIMEOUT_SECONDS, "default": 10.0, "type": TYPE_FLOAT, "hint": PROPERTY_HINT_RANGE, "hint_string": "0.1,600,0.1,or_greater", "basic": false, "internal": false,
		"doc": "Seconds to wait for ConnectionReady after TCP connect. Timeout becomes ConnectFailed."},
	{"key": KEY_CONNECT_MAX_ATTEMPTS, "default": 20, "type": TYPE_INT, "hint": PROPERTY_HINT_RANGE, "hint_string": "1,1000,1,or_greater", "basic": false, "internal": false,
		"doc": "Editor connect attempts while a managed server is still warming. 1 = no retry."},
	{"key": KEY_CONNECT_RETRY_DELAY_SECONDS, "default": 1.0, "type": TYPE_FLOAT, "hint": PROPERTY_HINT_RANGE, "hint_string": "0,60,0.1,or_greater", "basic": false, "internal": false,
		"doc": "Seconds to wait between editor connect retries."},
	{"key": KEY_GAME_NAME, "default": "", "type": TYPE_STRING, "hint": PROPERTY_HINT_PLACEHOLDER_TEXT, "hint_string": "my-game", "basic": true, "internal": false,
		"doc": "Telemetry group identifier for this integration (e.g. \"my-game\"). Leave empty to omit."},
	{"key": KEY_TELEMETRY_LEVEL, "default": TelemetryLevel.BASIC, "type": TYPE_INT, "hint": PROPERTY_HINT_ENUM, "hint_string": "Basic:0,Turns:1,Full:2", "basic": false, "internal": false,
		"doc": "Basic is the default. Turns and Full are for debugging. The running server keeps its current level until the next launch."},
	{"key": KEY_PROJECT_ID, "default": "", "type": TYPE_STRING, "hint": PROPERTY_HINT_NONE, "hint_string": "", "basic": false, "internal": true,
		"doc": "Hidden 32-hex project lineage id, passed as --project-id. A clone of the project keeps it."},
	{"key": KEY_STORAGE_DATA_FOLDER, "default": DEFAULT_STORAGE_DATA_FOLDER, "type": TYPE_STRING, "hint": PROPERTY_HINT_NONE, "hint_string": "", "basic": true, "internal": false,
		"doc": "Project-relative storage root, a folder of its own inside the project (default TryllStorage). Passed to the server as --storage-root. The project root and folders under addons/ are rejected."},
	{"key": KEY_SAVE_FOLDER, "default": "", "type": TYPE_STRING, "hint": PROPERTY_HINT_GLOBAL_DIR, "hint_string": "", "basic": false, "internal": false,
		"doc": "Save folder passed to an auto-launched server as --save-root. Empty in the editor keeps relative saves under the storage root. Empty in an exported game uses the game's user data folder."},
	{"key": KEY_USER_CATALOG_PATH, "default": "", "type": TYPE_STRING, "hint": PROPERTY_HINT_FILE, "hint_string": "*.json", "basic": false, "internal": false,
		"doc": "Optional project-relative JSON catalog of extra models. Any file name. Empty = none."},
	{"key": KEY_LOCALE, "default": DEFAULT_LOCALE, "type": TYPE_STRING, "hint": PROPERTY_HINT_LOCALE_ID, "hint_string": "", "basic": true, "internal": false,
		"doc": "Session language as a BCP-47 tag (e.g. de, pt-BR). Drives TTS language, STT hints, per-locale storage paths, and the {language} template key. Empty = unset. When a Text Provider is assigned, its current language is used instead unless create_session is given a locale."},
	{"key": KEY_TEXT_PROVIDER, "default": "", "type": TYPE_STRING, "hint": PROPERTY_HINT_FILE, "hint_string": "*.tres,*.res", "basic": true, "internal": false,
		"doc": "Looks up Text IDs for Localized prompt fields. Its current language becomes the session language unless create_session is given one."},
	{"key": KEY_LINGOTION_ENABLED, "default": false, "type": TYPE_BOOL, "hint": PROPERTY_HINT_NONE, "hint_string": "", "basic": false, "internal": false,
		"doc": "Turn on Lingotion voices (imported from .lingotion files in the Model Manager)."},
	{"key": KEY_LINGOTION_FOLDER, "default": DEFAULT_LINGOTION_FOLDER, "type": TYPE_STRING, "hint": PROPERTY_HINT_NONE, "hint_string": "", "basic": false, "internal": false,
		"doc": "Folder inside the storage root for Lingotion voices. Exports ship only the voices registered as Production."},
]

# -- Overrides and hooks ------------------------------------------------------

## Port that wins over env [code]TRYLL_GODOT_TEST_PORT[/code] and [constant KEY_PORT] in [method connection_port];
## 0 = none. Tests set it for single cases.
static var port_override: int = 0

## Called with no arguments after [method try_set_user_models_catalog_path] stored a changed catalog.
## [code]TryllClientNode[/code] sets it in [code]_enter_tree[/code] (to relaunch a server it spawned) and clears
## it in [code]_exit_tree[/code]. Empty by default.
static var user_catalog_changed: Callable = Callable()

static var _missing_provider_warned: Dictionary = {}

# -- Registration and raw access ---------------------------------------------


## Registers every key of [constant DEFS] with [ProjectSettings]: initial value, property info, basic flag and
## the internal flag of [constant KEY_PROJECT_ID]. A key that has no value yet gets its default. Does not save.
static func define_all() -> void:
	for def: Dictionary in DEFS:
		var key: String = def["key"]
		if not ProjectSettings.has_setting(key):
			ProjectSettings.set_setting(key, def["default"])
		ProjectSettings.set_initial_value(key, def["default"])
		ProjectSettings.add_property_info({
			"name": key,
			"type": def["type"],
			"hint": def["hint"],
			"hint_string": def["hint_string"],
		})
		ProjectSettings.set_as_basic(key, def["basic"])
		ProjectSettings.set_as_internal(key, def["internal"])


## The row of [constant DEFS] for [param key], or an empty Dictionary.
static func def_of(key: String) -> Dictionary:
	for def: Dictionary in DEFS:
		if def["key"] == key:
			return def
	return {}


## The table default of [param key] ([code]null[/code] for a key that is not in [constant DEFS]).
static func default_of(key: String) -> Variant:
	return def_of(key).get("default", null)


## The current value of [param key], with its table default when the project has none.
static func get_value(key: String) -> Variant:
	return ProjectSettings.get_setting(key, default_of(key))


static func _bool(key: String) -> bool:
	var v: Variant = get_value(key)
	return bool(v) if v is bool or v is int or v is float else bool(default_of(key))


static func _int(key: String) -> int:
	var v: Variant = get_value(key)
	if v is int or v is float or v is bool:
		return int(v)
	if v is String and (v as String).is_valid_int():
		return (v as String).to_int()
	return int(default_of(key))


static func _float(key: String) -> float:
	var v: Variant = get_value(key)
	if v is int or v is float:
		return float(v)
	if v is String and (v as String).is_valid_float():
		return (v as String).to_float()
	return float(default_of(key))


static func _string(key: String) -> String:
	var v: Variant = get_value(key)
	return "" if v == null else str(v)

# -- Typed getters ------------------------------------------------------------


## [constant KEY_AUTO_LAUNCH].
static func auto_launch() -> bool:
	return _bool(KEY_AUTO_LAUNCH)


## [constant KEY_LLAMA_CPP_BACKEND] ([enum LlamaCppBackend]).
static func llama_cpp_backend() -> int:
	return _int(KEY_LLAMA_CPP_BACKEND)


## [constant KEY_BUILD_VARIANT] ([enum ServerBuild]).
static func build_variant() -> int:
	return _int(KEY_BUILD_VARIANT)


## [constant KEY_AUTO_START_SESSION].
static func auto_start_session() -> bool:
	return _bool(KEY_AUTO_START_SESSION)


## [constant KEY_RUN_MODEL_GUARD].
static func run_model_guard() -> bool:
	return _bool(KEY_RUN_MODEL_GUARD)


## [constant KEY_HOST] (trimmed; the default when blank).
static func host() -> String:
	var value := _string(KEY_HOST).strip_edges()
	return value if not value.is_empty() else str(default_of(KEY_HOST))


## [constant KEY_PORT] as configured (the default when out of range). See [method connection_port].
static func port() -> int:
	var value := _int(KEY_PORT)
	return value if _is_port(value) else DEFAULT_PORT


## The port to connect to: [member port_override] when set; else env [code]TRYLL_GODOT_TEST_PORT[/code] when it is
## a valid port and the process has the [code]editor[/code] feature; else [method port].
static func connection_port() -> int:
	if _is_port(port_override):
		return port_override
	if OS.has_feature("editor"):
		var text := OS.get_environment(ENV_TEST_PORT).strip_edges()
		if text.is_valid_int() and _is_port(text.to_int()):
			return text.to_int()
	return port()


## [constant KEY_READY_TIMEOUT_SECONDS] (at least 0.1).
static func ready_timeout_seconds() -> float:
	return maxf(0.1, _float(KEY_READY_TIMEOUT_SECONDS))


## [constant KEY_CONNECT_MAX_ATTEMPTS] (at least 1).
static func connect_max_attempts() -> int:
	return maxi(1, _int(KEY_CONNECT_MAX_ATTEMPTS))


## [constant KEY_CONNECT_RETRY_DELAY_SECONDS] (at least 0).
static func connect_retry_delay_seconds() -> float:
	return maxf(0.0, _float(KEY_CONNECT_RETRY_DELAY_SECONDS))


## [constant KEY_GAME_NAME].
static func game_name() -> String:
	return _string(KEY_GAME_NAME)


## [constant KEY_TELEMETRY_LEVEL] ([enum TelemetryLevel]).
static func telemetry_level() -> int:
	return _int(KEY_TELEMETRY_LEVEL)


## [constant KEY_PROJECT_ID] as stored.
static func project_id() -> String:
	return _string(KEY_PROJECT_ID)


## [constant KEY_STORAGE_DATA_FOLDER] as stored.
static func storage_data_folder() -> String:
	return _string(KEY_STORAGE_DATA_FOLDER)


## [constant KEY_SAVE_FOLDER] as stored.
static func save_folder() -> String:
	return _string(KEY_SAVE_FOLDER)


## [constant KEY_USER_CATALOG_PATH] as stored.
static func user_models_catalog_path() -> String:
	return _string(KEY_USER_CATALOG_PATH)


## [constant KEY_LOCALE] (trimmed).
static func locale() -> String:
	return _string(KEY_LOCALE).strip_edges()


## [constant KEY_TEXT_PROVIDER] as stored.
static func text_provider_path() -> String:
	return _string(KEY_TEXT_PROVIDER).strip_edges()


## [constant KEY_LINGOTION_ENABLED].
static func lingotion_enabled() -> bool:
	return _bool(KEY_LINGOTION_ENABLED)


## [constant KEY_LINGOTION_FOLDER] as stored.
static func lingotion_folder() -> String:
	return _string(KEY_LINGOTION_FOLDER)


## False when env [code]TRYLL_GODOT_NO_NETWORK[/code] is [code]1[/code]: the install telemetry event, the update
## check and downloads of the editor tools are then skipped.
static func network_allowed() -> bool:
	return OS.get_environment(ENV_NO_NETWORK).strip_edges() != "1"

# -- Derived values -----------------------------------------------------------


## Telemetry and project identity: the trimmed game name when set, else [code]application/config/name[/code].
## Passed as --project-name and used as the empty [code]game_name[/code] fallback.
static func resolve_project_name() -> String:
	var name := game_name().strip_edges()
	if not name.is_empty():
		return name
	return str(ProjectSettings.get_setting("application/config/name", ""))


## Absolute storage root of this process (forward slashes): the project folder plus the normalised storage
## data folder ([constant DEFAULT_STORAGE_DATA_FOLDER] when the setting is invalid) in the editor and in a game run
## from the editor; [code]<exe dir>/Tryll[/code] in an exported game.
static func resolve_storage_root() -> String:
	var root := TryllPathUtil.project_root()
	if TryllPathUtil.is_packaged():
		return root.path_join(PACKAGED_STORAGE_FOLDER)
	var result := TryllPathUtil.normalize_storage_data_folder(root, storage_data_folder())
	var relative: String = result["relative"] if result["ok"] else DEFAULT_STORAGE_DATA_FOLDER
	return TryllPathUtil.clean(root.path_join(relative))


## The storage data folder setting checked against the project: [code]{ok, relative, error}[/code] of
## [method TryllPathUtil.normalize_storage_data_folder]. The server launch refuses to start when it fails.
static func validate_storage_data_folder() -> Dictionary:
	return TryllPathUtil.normalize_storage_data_folder(TryllPathUtil.project_root(), storage_data_folder())


## Absolute --save-root for the next server spawn: a set value as an absolute path (relative values against the
## project folder); when blank, [code]""[/code] (flag omitted) in the editor and in a game run from the editor, the
## user data folder in an exported game.
static func resolve_save_root_for_launch() -> String:
	var configured := save_folder().strip_edges()
	if not configured.is_empty():
		return TryllPathUtil.full_path(TryllPathUtil.project_root(), configured)
	if TryllPathUtil.is_packaged():
		return TryllPathUtil.clean(OS.get_user_data_dir())
	return ""


## Absolute --log-dir for the next server spawn: [code]""[/code] (flag omitted) in the editor and in a game run
## from the editor; [code]<user data dir>/Tryll/logs[/code] in an exported game.
static func resolve_log_dir_for_launch() -> String:
	if TryllPathUtil.is_packaged():
		return TryllPathUtil.clean(OS.get_user_data_dir()).path_join("Tryll/logs")
	return ""


## Absolute custom catalog file for the next server spawn, or [code]""[/code] when unset. An invalid setting logs
## the error and gives [code]""[/code]. In an exported game the copy staged at
## [code]<exe dir>/Server/data/user-catalog/<file>[/code] is used when it exists, else the path relative to the
## executable's folder.
static func resolve_user_models_catalog_for_launch() -> String:
	var root := TryllPathUtil.project_root()
	var result := TryllPathUtil.normalize_user_models_catalog_path(root, user_models_catalog_path())
	if not result["ok"]:
		TryllLog.error(result["error"])
		return ""
	var relative: String = result["relative"]
	if relative.is_empty():
		return ""
	if TryllPathUtil.is_packaged():
		var staged := root.path_join(PACKAGED_SERVER_FOLDER).path_join(STAGED_USER_CATALOG_DIRECTORY).path_join(relative.get_file())
		if FileAccess.file_exists(staged):
			return staged
	return TryllPathUtil.clean(root.path_join(relative))


## Stores [param path] as the custom models catalog (Unity [code]TrySetUserModelsCatalogPath[/code]). The path is
## normalised against the project ([method TryllPathUtil.normalize_user_models_catalog_path]); an invalid path
## returns [code]InvalidParamValue[/code] with the normaliser's message and changes nothing. A value that
## normalises to the same file as the stored setting (normalised the same way, so a stored [code]res://[/code] or
## absolute spelling counts) returns ok with no effect. Otherwise the value is set in memory
## ([method ProjectSettings.set_setting]; the editor also saves [code]project.godot[/code]) and
## [member user_catalog_changed] is called once.
static func try_set_user_models_catalog_path(path: String) -> TryllError:
	var root := TryllPathUtil.project_root()
	var result := TryllPathUtil.normalize_user_models_catalog_path(root, path)
	if not result["ok"]:
		return TryllError.make(TryllErrorCode.INVALID_PARAM_VALUE, result["error"])
	var relative: String = result["relative"]
	var stored := user_models_catalog_path()
	var stored_result := TryllPathUtil.normalize_user_models_catalog_path(root, stored)
	var current: String = stored_result["relative"] if stored_result["ok"] else stored
	if relative == current:
		return TryllError.ok()
	ProjectSettings.set_setting(KEY_USER_CATALOG_PATH, relative)
	if Engine.is_editor_hint():
		var saved := ProjectSettings.save()
		if saved != OK:
			TryllLog.warning("The custom models catalog was set but project.godot could not be saved (%s)." % error_string(saved))
	if user_catalog_changed.is_valid():
		user_catalog_changed.call()
	return TryllError.ok()


## The Lingotion folder for --lingotion-dir: the normalised [constant KEY_LINGOTION_FOLDER] when Lingotion is enabled
## and the folder is valid, else [code]""[/code].
static func resolve_lingotion_folder_for_launch() -> String:
	if not lingotion_enabled():
		return ""
	var normalized: Variant = TryllPathUtil.normalize_lingotion_folder(lingotion_folder())
	return "" if normalized == null else str(normalized)


## The --telemetry-level token of [param level] ([enum TelemetryLevel]; -1 = the setting): [code]basic[/code],
## [code]turns[/code] or [code]full[/code]. Unknown values give [code]basic[/code].
static func telemetry_level_cli_token(level: int = -1) -> String:
	var value := telemetry_level() if level < 0 else level
	match value:
		TelemetryLevel.TURNS:
			return "turns"
		TelemetryLevel.FULL:
			return "full"
	return "basic"


## The --llama-backend value of [param backend] ([enum LlamaCppBackend]; -1 = the setting): [code]auto[/code] for
## Auto, else [code]vulkan[/code].
static func llama_backend_cli_value(backend: int = -1) -> String:
	var value := llama_cpp_backend() if backend < 0 else backend
	return "auto" if value == LlamaCppBackend.AUTO else "vulkan"


## True when [param value] is exactly 32 hex characters (either case).
static func is_project_id(value: String) -> bool:
	if value.length() != 32:
		return false
	for i in value.length():
		var c := value.unicode_at(i)
		var hex := (c >= 0x30 and c <= 0x39) or (c >= 0x61 and c <= 0x66) or (c >= 0x41 and c <= 0x46)
		if not hex:
			return false
	return true


## The project id in lower case. In the editor process a missing or invalid id is replaced by a new random one,
## which is stored and saved to [code]project.godot[/code] (a clone of the project keeps it). Other processes
## never write: they return the stored id when it is valid, else [code]""[/code].
static func ensure_saved_project_id() -> String:
	var current := project_id().strip_edges()
	if is_project_id(current):
		return current.to_lower()
	if not Engine.is_editor_hint():
		return ""
	var fresh := Crypto.new().generate_random_bytes(16).hex_encode().to_lower()
	ProjectSettings.set_setting(KEY_PROJECT_ID, fresh)
	var saved := ProjectSettings.save()
	if saved != OK:
		TryllLog.warning("A new project id was set but project.godot could not be saved (%s)." % error_string(saved))
	return fresh


## The text provider resource named by [constant KEY_TEXT_PROVIDER], or null when unset or missing (a missing file
## logs one warning per path).
static func text_provider() -> Resource:
	var path := text_provider_path()
	if path.is_empty():
		return null
	if not ResourceLoader.exists(path):
		if not _missing_provider_warned.has(path):
			_missing_provider_warned[path] = true
			TryllLog.warning("Text provider '%s' was not found." % path)
		return null
	return ResourceLoader.load(path)

# -- Lingotion licence key ----------------------------------------------------


## Absolute path of the Lingotion licence key file, or [code]""[/code] in an exported game (the key never ships).
static func lingotion_licence_key_path() -> String:
	if TryllPathUtil.is_packaged():
		return ""
	return TryllPathUtil.clean(ProjectSettings.globalize_path(LINGOTION_LICENCE_KEY_PATH))


## The project's Lingotion licence key (trimmed), or [code]""[/code] when there is none.
static func read_lingotion_licence_key() -> String:
	var path := lingotion_licence_key_path()
	if path.is_empty() or not FileAccess.file_exists(path):
		return ""
	var text := FileAccess.get_file_as_string(path)
	return text.strip_edges()


## Saves [param key] (trimmed, plus a newline) to the licence key file; an empty key deletes the file. Returns the
## result; [code]ERR_UNAVAILABLE[/code] in an exported game.
static func write_lingotion_licence_key(key: String) -> Error:
	var path := lingotion_licence_key_path()
	if path.is_empty():
		return ERR_UNAVAILABLE
	var trimmed := key.strip_edges()
	if trimmed.is_empty():
		if FileAccess.file_exists(path):
			return DirAccess.remove_absolute(path)
		return OK
	var dir := path.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir):
		var made := DirAccess.make_dir_recursive_absolute(dir)
		if made != OK:
			return made
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(trimmed + "\n")
	file.close()
	return OK


static func _is_port(value: int) -> bool:
	return value > 0 and value <= 65535
