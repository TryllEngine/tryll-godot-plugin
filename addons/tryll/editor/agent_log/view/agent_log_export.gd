# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## The Agent Log's Export action: the [code]tryll.agent_log[/code] document (spec 06 1.6) and its save dialog.
##
## A port of Unity [code]TryllAgentLogExport.FromStore[/code] and the window's [code]OnExportClicked[/code].
## [method build_snapshot] takes the store's part ([code]export_snapshot[/code] of
## [code]agent_log/core/agent_log_store.gd[/code]) and adds the exporter keys ([code]host[/code] is
## [code]"godot"[/code]) and the server keys of the editor client, or, when the editor client knows no server, those of
## the last running game's [code]tryll:hello[/code]. [code]TryllAgentLog.write_document[/code] writes the JSON. The
## file name is [code]TryllAgentLog_<project>_<yyyyMMdd-HHmmss>.json[/code]; the file is UTF-8 without a BOM.
## [br][br]
## Static functions only; the save dialog goes through the [code]prompts[/code] service, so it is awaitable and
## follows the headless rules (no dialog: cancelled).

const VersionLookup := preload("res://addons/tryll/editor/install/tryll_version_lookup.gd")

## Title of the save dialog.
const SAVE_TITLE := "Export Agent Log"
## Extension of the export file.
const EXTENSION := "json"
## The four server keys of the snapshot, in document order.
const SERVER_KEYS: PackedStringArray = ["server_version", "server_run_id", "server_build_config", "server_mode"]


## The product name of the project ([code]application/config/name[/code]); [code]""[/code] when unset.
static func project_name() -> String:
	return str(ProjectSettings.get_setting("application/config/name", ""))


## The default file name for [param project] at [param local_time] (a
## [method Time.get_datetime_dict_from_system] dictionary; empty = now).
static func default_file_name(project: String, local_time: Dictionary = {}) -> String:
	var when := local_time if not local_time.is_empty() else Time.get_datetime_dict_from_system()
	return TryllAgentLog.file_name(project, when)


## The engine version string, for example [code]4.7.2.stable.official[/code].
static func host_version() -> String:
	return str(Engine.get_version_info().get("string", ""))


## The operating system name and version, for example [code]Windows 10.0.26100[/code].
static func os_description() -> String:
	return ("%s %s" % [OS.get_name(), OS.get_version()]).strip_edges()


## The installed client version, as the Welcome window shows it ([code]tryll_version_lookup.gd[/code]
## [code]client()[/code]: the stamped [code]TryllVersion.VERSION[/code], or the repo [code]VERSION[/code] in a
## development checkout). Unity [code]TryllVersionLookup.Client()[/code].
static func plugin_version() -> String:
	return VersionLookup.client()


## The [code]TryllAgentLog.write_document[/code] snapshot of [param store] with the single-agent filter
## [param selected_agent_id] (0 = all agents). [param client] (a [code]TryllClientNode[/code], may be null)
## supplies the server keys; [param fallback_server] (a [code]tryll:hello[/code] dictionary) is used for every key
## the client leaves empty.
static func build_snapshot(store: Object, selected_agent_id: int, client: Object, fallback_server: Dictionary = {}) -> Dictionary:
	var snapshot: Dictionary = store.call(&"export_snapshot", selected_agent_id)
	snapshot["host"] = "godot"
	snapshot["host_version"] = host_version()
	snapshot["plugin_version"] = plugin_version()
	snapshot["project_name"] = project_name()
	snapshot["os"] = os_description()
	var from_client := {}
	if client != null and is_instance_valid(client):
		from_client = {
			"server_version": str(client.get(&"server_version")) if client.get(&"server_version") != null else "",
			"server_run_id": str(client.get(&"server_run_id")) if client.get(&"server_run_id") != null else "",
			"server_build_config": str(client.get(&"server_build_config")) if client.get(&"server_build_config") != null else "",
			"server_mode": str(client.get(&"server_mode")) if client.get(&"server_mode") != null else "",
		}
	for key: String in SERVER_KEYS:
		var value := str(from_client.get(key, ""))
		if value.is_empty():
			value = str(fallback_server.get(key, ""))
		snapshot[key] = value
	return snapshot


## The export document of [param store] as JSON text (see [method build_snapshot]).
static func document(store: Object, selected_agent_id: int, client: Object, fallback_server: Dictionary = {}) -> String:
	return TryllAgentLog.write_document(build_snapshot(store, selected_agent_id, client, fallback_server))


## Writes [param text] to [param path] as UTF-8 without a BOM. Returns the error ([constant OK] on success).
static func write_file(path: String, text: String) -> Error:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(text)
	var error := file.get_error()
	file.close()
	return error


## The Export button: asks for a file with [param prompts] and writes the document there. Awaitable; returns the
## path written, or [code]""[/code] when the journal is empty, the dialog was cancelled or the write failed (logged).
static func export_interactive(prompts: Object, store: Object, selected_agent_id: int, client: Object, fallback_server: Dictionary = {}) -> String:
	if store == null or int(store.call(&"journal_size")) == 0 or prompts == null:
		return ""
	var path := str(await prompts.call(&"save_file", SAVE_TITLE, "", default_file_name(project_name()), EXTENSION))
	if path.is_empty():
		return ""
	var error := write_file(path, document(store, selected_agent_id, client, fallback_server))
	if error != OK:
		TryllLog.error("Agent Log: could not write the export to '%s' (%s)." % [path, error_string(error)])
		return ""
	return path
