# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Version numbers for the Welcome and Help & Community windows, the docs-URL pinning rule and the version
## comparison of the update check.
##
## Port of Unity's [code]TryllVersionLookup[/code] (spec 04 24.5, spec 05 5.4), plus
## [code]TryllUpdateCheck.IsNewer[/code]. A released addon carries the version the release pipeline stamps into
## [code]TryllVersion.VERSION[/code]. A development checkout reports the [code]0.0.0[/code] placeholder, so the
## number comes from the repo-root [code]VERSION[/code] file the pipeline stamps from (the first folder above the
## addon, at most six levels up, whose [code]VERSION[/code] holds a version number). The same repo root gives the
## licence code the repo's [code]docs/legal/LICENSE.md[/code].
## [br][br]
## [method pin_docs_url] is the hook the install feature puts into [code]tryll_link.gd[/code]'s
## [code]url_transform[/code]: an unstamped addon inserts [code]/v<major>.<minor>[/code] into every
## [code]docs.tryllengine.com[/code] link that has no version folder yet.
## [br][br]
## [method current_client] finds the editor's [code]TryllClientNode[/code] without naming the class (the runtime
## client script is loaded by path when it exists), so this file loads in a tree that does not have it yet.
## Static functions only; no editor classes.

const ServerInfo := preload("res://addons/tryll/editor/install/tryll_server_info.gd")

## [code]TryllVersion.VERSION[/code] of an addon the release pipeline did not stamp.
const UNSTAMPED := "0.0.0"
## Version file at the repo root.
const REPO_VERSION_FILE := "VERSION"
## The licence source, relative to the repo root ([code]ci/release.toml[/code] [code][paths].licence_file[/code]).
const REPO_LICENCE_FILE := "docs/legal/LICENSE.md"
## Addon folder.
const ADDON_ROOT := "res://addons/tryll"
## Host of the versioned docs site.
const DOCS_HOST := "docs.tryllengine.com"
## Script of the runtime client ([code]TryllClientNode[/code], package R-client), loaded by path when present.
const CLIENT_SCRIPT_PATH := "res://addons/tryll/runtime/client/tryll_client.gd"
## Static method of the client script that returns the instance of this process.
const CLIENT_INSTANCE_METHOD := "get_instance"

## Test seam: when valid, [method current_client] returns its result ([code]func() -> Object[/code]) instead of
## looking the client up.
static var client_override: Callable = Callable()

static var _repo_root: String = ""
static var _repo_root_read: bool = false
static var _versioned_docs_path: RegEx = null
static var _major_minor: RegEx = null
static var _url_parts: RegEx = null


# -- Versions -----------------------------------------------------------------


## The Tryll client (this addon) version: the stamped [code]TryllVersion.VERSION[/code], else the repo
## [code]VERSION[/code] of a development checkout, else [constant UNSTAMPED].
static func client() -> String:
	return client_for(TryllVersion.VERSION, repo_version())


## [method client] for explicit inputs: [param stamped_version] when it is not [constant UNSTAMPED], else
## [param repo_version] when it is not empty, else [param stamped_version].
static func client_for(stamped_version: String, repo_version_text: String) -> String:
	if stamped_version != UNSTAMPED:
		return stamped_version
	return repo_version_text if not repo_version_text.is_empty() else stamped_version


## The Tryll server version: what the connected [param client_node] reports (when [code]null[/code], the editor's
## client from [method current_client]), else [param info]'s manifest version, else (a server bundled in a
## development checkout) the repo [code]VERSION[/code]. [code]""[/code] when nothing is known. [param info] is a
## [code]tryll_server_info.gd[/code] object or [code]null[/code].
static func server(info: Object, client_node: Object = null) -> String:
	var node := client_node if client_node != null else current_client()
	if _client_is_connected(node):
		var reported: Variant = node.get(&"server_version")
		if reported is String and not (reported as String).is_empty():
			return reported
	if info == null:
		return ""
	var manifest_version: Variant = info.get(&"version")
	if manifest_version is String and not (manifest_version as String).is_empty():
		return manifest_version
	var source: Variant = info.get(&"source")
	if source is int and source == ServerInfo.SourceKind.BUNDLED:
		return repo_version()
	return ""


# -- Docs URL pinning ---------------------------------------------------------


## [param url] pinned to this addon's docs version folder ([method pin_docs_url_for] with
## [code]TryllVersion.VERSION[/code] and [method client]). Other URLs pass through unchanged.
static func pin_docs_url(url: String) -> String:
	if TryllVersion.VERSION != UNSTAMPED or url.is_empty():
		return url
	return pin_docs_url_for(url, TryllVersion.VERSION, client())


## The pinning rule. Only an unstamped addon ([param stamped_version] [constant UNSTAMPED]) pins: a released
## addon's URLs are pinned by the pipeline already. Only absolute URLs on host [constant DOCS_HOST] whose path
## does not start with [code]/v<major>.<minor>/[/code] change: [code]/v<major>.<minor>[/code] (from
## [param client_version]) is inserted after the authority. A [param client_version] of [constant UNSTAMPED] or
## without [code]major.minor.[/code] leaves the URL alone (there is no folder to name).
static func pin_docs_url_for(url: String, stamped_version: String, client_version: String) -> String:
	if stamped_version != UNSTAMPED or url.is_empty():
		return url
	var parts := split_url(url)
	if parts.is_empty() or str(parts["host"]) != DOCS_HOST:
		return url
	if _versioned_path().search(str(parts["path"])) != null:
		return url
	var version := _major_minor_regex().search(client_version)
	if client_version == UNSTAMPED or version == null:
		return url
	return str(parts["prefix"]) + "/v" + version.get_string(1) + "." + version.get_string(2) \
		+ url.substr(int(parts["prefix_length"]))


## The parts of an absolute URL ([code]scheme://authority/path?query#fragment[/code]) as
## [code]{prefix, prefix_length, host, path}[/code], following .NET [code]Uri[/code]: [code]prefix[/code] is
## [code]Uri.GetLeftPart(UriPartial.Authority)[/code] (scheme and host in lower case, user info kept, a default
## port dropped), [code]prefix_length[/code] the length of [code]scheme://authority[/code] as written,
## [code]host[/code] the lower-case host and [code]path[/code] the path ([code]/[/code] when empty).
## [code]{}[/code] when [param url] is not absolute or has no host.
static func split_url(url: String) -> Dictionary:
	if _url_parts == null:
		_url_parts = RegEx.create_from_string("^([A-Za-z][A-Za-z0-9+.\\-]*)://([^/?#]*)([^?#]*)")
	var found := _url_parts.search(url)
	if found == null:
		return {}
	var scheme := found.get_string(1).to_lower()
	var authority := found.get_string(2)
	var user_info := ""
	var host_port := authority
	var at := authority.rfind("@")
	if at >= 0:
		user_info = authority.substr(0, at + 1)
		host_port = authority.substr(at + 1)
	var host := host_port
	var port := ""
	var port_start := host_port.rfind(":")
	if port_start >= 0 and port_start > host_port.rfind("]"):
		host = host_port.substr(0, port_start)
		port = host_port.substr(port_start + 1)
	if host.is_empty():
		return {}
	host = host.to_lower()
	if (scheme == "https" and port == "443") or (scheme == "http" and port == "80"):
		port = ""
	var path := found.get_string(3)
	if path.is_empty():
		path = "/"
	return {
		"prefix": scheme + "://" + user_info + host + (":" + port if not port.is_empty() else ""),
		"prefix_length": found.get_string(1).length() + 3 + authority.length(),
		"host": host,
		"path": path,
	}


# -- Repo root ----------------------------------------------------------------


## The repo root above the addon of a development checkout, or [code]""[/code] for a released (stamped) addon or
## one outside a checkout. The addon folder is searched first, then its canonical path (the test host links the
## addon). Read once per script load.
static func repo_root() -> String:
	if _repo_root_read:
		return _repo_root
	_repo_root_read = true
	_repo_root = ""
	if TryllVersion.VERSION != UNSTAMPED:
		return _repo_root
	var addon_dir := TryllPathUtil.clean(ProjectSettings.globalize_path(ADDON_ROOT))
	_repo_root = find_repo_root(addon_dir)
	if _repo_root.is_empty():
		_repo_root = find_repo_root(TryllPathUtil.clean(TryllPathUtil.canonicalize(addon_dir)))
	return _repo_root


## Forgets the cached [method repo_root] (tests and tools).
static func reset_cache() -> void:
	_repo_root_read = false
	_repo_root = ""


## The repo-root [code]VERSION[/code] above this addon, or [code]""[/code] outside a development checkout.
static func repo_version() -> String:
	var root := repo_root()
	return "" if root.is_empty() else read_version_file(root)


## The repo's [code]docs/legal/LICENSE.md[/code] above this addon, or [code]""[/code] when there is none.
static func repo_licence_path() -> String:
	var root := repo_root()
	if root.is_empty():
		return ""
	var path := root.path_join(REPO_LICENCE_FILE)
	return path if FileAccess.file_exists(path) else ""


## Walks up from [param start] (itself first, at most six parents) to the first folder whose
## [code]VERSION[/code] holds a version number. [code]""[/code] when there is none.
static func find_repo_root(start: String) -> String:
	return TryllLicenceState.repo_root_from(start)


## The version in the first readable [code]VERSION[/code] file above [param start], or [code]""[/code].
static func find_repo_version(start: String) -> String:
	var root := find_repo_root(start)
	return "" if root.is_empty() else read_version_file(root)


## The version number in [code]<dir>/VERSION[/code] (trimmed), or [code]""[/code] when the file is missing,
## unreadable or holds no version number.
static func read_version_file(dir: String) -> String:
	var path := dir.path_join(REPO_VERSION_FILE)
	if not FileAccess.file_exists(path):
		return ""
	var text := FileAccess.get_file_as_string(path).strip_edges()
	return text if TryllLicenceState.is_version_number(text) else ""


# -- Version comparison -------------------------------------------------------


## True when [param candidate] is a newer release than [param current] (Unity
## [code]TryllUpdateCheck.IsNewer[/code]). Both parse as [code]major.minor.patch[-pre][+build][/code] with
## leading [code]v[/code]s allowed ([method parse_version]); either failing gives false. Cores compare
## numerically; with equal cores: equal pre-release tags are not newer, a candidate without a tag is newer than a
## current with one, a candidate with a tag is not newer than a current without one, else the tags compare by
## ordinal.
static func is_newer(candidate: String, current: String) -> bool:
	var a := parse_version(candidate)
	var b := parse_version(current)
	if not bool(a["ok"]) or not bool(b["ok"]):
		return false
	var parts_a: Array = a["parts"]
	var parts_b: Array = b["parts"]
	for i in 3:
		if int(parts_a[i]) != int(parts_b[i]):
			return int(parts_a[i]) > int(parts_b[i])
	var pre_a := str(a["pre"])
	var pre_b := str(b["pre"])
	if pre_a == pre_b:
		return false
	if pre_a.is_empty():
		return true
	if pre_b.is_empty():
		return false
	return _ordinal_compare(pre_a, pre_b) > 0


## [param version] as [code]{ok: bool, parts: [major, minor, patch], pre: String}[/code]. Leading [code]v[/code]s
## and a [code]+build[/code] tail are dropped; the text after the first [code]-[/code] is the pre-release tag;
## the core must be exactly three fields that parse as .NET [code]int.TryParse[/code] (surrounding whitespace and
## one leading sign allowed, 32-bit range).
static func parse_version(version: String) -> Dictionary:
	var failed := {"ok": false, "parts": [0, 0, 0], "pre": ""}
	if version.is_empty():
		return failed
	var core := version
	while core.begins_with("v"):
		core = core.substr(1)
	var plus := core.find("+")
	if plus >= 0:
		core = core.substr(0, plus)
	var pre := ""
	var dash := core.find("-")
	if dash >= 0:
		pre = core.substr(dash + 1)
		core = core.substr(0, dash)
	var fields := core.split(".")
	if fields.size() != 3:
		return failed
	var parts: Array = []
	for field: String in fields:
		var parsed := _dotnet_int(field)
		if not bool(parsed["ok"]):
			return failed
		parts.append(int(parsed["value"]))
	return {"ok": true, "parts": parts, "pre": pre}


# -- Editor client ------------------------------------------------------------


## The [code]TryllClientNode[/code] of this process ([code]TryllClientNode.get_instance()[/code]: the editor
## instance in the editor), or [code]null[/code] when the runtime client is not installed or none exists.
## [member client_override] wins when set.
static func current_client() -> Object:
	if client_override.is_valid():
		var overridden: Variant = client_override.call()
		return overridden as Object if overridden is Object else null
	if not ResourceLoader.exists(CLIENT_SCRIPT_PATH):
		return null
	var script := load(CLIENT_SCRIPT_PATH) as Script
	if script == null or not _script_has_method(script, CLIENT_INSTANCE_METHOD):
		return null
	var instance: Variant = script.call(CLIENT_INSTANCE_METHOD)
	if instance is Object and is_instance_valid(instance):
		return instance
	return null


# True when [param node] reports an open connection (Unity IsConnected).
static func _client_is_connected(node: Object) -> bool:
	if node == null or not is_instance_valid(node) or not node.has_method(&"is_connection_open"):
		return false
	return bool(node.call(&"is_connection_open"))


static func _script_has_method(script: Script, method: String) -> bool:
	for entry: Dictionary in script.get_script_method_list():
		if str(entry.get("name", "")) == method:
			return true
	return false


static func _versioned_path() -> RegEx:
	if _versioned_docs_path == null:
		_versioned_docs_path = RegEx.create_from_string("^/v[0-9]+\\.[0-9]+/")
	return _versioned_docs_path


static func _major_minor_regex() -> RegEx:
	if _major_minor == null:
		_major_minor = RegEx.create_from_string("^([0-9]+)\\.([0-9]+)\\.")
	return _major_minor


# .NET int.TryParse with NumberStyles.Integer: optional surrounding whitespace, one leading sign, ASCII digits,
# 32-bit signed range.
static func _dotnet_int(text: String) -> Dictionary:
	var failed := {"ok": false, "value": 0}
	var s := text.strip_edges()
	if s.is_empty():
		return failed
	var negative := false
	if s.begins_with("-") or s.begins_with("+"):
		negative = s.begins_with("-")
		s = s.substr(1)
	if s.is_empty():
		return failed
	var value := 0
	for i in s.length():
		var c := s.unicode_at(i)
		if c < 0x30 or c > 0x39:
			return failed
		value = value * 10 + (c - 0x30)
		if value > 2147483648:
			return failed
	if negative:
		value = -value
	if value > 2147483647 or value < -2147483648:
		return failed
	return {"ok": true, "value": value}


# string.CompareOrdinal sign: compares code points one by one, then lengths.
static func _ordinal_compare(a: String, b: String) -> int:
	var n := mini(a.length(), b.length())
	for i in n:
		var ca := a.unicode_at(i)
		var cb := b.unicode_at(i)
		if ca != cb:
			return ca - cb
	return a.length() - b.length()
