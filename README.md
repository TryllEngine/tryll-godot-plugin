# Tryll for Godot

Tryll runs language, speech-to-text and text-to-speech models on the player's own machine, and
connects them to your game through workflow-driven agents. This is the Tryll addon for Godot,
version 0.11.0.

- **Godot:** 4.6 or newer (tested on 4.7.2)
- **Platform:** Windows x64 (the Tryll server is Windows-only today)
- **Docs:** https://docs.tryllengine.com/v0.11/getting-started/first-inference-godot.html

## Install

1. Download `TryllGodot-0.11.0-Godot4-Win64.zip` from the Releases page of this repository:
   https://github.com/TryllEngine/tryll-godot-plugin/releases/tag/v0.11.0
2. Unzip it and copy its `addons/tryll/` folder into your project, so that the project has
   `res://addons/tryll/plugin.cfg`.
3. Open the project in Godot. Godot loads the Tryll extension (`addons/tryll/bin/`); restart the
   editor once if it asks.
4. Open **Project > Project Settings > Plugins** and enable **Tryll**. This adds the autoload
   `TryllClient`.
5. Open **Project > Tools > Tryll > Welcome**. Accept the licence and click **Download server**.
   The server is downloaded once per version and shared by every project on the computer
   (`%LOCALAPPDATA%\Tryll\server\`). The editor starts the server only after you accept the
   licence.

No internet access during install? Download the server zip from the release page and use
**Install from zip…** in the same window.

## Update

Replace the `addons/tryll/` folder with the one of the newer release (close the editor first:
Godot keeps the extension DLLs open while it runs). The Welcome window then downloads the matching
server.

Always update the addon and the server together. The addon and the server must be the same
version; a mismatch is refused with error 5004 (`ProtocolVersionMismatch`).

## Data collection

Telemetry is part of the Tryll Runtime Licence and is always on in the editor. This addon sends one
anonymous event per server install, and the Tryll server sends its own telemetry. **Telemetry** in
the Welcome window opens the page that describes both: https://docs.tryllengine.com/v0.11/reference/telemetry.html.
A game you export sends none.

## Help and community

**Project > Tools > Tryll > Help & Community** has links to the documentation and the community.
Found a bug? See https://docs.tryllengine.com/v0.11/how-to/report-a-bug.html.

## How this release is made

This release is generated from Tryll's main repository by the release pipeline. The addon folder
holds the compiled extension, the GDScript runtime and editor tools, `README.md` and `AGENTS.md`
(a primer for AI coding agents).

## Licence

See [LICENSE.md](LICENSE.md), and `addons/tryll/THIRD_PARTY_NOTICES.md` for the third-party
libraries inside the extension.
