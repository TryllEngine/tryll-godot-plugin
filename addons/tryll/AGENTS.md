# Tryll Engine (Godot) — context for AI coding agents

**Tryll plugin version:** 0.11.0

You are looking at the Tryll addon for Godot 4.6+. This file is a **map, not a manual** — it
gives you the mental model and the gotchas, then points at the full docs. Fetch a linked page
whenever you need detail; do not guess an API from its name.

- Full docs index for agents: **<https://docs.tryllengine.com/v0.11/llms.txt>**
- Every page below is also available as clean Markdown by swapping `.html` → `.md`.
- Every Tryll class has a class reference in the Godot editor (**Search Help**, or Ctrl+click a
  class name): the addon documents each `class_name` script and each native class there.
- **If this file and the docs disagree, the docs win.** This file ships frozen inside the
  addon; the site tracks the current release.

---

## What Tryll is

Tryll runs **small language models on the player's own machine**. A C++ TCP server
(`tryll_server.exe`, installed by the addon's Welcome window, or next to an exported game in
`Server/`) hosts the models; your GDScript drives it through this addon over a binary
FlatBuffers protocol. No cloud API, no API keys, no per-token cost, works offline. Windows x64 only.

The practical consequences: models are **files that must exist on disk** before use, VRAM
and RAM are **your budget to manage**, and the models are **small** (1–8 B) — they need
tighter prompting and guardrails than a frontier cloud model.

## The mental model

A Tryll **agent is not a prompt.** It is a **workflow graph** of typed nodes, authored
once and re-walked on every user turn.

- A **graph** = a set of named **nodes** + a **start node**.
- Each node has **typed params** (`TryllGenerateParams`, `TryllBranchParams`, … all
  `TryllNodeParams` resources) carrying both its config *and* its exit wiring. Exits are plain
  string properties on the params: `default_exit`, `then_exit`, `triggered_exit`, … An empty
  string means **END**. There is no separate routes/edges array.
- Nodes pass values through **slots** — a per-turn blackboard. A producing node writes a
  slot; `input` selects which slot a downstream node reads. `user_message` is the reserved
  implicit input slot. Mustache templates address slots as `{{slot.<name>}}`.
- `send` decides whether a slot's text goes to the client (`None` / `Whole` / `Streamed`);
  `history_role` decides whether it replays as dialogue history on later turns.

Property names are the schema's field names (snake_case), the same as on the wire.

Read these two pages before writing any graph:

- <https://docs.tryllengine.com/v0.11/concepts/workflows-graphs-nodes.md>
- <https://docs.tryllengine.com/v0.11/concepts/slots-and-inter-node-value-passing.md>

## Things that differ from cloud LLM SDKs

These are the mistakes an agent makes by pattern-matching on OpenAI/Anthropic SDKs.

1. **Models are never auto-downloaded.** Acquire a model first — the editor **Model Manager**
   dock (**Project > Tools > Tryll > Model Manager**), or
   `TryllClientNode.get_instance().request_download_model(name)` at run time. Creating an agent
   whose graph references an absent model fails fast with `GraphCompilationFailed`. This applies
   to the voice profile's TTS model too. In the editor, downloads land under the project's
   **TryllStorage/models/** folder, not inside the addon.
2. **A session is mandatory and one-shot.** `open_connection()` only connects; a session must
   then be created (`create_session(...)`) before anything else, or requests are rejected with
   `SessionNotReady`. `start_session()` does both steps (connect, then create the session from
   the project settings). `tryll/runtime/auto_start_session` (off by default) calls it at
   start-up. `tryll/server/auto_launch` only starts the server process; it does not connect.
   `connect` / `disconnect` are Godot `Object` methods, which is why the client's are named
   `open_connection` / `close_connection`.
3. **Results are awaited, not returned.** Every request returns at once; its result arrives
   later. Methods that return `TryllReply` (`.error`, `.value`) or `TryllError` are awaitable
   (`var reply: TryllReply = await client.request_list_models()`), and nothing throws. Check
   `reply.is_ok()` / `error.is_ok()`. Every signal and result arrives on the main thread.
4. **Reach the client with `TryllClientNode.get_instance()`.** The autoload is named
   `TryllClient`, but scripts that use the global name do not parse in a project without the
   autoload. There is one client per process; the editor's tools have their own.
5. **There is no `stream: bool`.** Use `send` and `history_role` (see above).
6. **Never hand-translate node type numbers.** Build graphs with `TryllGraphBuilder.add_node("Generate", ...)`
   or the params classes, never with raw union numbers.
7. **Some params are structural** — fixed for the agent's lifetime. Changing one at run time
   is rejected with `ParamNotMutable`. Rebuild the agent instead.
8. **Storage is usually a relative file path**, not a wire call. Node params like
   `string_storage` / `embedded_string_storage` accept a path resolved against the storage root
   (`tryll/storage/data_folder`, default `TryllStorage`, a folder of its own inside the project,
   never under `addons/`; an exported game uses `Tryll/` next to its executable). Prefer this
   over creating storages over the wire.
9. **Turns are cancellable and pausable, not fire-and-forget.** A turn can pause between nodes
   (tool calls, `Pause` node) and **something must resume it**. A pause holds the turn open:
   the agent stays busy until `resume()`, `cancel()`, or the pause's timeout ends it. The
   `TryllAgent` node queues one line meanwhile (`message_queued`). If a workflow contains a
   `Pause` node or a pausing `ToolCall` disposition, connect `paused` and call `resume()`, or
   `register_tool()` a handler for every tool in the batch (which resumes on its own).
   `Pause.pause_timeout_ms` `0` (the default) waits forever; with a timeout, `timeout_exit`
   continues the graph, and an empty `timeout_exit` ends the turn with `PauseTimedOut`.
10. **A speaking workflow needs a voice.** A graph with a `Speak` or `GenerateAndSpeak` node
    cannot create an agent without a `TryllVoiceProfile` on the `TryllAgent` node
    (`AgentVoiceRequired`). The voice lives on the node, not in the workflow.

## Godot API map

| You want to… | Use |
|---|---|
| Connect / own the session | `TryllClientNode.get_instance()` (the `TryllClient` autoload) |
| Run an agent in a scene | `TryllAgent` node |
| Author a graph as a resource | `TryllWorkflow` (**New Resource > TryllWorkflow**; edit in the Inspector or the Workflow Graph dock) |
| Build a graph in code | `TryllGraphBuilder` (`add_node(type, name, props)`, `set_start_node`, `build`) |
| An agent that outlives a node | `client.request_create_agent(graph, options)` → `TryllAgentHandle` |
| Configure host/port/auto-launch/llama.cpp backend/storage root | `tryll/` project settings (**Project > Tools > Tryll > Settings**), read with `TryllSettings` |
| Give an agent a voice (required when a node speaks) | `TryllVoiceProfile` resource on `TryllAgent.voice`; run time `set_voice` / `set_delivery_mode` |
| Play streamed TTS audio | `TryllSpeaker` node (an `AudioStreamPlayer` with an `AudioStreamGenerator`) |
| Move a face's mouth with the TTS voice | `TryllLipSync` node (the voice profile needs `emit_visemes`) |
| Capture mic → speech-to-text | `TryllVoiceInput` node (`begin_utterance` / `end_utterance`) |
| Read/write per-agent variables | `$TryllAgent.agent.variables` (`TryllAgentVariables`: `set_int`, `get_string`, …) |
| Resolve localized prompt Text IDs | `tryll/language/text_provider` (a `TryllTextProvider` resource: JSON files or `TranslationServer`) |
| Mutable knowledge bases, game-memory saves | `client.ensure_mutable_kb(...)` → `TryllMutableKb`; `save_game_memory` / `load_game_memory` |

Key members — see the reference pages for exact signatures:

- `TryllClientNode` — `start_session()`, `open_connection()`, `create_session(...)`,
  `close_connection()`, `is_session_ready()`, `request_download_model()`, `request_load_model()`,
  `request_list_models()`, `request_get_memory_consumption()`, `request_create_agent()`;
  signals `connection_changed`, `create_session_complete`, `download_progress`, `error`,
  `tool_call`, `paused`.
- `TryllAgent` — exported `workflow`, `voice`, `variable_overrides`, `auto_create_on_connect`,
  `maintain_dialogue_history`, `speaker`; methods `create_agent()`, `send_message(text)`,
  `cancel()`, `resume()`, `change_params()`, `register_tool(name, handler)`,
  `append_interactions()`, `export_dialog()`, `destroy_agent()`; signals `answer_text`,
  `turn_complete`, `agent_created`, `error`, `tool_call`, `paused`, `message_queued`.
- A tool handler is a `Callable` taking a `TryllToolCall` and returning the result `String`:
  `agent.register_tool("open_gate", func(call: TryllToolCall) -> String: return "opened")`.
- Node params are per-node resources: `TryllGenerateParams`, `TryllRetrieveParams`,
  `TryllBranchParams`, … all deriving from `TryllNodeParams`. Optional fields have an
  `override_<field>` switch; `TryllGraphBuilder.add_node` turns it on when you set the field.
- **Note:** Unity uses `AddGenerate(...)` and Unreal `AddGenerateNode(...)`; Godot uses
  `add_node("Generate", ...)`. Do not copy names across engines.

Shape of a minimal integration:

1. **Project > Tools > Tryll > Welcome**: accept the licence and install the server. Keep
   `tryll/server/auto_launch` on for local development.
2. Add a `TryllAgent` node; assign a `TryllWorkflow`; keep **Auto Create On Connect** on.
3. Connect `answer_text` and `turn_complete`.
4. `TryllClientNode.get_instance().start_session()` on start-up (connects and creates the
   session), or turn on `tryll/runtime/auto_start_session`.
5. `$TryllAgent.send_message("…")` to drive a turn.

In the editor, the server starts only after the person accepts the Tryll Runtime Licence in
**Project > Tools > Tryll > Welcome**. Until then a start fails with "Accept the Tryll Runtime
Licence in the Tryll Welcome window first." Headless runs and exported games are not gated.

Full walkthrough: <https://docs.tryllengine.com/v0.11/getting-started/first-inference-godot.md>

## Where to look for what

| Question | Page |
|---|---|
| What does this term mean? | [glossary](https://docs.tryllengine.com/v0.11/reference/glossary.md) |
| Which node do I need? | [nodes index](https://docs.tryllengine.com/v0.11/reference/nodes/index.md) |
| What params does node X take? | `reference/nodes/<node>.md` |
| Every field on agent creation | [agent-parameters](https://docs.tryllengine.com/v0.11/reference/agent-parameters.md) |
| What does this error code mean? | [error-codes](https://docs.tryllengine.com/v0.11/reference/error-codes.md) |
| Simplest working graph | [build a chat agent](https://docs.tryllengine.com/v0.11/how-to/build-chat-agent-with-graph.md) |
| Answer from my own data (RAG) | [create a RAG assistant](https://docs.tryllengine.com/v0.11/how-to/create-simple-rag-assistant.md) |
| Give an NPC a voice | [add voice output](https://docs.tryllengine.com/v0.11/how-to/add-voice-to-an-agent.md) |
| Lip-sync a speaking character | [add lip sync](https://docs.tryllengine.com/v0.11/how-to/add-lip-sync-to-a-character.md) |
| Let the model call game code | [tool calls](https://docs.tryllengine.com/v0.11/how-to/define-and-handle-tool-calls.md) |
| Which model for tool calls | [compare tool-call models](https://docs.tryllengine.com/v0.11/how-to/compare-tool-call-models.md) |
| Feed game state into prompts | [drive prompts from game state](https://docs.tryllengine.com/v0.11/how-to/drive-prompts-and-retrieval-from-game-state.md) |
| Force JSON / structured output | [constrain with a grammar](https://docs.tryllengine.com/v0.11/how-to/constrain-output-with-a-grammar.md) |
| RAM / VRAM cost | [estimate memory footprint](https://docs.tryllengine.com/v0.11/how-to/estimate-memory-footprint.md) |
| Godot API details | [Godot client API](https://docs.tryllengine.com/v0.11/reference/client-api/godot/index.md) |

## Do not

- **Do not edit anything under `generated/`.** `generated/tryll_node_schema.json` is produced
  from the wire schema, like the native params classes, and is overwritten by the next build.
- **Do not edit `bin/`.** Those are the compiled GDExtension libraries.
- Do not put the storage root under `addons/` or at the project root — use `TryllStorage/`.
  Model downloads and derived files are written there; the addon keeps a `.gdignore` in it so
  Godot does not import them.
- Do not call `TryllNative*` classes from game code when a runtime class covers the job; the
  native layer has no session rules, retries or queueing.
- Do not invent node types, param names, or exit names. Check the node reference page.
- Do not assume a model name is valid. List the catalog (`request_list_models()`) or check the
  Model Manager.
