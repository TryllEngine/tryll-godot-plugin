# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Plans and copies the Production models of an export (Unity [code]PlanManifestModels[/code] and
## [code]ExecuteModelStagingPlan[/code], spec 04 19.3 step 4).
##
## [method plan_manifest_models] resolves where every Production model and every shared asset it depends on
## comes from, checking that each source file exists, and copies nothing. The pre-export check and the staging
## build the same plan, so a missing model fails the export before a single file is copied. Sources, in order:
## [br]1. [code]<storage>/models/downloads.json[/code]: an entry of a pending model whose folder holds every
## listed file is copied as a whole tree and keeps its registry entry.
## [br]2. The merged model catalog ([method catalog_layers]): the first variant whose [code]local_path[/code] (absolute,
## or relative to the storage root) is a folder holding every listed file. Each file is copied, plus a baked
## [code]bpe.vocab[/code] / [code]bpe.vocab.json[/code] beside it; the folder is the Hugging Face repo with
## [code]/[/code] replaced by [code]--[/code], else the model name made safe for a file name.
## [br]3. Shared assets: the [code]dependencies[/code] values of each Production model in every catalog file,
## found in the registry's [code]assets[/code] list with every file present.
## [br]Anything left over is reported by [method failure_message]. [method execute] copies a complete plan and
## writes a [code]downloads.json[/code] that lists only what was staged.

const ExportReport := preload("res://addons/tryll/editor/export/tryll_export_report.gd")
const Files := preload("res://addons/tryll/editor/export/tryll_export_files.gd")

## Models folder under a storage root.
const MODELS_DIR_NAME := "models"
## Download registry file in a models folder.
const REGISTRY_FILE_NAME := "downloads.json"
## Base catalog under the server folder.
const BASE_CATALOG_RELATIVE := "data/models.json"
## Drop-in catalogs under the server folder.
const SERVER_DROP_IN_RELATIVE := "data/models.d"
## Drop-in catalogs under the project folder.
const PROJECT_DROP_IN_RELATIVE := "Tryll/models.d"
## Files the bake writes beside a speech model's files; they are not in the catalog's file list.
const BAKED_FILE_NAMES: Array[String] = ["bpe.vocab", "bpe.vocab.json"]
## Characters Windows does not allow in a file name (control characters are checked separately).
const INVALID_FILE_NAME_CHARS := "\"<>|:*?\\/"


## What the staging of the Production models would copy, resolved without touching the export folder.
class Plan:
	extends RefCounted

	## Copies into the models folder: [code]{source: String (absolute), dest_rel: String, is_tree: bool}[/code].
	var copies: Array[Dictionary] = []
	## Registry entries of the staged models: [code]{name, engine, folder, files, total_bytes}[/code].
	var staged: Array[Dictionary] = []
	## Registry entries of the staged shared assets: [code]{id, folder, files, total_bytes}[/code].
	var staged_assets: Array[Dictionary] = []
	## Production models with no complete source.
	var missing_models: PackedStringArray = PackedStringArray()
	## Shared asset ids with no complete source.
	var missing_assets: PackedStringArray = PackedStringArray()
	## Set when a file the plan needs cannot be read (the base catalog or the registry); the plan is then empty.
	var error: String = ""

	## True when a model or an asset has no complete source.
	func has_missing() -> bool:
		return not missing_models.is_empty() or not missing_assets.is_empty()


## The catalog layer files, in merge order (an earlier layer wins on a duplicate model name):
## [code]<server>/data/models.json[/code], [param user_catalog] when not empty,
## [code]<server>/data/models.d/*.json[/code] and [code]<project>/Tryll/models.d/*.json[/code], each folder
## sorted by name ignoring case. Files that do not exist are listed too; readers skip them.
static func catalog_layers(server_source: String, user_catalog: String, project_root: String) -> PackedStringArray:
	var paths := PackedStringArray()
	if not server_source.is_empty():
		paths.append(server_source.path_join(BASE_CATALOG_RELATIVE))
	if not user_catalog.is_empty():
		paths.append(user_catalog)
	if not server_source.is_empty():
		_append_sorted_json(paths, server_source.path_join(SERVER_DROP_IN_RELATIVE))
	if not project_root.is_empty():
		_append_sorted_json(paths, project_root.path_join(PROJECT_DROP_IN_RELATIVE))
	return paths


## The models of the merged catalog of [param layers] ([method catalog_layers]; the first is the base).
## Returns [code]{ok: bool, models: Array[Dictionary], error: String}[/code]. A missing layer is skipped. A base
## that cannot be parsed fails; another bad layer, or a later definition of a model, is skipped with a
## [code][user catalog][/code] warning on [param report] (may be null).
static func read_merged_catalog(layers: PackedStringArray, report: ExportReport) -> Dictionary:
	var by_name := {}
	var models: Array[Dictionary] = []
	for i in layers.size():
		var path := layers[i]
		if not FileAccess.file_exists(path):
			continue
		var parsed := _parse_json_object(path)
		if not parsed["ok"]:
			if i == 0:
				return {"ok": false, "models": [] as Array[Dictionary], "error": "[Tryll] The model catalog '%s' could not be read: %s" % [path, parsed["error"]]}
			_warn(report, "[Tryll] [user catalog] '%s' could not be parsed and was skipped: %s" % [path, parsed["error"]])
			continue
		var list: Variant = (parsed["value"] as Dictionary).get("models")
		if not list is Array:
			continue
		for model: Variant in list:
			if not model is Dictionary:
				continue
			var model_name := _text(model.get("name"))
			if model_name.is_empty():
				continue
			if by_name.has(model_name):
				if i > 0:
					_warn(report, "[Tryll] [user catalog] '%s' defines model '%s', which an earlier catalog already defines. The earlier/base entry wins." % [path, model_name])
				continue
			by_name[model_name] = true
			models.append(model)
	return {"ok": true, "models": models, "error": ""}


## Plans the copy of the [param production] models (Lingotion voices already removed) from
## [param src_models_dir] (the storage root's [code]models/[/code] folder) and the catalogs of
## [param layers]. Copies nothing.
static func plan_manifest_models(layers: PackedStringArray, src_models_dir: String, production: PackedStringArray, report: ExportReport) -> Plan:
	var plan := Plan.new()
	if production.is_empty():
		return plan
	var pending := PackedStringArray()
	for model_name: String in production:
		if not pending.has(model_name):
			pending.append(model_name)
	var registry_path := src_models_dir.path_join(REGISTRY_FILE_NAME)
	var registry := read_registry(registry_path)
	if not registry["ok"]:
		plan.error = registry["error"]
		return plan

	for entry: Dictionary in registry["downloads"]:
		var entry_name: String = entry["name"]
		var folder: String = entry["folder"]
		if not pending.has(entry_name) or folder.is_empty():
			continue
		var src_folder := src_models_dir.path_join(folder)
		if not DirAccess.dir_exists_absolute(src_folder):
			continue
		# The registry can outlive its files (deleted by hand, a re-download cut off mid-way): only a folder
		# holding every listed file is downloaded.
		if not has_every_file(src_folder, entry["files"]):
			continue
		plan.copies.append({"source": src_folder, "dest_rel": folder, "is_tree": true})
		plan.staged.append(entry)
		pending.remove_at(pending.find(entry_name))

	if not pending.is_empty():
		var catalog := read_merged_catalog(layers, report)
		if not catalog["ok"]:
			plan.error = catalog["error"]
			return plan
		var storage_root := src_models_dir.get_base_dir()
		for model: Dictionary in catalog["models"]:
			var model_name := _text(model.get("name"))
			if not pending.has(model_name):
				continue
			for variant: Variant in _array(model.get("variants")):
				if variant is Dictionary and _plan_variant(plan, model_name, variant, storage_root):
					pending.remove_at(pending.find(model_name))
					break

	plan.missing_models.append_array(pending)
	_plan_reachable_assets(plan, layers, registry, src_models_dir, production)
	return plan


## The export-stopping text of a plan with missing models or assets (the two Unity paragraphs, a blank line
## between them), or [code]""[/code] when the plan is complete. A plan [code]error[/code] is returned as it is.
static func failure_message(plan: Plan) -> String:
	if not plan.error.is_empty():
		return plan.error
	var parts := PackedStringArray()
	if not plan.missing_models.is_empty():
		parts.append(("[Tryll] These models are marked Production in the Tryll Model Manifest but are not " +
			"downloaded/available under the project storage models folder, so they cannot be staged:\n  - %s" +
			"\nDownload them in the Tryll Model Manager (or fix their local_path), " +
			"or unmark them as Production, then build again.") % "\n  - ".join(plan.missing_models))
	if not plan.missing_assets.is_empty():
		parts.append(("[Tryll] Production models require shared assets that are not downloaded: %s" +
			"\nDownload them in the Tryll Model Manager, then build again.") % ", ".join(plan.missing_assets))
	return "\n\n".join(parts)


## Copies a complete [param plan] into [param dest_models_dir] (tree copies skip temporary files) and writes
## its [code]downloads.json[/code]. Returns [code]{error: String, count: int}[/code], count = staged models;
## a plan without staged models copies nothing and writes no registry.
static func execute(plan: Plan, dest_models_dir: String) -> Dictionary:
	if plan.staged.is_empty():
		return {"error": "", "count": 0}
	for copy: Dictionary in plan.copies:
		var target := dest_models_dir.path_join(str(copy["dest_rel"]))
		var error := ""
		if bool(copy["is_tree"]):
			error = Files.copy_tree(str(copy["source"]), target)["error"]
		else:
			error = Files.copy_file(str(copy["source"]), target)
		if not error.is_empty():
			return {"error": error, "count": 0}
	var written := Files.write_text(dest_models_dir.path_join(REGISTRY_FILE_NAME), registry_json(plan.staged, plan.staged_assets))
	return {"error": written, "count": plan.staged.size() if written.is_empty() else 0}


## The text of a [code]downloads.json[/code] holding [param downloads] and [param assets], pretty-printed with
## the fields in registry order.
static func registry_json(downloads: Array[Dictionary], assets: Array[Dictionary]) -> String:
	var download_list: Array = []
	for entry: Dictionary in downloads:
		download_list.append({
			"name": entry["name"], "engine": entry["engine"], "folder": entry["folder"],
			"files": entry["files"], "total_bytes": int(entry["total_bytes"]),
		})
	var asset_list: Array = []
	for entry: Dictionary in assets:
		asset_list.append({
			"id": entry["id"], "folder": entry["folder"], "files": entry["files"],
			"total_bytes": int(entry["total_bytes"]),
		})
	return JSON.stringify({"downloads": download_list, "assets": asset_list}, "    ", false)


## Reads a download registry. A missing file is an empty registry. Returns
## [code]{ok: bool, downloads: Array[Dictionary], assets: Array[Dictionary], error: String}[/code] with every
## entry normalised to the registry fields (missing strings [code]""[/code], missing lists empty).
static func read_registry(path: String) -> Dictionary:
	var downloads: Array[Dictionary] = []
	var assets: Array[Dictionary] = []
	if not FileAccess.file_exists(path):
		return {"ok": true, "downloads": downloads, "assets": assets, "error": ""}
	var parsed := _parse_json_object(path)
	if not parsed["ok"]:
		return {"ok": false, "downloads": downloads, "assets": assets,
			"error": "[Tryll] The model download registry '%s' could not be read: %s" % [path, parsed["error"]]}
	var root: Dictionary = parsed["value"]
	for item: Variant in _array(root.get("downloads")):
		if item is Dictionary:
			downloads.append({
				"name": _text(item.get("name")), "engine": _text(item.get("engine")), "folder": _text(item.get("folder")),
				"files": _strings(item.get("files")), "total_bytes": _int(item.get("total_bytes")),
			})
	for item: Variant in _array(root.get("assets")):
		if item is Dictionary:
			assets.append({
				"id": _text(item.get("id")), "folder": _text(item.get("folder")),
				"files": _strings(item.get("files")), "total_bytes": _int(item.get("total_bytes")),
			})
	return {"ok": true, "downloads": downloads, "assets": assets, "error": ""}


## True when [param files] is not empty and each one exists under [param folder].
static func has_every_file(folder: String, files: Array) -> bool:
	if files.is_empty():
		return false
	for file: Variant in files:
		var rel := _text(file)
		if rel.is_empty() or not FileAccess.file_exists(folder.path_join(rel)):
			return false
	return true


## The asset ids that the [param production] models need according to the catalog text [param json]: for each
## model, the first [code]"name": "<model>"[/code] match, the JSON object around it, and the values of its
## [code]"dependencies": { ... }[/code] object. In first-seen order, without duplicates.
static func collect_reachable_asset_ids(json: String, production: PackedStringArray) -> PackedStringArray:
	var needed := PackedStringArray()
	var dependencies := _regex("\"dependencies\"\\s*:\\s*\\{([^}]*)\\}")
	var pair := _regex("\"([^\"]+)\"\\s*:\\s*\"([^\"]+)\"")
	for model_name: String in production:
		var name_match := _regex("\"name\"\\s*:\\s*\"" + regex_escape(model_name) + "\"").search(json)
		if name_match == null:
			continue
		var model_object := extract_json_object_containing(json, name_match.get_start())
		if model_object.is_empty():
			continue
		var dependency_match := dependencies.search(model_object)
		if dependency_match == null:
			continue
		for id_match: RegExMatch in pair.search_all(dependency_match.get_string(1)):
			var asset_id := id_match.get_string(2)
			if not asset_id.is_empty() and not needed.has(asset_id):
				needed.append(asset_id)
	return needed


## The JSON object (braces included) that encloses [param index_inside] in [param json], found by counting
## braces outwards; [code]""[/code] when the braces do not close.
static func extract_json_object_containing(json: String, index_inside: int) -> String:
	var start := 0
	var depth := 0
	var i := mini(index_inside, json.length() - 1)
	while i >= 0:
		var c := json[i]
		if c == "}":
			depth += 1
		elif c == "{":
			if depth == 0:
				start = i
				break
			depth -= 1
		i -= 1
	depth = 0
	for j in range(start, json.length()):
		var c := json[j]
		if c == "{":
			depth += 1
		elif c == "}":
			depth -= 1
			if depth == 0:
				return json.substr(start, j - start + 1)
	return ""


## [param text] with every regex metacharacter escaped, so it matches itself literally.
static func regex_escape(text: String) -> String:
	var result := ""
	for i in text.length():
		var c := text[i]
		if "\\^$.|?*+()[]{}/-#".contains(c):
			result += "\\" + c
		elif c == " ":
			result += "\\x20"
		elif c == "\t":
			result += "\\t"
		elif c == "\n":
			result += "\\n"
		elif c == "\r":
			result += "\\r"
		else:
			result += c
	return result


## Absolute form of a catalog [code]local_path[/code]: an absolute value is cleaned, a relative one is joined
## to [param storage_root] (as the server does). [code]""[/code] when it cannot be resolved.
static func resolve_catalog_local_path(local_path: String, storage_root: String) -> String:
	if local_path.is_empty():
		return ""
	if Files.is_rooted(local_path):
		return TryllPathUtil.clean(local_path)
	if storage_root.is_empty():
		return ""
	return TryllPathUtil.clean(storage_root.path_join(local_path.replace("\\", "/")))


## The storage-relative folders of every catalog variant [code]local_path[/code] that is an existing folder
## inside [param storage_root] (Production or not). The plain storage copy leaves them out; Production ones are
## staged into [code]models/[/code] by the plan instead.
static func local_path_folders_to_exclude(catalog_models: Array, storage_root: String) -> PackedStringArray:
	var excluded := PackedStringArray()
	if storage_root.is_empty() or not DirAccess.dir_exists_absolute(storage_root):
		return excluded
	var prefix := TryllPathUtil.clean(storage_root).trim_suffix("/").to_lower() + "/"
	for model: Variant in catalog_models:
		if not model is Dictionary:
			continue
		for variant: Variant in _array(model.get("variants")):
			if not variant is Dictionary:
				continue
			var full := resolve_catalog_local_path(_text(variant.get("local_path")), storage_root)
			if full.is_empty() or not DirAccess.dir_exists_absolute(full):
				continue
			if not full.to_lower().begins_with(prefix):
				continue
			var rel := full.substr(prefix.length()).trim_suffix("/")
			if not rel.is_empty() and not _has_ignoring_case(excluded, rel):
				excluded.append(rel)
	return excluded


## The staged folder name of a model without a Hugging Face repo: [param model_name] with each character
## Windows forbids in file names replaced by [code]-[/code].
static func sanitize_folder(model_name: String) -> String:
	var result := ""
	for i in model_name.length():
		var c := model_name[i]
		result += "-" if INVALID_FILE_NAME_CHARS.contains(c) or c.unicode_at(0) < 32 else c
	return result


## The staged folder name of a Hugging Face repo: [code]/[/code] replaced by [code]--[/code].
static func repo_to_folder(repo: String) -> String:
	return repo.replace("/", "--")


# Plans one catalog variant of a pending model. Returns true when it is complete and was planned.
static func _plan_variant(plan: Plan, model_name: String, variant: Dictionary, storage_root: String) -> bool:
	var resolved := resolve_catalog_local_path(_text(variant.get("local_path")), storage_root)
	if resolved.is_empty() or not DirAccess.dir_exists_absolute(resolved):
		return false
	var files := _strings(variant.get("files"))
	if files.is_empty():
		return false
	for file: String in files:
		if not FileAccess.file_exists(resolved.path_join(file)):
			return false
	var repo := _text(variant.get("huggingface_repo"))
	var folder := repo_to_folder(repo) if not repo.is_empty() else sanitize_folder(model_name)
	var total := 0
	var baked_seen := PackedStringArray()
	for file: String in files:
		var source := resolved.path_join(file)
		plan.copies.append({"source": source, "dest_rel": folder.path_join(file), "is_tree": false})
		total += FileAccess.get_size(source)
		# The bake writes bpe.vocab beside a speech model's tokens.txt; it is not in `files`, and Client Prod
		# cannot derive it.
		var file_dir := file.get_base_dir()
		for baked: String in BAKED_FILE_NAMES:
			var rel := file_dir.path_join(baked) if not file_dir.is_empty() else baked
			if _has_ignoring_case(baked_seen, rel):
				continue
			baked_seen.append(rel)
			if FileAccess.file_exists(resolved.path_join(rel)):
				plan.copies.append({"source": resolved.path_join(rel), "dest_rel": folder.path_join(rel), "is_tree": false})
	plan.staged.append({
		"name": model_name, "engine": _text(variant.get("engine")), "folder": folder,
		"files": files, "total_bytes": total,
	})
	return true


static func _plan_reachable_assets(plan: Plan, layers: PackedStringArray, registry: Dictionary, src_models_dir: String, production: PackedStringArray) -> void:
	var needed := PackedStringArray()
	for path: String in layers:
		if not FileAccess.file_exists(path):
			continue
		var read := Files.read_text(path)
		if not read["ok"]:
			continue
		for asset_id: String in collect_reachable_asset_ids(read["text"], production):
			if not needed.has(asset_id):
				needed.append(asset_id)
	if needed.is_empty():
		return
	for entry: Dictionary in registry["assets"]:
		var asset_id: String = entry["id"]
		var folder: String = entry["folder"]
		if asset_id.is_empty() or not needed.has(asset_id) or folder.is_empty():
			continue
		var src_folder := src_models_dir.path_join(folder)
		if not DirAccess.dir_exists_absolute(src_folder) or not has_every_file(src_folder, entry["files"]):
			continue
		plan.copies.append({"source": src_folder, "dest_rel": folder, "is_tree": true})
		plan.staged_assets.append(entry)
		needed.remove_at(needed.find(asset_id))
	plan.missing_assets.append_array(needed)


static func _append_sorted_json(paths: PackedStringArray, dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	var names: Array = []
	for file_name: String in DirAccess.get_files_at(dir):
		if file_name.get_extension().to_lower() == "json":
			names.append(file_name)
	names.sort_custom(func(a: String, b: String) -> bool:
		var la := a.to_lower()
		var lb := b.to_lower()
		return la < lb if la != lb else a < b)
	for file_name: String in names:
		paths.append(dir.path_join(file_name))


static func _parse_json_object(path: String) -> Dictionary:
	var read := Files.read_text(path)
	if not read["ok"]:
		return {"ok": false, "error": read["error"]}
	var json := JSON.new()
	if json.parse(read["text"]) != OK:
		return {"ok": false, "error": "%s at line %d" % [json.get_error_message(), json.get_error_line()]}
	if not json.data is Dictionary:
		return {"ok": false, "error": "the file does not hold a JSON object"}
	return {"ok": true, "value": json.data}


static func _regex(pattern: String) -> RegEx:
	var regex := RegEx.new()
	regex.compile(pattern)
	return regex


static func _warn(report: ExportReport, text: String) -> void:
	if report != null:
		report.warning(text)


static func _has_ignoring_case(list: PackedStringArray, value: String) -> bool:
	var lower := value.to_lower()
	for item: String in list:
		if item.to_lower() == lower:
			return true
	return false


static func _array(value: Variant) -> Array:
	return value if value is Array else []


static func _strings(value: Variant) -> Array[String]:
	var result: Array[String] = []
	for item: Variant in _array(value):
		result.append(_text(item))
	return result


static func _text(value: Variant) -> String:
	return "" if value == null else str(value)


static func _int(value: Variant) -> int:
	return int(value) if value is int or value is float else 0
