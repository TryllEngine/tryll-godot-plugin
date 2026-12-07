# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
extends RefCounted
## Every outside link the Welcome and Help & Community windows show, in one place.
##
## Port of Unity's [code]TryllCommunityLinks[/code] (spec 04 24.5, spec 05 5.4). An empty URL hides its button,
## so a channel that does not exist yet costs nothing. Labels are user-visible copy and live in the editor UI
## contract ([code]tryll/schema/editor_ui.json[/code]). The docs links are functions because they are built
## under the versioned docs base ([code]TryllDocs[/code]); the editor also pins them in a development checkout
## (the link chip's [code]url_transform[/code], see [code]tryll_version_lookup.gd[/code]).
## No editor classes.

const ServerPin := preload("res://addons/tryll/editor/install/tryll_server_pin.gd")

## Tryll website.
const WEBSITE := "https://tryllengine.com"
## Tryll on GitHub.
const GITHUB := "https://github.com/TryllEngine"
## Discord invite.
const DISCORD := "https://discord.com/invite/DTKycjPpzs"
## YouTube channel.
const YOUTUBE := "https://www.youtube.com/@Tryll_engine"
## LinkedIn page.
const LINKEDIN := "https://www.linkedin.com/company/tryllengine/posts/"
## Instagram profile.
const INSTAGRAM := "https://www.instagram.com/tryll_engine"
## TikTok profile.
const TIKTOK := "https://www.tiktok.com/@tryll_engine"
## X profile; empty (hidden) until there is one.
const X := ""
## Team mail address.
const TEAM_EMAIL := "team@tryllengine.com"
## The team mail address as a link.
const EMAIL := "mailto:" + TEAM_EMAIL
## Issue tracker of the public plugin repo. The Godot plugin has no public repo yet (owner action C), so this
## is the Unity plugin's tracker, as spec 04 24.5 says.
const REPORT_ISSUE := "https://github.com/TryllEngine/tryll-unity-plugin/issues"
## Public plugin repo for "Check for updates" ([code]<repo>/releases/latest[/code]). Leave it empty:
## [method resolve_releases_repo] then uses the repo the server pin downloads from, which the release pipeline
## writes for every release.
const RELEASES_REPO := ""


## The versioned docs root ([code]TryllDocs.base_url()[/code]).
static func docs() -> String:
	return TryllDocs.base_url()


## First inference in Godot ([code]TryllDocs.GETTING_STARTED[/code]).
static func getting_started() -> String:
	return TryllDocs.url(TryllDocs.GETTING_STARTED)


## What telemetry the server sends; the Welcome window's "Telemetry" button.
static func telemetry() -> String:
	return TryllDocs.url(TryllDocs.TELEMETRY)


## The Tryll Runtime Licence page; the Welcome window's "Read the licence" button.
static func licence() -> String:
	return TryllDocs.url(TryllDocs.LICENCE)


## How to report a bug; the Help & Community window's "Report a bug" button.
static func report_bug() -> String:
	return TryllDocs.url(TryllDocs.REPORT_A_BUG)


## Repo to check for newer releases: [constant RELEASES_REPO] when set, else the GitHub repo in the download URL
## of [param pin] (a [code]tryll_server_pin.gd[/code] object). [code]""[/code] for a development addon (no pin).
static func resolve_releases_repo(pin: Object) -> String:
	if not RELEASES_REPO.is_empty():
		return RELEASES_REPO
	if pin == null:
		return ""
	var base: Variant = pin.get(&"base_url")
	return ServerPin.repo_from_base_url(base if base is String else "")
