# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_lip_sync.svg")
class_name TryllVisemePose
extends Resource
## The face pose of one viseme for [TryllLipSync]: blend-shape channel weights.
##
## [member viseme] is one of the 15 Oculus visemes the server sends ([code]TryllEnums.WIRE_VISEME_*[/code]);
## [member channels] maps blend-shape names (the ARKit channels, for example [code]jawOpen[/code]) to their weight
## at full strength (0..1). [method TryllLipSync.build_default_oculus_arkit_map] gives the default table.

## Which viseme this pose is for.
@export_enum("sil:0", "PP:1", "FF:2", "TH:3", "DD:4", "kk:5", "CH:6", "SS:7", "nn:8", "RR:9", "aa:10", "E:11", "ih:12", "oh:13", "ou:14") var viseme: int = 0
## Blend-shape channel name -> weight at full strength (0..1).
@export var channels: Dictionary[String, float] = {}


## A pose for [param p_viseme] with [param p_channels] (channel name -> weight).
static func make(p_viseme: int, p_channels: Dictionary = {}) -> TryllVisemePose:
	var pose := TryllVisemePose.new()
	pose.viseme = p_viseme
	for key: Variant in p_channels:
		pose.channels[str(key)] = float(p_channels[key])
	return pose
