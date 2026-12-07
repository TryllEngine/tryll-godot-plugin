# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Reader of the server's memory-schema catalog [code]<server dir>/data/schemas.json[/code] (Unity
## [code]TryllSchemaCatalog[/code], spec 04 7.9).
##
## The file is [code]{"version": int, "schemas": [{"name": str, "path": str}]}[/code].
## [method parse] gives a [Catalog] with the unique non-empty names sorted ordinally; empty or
## invalid JSON, or no [code]schemas[/code] array, gives an unavailable catalog with no names.
## [method load_bundled] reads the catalog of the server this project launches; any failure gives
## [method empty]. The schema picker uses it; the server stays authoritative.

const Env := preload("res://addons/tryll/editor/graph_logic/tryll_logic_env.gd")

## Catalog file under the server folder.
const CATALOG_RELATIVE := "data/schemas.json"


## A parsed schema catalog.
class Catalog:
	extends RefCounted

	## Unique non-empty schema names, sorted ordinally.
	var names: PackedStringArray = PackedStringArray()
	## True when the file parsed and had a [code]schemas[/code] array.
	var is_available: bool = false
	## File the catalog came from, or [code]""[/code].
	var source_path: String = ""

	func _init(p_names: PackedStringArray = PackedStringArray(), p_available: bool = false, p_source_path: String = "") -> void:
		names = p_names
		is_available = p_available
		source_path = p_source_path

	## True when [param schema_name] is empty (no schema) or a listed name (ordinal).
	func contains(schema_name: String) -> bool:
		return schema_name.is_empty() or names.has(schema_name)


## An unavailable catalog with no names and no source.
static func empty() -> Catalog:
	return Catalog.new()


## The catalog in [param json] (see the class description). [param source_path] is kept for display.
static func parse(json: String, source_path: String = "") -> Catalog:
	if json.is_empty():
		return Catalog.new(PackedStringArray(), false, source_path)
	var parser := JSON.new()
	if parser.parse(json) != OK or not parser.data is Dictionary:
		return Catalog.new(PackedStringArray(), false, source_path)
	var schemas: Variant = (parser.data as Dictionary).get("schemas")
	if not schemas is Array:
		return Catalog.new(PackedStringArray(), false, source_path)
	var seen := {}
	var names: Array = []
	for schema: Variant in schemas:
		if not schema is Dictionary:
			continue
		var value: Variant = schema.get("name")
		var schema_name := "" if value == null else str(value)
		if schema_name.is_empty() or seen.has(schema_name):
			continue
		seen[schema_name] = true
		names.append(schema_name)
	names.sort()
	return Catalog.new(PackedStringArray(names), true, source_path)


## The catalog of the server folder [param server_dir]: [method empty] for an empty folder, an
## unavailable catalog (with its source path) when the file is missing.
static func load_from_directory(server_dir: String) -> Catalog:
	if server_dir.is_empty():
		return empty()
	var path := server_dir.path_join(CATALOG_RELATIVE)
	if not FileAccess.file_exists(path):
		return Catalog.new(PackedStringArray(), false, path)
	return parse(FileAccess.get_file_as_string(path), path)


## The catalog of the server this project launches ([method load_from_directory] of the resolved
## server folder).
static func load_bundled() -> Catalog:
	return load_from_directory(Env.server_dir())
