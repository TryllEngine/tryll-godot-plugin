# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllServerLauncher
extends RefCounted
## Starts the Tryll server for this Godot process, or finds one it may share (the known-port rule).
##
## [method try_launch] is the one entry point. It is awaitable and never blocks: every wait is an [code]await[/code]
## on a [TryllNativeServerProcess] operation or a scene-tree timer. It returns a [TryllReply] whose value is
## [code]{port: int, reused: bool, pid: int}[/code]; on failure the error message says what to fix.
## [codeblock]
## var reply: TryllReply = await TryllServerLauncher.try_launch()
## if reply.is_ok():
##     print("server on port %d" % reply.value["port"])
## [/codeblock]
## Policies by process kind ([method process_kind]):
## [br]- [b]Editor policy[/b] (the editor process and a game run from the editor): probe the known port
## ([method TryllSettings.connection_port], 9100 by default). Nothing there: spawn on it. A verified Tryll server of
## this exe whose remembered launch inputs ([TryllLaunchInputs]) match: reuse it ([code]reused = true[/code], no
## process handle). Anything else: warn and spawn on a free port (up to [constant MAX_LAUNCH_ATTEMPTS] attempts).
## So the editor's tools and the game it runs share one server, each with its own session.
## [br]- [b]Exported game[/b]: always a free ephemeral port, mode [code]client-prod[/code], [code]--log-dir[/code].
## [br][br]
## Every spawned server gets [code]--idle-shutdown-timeout 60[/code]: it exits by itself 60 s after its last
## session closed. Nothing kills it when Godot quits; [method kill] is only for licence withdrawal and
## settings-driven restarts, and only stops a server this process spawned. Server output lines are logged as
## [code][Tryll] [Server] <line>[/code] (as warnings for stderr and for warning, error and critical lines).
## [br][br]
## Licence gate: the editor process asks [member editor_launch_block_reason] (set by the editor's licence code; a
## missing hook fails closed); a game run from the editor needs [method TryllLicenceState.is_accepted]. Headless
## runs, [code]tryll-dev[/code] mode and exported games are never gated.

## Where a server answering on the known port leaves the launch ([method probe_known_port]).
enum ProbeResult {
	## Nothing accepted a connection: the port is free to bind.
	EMPTY = 0,
	## A Tryll server answered and its exe matches ours (or it does not report one).
	REUSABLE = 1,
	## Something answered that is not our server; it is never reused.
	REJECTED = 2,
}

## Which launch policy a process uses ([method process_kind]).
enum ProcessKind {
	## The editor process: editor policy, licence gate through [member editor_launch_block_reason].
	EDITOR = 0,
	## A game run from the editor: editor policy, licence gate through [TryllLicenceState].
	EDITOR_GAME = 1,
	## An exported game: free port, [code]client-prod[/code], no gate.
	PACKAGED = 2,
}

## Server executable file name.
const EXE_NAME := "tryll_server.exe"
## Addon folder.
const ADDON_ROOT := "res://addons/tryll"
## Folder inside the addon that holds the bundled server variants (a dot folder: Godot does not import it).
const PACKAGE_SERVER_DIR := ".Server"
## Folder next to an exported game's executable that holds the flattened server payload.
const BUILD_SERVER_DIR := "Server"
## Default build-variant folder under [constant PACKAGE_SERVER_DIR].
const DEFAULT_VARIANT_DIR := "Default"
## Release build-variant folder under [constant PACKAGE_SERVER_DIR].
const RELEASE_VARIANT_DIR := "Release"
## [code]--launcher[/code] token: tells the server (and its telemetry) that the Godot plugin started it.
const LAUNCHER := "godot"
## Idle self-exit given to every spawned server, in seconds.
const IDLE_SHUTDOWN_TIMEOUT_SECONDS := 60
## Seconds to wait for a spawned server to accept TCP before treating it as a warming cold start.
const READINESS_TIMEOUT_SECONDS := 10.0
## Launch attempts when the port is picked automatically (a fixed known port gets one).
const MAX_LAUNCH_ATTEMPTS := 4
## Tries of [method pick_free_port].
const FREE_PORT_PROBE_ATTEMPTS := 3
## Exit code of a server that could not bind its port (must match [code]Tryll::ServerExitPortInUse[/code]).
const SERVER_EXIT_PORT_IN_USE := 3
## Connect timeout of a port probe, in milliseconds.
const PROBE_CONNECT_TIMEOUT_MS := 200
## Read timeout of the identity probe (one frame), in milliseconds.
const PROBE_READ_TIMEOUT_MS := 1000
## One TCP readiness poll lasts at most this long, and polls are paced to one per this interval (milliseconds).
const TCP_POLL_MS := 200
## Env: [code]tryll-dev[/code] or [code]client-dev[/code]; wins over everything else in the editor policy.
const SERVER_MODE_ENV := "TRYLL_SERVER_MODE"
## Env: the editor's developer mode override, set by the editor in its own process and inherited by the games it runs.
const MODE_OVERRIDE_ENV := "TRYLL_GODOT_MODE_OVERRIDE"
## Env: carries the Lingotion licence key to an editor-policy server (never a command-line argument).
const LINGOTION_LICENCE_KEY_ENV := "TRYLL_LINGOTION_LICENSE_KEY"
## Internal development mode: telemetry off, never licence-gated.
const TRYLL_DEV_MODE := "tryll-dev"
## Mode of the editor policy.
const CLIENT_DEV_MODE := "client-dev"
## The only mode an exported game launches.
const CLIENT_PROD_MODE := "client-prod"
## Drop-in model catalogs folder, relative to the project root ([code]--user-models-dir[/code] when it exists).
const USER_MODELS_DIR := "Tryll/models.d"
## Licence gate error when the editor's licence code did not set [member editor_launch_block_reason].
const LICENCE_GATE_MISSING_ERROR := "The Tryll editor scripts did not load, so the licence cannot be checked. Fix the errors in the Console, then try again."
## Licence gate error of a game run from the editor before the licence was accepted.
const LICENCE_NOT_ACCEPTED_ERROR := "Accept the Tryll Runtime Licence in the Tryll Welcome window first."
## Hint of a missing server in an exported game.
const PACKAGED_MISSING_SERVER_HINT := "Export the game again so the Tryll server is copied next to it."
## Hint of a missing server when the addon carries a [code].Server/[/code] folder (a development checkout).
const BUNDLED_MISSING_SERVER_HINT := "Build the Tryll server (Debug/Release) so the bundled .Server/ link resolves, or place a complete server build there."
## Hint of a missing server when the addon has no [code].Server/[/code] folder (a released addon).
const NOT_INSTALLED_SERVER_HINT := "The Tryll server is not installed for this addon version. Open Project > Tools > Tryll > Welcome and download it, or use \"Install from zip\"."
## Prefix of the launcher's own log lines (after [code][Tryll] [/code]).
const LOG_PREFIX := "TryllServerLauncher: "

## The port the server of this process listens on: set by every successful [method try_launch] (spawned or
## reused), 0 before the first one.
static var actual_port: int = 0

## Licence gate of the editor process, set by the editor's licence code: returns [code]null[/code] or
## [code]""[/code] when a launch may go ahead, else the message to show. When it is not set, an editor launch fails
## closed with [constant LICENCE_GATE_MISSING_ERROR].
static var editor_launch_block_reason: Callable = Callable()

## Launch mode chosen by the editor's Developer menu ([code]tryll-dev[/code] or [code]client-dev[/code]); empty
## leaves the default. The editor also exports it to games through env [code]TRYLL_GODOT_MODE_OVERRIDE[/code].
static var editor_developer_mode_override: String = ""

## Test seam: readiness wait in seconds instead of [constant READINESS_TIMEOUT_SECONDS]; negative uses the constant.
static var readiness_timeout_override: float = -1.0

static var _launched: TryllLaunchInputs = null
static var _observed_ready: bool = false
static var _warned_env_mode: String = ""
static var _inflight: _LaunchJob = null
static var _sink: _OutputSink = null

# -- Launch -------------------------------------------------------------------


## Starts or finds the server for this process (spec: Unity [code]TryLaunch[/code]) and returns a [TryllReply]
## with value [code]{port: int, reused: bool, pid: int}[/code]. [code]reused[/code] is true when no new process was
## started (this process's own server, or a verified server on the known port); [code]pid[/code] is 0 when this
## process holds no handle to the server. While a launch runs, a second call waits for it and gets the same reply.
## On failure the reply's error has code -1 and the message to show.
static func try_launch() -> TryllReply:
	if _inflight != null:
		var shared: TryllReply = await _inflight.finished
		return shared
	var job := _LaunchJob.new()
	_inflight = job
	var reply: TryllReply = await _launch()
	_inflight = null
	job.finished.emit(reply)
	return reply


## True while a server this process spawned is running.
static func is_running() -> bool:
	var process := server_process()
	return process != null and process.is_running()


## The process id of the server this process spawned, or 0 when it holds none.
static func pid() -> int:
	var process := server_process()
	return process.get_pid() if process != null else 0


## Forgets this process's server without killing it; it exits by itself when idle (managed mode).
static func release_handle() -> void:
	var process := server_process()
	if process != null and process.get_pid() != 0:
		process.release_handle()
	_observed_ready = false


## Force-terminates the server this process spawned and waits up to 3 s for it (licence withdrawal and
## settings-driven restarts). A server another process started is never touched. Awaitable; returns the result.
static func kill() -> TryllError:
	var process := server_process()
	if process == null or not process.is_running():
		_observed_ready = false
		_launched = null
		return TryllError.ok()
	TryllLog.info(LOG_PREFIX + "killing PID %d" % process.get_pid())
	var reply: TryllReply = await TryllAsync.wait(process.kill())
	if not reply.is_ok():
		TryllLog.warning(LOG_PREFIX + "failed to kill server: %s" % reply.error.message)
	await _wait_slot_empty(process)
	_observed_ready = false
	_launched = null
	return reply.error


## The process slot of this Godot process, or null when the native process support is not loaded.
static func server_process() -> TryllNativeServerProcess:
	return TryllNative.get_server_process() as TryllNativeServerProcess

# -- Policy -------------------------------------------------------------------


## The launch policy of this process: [constant ProcessKind.PACKAGED] in an exported game,
## [constant ProcessKind.EDITOR] in the editor, else [constant ProcessKind.EDITOR_GAME].
static func process_kind() -> int:
	if TryllPathUtil.is_packaged():
		return ProcessKind.PACKAGED
	if Engine.is_editor_hint():
		return ProcessKind.EDITOR
	return ProcessKind.EDITOR_GAME


## Why a launch must not go ahead, or [code]""[/code]. Never blocked: [param kind] PACKAGED, [param headless], or
## [param mode] [code]tryll-dev[/code]. The editor asks [param block_reason] (an invalid Callable fails closed with
## [constant LICENCE_GATE_MISSING_ERROR]); a game run from the editor needs [param licence_accepted].
static func launch_gate_error(kind: int, headless: bool, mode: String, block_reason: Callable, licence_accepted: bool) -> String:
	if kind == ProcessKind.PACKAGED or headless or mode == TRYLL_DEV_MODE:
		return ""
	if kind == ProcessKind.EDITOR:
		if not block_reason.is_valid():
			return LICENCE_GATE_MISSING_ERROR
		var reason: Variant = block_reason.call()
		return "" if reason == null else str(reason)
	return "" if licence_accepted else LICENCE_NOT_ACCEPTED_ERROR


## The canonical launch mode for [param value] ([code]tryll-dev[/code] or [code]client-dev[/code], any case,
## trimmed), or [code]""[/code] when it is empty or not a mode an addon may launch.
static func normalize_launch_mode(value: String) -> String:
	var trimmed := value.strip_edges().to_lower()
	if trimmed == TRYLL_DEV_MODE or trimmed == CLIENT_DEV_MODE:
		return trimmed
	return ""


## The mode decision: [code]client-prod[/code] when [param packaged]; else the first valid of [param env_mode]
## (env [code]TRYLL_SERVER_MODE[/code]), [param developer_override] ([member editor_developer_mode_override]) and
## [param inherited_override] (env [code]TRYLL_GODOT_MODE_OVERRIDE[/code]); else [code]client-dev[/code].
static func launch_mode_for(packaged: bool, env_mode: String, developer_override: String, inherited_override: String) -> String:
	if packaged:
		return CLIENT_PROD_MODE
	for candidate: String in [env_mode, developer_override, inherited_override]:
		var mode := normalize_launch_mode(candidate)
		if not mode.is_empty():
			return mode
	return CLIENT_DEV_MODE


## The mode of the next spawn ([method launch_mode_for] with this process's values). A non-empty
## [code]TRYLL_SERVER_MODE[/code] that is not a valid mode is ignored with one warning per value.
static func resolve_launch_mode() -> String:
	var packaged := TryllPathUtil.is_packaged()
	var env_raw := OS.get_environment(SERVER_MODE_ENV)
	if not packaged and normalize_launch_mode(env_raw).is_empty() and not env_raw.strip_edges().is_empty() \
			and _warned_env_mode != env_raw:
		_warned_env_mode = env_raw
		TryllLog.warning("%s='%s' is not '%s' or '%s'; ignoring it." % [SERVER_MODE_ENV, env_raw, TRYLL_DEV_MODE, CLIENT_DEV_MODE])
	return launch_mode_for(packaged, env_raw, editor_developer_mode_override, OS.get_environment(MODE_OVERRIDE_ENV))


## Seconds a spawn waits for TCP readiness ([member readiness_timeout_override] when set).
static func readiness_timeout_seconds() -> float:
	return readiness_timeout_override if readiness_timeout_override >= 0.0 else READINESS_TIMEOUT_SECONDS

# -- Server location ----------------------------------------------------------


## Folder that holds [code]tryll_server.exe[/code]: [code]<exe dir>/Server[/code] in an exported game, else
## [method editor_server_dir].
static func resolve_server_dir() -> String:
	if TryllPathUtil.is_packaged():
		return TryllPathUtil.project_root().path_join(BUILD_SERVER_DIR)
	return editor_server_dir()


## [method resolve_server_dir] plus [constant EXE_NAME], or [code]""[/code] when no folder resolves.
static func resolve_exe_path() -> String:
	var dir := resolve_server_dir()
	return "" if dir.is_empty() else dir.path_join(EXE_NAME)


## Absolute [code]addons/tryll/.Server[/code] folder of this project.
static func editor_package_server_root() -> String:
	return TryllPathUtil.clean(ProjectSettings.globalize_path(ADDON_ROOT)).path_join(PACKAGE_SERVER_DIR)


## Server folder of the editor policy, in this order: [code]<server_root>/<variant>[/code] when the root has a
## variant layout ([method has_variant_layout]; the addon carries a server, even when it is not built yet); the
## per-user install for [constant TryllVersion.VERSION] ([TryllServerCache]); else
## [code]<server_root>/Default[/code], which does not exist (not installed). An empty [param server_root] is
## [method editor_package_server_root]; [param variant] -1 is the setting ([enum TryllSettings.ServerBuild]).
static func editor_server_dir(server_root: String = "", variant: int = -1) -> String:
	var root := server_root if not server_root.is_empty() else editor_package_server_root()
	if has_variant_layout(root):
		return root.path_join(choose_variant_dir(root, variant))
	var installed := TryllServerCache.find_installed(TryllVersion.VERSION)
	return installed if not installed.is_empty() else root.path_join(DEFAULT_VARIANT_DIR)


## True when [param server_root] has a [code]Default[/code] or [code]Release[/code] folder (even without an exe):
## a development checkout's links or a partner archive, as opposed to an addon that downloads its server.
static func has_variant_layout(server_root: String) -> bool:
	if server_root.is_empty():
		return false
	return DirAccess.dir_exists_absolute(server_root.path_join(DEFAULT_VARIANT_DIR)) \
		or DirAccess.dir_exists_absolute(server_root.path_join(RELEASE_VARIANT_DIR))


## The variant folders of [param server_root] that contain [constant EXE_NAME], in the order Default, Release.
## A folder alone does not count.
static func available_variants(server_root: String) -> PackedStringArray:
	var present := PackedStringArray()
	if server_root.is_empty():
		return present
	for variant: String in [DEFAULT_VARIANT_DIR, RELEASE_VARIANT_DIR]:
		if FileAccess.file_exists(server_root.path_join(variant).path_join(EXE_NAME)):
			present.append(variant)
	return present


## The variant folder name to launch under [param server_root]: [code]Default[/code] when no variant has the exe;
## the only one when exactly one has it (the setting is ignored); else the setting ([param variant] -1) or
## [param variant] ([enum TryllSettings.ServerBuild]).
static func choose_variant_dir(server_root: String, variant: int = -1) -> String:
	var present := available_variants(server_root)
	if present.is_empty():
		return DEFAULT_VARIANT_DIR
	if present.size() == 1:
		return present[0]
	var wanted := TryllSettings.build_variant() if variant < 0 else variant
	var chosen := RELEASE_VARIANT_DIR if wanted == TryllSettings.ServerBuild.RELEASE else DEFAULT_VARIANT_DIR
	return chosen if present.has(chosen) else present[0]


## Variants of the addon's own [code].Server/[/code] that contain the exe (the Settings window shows the variant
## option only when there are two).
static func editor_available_variants() -> PackedStringArray:
	return available_variants(editor_package_server_root())


## True when the addon carries a server layout ([code].Server/Default[/code] or [code].Server/Release[/code]).
static func editor_has_bundled_server() -> bool:
	return has_variant_layout(editor_package_server_root())


## The hint shown with a missing server, for this process ([method missing_server_hint_for]).
static func missing_server_hint() -> String:
	return missing_server_hint_for(TryllPathUtil.is_packaged(), editor_package_server_root())


## The hint for a missing server: an exported game needs a new export; an addon with a [param server_root] folder
## needs a local server build; an addon without one needs the one-time download.
static func missing_server_hint_for(packaged: bool, server_root: String) -> String:
	if packaged:
		return PACKAGED_MISSING_SERVER_HINT
	if not server_root.is_empty() and DirAccess.dir_exists_absolute(server_root):
		return BUNDLED_MISSING_SERVER_HINT
	return NOT_INSTALLED_SERVER_HINT


## The launch error for an [param exe] that does not exist: the folder is missing, or it lacks the exe;
## [param hint] is appended.
static func missing_exe_error(exe: String, hint: String) -> String:
	var dir := exe.get_base_dir()
	if dir.is_empty() or not DirAccess.dir_exists_absolute(dir):
		return "server folder not found: '%s'. %s" % [dir, hint]
	return "'%s' not found in server folder '%s' (folder is empty or incomplete). %s" % [EXE_NAME, dir, hint]

# -- Arguments ----------------------------------------------------------------


## The server's command-line arguments (without the exe) for [param port] and [param inputs], in this order:
## [code]--port[/code], [code]--idle-shutdown-timeout 60[/code], [code]--llama-backend[/code],
## [code]--allow-absolute-save-paths[/code], [code]--mode[/code], [code]--launcher godot[/code], [code]--log-dir[/code] (exported game, when set),
## [code]--telemetry-level[/code] ([code]off[/code] for tryll-dev, the setting for client-dev),
## [code]--project-name[/code], [code]--project-dir[/code], [code]--project-id[/code] (client-dev and a valid id),
## [code]--storage-root[/code], [code]--save-root[/code], [code]--user-models-path[/code],
## [code]--lingotion-dir[/code], [code]--user-models-dir[/code]; blank values leave their flag out. Paths use
## Windows separators; quoting is done by [method TryllNativeServerProcess.spawn].
## [br][br]
## [param options] replaces what is otherwise read from this process (tests): [code]packaged[/code] (bool),
## [code]log_dir[/code], [code]telemetry_level[/code] (the CLI token), [code]project_id[/code] and
## [code]user_models_dir[/code] (an existing folder, or [code]""[/code]).
static func build_launch_arguments(port: int, inputs: TryllLaunchInputs, options: Dictionary = {}) -> PackedStringArray:
	var packaged: bool = options.get("packaged", TryllPathUtil.is_packaged())
	var log_dir := str(options["log_dir"]) if options.has("log_dir") else TryllSettings.resolve_log_dir_for_launch()
	var telemetry := str(options["telemetry_level"]) if options.has("telemetry_level") else TryllSettings.telemetry_level_cli_token()
	var project_id := str(options["project_id"]) if options.has("project_id") else TryllSettings.project_id().strip_edges()
	var models_dir := str(options["user_models_dir"]) if options.has("user_models_dir") else default_user_models_dir()
	var mode := inputs.server_mode
	var args: Array[String] = []
	args.append_array(["--port", str(port)])
	args.append_array(["--idle-shutdown-timeout", str(IDLE_SHUTDOWN_TIMEOUT_SECONDS)])
	args.append_array(["--llama-backend", inputs.llama_cpp_backend])
	args.append("--allow-absolute-save-paths")
	args.append_array(["--mode", mode])
	args.append_array(["--launcher", LAUNCHER])
	if packaged and not log_dir.strip_edges().is_empty():
		args.append_array(["--log-dir", _native_path(log_dir)])
	if mode == TRYLL_DEV_MODE:
		args.append_array(["--telemetry-level", "off"])
	elif mode == CLIENT_DEV_MODE:
		args.append_array(["--telemetry-level", telemetry])
	if not inputs.project_name.strip_edges().is_empty():
		args.append_array(["--project-name", inputs.project_name])
	if not inputs.project_dir.strip_edges().is_empty():
		args.append_array(["--project-dir", _native_path(inputs.project_dir)])
	if mode == CLIENT_DEV_MODE and TryllSettings.is_project_id(project_id):
		args.append_array(["--project-id", project_id.to_lower()])
	if not inputs.storage_root.strip_edges().is_empty():
		args.append_array(["--storage-root", _native_path(inputs.storage_root)])
	if not inputs.save_root.strip_edges().is_empty():
		args.append_array(["--save-root", _native_path(inputs.save_root)])
	if not inputs.user_models_catalog.is_empty():
		args.append_array(["--user-models-path", _native_path(inputs.user_models_catalog)])
	if not inputs.lingotion_folder.is_empty():
		args.append_array(["--lingotion-dir", inputs.lingotion_folder])
	if not models_dir.is_empty():
		args.append_array(["--user-models-dir", _native_path(models_dir)])
	return PackedStringArray(args)


## [code]<project root>/Tryll/models.d[/code] when that folder exists (projects that still use drop-in catalogs),
## else [code]""[/code].
static func default_user_models_dir() -> String:
	var dir := TryllPathUtil.project_root().path_join(USER_MODELS_DIR)
	return dir if DirAccess.dir_exists_absolute(dir) else ""

# -- Probes and helpers -------------------------------------------------------


## Probes [param port] the way the known-port rule needs (connect 200 ms, read one frame for up to 1 s) and
## classifies the answer for [param exe] with [method classify_probe]. Awaitable; returns
## [code]{result: ProbeResult, reason: String, identity: Dictionary}[/code].
static func probe_known_port(port: int, exe: String) -> Dictionary:
	var process := server_process()
	if process == null:
		return {"result": ProbeResult.EMPTY, "reason": "the native server process support is not loaded", "identity": {}}
	var reply: TryllReply = await TryllAsync.wait(process.probe_identity(port, PROBE_CONNECT_TIMEOUT_MS, PROBE_READ_TIMEOUT_MS))
	if not reply.is_ok() or not reply.value is Dictionary:
		return {"result": ProbeResult.EMPTY, "reason": reply.error.message, "identity": {}}
	return classify_probe(reply.value, exe)


## Classifies a [method TryllNativeServerProcess.probe_identity] value for [param exe]: [code]ready[/code] with an
## empty [code]exe_path[/code] (an old server) or the same canonical exe (case-insensitive) is REUSABLE; a
## different exe is REJECTED with [code]identity mismatch (expected '...', found '...')[/code];
## [code]not_tryll[/code] is REJECTED with the probe's reason; anything else is EMPTY.
## Returns [code]{result: ProbeResult, reason: String, identity: Dictionary}[/code].
static func classify_probe(identity: Dictionary, exe: String) -> Dictionary:
	var status := str(identity.get("status", ""))
	var reason := str(identity.get("reason", ""))
	if status == "ready":
		var found := str(identity.get("exe_path", ""))
		if found.is_empty():
			return {"result": ProbeResult.REUSABLE, "reason": "", "identity": identity}
		var intended := TryllPathUtil.clean(TryllPathUtil.canonicalize(exe))
		var actual := TryllPathUtil.clean(TryllPathUtil.canonicalize(found))
		if intended.to_lower() != actual.to_lower():
			return {"result": ProbeResult.REJECTED, "reason": "identity mismatch (expected '%s', found '%s')" % [intended, actual], "identity": identity}
		return {"result": ProbeResult.REUSABLE, "reason": "", "identity": identity}
	if status == "not_tryll":
		return {"result": ProbeResult.REJECTED, "reason": reason, "identity": identity}
	return {"result": ProbeResult.EMPTY, "reason": reason, "identity": identity}


## A loopback port that was free a moment ago (listen on port 0, read the port, close), tried
## [constant FREE_PORT_PROBE_ATTEMPTS] times 50 ms apart. Awaitable; returns 0 when every try failed.
static func pick_free_port() -> int:
	for attempt in range(1, FREE_PORT_PROBE_ATTEMPTS + 1):
		var server := TCPServer.new()
		if server.listen(0, "127.0.0.1") == OK:
			var port := server.get_local_port()
			server.stop()
			if port > 0:
				return port
		server.stop()
		if attempt < FREE_PORT_PROBE_ATTEMPTS:
			await _sleep(0.05)
	return 0


## True when a server stdout line is at level warning, error or critical (format
## [code][HH:MM:SS.mmm] [level] text[/code]); a line without that prefix is not.
static func is_warning_or_error_line(line: String) -> bool:
	if line.is_empty() or not line.begins_with("["):
		return false
	var time_end := line.find("]")
	if time_end < 0 or line.substr(time_end, 3) != "] [":
		return false
	var level_start := time_end + 3
	var level_end := line.find("]", level_start)
	if level_end < 0:
		return false
	var level := line.substr(level_start, level_end - level_start)
	return level == "warning" or level == "error" or level == "critical"


## Logs one server output line as [code][Tryll] [Server] <line>[/code]: a warning for stderr and for
## warning, error and critical lines, else information.
static func log_server_line(line: String, is_stderr: bool) -> void:
	if is_stderr or is_warning_or_error_line(line):
		TryllLog.warning("[Server] " + line)
	else:
		TryllLog.info("[Server] " + line)


## [param seconds] with at most one decimal and no trailing zero ([code]10[/code], [code]2.5[/code]), as the
## warm-start warning prints it.
static func format_seconds(seconds: float) -> String:
	var text := String.num(seconds, 1)
	if text.contains("."):
		text = text.rstrip("0").rstrip(".")
	return text

# -- Internals ----------------------------------------------------------------


static func _launch() -> TryllReply:
	if OS.get_name() != "Windows":
		return _fail(LOG_PREFIX + "only supported on Windows.")
	var process := server_process()
	if process == null:
		return _fail("the native server process support is not loaded (TryllNative.get_server_process() returned null).")
	var kind := process_kind()
	var packaged := kind == ProcessKind.PACKAGED
	var mode := resolve_launch_mode()
	var headless := DisplayServer.get_name() == "headless"
	var accepted := kind == ProcessKind.EDITOR_GAME and not headless and mode != TRYLL_DEV_MODE and TryllLicenceState.is_accepted()
	var gate := launch_gate_error(kind, headless, mode, editor_launch_block_reason, accepted)
	if not gate.is_empty():
		return _fail(gate)
	if not packaged:
		var storage := TryllSettings.validate_storage_data_folder()
		if not storage["ok"]:
			return _fail(str(storage["error"]))

	var licence_key := "" if packaged else TryllSettings.read_lingotion_licence_key()
	var wanted := TryllLaunchInputs.wanted(mode, licence_key)

	if process.is_running():
		var same := wanted.same_as(_launched)
		if same:
			var usable: bool = await _owned_process_is_usable(process)
			if usable:
				return _reused_owned(process)
		elif not packaged:
			# A setting changed while the handle is live: drop it and treat the still-running process as a
			# stranger, so the new settings get a server of their own.
			release_handle()
		else:
			TryllLog.info("Restarting the Tryll server so the launch settings take effect.")
			await kill()

	var exe := resolve_exe_path()
	if exe.is_empty():
		return _fail("could not resolve the bundled server location.")
	if not FileAccess.file_exists(exe):
		return _fail(missing_exe_error(exe, missing_server_hint()))

	var known_port := TryllSettings.connection_port()
	var known_port_has_stranger := false
	if not packaged:
		var probe: Dictionary = await probe_known_port(known_port, exe)
		match int(probe["result"]):
			ProbeResult.REUSABLE:
				var remembered := TryllLaunchInputs.remembered(wanted.project_dir, known_port)
				if wanted.matches_remembered(remembered):
					TryllLog.info(LOG_PREFIX + "port %d already in use by a verified Tryll server — reusing." % known_port)
					actual_port = known_port
					_launched = wanted
					return TryllReply.ok({"port": known_port, "reused": true, "pid": 0})
				TryllLog.warning(LOG_PREFIX + _mismatch_text(known_port, remembered, wanted))
				known_port_has_stranger = true
			ProbeResult.REJECTED:
				TryllLog.warning(LOG_PREFIX + ("port %d is occupied by a different process (%s); will not reuse it — " +
					"spawning our own server on a free port instead.") % [known_port, probe["reason"]])
				known_port_has_stranger = true

	if wanted.catalog_missing:
		TryllLog.warning("Custom models catalog '%s' was not found. The server will start without it." % TryllSettings.user_models_catalog_path())

	var auto_port := packaged or known_port_has_stranger
	var max_attempts := MAX_LAUNCH_ATTEMPTS if auto_port else 1
	var last_reason := "unknown"
	for attempt in range(1, max_attempts + 1):
		var listen_port := known_port
		if auto_port:
			listen_port = await pick_free_port()
			if listen_port == 0:
				if packaged:
					# Never fall back to the shared default port: that brings back the collision between game
					# instances that the free-port policy exists to prevent.
					return _fail("failed to allocate a free port after several attempts (port exhaustion?); refusing to silently fall back to the shared default port.")
				listen_port = known_port

		if mode == CLIENT_DEV_MODE and not packaged:
			TryllSettings.ensure_saved_project_id()
		var args := build_launch_arguments(listen_port, wanted, {"packaged": packaged})
		if packaged:
			var log_dir := TryllSettings.resolve_log_dir_for_launch()
			if not log_dir.is_empty() and not DirAccess.dir_exists_absolute(log_dir):
				DirAccess.make_dir_recursive_absolute(log_dir)
		await _wait_slot_empty(process)
		_connect_output(process)
		var env_set := {}
		if not packaged and not licence_key.is_empty():
			env_set[LINGOTION_LICENCE_KEY_ENV] = licence_key
		var spawned := process.spawn(exe, args, exe.get_base_dir(), env_set, PackedStringArray([LINGOTION_LICENCE_KEY_ENV]))
		if not spawned.is_ok():
			_observed_ready = false
			_launched = null
			actual_port = 0
			return _fail(spawned.message)
		var spawned_pid := process.get_pid()
		TryllLog.info(LOG_PREFIX + "spawned PID %d (%s) on port %d, waiting for it to become ready..." % [spawned_pid, exe, listen_port])

		var timeout := readiness_timeout_seconds()
		var readiness: Dictionary = await _wait_for_tcp_ready(process, listen_port, timeout)
		if readiness["ready"]:
			_record_launch(listen_port, wanted, true, packaged)
			TryllLog.info(LOG_PREFIX + "server ready on port %d (PID %d)." % [listen_port, spawned_pid])
			return TryllReply.ok({"port": listen_port, "reused": false, "pid": spawned_pid})

		if readiness["exited"]:
			_observed_ready = false
			_launched = null
			actual_port = 0
			var exit_code: int = readiness["exit_code"]
			last_reason = "process exited with code %d" % exit_code
			if exit_code == SERVER_EXIT_PORT_IN_USE and auto_port and attempt < max_attempts:
				TryllLog.warning(LOG_PREFIX + "port %d was taken before the server could bind (attempt %d/%d); retrying on a new free port." % [listen_port, attempt, max_attempts])
				continue
			return _fail("failed to start the Tryll server on port %d: %s" % [listen_port, last_reason])

		# Still alive but not accepting yet: a warming cold start. Keep it; the connect retry covers the rest.
		_record_launch(listen_port, wanted, false, packaged)
		TryllLog.warning(LOG_PREFIX + "server not yet accepting on port %d after %ss; proceeding — the client will keep retrying while the server warms up." % [listen_port, format_seconds(timeout)])
		return TryllReply.ok({"port": listen_port, "reused": false, "pid": spawned_pid})

	return _fail("gave up starting the Tryll server after %d attempts — %s" % [max_attempts, last_reason])


static func _fail(message: String) -> TryllReply:
	return TryllReply.fail(-1, message)


static func _reused_owned(process: TryllNativeServerProcess) -> TryllReply:
	var port := actual_port if actual_port > 0 else TryllSettings.connection_port()
	actual_port = port
	return TryllReply.ok({"port": port, "reused": true, "pid": process.get_pid()})


# Records a spawned server (ready or warming): this process's own record, and for the editor policy the
# remembered inputs of the port, so the other process (editor or game) can reuse it.
static func _record_launch(port: int, inputs: TryllLaunchInputs, ready: bool, packaged: bool) -> void:
	_observed_ready = ready
	actual_port = port
	_launched = inputs
	if not packaged:
		TryllLaunchInputs.remember(port, inputs)


static func _mismatch_text(port: int, remembered: Dictionary, wanted: TryllLaunchInputs) -> String:
	var backend := str(remembered.get("llama_cpp_backend", ""))
	return ("port %d is a verified Tryll server started with backend '%s', save-root '%s', storage-root '%s', " +
		"project '%s', catalog '%s' but this project wants '%s' / '%s' / '%s' / '%s' / '%s' — will not reuse it.") % [
		port, "unknown" if backend.is_empty() else backend, str(remembered.get("save_root", "")),
		str(remembered.get("storage_root", "")), str(remembered.get("project_name", "")),
		str(remembered.get("user_models_catalog", "")), wanted.llama_cpp_backend, wanted.save_root,
		wanted.storage_root, wanted.project_name, wanted.user_models_catalog]


# Policy for this process's live server: only a process that was seen accepting and now refuses is a hung
# idle-exit worth killing. A warming cold start is left alone.
static func _owned_process_is_usable(process: TryllNativeServerProcess) -> bool:
	if not process.is_running():
		return false
	var port := actual_port if actual_port > 0 else TryllSettings.connection_port()
	var accepts: bool = await _tcp_accepts(process, port)
	if accepts:
		_observed_ready = true
		return true
	if not _observed_ready and process.get_age_seconds() < IDLE_SHUTDOWN_TIMEOUT_SECONDS + READINESS_TIMEOUT_SECONDS + 10.0:
		return true
	# Idle-exit briefly closes the acceptor while it re-checks sessions.
	await _sleep(0.25)
	accepts = await _tcp_accepts(process, port)
	if accepts:
		_observed_ready = true
		return true
	TryllLog.warning(LOG_PREFIX + "owned server PID %d is alive but not accepting on port %d — treating it as a hung idle-exit and relaunching." % [process.get_pid(), port])
	await kill()
	return false


static func _tcp_accepts(process: TryllNativeServerProcess, port: int) -> bool:
	var reply: TryllReply = await TryllAsync.wait(process.probe_tcp("127.0.0.1", port, TCP_POLL_MS))
	return reply.is_ok() and bool(reply.value)


# Polls a TCP connect (at most one per TCP_POLL_MS) until the port accepts, the process exits or the time is up.
# Returns {ready: bool, exited: bool, exit_code: int}.
static func _wait_for_tcp_ready(process: TryllNativeServerProcess, port: int, timeout_sec: float) -> Dictionary:
	var deadline := Time.get_ticks_msec() + int(timeout_sec * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if not process.is_running():
			return {"ready": false, "exited": true, "exit_code": process.get_exit_code()}
		var attempt_start := Time.get_ticks_msec()
		var accepts: bool = await _tcp_accepts(process, port)
		if accepts:
			# A process that raced to exit right as the connect succeeded is not ready.
			if not process.is_running():
				return {"ready": false, "exited": true, "exit_code": process.get_exit_code()}
			return {"ready": true, "exited": false, "exit_code": -1}
		var remaining_ms := TCP_POLL_MS - (Time.get_ticks_msec() - attempt_start)
		if remaining_ms > 0:
			await _sleep(remaining_ms / 1000.0)
	if not process.is_running():
		return {"ready": false, "exited": true, "exit_code": process.get_exit_code()}
	return {"ready": false, "exited": false, "exit_code": -1}


# An exited process keeps the slot until its exited signal was emitted (after its last output lines), and spawn
# fails until then. Waits (at most timeout_sec) for that.
static func _wait_slot_empty(process: TryllNativeServerProcess, timeout_sec: float = 3.0) -> void:
	var deadline := Time.get_ticks_msec() + int(timeout_sec * 1000.0)
	while process.get_pid() != 0 and not process.is_running() and Time.get_ticks_msec() < deadline:
		await _sleep(0.02)


static func _sleep(seconds: float) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		OS.delay_msec(int(seconds * 1000.0))
		return
	await tree.create_timer(seconds, true, false, true).timeout


static func _connect_output(process: TryllNativeServerProcess) -> void:
	if _sink == null:
		_sink = _OutputSink.new()
	if not process.output_line.is_connected(_sink.on_line):
		process.output_line.connect(_sink.on_line)


static func _native_path(path: String) -> String:
	return path.replace("/", "\\")


# Lets a second try_launch wait for the one in flight.
class _LaunchJob:
	extends RefCounted

	signal finished(reply: TryllReply)


# Receives the server's output lines (a static function cannot be a signal target on every Godot version).
class _OutputSink:
	extends RefCounted

	func on_line(line: String, is_stderr: bool) -> void:
		TryllServerLauncher.log_server_line(line, is_stderr)
