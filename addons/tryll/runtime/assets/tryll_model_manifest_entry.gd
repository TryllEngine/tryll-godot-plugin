# Copyright (c) 2026 Tryll. All Rights Reserved.
# SPDX-License-Identifier: LicenseRef-Tryll
@tool
@icon("res://addons/tryll/icons/tryll_manifest.svg")
class_name TryllModelManifestEntry
extends Resource
## One model registered in the project's [TryllModelManifest].
##
## A thin cache of catalog facts (type, engine, languages) plus the project's own choices
## (registration tier, memory placement, hotword bias). The Model Manager writes entries through
## [method TryllModelManifest.set_entry]; edit them by hand only with care.

## Not part of this project's build (the default for unlisted models).
const REGISTRATION_NONE := 0
## Usable in the editor, but stripped from the exported game.
const REGISTRATION_EXPERIMENTAL := 1
## Shipped in the exported game.
const REGISTRATION_PRODUCTION := 2

## Model catalog name.
@export var model_name: String = ""
## Catalog model type: "language", "embedding", "stt", "tts" or "vad" (for type-filtered pickers).
@export var model_type: String = ""
## Build selection: Experimental = editor only, Production = shipped in the exported game.
@export_enum("None:0", "Experimental:1", "Production:2") var registration: int = REGISTRATION_NONE
## Engine that runs this model, cached from the catalog when the model was registered (the session's engine set is built from it before any catalog round trip).
@export_enum("Mock:0", "LlamaCpp:1", "OnnxGenAI:2", "WindowsML:3", "OpenVino:4", "TensorRtLlm:5", "SherpaOnnx:6", "OnnxRuntime:7") var engine: int = 1
## Where this model's weights should live. Always a hint: a machine that cannot honour it loads the model the other way and reports what it did.
@export_enum("Auto:0", "Ram:1", "Vram:2") var placement: int = 0
## Hotword biasing on an STT model. Default follows the server catalog; Off makes a hotwords lexicon fail with HotwordBiasDisabled; On always biases.
@export_enum("Default:0", "Off:1", "On:2") var hotwords: int = 0
## BCP-47 primary language subtags this model declares, cached from the catalog. Empty = undeclared, not "supports nothing".
@export var languages: PackedStringArray = PackedStringArray()


## Copy of this entry (languages copied too).
func clone() -> TryllModelManifestEntry:
	var copy := TryllModelManifestEntry.new()
	copy.resource_name = resource_name
	copy.model_name = model_name
	copy.model_type = model_type
	copy.registration = registration
	copy.engine = engine
	copy.placement = placement
	copy.hotwords = hotwords
	copy.languages = PackedStringArray(languages)
	return copy
