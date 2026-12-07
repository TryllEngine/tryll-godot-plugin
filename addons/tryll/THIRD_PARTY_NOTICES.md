# Third-party notices

The Tryll GDExtension in `bin/` (`tryll_godot.windows.template_*.x86_64.dll`) is statically linked with
the following third-party libraries. Each keeps its own licence; the full licence text is in the
`third-party-licenses/` folder next to this file.

| Component | Version | Licence | Text |
|---|---|---|---|
| godot-cpp (Godot C++ bindings) | 10.0.0-stable | MIT License | `third-party-licenses/godot-cpp.txt` |
| FlatBuffers (runtime library) | v24.3.25 | Apache License 2.0 | `third-party-licenses/flatbuffers.txt` |
| Asio (standalone) | 1.30.2 | Boost Software License 1.0 | `third-party-licenses/asio.txt` |
| spdlog | v1.14.1 | MIT License | `third-party-licenses/spdlog.txt` |
| {fmt} (bundled with spdlog) | 10.2.1 | MIT License | `third-party-licenses/fmt.txt` |

The GDScript files of the addon contain no third-party code.

The Tryll server is not part of this addon. The Welcome window downloads it (or a release puts it
in `.Server/Default/`), and it has its own notices, in `THIRD_PARTY_NOTICES.md` and the
`third-party-licenses/` folder next to `tryll_server.exe`.
