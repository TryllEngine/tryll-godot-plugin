# Tryll — Godot addon

Godot 4 addon for the Tryll on-device SLM inference server: language models, speech-to-text and
text-to-speech running on the player's own machine. It has three layers:

- **Native** — the GDExtension `tryll_godot` in `bin/` (C++ on godot-cpp, linked with the Tryll C++
  client library): threads, the wire connection, the server process, audio conversion, the typed
  node params (`Tryll<Node>Params`) and the `TryllNative*` classes.
- **Runtime** — GDScript under `runtime/`, used by games and the editor: the `TryllClient`
  autoload (`TryllClientNode`), the `TryllAgent`, `TryllVoiceInput`, `TryllSpeaker` and
  `TryllLipSync` nodes, and the `TryllWorkflow` and `TryllVoiceProfile` resources.
- **Editor** — GDScript under `editor/`: Chat, Model Manager, Memory, Knowledge, Agent Log,
  Dialog Lab and Workflow Graph docks, the Welcome and Settings windows, inspectors and the export
  plugin. Everything is under **Project > Tools > Tryll** (and the **Tryll** toolbar menu).

The Tryll server is not inside this addon: the Welcome window downloads the server build this
addon was released with, the first time you accept the licence.

## Using an AI coding agent?

Attach **`AGENTS.md`** (next to this file) to your agent's context — Claude Code, Cursor,
Copilot, Codex, or similar. It is a compact primer on Tryll's mental model plus a map into the
full documentation, and it heads off the mistakes agents make by assuming Tryll works like a
cloud LLM SDK. Agents that index the docs directly can start from
<https://docs.tryllengine.com/v0.11/llms.txt>.

## Requirements

- **Godot 4.6** or later (tested on 4.7.2).
- **Windows x64**. The GDExtension and the server are Windows x64 only.
- **~5 GB free disk** and internet to fetch the server and models once, through the Welcome
  window and the Model Manager (the server never downloads a missing model for you).

## Installation

1. Copy this folder into your project as `addons/tryll/`:

   ```
   <YourProject>/
   ├── project.godot
   ├── addons/
   │   └── tryll/            ← this folder (plugin.cfg, tryll.gdextension, bin/, runtime/, editor/)
   └── TryllStorage/         ← storage root (knowledge files, voices, downloaded models)
   ```

2. Open the project. Godot loads the GDExtension; restart the editor once if it asks.
3. **Project > Project Settings > Plugins**: enable **Tryll**. Enabling it adds the autoload
   `TryllClient` (`res://addons/tryll/runtime/client/tryll_client.gd`).
4. **Project > Tools > Tryll > Welcome**: accept the Tryll Runtime Licence and install the server.
   The server goes into a per-user cache shared with the Unity and Unreal plugins of the same
   version. In the editor, the server starts only after the licence is accepted; headless runs
   and exported games are not gated.
5. **Project > Tools > Tryll > Model Manager**: download the models your workflows use.

Add to your project's `.gitignore` if you prefer not to commit model weights:

```gitignore
/TryllStorage/models/
```

## Quick start

1. Add a `TryllAgent` node to a scene.
2. Assign a `TryllWorkflow` to **Workflow** (**New Resource > TryllWorkflow**, then edit the
   graph in the Inspector or in **Project > Tools > Tryll > Workflow Graph**).
3. Keep **Auto Create On Connect** on.
4. Connect `answer_text` and `turn_complete`.
5. Start the session from code: `TryllClientNode.get_instance().start_session()` connects and
   creates the session (or turn on `tryll/runtime/auto_start_session`, off by default).
   `tryll/server/auto_launch` (on by default) only starts the server process; it does not
   connect or create a session.
6. Call `$TryllAgent.send_message("Hello!")` to drive a turn.

Always reach the client with `TryllClientNode.get_instance()`, not through the autoload name.
Methods that return `TryllReply` or `TryllError` are awaitable.

Full walkthrough:
https://docs.tryllengine.com/v0.11/getting-started/first-inference-godot.html

## Settings

Every setting is a `ProjectSettings` key under `tryll/` (**Project > Tools > Tryll > Settings**):
server auto-launch and llama.cpp backend, host and port (the known port is 9100), connection
timeouts, telemetry group and level, storage folder, save folder, custom models catalog, session
language and text provider, Lingotion voices. The editor, a game run from the editor and an
exported game read the same keys with the same defaults.

## Server auto-launch

With `tryll/server/auto_launch` on, the game (and the editor's tools) start the server
themselves. The editor and a game run from it share one server on the known port: whoever starts
first spawns it, the other reuses it, and it exits on its own 60 seconds after the last client
left. The launcher passes `--mode client-dev`, the project name and folder, `--storage-root` and
the telemetry level. An exported game launches `--mode client-prod` from `Server/` next to its
executable and passes no telemetry level.

## Storage root

Authored paths (knowledge files, canned responses, voice reference clips, hotword lists) are
relative to the storage root, `tryll/storage/data_folder` (default `TryllStorage`, a folder of
its own inside the project, never under `addons/`). The addon keeps a `.gdignore` in it, so Godot
does not import model files.

When you export a game, the Tryll export plugin copies the server into `<export dir>/Server/`
and the storage root into `<export dir>/Tryll/`, with only the models your
`tryll_model_manifest.tres` marks as Production.

## Model downloading

The server never auto-downloads a missing model. Acquire models before creating an agent — in the
**Model Manager**, or with `TryllClientNode.get_instance().request_download_model(model_name)` at
run time. Creating an agent whose graph references a model that is not on disk fails fast with
`GraphCompilationFailed`. In the editor, downloads land under `TryllStorage/models/`.

## Developing from source (monorepo)

In the Tryll monorepo the addon has no DLLs until you build the GDExtension once:

```bat
cd tryll\clients\godot
cmake --preset template-debug
cmake --build --preset template-debug
```

`.Server/Default` and `.Server/Release` are links to the repo's server builds. See
`docs/dev/client-godot-architecture.md` in the repo.
