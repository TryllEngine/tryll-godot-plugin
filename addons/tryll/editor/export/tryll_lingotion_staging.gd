# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Ships only the Lingotion voices registered as Production (Unity [code]TryllLingotionBuildStaging[/code],
## spec 04 19.4).
##
## Lingotion's library owns the folder layout, and voices of one language share files, so Tryll cannot pick
## a voice's files itself. The export copies the project's Lingotion folder into the staged storage and runs
## [code]tryll_server --lingotion-prune[/code] on the copy: it deletes every other voice and keeps the files
## the Production voices need. The pre-export check runs the same command with [code]--check[/code] on the
## project folder, which deletes nothing and fails when a Production voice is not installed. The runs block
## ([code]tryll_export_bake.gd[/code] [code]run_tool[/code]).

const ExportInputs := preload("res://addons/tryll/editor/export/tryll_export_inputs.gd")
const ExportReport := preload("res://addons/tryll/editor/export/tryll_export_report.gd")
const Bake := preload("res://addons/tryll/editor/export/tryll_export_bake.gd")
const Files := preload("res://addons/tryll/editor/export/tryll_export_files.gd")
const ModelRefs := preload("res://addons/tryll/editor/graph_logic/tryll_workflow_model_refs.gd")

## Exit code of the prune when a kept voice is not in the folder.
const PRUNE_EXIT_VOICE_MISSING := 2
## Progress caption of the check run.
const CHECK_CAPTION := "Checking Lingotion voices…"
## Progress caption of the stage run.
const STAGE_CAPTION := "Staging Lingotion voices…"


## Splits [param production] (model names) into the Lingotion voices and the other models. Returns
## [code]{voices: PackedStringArray (sorted), models: PackedStringArray (input order)}[/code]; voices are not
## staged from the models folder.
static func split_voices(production: PackedStringArray) -> Dictionary:
	var voices := PackedStringArray()
	var models := PackedStringArray()
	for model_name: String in production:
		if ModelRefs.is_lingotion_voice_name(model_name):
			voices.append(model_name)
		else:
			models.append(model_name)
	voices.sort()
	return {"voices": voices, "models": models}


## The storage-relative Lingotion folder of [param folder_setting], which the plain storage copy never
## copies; [code]""[/code] when the setting is empty or not a valid folder.
static func storage_folder_to_exclude(folder_setting: String) -> String:
	var normalized: Variant = TryllPathUtil.normalize_lingotion_folder(folder_setting)
	return "" if normalized == null else str(normalized)


## The project Lingotion folder that holds [param voices]. Returns
## [code]{ok: bool, folder: String, error: String}[/code]; the error texts are the Unity ones.
static func resolve_source_folder(enabled: bool, folder_setting: String, storage_root: String, voices: PackedStringArray) -> Dictionary:
	if not enabled:
		return {"ok": false, "folder": "", "error": ("[Tryll] These Lingotion voices are registered as Production, but Lingotion is " +
			"turned off in Project > Tools > Tryll > Settings:\n  - %s\nTurn Lingotion on, or set the voices to Experimental in the Model Manager.") % "\n  - ".join(voices)}
	var relative := storage_folder_to_exclude(folder_setting)
	if relative.is_empty():
		return {"ok": false, "folder": "", "error": "[Tryll] The Lingotion folder setting is not a folder inside the storage root. " +
			"Fix it in Project > Tools > Tryll > Settings > Lingotion."}
	var folder := storage_root.path_join(relative)
	if not DirAccess.dir_exists_absolute(folder):
		return {"ok": false, "folder": "", "error": ("[Tryll] The Lingotion folder '%s' does not exist, but these voices are " +
			"registered as Production:\n  - %s\nImport them again in the Model Manager, or set them to Not registered.") % [folder, "\n  - ".join(voices)]}
	return {"ok": true, "folder": folder, "error": ""}


## The keep file of a prune run: one voice name per line, with a trailing newline.
static func keep_file_text(voices: PackedStringArray) -> String:
	return "\n".join(voices) + "\n"


## Fails the export when Production [param voices] cannot be shipped: Lingotion is off, the folder is
## missing, or a voice is not installed (prune [code]--check[/code] on the project folder). Changes nothing.
## Returns the error, or [code]""[/code] (also when there are no voices). [param inputs] is a
## [code]tryll_export_inputs.gd[/code] instance.
static func check(inputs: ExportInputs, voices: PackedStringArray, report: ExportReport) -> String:
	if voices.is_empty():
		return ""
	var source := resolve_source_folder(inputs.lingotion_enabled, inputs.lingotion_folder_setting, inputs.storage_root, voices)
	if not source["ok"]:
		return source["error"]
	return run_prune(inputs.server_exe, source["folder"], voices, true, report)


## Copies the Lingotion folder into [param dest_storage] (the staged storage root) and prunes the copy down to
## [param voices]. Returns the error, or [code]""[/code]. Copies nothing when no voice is Production.
static func stage(inputs: ExportInputs, dest_storage: String, voices: PackedStringArray, report: ExportReport) -> String:
	if voices.is_empty():
		return ""
	var source := resolve_source_folder(inputs.lingotion_enabled, inputs.lingotion_folder_setting, inputs.storage_root, voices)
	if not source["ok"]:
		return source["error"]
	var dest := dest_storage.path_join(storage_folder_to_exclude(inputs.lingotion_folder_setting))
	var removed := Files.remove_tree(dest)
	if not removed.is_empty():
		return removed
	var copied := Files.copy_tree(source["folder"], dest)
	if not str(copied["error"]).is_empty():
		return copied["error"]
	var pruned := run_prune(inputs.server_exe, dest, voices, false, report)
	if not pruned.is_empty():
		return pruned
	var files := Files.list_files(dest).size()
	report.info("[Tryll] Staged %d Production Lingotion voice(s) (%d files) to '%s': %s." % [voices.size(), files, dest, ", ".join(voices)])
	return ""


## Runs [code]<exe> --lingotion-prune <folder> --lingotion-keep-file <keep file> [--check][/code] in the exe's
## folder with a temporary keep file ([method keep_file_text]) that is deleted afterwards. Returns the error, or
## [code]""[/code]: no exe, exit code 2 (a kept voice is missing) or any other non-zero exit code.
static func run_prune(exe: String, folder: String, voices: PackedStringArray, check_only: bool, report: ExportReport) -> String:
	if exe.is_empty() or not FileAccess.file_exists(exe):
		return "[Tryll] Cannot stage Lingotion voices: no server at '%s'." % exe
	var keep_file := _temp_dir().path_join("tryll-lingotion-keep-%s.txt" % Crypto.new().generate_random_bytes(16).hex_encode())
	var written := Files.write_text(keep_file, keep_file_text(voices))
	if not written.is_empty():
		return "[Tryll] %s Lingotion voices failed: %s" % ["Checking" if check_only else "Staging", written]
	var args := PackedStringArray(["--lingotion-prune", Files.native(folder), "--lingotion-keep-file", Files.native(keep_file)])
	if check_only:
		args.append("--check")
	report.progress(CHECK_CAPTION if check_only else STAGE_CAPTION)
	var result := Bake.run_tool(exe, args)
	DirAccess.remove_absolute(keep_file)
	var exit_code: int = result["exit_code"]
	var output: String = result["output"]
	if exit_code == PRUNE_EXIT_VOICE_MISSING:
		return ("[Tryll] A Lingotion voice registered as Production is not in the Lingotion folder " +
			"'%s'. Import it again in the Model Manager, or set it to Not registered.\n%s") % [folder, output]
	if exit_code != 0:
		return "[Tryll] %s Lingotion voices failed (exit code %d).\n%s" % ["Checking" if check_only else "Staging", exit_code, output]
	return ""


static func _temp_dir() -> String:
	var dir := OS.get_temp_dir().replace("\\", "/")
	return dir if not dir.is_empty() else OS.get_user_data_dir()
