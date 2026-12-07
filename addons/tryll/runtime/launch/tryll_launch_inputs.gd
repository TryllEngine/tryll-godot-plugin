# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllLaunchInputs
extends RefCounted
## The settings a server was (or would be) launched with, and the per-user file that remembers them per port.
##
## A server keeps the backend, folders, project name, catalog, mode and Lingotion setup it was started with.
## [TryllServerLauncher] reuses a running server only when what it wants now ([method wanted]) matches what that
## server was started with. For a server this process spawned it compares with its own record; for a server found
## on the known port it compares with the remembered inputs of that port.
## [br][br]
## The remembered inputs live in [code]<TryllUserStore.user_dir()>/launch-inputs.json[/code] (env
## [code]TRYLL_GODOT_USER_DIR[/code] replaces the folder), so the editor and a game it runs read each other's
## launches. The file is one JSON object keyed [code]"<canonical project dir>|<port>"[/code]; each value has the
## keys of [constant REMEMBERED_KEYS]. A port has at most one entry, that of the last spawn on it ([method remember]). The Lingotion licence key itself is never stored: [member lingotion] holds
## the folder and a short hash of the key ([method lingotion_launch_key]).

## Name of the file inside [method TryllUserStore.user_dir].
const FILE_NAME := "launch-inputs.json"
## Keys of one remembered entry.
const REMEMBERED_KEYS := ["llama_cpp_backend", "save_root", "storage_root", "project_name", "user_models_catalog", "server_mode", "lingotion"]
## The backend an entry without a backend is taken to mean (servers remembered before the backend was).
const IMPLICIT_BACKEND := "vulkan"

## [code]--llama-backend[/code] value ([code]vulkan[/code] or [code]auto[/code]).
var llama_cpp_backend: String = ""
## Absolute [code]--save-root[/code], or [code]""[/code] (flag omitted).
var save_root: String = ""
## Absolute [code]--storage-root[/code].
var storage_root: String = ""
## [code]--project-name[/code].
var project_name: String = ""
## Absolute project folder ([code]--project-dir[/code]); part of the file key, not compared.
var project_dir: String = ""
## Absolute custom models catalog that exists, or [code]""[/code].
var user_models_catalog: String = ""
## [code]--mode[/code] value.
var server_mode: String = ""
## Lingotion launch key ([method lingotion_launch_key]), or [code]""[/code] when Lingotion is off.
var lingotion: String = ""
## Storage-relative Lingotion folder for [code]--lingotion-dir[/code], or [code]""[/code]; not compared (it is
## part of [member lingotion]).
var lingotion_folder: String = ""
## True when a configured custom catalog file does not exist; it is then left out of [member user_models_catalog].
var catalog_missing: bool = false


## What this process wants for its next launch, read from [TryllSettings]: backend, save root, storage root,
## project name and folder, the custom catalog (only a file that exists; a missing one sets
## [member catalog_missing]), [param mode] and the Lingotion launch key built from [param licence_key].
static func wanted(mode: String, licence_key: String) -> TryllLaunchInputs:
	var inputs := TryllLaunchInputs.new()
	inputs.llama_cpp_backend = TryllSettings.llama_backend_cli_value()
	inputs.save_root = TryllSettings.resolve_save_root_for_launch()
	inputs.storage_root = TryllSettings.resolve_storage_root()
	inputs.project_name = TryllSettings.resolve_project_name()
	inputs.project_dir = TryllPathUtil.project_root()
	var catalog := TryllSettings.resolve_user_models_catalog_for_launch()
	if not catalog.is_empty() and not FileAccess.file_exists(catalog):
		inputs.catalog_missing = true
		catalog = ""
	inputs.user_models_catalog = catalog
	inputs.server_mode = mode
	inputs.lingotion_folder = TryllSettings.resolve_lingotion_folder_for_launch()
	inputs.lingotion = lingotion_launch_key(inputs.lingotion_folder, licence_key)
	return inputs


## What a running server must match for Lingotion: [code]""[/code] when [param folder] is empty; the folder when
## there is no [param licence_key]; else [code]<folder>|<hash>[/code], where the hash is the first 8 bytes of the
## SHA-256 of the key's UTF-8 bytes as upper-case hex. Changing the folder or the key restarts the server.
static func lingotion_launch_key(folder: String, licence_key: String) -> String:
	if folder.is_empty():
		return ""
	if licence_key.is_empty():
		return folder
	return folder + "|" + licence_key.sha256_text().substr(0, 16).to_upper()


## True when [param other] was launched with the same backend, save root, storage root, project name, catalog,
## mode and Lingotion key (the comparison of a server this process owns).
func same_as(other: TryllLaunchInputs) -> bool:
	if other == null:
		return false
	return to_remembered() == other.to_remembered()


## The remembered form: a Dictionary with the keys of [constant REMEMBERED_KEYS].
func to_remembered() -> Dictionary:
	return {
		"llama_cpp_backend": llama_cpp_backend,
		"save_root": save_root,
		"storage_root": storage_root,
		"project_name": project_name,
		"user_models_catalog": user_models_catalog,
		"server_mode": server_mode,
		"lingotion": lingotion,
	}


## True when [param remembered] (an entry of the file, [code]{}[/code] when there is none) matches these inputs:
## every key equal (a missing key reads as [code]""[/code]), except that an empty remembered backend matches
## [constant IMPLICIT_BACKEND].
func matches_remembered(remembered: Dictionary) -> bool:
	var backend := str(remembered.get("llama_cpp_backend", ""))
	var backend_matches := backend == llama_cpp_backend or (backend.is_empty() and llama_cpp_backend == IMPLICIT_BACKEND)
	if not backend_matches:
		return false
	var mine := to_remembered()
	for key: String in REMEMBERED_KEYS:
		if key == "llama_cpp_backend":
			continue
		if str(remembered.get(key, "")) != str(mine[key]):
			return false
	return true


## Absolute path of the remembered-inputs file.
static func file_path() -> String:
	return TryllUserStore.file_path(FILE_NAME)


## The file key of the project folder [param dir] and [param port]: [code]"<canonical project dir>|<port>"[/code]
## (symlinks and junctions resolved, forward slashes).
static func entry_key(dir: String, port: int) -> String:
	var canonical := TryllPathUtil.clean(TryllPathUtil.canonicalize(TryllPathUtil.clean(dir)))
	return "%s|%d" % [canonical, port]


## The inputs remembered for the project folder [param dir] and [param port], or [code]{}[/code] when there are
## none (or the file cannot be read).
static func remembered(dir: String, port: int) -> Dictionary:
	var all := read_all()
	var entry: Variant = all.get(entry_key(dir, port), {})
	return entry if entry is Dictionary else {}


## Remembers [param inputs] for [param port] under their [member project_dir] and saves the file (creating the
## user folder). Entries of other projects for the same port are removed, so an entry always describes the last
## spawn on that port: a server another project started on the port later (same shared server install) is then
## never taken for this project's. Entries for other ports are kept. Returns the result of the write.
static func remember(port: int, inputs: TryllLaunchInputs) -> Error:
	var all := read_all()
	var key := entry_key(inputs.project_dir, port)
	# The suffix includes the "|", so port 9100 does not match an entry for port 19100.
	var suffix := "|%d" % port
	for existing: Variant in all.keys():
		var name := str(existing)
		if name != key and name.ends_with(suffix):
			all.erase(existing)
	all[key] = inputs.to_remembered()
	return _write_all(all)


## Every remembered entry: the file's object, or [code]{}[/code] when the file is missing or not a JSON object (a
## warning then says it will be replaced by the next write).
static func read_all() -> Dictionary:
	var path := file_path()
	if not FileAccess.file_exists(path):
		return {}
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) == OK and json.data is Dictionary:
		return json.data
	TryllLog.warning("The launch inputs file '%s' is not a JSON object; it is replaced by the next server launch." % path)
	return {}


# Writes to a temporary file first and renames it over the old one, so a reader in the other process never
# sees half a file.
static func _write_all(all: Dictionary) -> Error:
	var dir := TryllUserStore.user_dir()
	if not DirAccess.dir_exists_absolute(dir):
		var made := DirAccess.make_dir_recursive_absolute(dir)
		if made != OK:
			TryllLog.warning("Cannot create the Tryll user folder '%s' (%s)." % [dir, error_string(made)])
			return made
	var path := file_path()
	var temp := "%s.%d.tmp" % [path, OS.get_process_id()]
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		var open_error := FileAccess.get_open_error()
		TryllLog.warning("Cannot write the launch inputs file '%s' (%s)." % [temp, error_string(open_error)])
		return open_error
	file.store_string(JSON.stringify(all, "\t") + "\n")
	file.close()
	var renamed := DirAccess.rename_absolute(temp, path)
	if renamed != OK:
		DirAccess.remove_absolute(temp)
		TryllLog.warning("Cannot save the launch inputs file '%s' (%s)." % [path, error_string(renamed)])
	return renamed
