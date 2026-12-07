# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Downloads, verifies and installs the Tryll server of a released addon into the per-user server cache.
##
## Port of Unity's [code]TryllServerInstaller[/code] (spec 04 24.2, spec 05 5.2). No UI: the Welcome window drives
## it through the editor service [code]installer[/code] (published by [code]install/feature.gd[/code]) and polls
## [method progress]. Every install path ends in [method install_zip], which refuses a zip whose SHA-256 is not in
## the addon's pin ([code]tryll_server_pin.gd[/code]).
## [br][br]
## [b]Flow.[/b] [method download] fetches [code]<base URL><variant file>[/code] into a temp file
## [code]tryll-server-<guid>.zip[/code] with an [HTTPRequest] (streamed to disk on its own thread; progress from the
## content length or the pinned size), then calls [method install_zip] and always deletes the temp file.
## [method install_zip] hashes the zip (SHA-256, 1 MiB chunks) and unpacks it on a [Thread], so the editor stays
## responsive: every entry must stay inside the staging folder [code]<dest>.partial-<8 hex>[/code] (a zip-slip
## entry fails the whole install before anything is written), the staging folder must hold
## [code]tryll_server.exe[/code], and it then replaces [code]<cache>/<version>/<variant>[/code]: an existing
## install moves to [code]<dest>.old-<8 hex>[/code] (this fails while a running server locks its exe) and is
## deleted. A leftover staging folder is always removed. The cache root is [code]TryllServerCache.root()[/code],
## so tests point it into [code]TRYLL_GODOT_USER_DIR[/code].
## [br][br]
## [b]Private releases.[/b] With env [code]TRYLL_SERVER_DOWNLOAD_TOKEN[/code] set and a GitHub release asset URL,
## the asset is looked up through the GitHub API with the token, and its one redirect is followed by hand
## ([code]max_redirects = 0[/code]) so the token never reaches the storage host.
## [br][br]
## [b]Results.[/b] Every call returns a [Result]: [code]ok[/code], [code]no_pin[/code], [code]busy[/code],
## [code]cancelled[/code], [code]network[/code], [code]hash_mismatch[/code] or [code]extract_failed[/code], with the
## Unity messages. Only one download runs at a time in this editor ([method is_busy]).
## [br][br]
## [b]Network.[/b] Every network entry point first checks [code]TryllSettings.network_allowed()[/code]: with env
## [code]TRYLL_GODOT_NO_NETWORK=1[/code] a download returns [code]network[/code] with [constant OFFLINE_MESSAGE] and
## no [HTTPRequest] is created. [method http] is the one transport of the install scripts (the update check and
## the install telemetry use it too); the seam [member debug_transport] replaces it in tests and wins over the
## network switch. [member debug_http_requests_created] counts the [HTTPRequest] nodes it made.
## [br][br]
## [b]Lifetime.[/b] As a service it is set up with [method setup] (requests run under [code]ctx.plugin[/code]) and
## [method teardown] cancels a running download or install, as closing the Welcome window or disabling the plugin
## must. Outside the editor (the install smoke) set [member host] instead. No editor classes.

const ServerPin := preload("res://addons/tryll/editor/install/tryll_server_pin.gd")

## Install state of the server for this addon ([method state]).
enum InstallState {
	## The addon carries its own server in [code].Server/[/code] (plugin development, partner archive).
	BUNDLED,
	## The per-user cache holds the server for this addon's version.
	INSTALLED,
	## A released addon whose server is not installed yet.
	NOT_INSTALLED,
	## No bundled server and no pin: nothing to download.
	NO_PIN,
}

## Env with a GitHub token for private release assets (the test repos).
const TOKEN_ENV := "TRYLL_SERVER_DOWNLOAD_TOKEN"
## Result code: installed.
const CODE_OK := "ok"
## Result code: the pin is missing or does not name the build.
const CODE_NO_PIN := "no_pin"
## Result code: another download is running.
const CODE_BUSY := "busy"
## Result code: cancelled.
const CODE_CANCELLED := "cancelled"
## Result code: the download failed.
const CODE_NETWORK := "network"
## Result code: the zip is not the pinned build.
const CODE_HASH_MISMATCH := "hash_mismatch"
## Result code: reading, unpacking or moving files failed.
const CODE_EXTRACT_FAILED := "extract_failed"

## [method download] without a pin.
const NO_PIN_MESSAGE := "This package does not name a server build."
## [method download] with a variant the pin does not name; [code]%s[/code] is the variant.
const NO_VARIANT_MESSAGE := "This package does not name a '%s' server build."
## [method download] with no base URL.
const NO_BASE_URL_MESSAGE := "This package has no download location. Use \"Install from zip\"."
## [method download] while another download runs.
const BUSY_MESSAGE := "A server download is already running."
## [method download] cancelled while downloading.
const DOWNLOAD_CANCELLED_MESSAGE := "Download cancelled."
## [method download] with env [code]TRYLL_GODOT_NO_NETWORK=1[/code].
const OFFLINE_MESSAGE := "Downloads are turned off (TRYLL_GODOT_NO_NETWORK=1). Use \"Install from zip\"."
## [method install_zip] without a pin.
const NO_PIN_ZIP_MESSAGE := "This package does not name a server build, so it cannot check the zip."
## [method install_zip] with a missing file; [code]%s[/code] is the path.
const FILE_NOT_FOUND_MESSAGE := "File not found: %s"
## [method install_zip] with a zip that is not the pinned build.
const HASH_MISMATCH_MESSAGE := "The server zip does not match this package. It was not installed."
## Zip-slip refusal; [code]%s[/code] is the entry name.
const ENTRY_ESCAPES_MESSAGE := "zip entry escapes the install folder: %s"
## [method install_zip] with a zip that has no server executable at its root.
const NO_EXE_MESSAGE := "The zip has no tryll_server.exe."
## [method install_zip] cancelled.
const INSTALL_CANCELLED_MESSAGE := "Install cancelled."

## Read and hash chunk size (1 MiB), also the download chunk size.
const CHUNK_BYTES := 1048576
## Root of the GitHub REST API.
const GITHUB_API := "https://api.github.com"
## Timeout of each GitHub API request of the token path, in seconds.
const GITHUB_API_TIMEOUT_SEC := 30.0
## Redirects a plain download follows (a public GitHub release asset redirects once to its storage host).
const DOWNLOAD_MAX_REDIRECTS := 8
## Body limit of the asset hop of the token path: it must answer with a redirect, never with the zip itself.
const REDIRECT_HOP_BODY_LIMIT := 1048576
## Prefix of the temp download file.
const TEMP_PREFIX := "tryll-server-"

## One install outcome (Unity [code]TryllServerInstaller.Result[/code]).
class Result:
	extends RefCounted
	## True when the server was installed.
	var ok: bool = false
	## [code]ok[/code], [code]hash_mismatch[/code], [code]network[/code], [code]cancelled[/code],
	## [code]extract_failed[/code], [code]no_pin[/code] or [code]busy[/code].
	var code: String = "ok"
	## The reason, for the person; empty on success.
	var message: String = ""
	## The installed variant ([code]full[/code] / [code]lite[/code]); for a refused zip the variant that was asked
	## for, or empty.
	var variant: String = ""
	## Size of the zip in bytes, when it was read.
	var bytes: int = 0
	## Wall time of a [method download] in seconds (0 for [method install_zip]).
	var seconds: float = 0.0

	## A failed result with [param fail_code] and [param fail_message].
	static func fail(fail_code: String, fail_message: String) -> Result:
		var result := Result.new()
		result.ok = false
		result.code = fail_code
		result.message = fail_message
		return result

	## The result as [code]{ok, code, message, variant, bytes, seconds}[/code].
	func to_dictionary() -> Dictionary:
		return {"ok": ok, "code": code, "message": message, "variant": variant, "bytes": bytes, "seconds": seconds}

	func _to_string() -> String:
		return "Result(%s %s%s)" % [code, variant, (": " + message) if not message.is_empty() else ""]


## A cancel flag shared with worker threads.
class CancelToken:
	extends RefCounted
	var _mutex := Mutex.new()
	var _requested: bool = false

	## Asks the work that holds this token to stop.
	func request() -> void:
		_mutex.lock()
		_requested = true
		_mutex.unlock()

	## True once [method request] was called.
	func is_requested() -> bool:
		_mutex.lock()
		var requested := _requested
		_mutex.unlock()
		return requested


# SHA-256 of a file, run on a worker thread.
class HashJob:
	extends RefCounted
	var path: String = ""
	var cancel: CancelToken = null
	var sha: String = ""
	var error: String = ""
	var cancelled: bool = false

	func _init(file_path: String, token: CancelToken) -> void:
		path = file_path
		cancel = token

	func run() -> void:
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null:
			error = "Could not read '%s': %s" % [path, error_string(FileAccess.get_open_error())]
			return
		var hashing := HashingContext.new()
		hashing.start(HashingContext.HASH_SHA256)
		var length := file.get_length()
		while file.get_position() < length:
			if cancel != null and cancel.is_requested():
				cancelled = true
				file.close()
				return
			var chunk := file.get_buffer(CHUNK_BYTES)
			if chunk.is_empty():
				error = "Could not read '%s': %s" % [path, error_string(file.get_error())]
				file.close()
				return
			hashing.update(chunk)
		file.close()
		sha = hashing.finish().hex_encode()


# Zip-slip-safe extraction of a zip into a folder, run on a worker thread.
class ExtractJob:
	extends RefCounted
	var zip_path: String = ""
	var dest_dir: String = ""
	var cancel: CancelToken = null
	var error: String = ""
	var cancelled: bool = false
	var files_written: int = 0

	func _init(zip_file: String, destination: String, token: CancelToken) -> void:
		zip_path = zip_file
		dest_dir = destination
		cancel = token

	func run() -> void:
		var reader := ZIPReader.new()
		var err := reader.open(zip_path)
		if err != OK:
			error = "The zip could not be read: %s" % error_string(err)
			return
		var root := dest_dir.replace("\\", "/").trim_suffix("/")
		# Check every entry before writing anything: a zip slip must never write anywhere, not even inside. The
		# message names the first escaping file entry (some zip writers also store its folders as entries).
		var plan: Array[Dictionary] = []
		var escaping_dir := ""
		for entry_name: String in reader.get_files():
			var resolved: Dictionary = resolve(root, entry_name)
			var status := str(resolved["status"])
			if status == "skip":
				continue
			if status == "escape":
				if not entry_name.replace("\\", "/").ends_with("/"):
					error = ENTRY_ESCAPES_MESSAGE % entry_name
					reader.close()
					return
				if escaping_dir.is_empty():
					escaping_dir = entry_name
				continue
			plan.append({"name": entry_name, "target": resolved["target"], "dir": status == "dir"})
		if not escaping_dir.is_empty():
			error = ENTRY_ESCAPES_MESSAGE % escaping_dir
			reader.close()
			return
		err = DirAccess.make_dir_recursive_absolute(root)
		if err != OK:
			error = "Could not create '%s': %s" % [root, error_string(err)]
			reader.close()
			return
		for item: Dictionary in plan:
			if cancel != null and cancel.is_requested():
				cancelled = true
				reader.close()
				return
			var target := str(item["target"])
			if bool(item["dir"]):
				err = DirAccess.make_dir_recursive_absolute(target)
				if err != OK:
					error = "Could not create '%s': %s" % [target, error_string(err)]
					reader.close()
					return
				continue
			err = DirAccess.make_dir_recursive_absolute(target.get_base_dir())
			if err != OK:
				error = "Could not create '%s': %s" % [target.get_base_dir(), error_string(err)]
				reader.close()
				return
			var data := reader.read_file(str(item["name"]))
			var file := FileAccess.open(target, FileAccess.WRITE)
			if file == null:
				error = "Could not write '%s': %s" % [target, error_string(FileAccess.get_open_error())]
				reader.close()
				return
			file.store_buffer(data)
			var write_error := file.get_error()
			file.close()
			if write_error != OK:
				error = "Could not write '%s': %s" % [target, error_string(write_error)]
				reader.close()
				return
			files_written += 1
		reader.close()

	# Unity's zip-slip rule (see the outer resolve_entry).
	static func resolve(root: String, entry: String) -> Dictionary:
		var base := root.replace("\\", "/").trim_suffix("/")
		var name := entry.replace("\\", "/")
		if name.is_empty():
			return {"status": "skip", "target": ""}
		if name.begins_with("/") or name.contains(":"):
			return {"status": "escape", "target": ""}
		var is_dir := name.ends_with("/")
		var segments := PackedStringArray()
		for segment: String in name.split("/"):
			if segment.is_empty() or segment == ".":
				continue
			if segment == "..":
				if segments.is_empty():
					return {"status": "escape", "target": ""}
				segments.remove_at(segments.size() - 1)
				continue
			# Windows drops trailing dots and spaces, so "... " or ". ." would name the parent or the folder itself.
			if segment.rstrip(". ").is_empty():
				return {"status": "escape", "target": ""}
			segments.append(segment)
		if segments.is_empty():
			return {"status": "skip" if is_dir else "escape", "target": ""}
		var target := base + "/" + "/".join(segments)
		if not target.begins_with(base + "/"):
			return {"status": "escape", "target": ""}
		return {"status": "dir" if is_dir else "file", "target": target}


## Test seam: when valid, replaces the HTTP transport of [method http] (and so of every install script). Called
## as [code]func(request: Dictionary, on_progress: Callable) -> Dictionary[/code] (it may await) with the request
## keys of [method http]; it returns the response keys of [method http] (missing keys get defaults). A request with
## [code]download_file[/code] expects the seam to write the body to that path. It wins over
## [code]TRYLL_GODOT_NO_NETWORK[/code].
static var debug_transport: Callable = Callable()
## Number of [HTTPRequest] nodes [method http] created in this process (tests check that offline runs create none).
static var debug_http_requests_created: int = 0
## Test and tool seam: the folder of the temp download file. Empty uses [code]OS.get_temp_dir()[/code].
static var temp_dir_override: String = ""

static var _busy: bool = false
static var _progress: float = 0.0
static var _github_asset: RegEx = null

## The node [HTTPRequest]s run under. [method setup] sets it to [code]ctx.plugin[/code]; when it is null or not in
## the tree, the scene tree's root is used.
var host: Node = null

var _active: Array[CancelToken] = []


## Editor service setup ([code]install/feature.gd[/code]): requests run under [code]ctx.plugin[/code].
func setup(ctx: RefCounted) -> void:
	var plugin: Variant = ctx.get(&"plugin") if ctx != null else null
	host = plugin as Node if plugin is Node else null


## Editor service teardown: cancels a running download or install ([method cancel]).
func teardown(_ctx: RefCounted) -> void:
	cancel()
	host = null


## Cancels every download and install this object runs. A download ends with [code]cancelled[/code]
## ([constant DOWNLOAD_CANCELLED_MESSAGE]); an install with [constant INSTALL_CANCELLED_MESSAGE].
func cancel() -> void:
	for token: CancelToken in _active:
		token.request()


## True while this object runs a download or install.
func is_running() -> bool:
	return not _active.is_empty()


## True while a download runs anywhere in this editor (one download at a time).
static func is_busy() -> bool:
	return _busy


## Download progress 0..1 of the running download; 0 when none runs or the size is unknown.
static func progress() -> float:
	return _progress


# -- State --------------------------------------------------------------------


## The install state for [param pin] (a [code]tryll_server_pin.gd[/code] object or [code]null[/code]) in this
## editor: [constant InstallState.BUNDLED] when the addon carries [code].Server/[/code], else
## [constant InstallState.INSTALLED] when the cache holds the pin's version (the addon version without a pin), else
## [constant InstallState.NO_PIN] without a pin, else [constant InstallState.NOT_INSTALLED].
static func state(pin: ServerPin) -> int:
	return int(state_for(pin, TryllServerLauncher.editor_has_bundled_server())["state"])


## The variant of the installed server for [param pin] ([code]full[/code] / [code]lite[/code]), or [code]""[/code].
static func installed_variant(pin: ServerPin) -> String:
	return str(state_for(pin, false)["variant"])


## [method state] for an explicit [param bundled] flag, as [code]{state: InstallState, variant: String}[/code]
## ([code]variant[/code] is the installed one, or [code]""[/code]).
static func state_for(pin: ServerPin, bundled: bool) -> Dictionary:
	if bundled:
		return {"state": InstallState.BUNDLED, "variant": ""}
	var version := pin.version if pin != null else TryllVersion.VERSION
	var found := TryllServerCache.find_installed_with_variant(version)
	if not str(found["dir"]).is_empty():
		return {"state": InstallState.INSTALLED, "variant": str(found["variant"])}
	return {"state": InstallState.NO_PIN if pin == null else InstallState.NOT_INSTALLED, "variant": ""}


# -- Download -----------------------------------------------------------------


## Downloads [param variant_name] from the pin's download folder and installs it ([method install_zip]).
## Awaitable; returns a [Result] whose [code]seconds[/code] is the wall time of download and install.
func download(pin: ServerPin, variant_name: String) -> Result:
	if pin == null:
		return Result.fail(CODE_NO_PIN, NO_PIN_MESSAGE)
	var variant: ServerPin.ServerVariant = pin.find(variant_name)
	if variant == null:
		return Result.fail(CODE_NO_PIN, NO_VARIANT_MESSAGE % variant_name)
	var base_url := pin.effective_base_url()
	if base_url.is_empty():
		return Result.fail(CODE_NO_PIN, NO_BASE_URL_MESSAGE)
	if not network_ready():
		return Result.fail(CODE_NETWORK, OFFLINE_MESSAGE)
	if _busy:
		return Result.fail(CODE_BUSY, BUSY_MESSAGE)

	_busy = true
	_progress = 0.0
	var token := _begin()
	var started_usec := Time.get_ticks_usec()
	var temp := temp_zip_path()
	var result: Result = await _download_to_file(base_url + variant.file, temp, variant.size, token)
	if result == null:
		result = await _install_zip(pin, temp, variant.name, token)
		result.seconds = float(Time.get_ticks_usec() - started_usec) / 1000000.0
	_delete_file(temp)
	_progress = 0.0
	_busy = false
	_end(token)
	return result


## A new temp file path [code]<temp dir>/tryll-server-<32 hex>.zip[/code] (not created).
static func temp_zip_path() -> String:
	var dir := temp_dir_override if not temp_dir_override.is_empty() else OS.get_temp_dir()
	return TryllPathUtil.clean(dir).path_join(TEMP_PREFIX + _random_hex(16) + ".zip")


## The User-Agent of every install request: [code]TryllGodot/<addon version>[/code].
static func user_agent() -> String:
	return "TryllGodot/%s" % TryllVersion.VERSION


## True when a request may go out: the transport seam is set, or the network is allowed
## ([code]TryllSettings.network_allowed()[/code]).
static func network_ready() -> bool:
	return debug_transport.is_valid() or TryllSettings.network_allowed()


## [param url] without its query string (for messages).
static func redact(url: String) -> String:
	var q := url.find("?")
	return url if q < 0 else url.substr(0, q)


## The id of the asset named [param file_name] in a GitHub release JSON, or 0 when there is none.
static func find_asset_id(release_json: String, file_name: String) -> int:
	var json := JSON.new()
	if json.parse(release_json) != OK:
		return 0
	var data: Variant = json.data
	if not data is Dictionary:
		return 0
	var assets: Variant = (data as Dictionary).get("assets")
	if not assets is Array:
		return 0
	for asset: Variant in assets:
		if asset is Dictionary and (asset as Dictionary).get("name") is String and str(asset["name"]) == file_name:
			var id: Variant = (asset as Dictionary).get("id")
			if id is float or id is int:
				return int(id)
	return 0


## The parts of a GitHub release asset URL
## ([code]https://github.com/<owner>/<repo>/releases/download/<tag>/<file>[/code]) as
## [code]{owner, repo, tag, file}[/code] with [code]tag[/code] and [code]file[/code] URL-decoded, or [code]{}[/code].
static func parse_github_asset_url(url: String) -> Dictionary:
	if _github_asset == null:
		_github_asset = RegEx.create_from_string(
			"^https://github\\.com/(?<owner>[^/]+)/(?<repo>[^/]+)/releases/download/(?<tag>[^/]+)/(?<file>[^/]+)$")
	var found := _github_asset.search(url)
	if found == null:
		return {}
	return {
		"owner": found.get_string("owner"),
		"repo": found.get_string("repo"),
		"tag": found.get_string("tag").uri_decode(),
		"file": found.get_string("file").uri_decode(),
	}


## The value of header [param header_name] (any case) in [param headers] ([code]Name: value[/code] lines), or
## [code]""[/code].
static func header_value(headers: PackedStringArray, header_name: String) -> String:
	var wanted := header_name.to_lower()
	for line: String in headers:
		var colon := line.find(":")
		if colon > 0 and line.substr(0, colon).strip_edges().to_lower() == wanted:
			return line.substr(colon + 1).strip_edges()
	return ""


# Downloads [param url] into [param path]. Returns null on success, else the failed Result.
func _download_to_file(url: String, path: String, expected_size: int, token: CancelToken) -> Result:
	var direct := url
	var auth := OS.get_environment(TOKEN_ENV)
	if not auth.is_empty():
		var resolved: Dictionary = await _resolve_private_asset_url(url, auth, token)
		if bool(resolved.get("cancelled", false)):
			return Result.fail(CODE_CANCELLED, DOWNLOAD_CANCELLED_MESSAGE)
		if resolved.has("error"):
			return Result.fail(CODE_NETWORK, str(resolved["error"]))
		direct = str(resolved["url"])
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var request := {
		"url": direct,
		"method": HTTPClient.METHOD_GET,
		"headers": PackedStringArray(["User-Agent: " + user_agent()]),
		"download_file": path,
		"max_redirects": DOWNLOAD_MAX_REDIRECTS,
		"use_threads": true,
	}
	var response: Dictionary = await http(request, token, host, _report_progress.bind(expected_size))
	if bool(response["cancelled"]):
		return Result.fail(CODE_CANCELLED, DOWNLOAD_CANCELLED_MESSAGE)
	var code := int(response["code"])
	if int(response["result"]) == HTTPRequest.RESULT_SUCCESS and code >= 200 and code <= 299:
		return null
	if code != 0 and (code < 200 or code > 299):
		return Result.fail(CODE_NETWORK, "HTTP %d for %s" % [code, redact(url)])
	return Result.fail(CODE_NETWORK, "Download failed for %s: %s" % [redact(url), describe_failure(response)])


func _report_progress(done: int, body_size: int, expected_size: int) -> void:
	var total := body_size if body_size > 0 else expected_size
	if total > 0:
		_progress = clampf(float(done) / float(total), 0.0, 1.0)


# The token path: the asset's direct (redirect) URL as {url}, or {error} / {cancelled: true}. A URL that is not a
# GitHub release asset comes back unchanged.
func _resolve_private_asset_url(url: String, auth: String, token: CancelToken) -> Dictionary:
	var parts := parse_github_asset_url(url)
	if parts.is_empty():
		return {"url": url}
	var tag := str(parts["tag"])
	var file := str(parts["file"])
	var api_repo := "%s/repos/%s/%s" % [GITHUB_API, parts["owner"], parts["repo"]]
	var common := PackedStringArray(["User-Agent: " + user_agent(), "Authorization: Bearer " + auth])

	var release_headers := common.duplicate()
	release_headers.append("Accept: application/vnd.github+json")
	var release: Dictionary = await http({
		"url": "%s/releases/tags/%s" % [api_repo, tag.uri_encode()],
		"method": HTTPClient.METHOD_GET,
		"headers": release_headers,
		"max_redirects": 0,
		"timeout": GITHUB_API_TIMEOUT_SEC,
	}, token, host)
	if bool(release["cancelled"]):
		return {"cancelled": true}
	var code := int(release["code"])
	if int(release["result"]) != HTTPRequest.RESULT_SUCCESS or code < 200 or code > 299:
		if code == 0:
			return {"error": "GitHub API: %s for release %s" % [describe_failure(release), tag]}
		return {"error": "GitHub API: HTTP %d for release %s" % [code, tag]}
	var body: PackedByteArray = release["body"]
	var asset_id := find_asset_id(body.get_string_from_utf8(), file)
	if asset_id <= 0:
		return {"error": "Release %s has no asset named %s" % [tag, file]}

	var asset_headers := common.duplicate()
	asset_headers.append("Accept: application/octet-stream")
	var asset: Dictionary = await http({
		"url": "%s/releases/assets/%d" % [api_repo, asset_id],
		"method": HTTPClient.METHOD_GET,
		"headers": asset_headers,
		"max_redirects": 0,
		"timeout": GITHUB_API_TIMEOUT_SEC,
		"body_size_limit": REDIRECT_HOP_BODY_LIMIT,
	}, token, host)
	if bool(asset["cancelled"]):
		return {"cancelled": true}
	var asset_code := int(asset["code"])
	var location := header_value(asset["headers"], "Location")
	if (asset_code == 301 or asset_code == 302) and not location.is_empty():
		return {"url": absolute_url(GITHUB_API, location)}
	return {"error": "GitHub API: expected a redirect for asset %s, got HTTP %d" % [file, asset_code]}


## [param location] made absolute against [param base] (scheme and host only), as .NET
## [code]new Uri(base, location)[/code] does for the redirect of the token path.
static func absolute_url(base: String, location: String) -> String:
	if location.contains("://"):
		return location
	var root := base.trim_suffix("/")
	return root + location if location.begins_with("/") else root + "/" + location


# -- Install from zip ---------------------------------------------------------


## Verifies [param zip_path] against [param pin] and unpacks it into the per-user cache. With
## [param expected_variant] empty (a zip the person picked), the variant is the pinned zip with the same SHA-256.
## Awaitable; returns a [Result].
func install_zip(pin: ServerPin, zip_path: String, expected_variant: String = "") -> Result:
	var token := _begin()
	var result: Result = await _install_zip(pin, zip_path, expected_variant, token)
	_end(token)
	return result


func _install_zip(pin: ServerPin, zip_path: String, expected_variant: String, token: CancelToken) -> Result:
	if pin == null:
		return Result.fail(CODE_NO_PIN, NO_PIN_ZIP_MESSAGE)
	if zip_path.is_empty() or not FileAccess.file_exists(zip_path):
		return Result.fail(CODE_EXTRACT_FAILED, FILE_NOT_FOUND_MESSAGE % zip_path)

	var bytes := FileAccess.get_size(zip_path)
	var hash_job := HashJob.new(zip_path, token)
	await run_on_thread(hash_job.run)
	if hash_job.cancelled or token.is_requested():
		return Result.fail(CODE_CANCELLED, INSTALL_CANCELLED_MESSAGE)
	if not hash_job.error.is_empty():
		return Result.fail(CODE_EXTRACT_FAILED, hash_job.error)

	var variant: ServerPin.ServerVariant = pin.find(expected_variant) if not expected_variant.is_empty() \
		else pin.find_by_sha256(hash_job.sha)
	if variant == null or variant.sha256.nocasecmp_to(hash_job.sha) != 0 or (variant.size > 0 and variant.size != bytes):
		var refused := Result.fail(CODE_HASH_MISMATCH, HASH_MISMATCH_MESSAGE)
		refused.bytes = bytes
		refused.variant = expected_variant
		return refused

	var dest := TryllServerCache.variant_dir(pin.version, variant.name)
	if dest.is_empty():
		return Result.fail(CODE_EXTRACT_FAILED, TryllServerCache.sanitize_error(pin.version))
	var staging := dest + ".partial-" + _random_hex(4)
	var failed: Result = await _extract_and_swap(zip_path, staging, dest, token)
	# A leftover staging folder (cancel, extract error, no exe) can hold GBs: delete it off the main thread.
	await run_on_thread(remove_tree.bind(staging))
	if failed != null:
		return failed
	var result := Result.new()
	result.ok = true
	result.code = CODE_OK
	result.variant = variant.name
	result.bytes = bytes
	return result


# Unpacks into [param staging], checks the exe and swaps it in as [param dest]. Null on success. Everything that
# touches the disk (extract, exe marking, the swap with its delete of the old install) runs on a worker thread.
func _extract_and_swap(zip_path: String, staging: String, dest: String, token: CancelToken) -> Result:
	var job := ExtractJob.new(zip_path, staging, token)
	await run_on_thread(job.run)
	if job.cancelled or token.is_requested():
		return Result.fail(CODE_CANCELLED, INSTALL_CANCELLED_MESSAGE)
	if not job.error.is_empty():
		return Result.fail(CODE_EXTRACT_FAILED, job.error)
	# A lambda cannot reassign a captured local, but it can fill a captured Dictionary.
	var outcome := {}
	await run_on_thread(func() -> void: outcome.merge(_finish_swap(staging, dest)))
	if not outcome.is_empty():
		return Result.fail(String(outcome["code"]), String(outcome["error"]))
	return null


# The post-extract steps of [method _extract_and_swap] (static, thread-safe): checks the exe, marks the
# executables and swaps [param staging] in as [param dest]. Returns [code]{}[/code] on success or
# [code]{code, error}[/code].
static func _finish_swap(staging: String, dest: String) -> Dictionary:
	if not FileAccess.file_exists(staging.path_join(TryllServerCache.EXE_NAME)):
		return {"code": CODE_EXTRACT_FAILED, "error": NO_EXE_MESSAGE}
	var mark_error := make_server_executables(staging)
	if not mark_error.is_empty():
		return {"code": CODE_EXTRACT_FAILED, "error": mark_error}
	var swap_error := replace_directory(staging, dest)
	if not swap_error.is_empty():
		return {"code": CODE_EXTRACT_FAILED, "error": swap_error}
	return {}


## Lower-case hex SHA-256 of the file at [param path] (on the calling thread), or [code]""[/code] when it cannot be
## read.
static func sha256_hex(path: String) -> String:
	var job := HashJob.new(path, null)
	job.run()
	return job.sha


## How the zip entry [param entry] lands under [param root]: [code]{status, target}[/code] with status
## [code]file[/code] or [code]dir[/code] (target = the absolute path inside [param root]), [code]skip[/code] (an
## empty name or [code]./[/code]) or [code]escape[/code] (an absolute path, a drive or stream colon, a
## [code]..[/code] that leaves [param root], or a file entry that is [param root] itself). Backslashes count as
## separators. Unity's zip-slip rule: every entry must resolve inside the install folder.
static func resolve_entry(root: String, entry: String) -> Dictionary:
	return ExtractJob.resolve(root, entry)


## Unpacks [param zip_path] into [param dest_dir] on the calling thread. Returns [code]""[/code] or the error
## ([constant ENTRY_ESCAPES_MESSAGE] for a zip slip, before anything is written).
static func extract_safely(zip_path: String, dest_dir: String) -> String:
	var job := ExtractJob.new(zip_path, dest_dir, null)
	job.run()
	return job.error


## Marks the server executables in [param dir] as executable (0755) on macOS and Linux, where zips do not carry
## Unix modes. No-op on Windows. Returns [code]""[/code] or the error.
static func make_server_executables(dir: String) -> String:
	if OS.get_name() == "Windows":
		return ""
	for exe_name: String in [TryllServerCache.EXE_NAME, TryllServerCache.EXE_NAME.get_basename()]:
		var path := dir.path_join(exe_name)
		if FileAccess.file_exists(path) and FileAccess.set_unix_permissions(path, 493) != OK:
			return "Could not mark %s executable." % exe_name
	return ""


## Swaps [param staging] in as [param dest]: an existing [param dest] moves to [code]<dest>.old-<8 hex>[/code] and
## is deleted (best effort), then [param staging] moves to [param dest]. A [param dest] that is a folder link
## (junction or symlink) is unlinked, not emptied: the folder it points to keeps its files (see [method remove_tree]).
## Returns [code]""[/code] or the error; the first move fails while a running server locks its exe.
static func replace_directory(staging: String, dest: String) -> String:
	var parent := dest.get_base_dir()
	var err := DirAccess.make_dir_recursive_absolute(parent)
	if err != OK:
		return "Could not create '%s': %s" % [parent, error_string(err)]
	if DirAccess.dir_exists_absolute(dest):
		var old := dest + ".old-" + _random_hex(4)
		err = DirAccess.rename_absolute(dest, old)
		if err != OK:
			return "Could not replace the server in '%s' (%s). Stop the Tryll server that runs from it and try again." \
				% [dest, error_string(err)]
		remove_tree(old)
	err = DirAccess.rename_absolute(staging, dest)
	if err != OK:
		return "Could not move '%s' to '%s': %s" % [staging, dest, error_string(err)]
	return ""


## Deletes [param dir] with everything in it, hidden files included (best effort; no-op when it does not exist).
## A folder link (junction or symlink) is removed as a link and its target is left alone, at the top and below.
## Returns true when the folder is gone.
static func remove_tree(dir: String) -> bool:
	if dir.is_empty() or not DirAccess.dir_exists_absolute(dir):
		return true
	var parent := DirAccess.open(dir.get_base_dir())
	if parent != null and parent.is_link(dir):
		DirAccess.remove_absolute(dir)
		return not DirAccess.dir_exists_absolute(dir)
	var access := DirAccess.open(dir)
	if access != null:
		access.include_hidden = true
		access.include_navigational = false
		for sub: String in access.get_directories():
			var child := dir.path_join(sub)
			if access.is_link(child):
				DirAccess.remove_absolute(child)
			else:
				remove_tree(child)
		for file_name: String in access.get_files():
			DirAccess.remove_absolute(dir.path_join(file_name))
	DirAccess.remove_absolute(dir)
	return not DirAccess.dir_exists_absolute(dir)


## Runs [param work] on a [Thread] and returns when it finished, waiting frame by frame on the scene tree so the
## editor stays responsive. It always yields at least one frame, so a caller can cancel between the start and the
## result. Awaitable. Without a scene tree (or when no thread can start) it runs inline.
static func run_on_thread(work: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var thread := Thread.new()
	if tree == null or thread.start(work) != OK:
		work.call()
		return
	await tree.process_frame
	while thread.is_alive():
		await tree.process_frame
	thread.wait_to_finish()


# -- HTTP transport -----------------------------------------------------------


## One HTTP request with an [HTTPRequest] node under [param host] (or the scene tree's root). Awaitable.
## [br][br]
## [param request] keys: [code]url[/code], [code]method[/code] ([enum HTTPClient.Method], default GET),
## [code]headers[/code] ([PackedStringArray]), [code]body[/code] (String), [code]download_file[/code] (stream the
## body to this path), [code]max_redirects[/code] (default 8), [code]timeout[/code] (seconds, 0 = none),
## [code]body_size_limit[/code] (-1 = none), [code]use_threads[/code] (bool).
## [br][br]
## Returns [code]{result, code, headers, body, cancelled, offline, error}[/code]: [code]result[/code] is the
## [enum HTTPRequest.Result] (or -1 when the request did not start), [code]code[/code] the HTTP status (0 without
## a response; a redirect that was not followed keeps its 301/302 and its [code]Location[/code] header).
## [param cancel] stops the request; [param on_progress] is called each frame as
## [code]func(downloaded_bytes: int, body_size: int)[/code] ([code]body_size[/code] -1 when unknown).
## [member debug_transport] replaces all of this (a cancel requested while it ran still reports
## [code]cancelled[/code]); else with [code]TRYLL_GODOT_NO_NETWORK=1[/code] it returns
## [code]offline: true[/code] at once and creates no node.
static func http(request: Dictionary, cancel_token: CancelToken = null, request_host: Node = null,
		on_progress: Callable = Callable()) -> Dictionary:
	if debug_transport.is_valid():
		var injected: Variant = await debug_transport.call(request.duplicate(true), on_progress)
		if cancel_token != null and cancel_token.is_requested():
			return _normalize_response({"result": -1, "cancelled": true})
		return _normalize_response(injected if injected is Dictionary else {})
	if not TryllSettings.network_allowed():
		return _normalize_response({"result": -1, "offline": true, "error": "network access is turned off (TRYLL_GODOT_NO_NETWORK=1)"})
	var parent := request_host
	if parent == null or not is_instance_valid(parent) or not parent.is_inside_tree():
		var main_tree := Engine.get_main_loop() as SceneTree
		parent = main_tree.root if main_tree != null else null
	if parent == null:
		return _normalize_response({"result": -1, "error": "there is no scene tree to run the request in"})

	var node := HTTPRequest.new()
	debug_http_requests_created += 1
	node.use_threads = bool(request.get("use_threads", false))
	node.accept_gzip = false
	node.max_redirects = int(request.get("max_redirects", DOWNLOAD_MAX_REDIRECTS))
	node.timeout = float(request.get("timeout", 0.0))
	node.body_size_limit = int(request.get("body_size_limit", -1))
	var download_file := str(request.get("download_file", ""))
	if not download_file.is_empty():
		node.download_file = download_file
		node.download_chunk_size = CHUNK_BYTES
	parent.add_child(node)
	var tree := node.get_tree()
	var box := {"done": false}
	var on_done := func(result: int, code: int, response_headers: PackedStringArray, body: PackedByteArray) -> void:
		box["done"] = true
		box["result"] = result
		box["code"] = code
		box["headers"] = response_headers
		box["body"] = body
	node.request_completed.connect(on_done, CONNECT_ONE_SHOT)
	var headers: PackedStringArray = request.get("headers", PackedStringArray())
	var err := node.request(str(request.get("url", "")), headers, int(request.get("method", HTTPClient.METHOD_GET)),
		str(request.get("body", "")))
	if err != OK:
		node.queue_free()
		return _normalize_response({"result": -1, "error": "the request could not start: %s" % error_string(err)})
	var cancelled := false
	while not bool(box["done"]):
		if not is_instance_valid(node) or node.is_queued_for_deletion():
			cancelled = true
			break
		if cancel_token != null and cancel_token.is_requested():
			node.cancel_request()
			cancelled = true
			break
		if on_progress.is_valid():
			on_progress.call(node.get_downloaded_bytes(), node.get_body_size())
		await tree.process_frame
	if is_instance_valid(node):
		if not bool(box["done"]):
			node.cancel_request()
		node.queue_free()
	if cancelled:
		return _normalize_response({"result": -1, "cancelled": true})
	return _normalize_response(box)


## A short reason for a failed [method http] response: its [code]error[/code], else the text of its
## [enum HTTPRequest.Result].
static func describe_failure(response: Dictionary) -> String:
	var error := str(response.get("error", ""))
	if not error.is_empty():
		return error
	match int(response.get("result", -1)):
		HTTPRequest.RESULT_SUCCESS:
			return "no error"
		HTTPRequest.RESULT_CHUNKED_BODY_SIZE_MISMATCH:
			return "the body size does not match the chunked data"
		HTTPRequest.RESULT_CANT_CONNECT:
			return "could not connect"
		HTTPRequest.RESULT_CANT_RESOLVE:
			return "could not resolve the host name"
		HTTPRequest.RESULT_CONNECTION_ERROR:
			return "the connection failed"
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR:
			return "the TLS handshake failed"
		HTTPRequest.RESULT_NO_RESPONSE:
			return "no response"
		HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED:
			return "the response is larger than allowed"
		HTTPRequest.RESULT_BODY_DECOMPRESS_FAILED:
			return "the response could not be decompressed"
		HTTPRequest.RESULT_REQUEST_FAILED:
			return "the request failed"
		HTTPRequest.RESULT_DOWNLOAD_FILE_CANT_OPEN:
			return "the download file could not be opened"
		HTTPRequest.RESULT_DOWNLOAD_FILE_WRITE_ERROR:
			return "the download file could not be written"
		HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED:
			return "too many redirects"
		HTTPRequest.RESULT_TIMEOUT:
			return "timed out"
	return "the request did not start"


static func _normalize_response(raw: Dictionary) -> Dictionary:
	var headers: Variant = raw.get("headers", PackedStringArray())
	var body: Variant = raw.get("body", PackedByteArray())
	return {
		"result": int(raw.get("result", HTTPRequest.RESULT_SUCCESS)),
		"code": int(raw.get("code", 0)),
		"headers": PackedStringArray(headers) if headers is Array or headers is PackedStringArray else PackedStringArray(),
		"body": body if body is PackedByteArray else (str(body).to_utf8_buffer() if body is String else PackedByteArray()),
		"cancelled": bool(raw.get("cancelled", false)),
		"offline": bool(raw.get("offline", false)),
		"error": str(raw.get("error", "")),
	}


# -- Helpers ------------------------------------------------------------------


func _begin() -> CancelToken:
	var token := CancelToken.new()
	_active.append(token)
	return token


func _end(token: CancelToken) -> void:
	_active.erase(token)


static func _delete_file(path: String) -> void:
	if not path.is_empty() and FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


static func _random_hex(byte_count: int) -> String:
	return Crypto.new().generate_random_bytes(byte_count).hex_encode()
