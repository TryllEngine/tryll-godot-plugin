# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
class_name TryllVersion
extends RefCounted
## Version of the Tryll addon, readable at runtime.
##
## [constant VERSION] is a placeholder. The release pipeline overwrites the literal with the repo-root
## [code]VERSION[/code] value when it stages the addon, so an in-tree development build reports
## [code]0.0.0[/code] and only a shipped addon reports a real version. A constant is used because an
## exported game has no other way to know which addon it was built with.
## [br][br]
## The wire protocol version comes from the native library: [method protocol_version].

## Addon version, for example [code]"0.10.0"[/code]. Stamped at release time; keep this line's shape.
const VERSION := "0.11.0"

## The value of [constant VERSION] in a development checkout (not stamped by a release).
const UNSTAMPED := "0.0.0"


## Wire protocol version this addon speaks ([code]TryllNative.get_protocol_version()[/code]).
static func protocol_version() -> int:
	return TryllNative.get_protocol_version()


## True when a release stamped [constant VERSION] (it is not [constant UNSTAMPED]).
static func is_stamped() -> bool:
	return VERSION != UNSTAMPED
