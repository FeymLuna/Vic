# CLAUDE.md: Vic (Victoria Vane)

Desktop Mate: Victoria Vane, aristokratische Vampirin, schwebt als 3D-Figur (VRM) auf Feyms Windows-Desktop.
Eigenes Projekt. Muster aus FeymLuna/Fey dürfen übernommen werden, Code wird neu geschrieben, kein 1 zu 1.

**Jede Session: diese Datei zuerst lesen und aktuell halten.**

## Feste Regeln

- **Vic auf Feyms Rechner bleibt AUS** (Feym, 2026-12-18): nur bauen; starten nur im absoluten Notfall und
  sofort wieder beenden. Nur selbst gestartete Prozesse beenden. Testen im Container (Smoke-Test, Renders).

- Sprache mit Feym: Deutsch, Du-Form, keine Gedankenstriche (auch nicht in Docs, Commits, PRs).
- Code, Kommentare, Commit-Messages: Englisch. Docs (README, decisions): Deutsch.
- Lokaler Klon `C:\Users\monds\Code\Vic` muss aktuell bleiben: nach jedem Push oder Merge nachziehen, nur
  Fast-Forward, lokale ungepushte Änderungen nie überschreiben, bei Abweichung Feym fragen.
- Dateien, die nicht ins Repo gehören (Modell, Renders, Audio): `C:\Users\monds\Cowork\Projects\Vic`.
- Auf Branch arbeiten, PR öffnen, nicht selbst mergen.
- Gehirn: Gemma 4 12B **im Prozess** über die Erweiterung VicBrain (V-012, Feym 2026-12-18: kein Server, kein
  Socket). Erst standalone, Remote erst später, wenn es sich bewährt hat. Vic schwebt (steht nicht).
- Keine Modelle, keine VRM, keine privaten Dateien ins Repo (öffentlich). Feyms Testaufnahmen bleiben in
  `Cowork\Projects\Vic\brain-test\`.

## Architektur (Stand v0.1)

- Godot **4.4.1-stable** gepinnt (V-001), Forward+ auf **D3D12** (V-002), 2x MSAA, max 60 fps.
- `core/overlay/overlay_manager.gd`: ein transparentes Overlay pro Monitor, 1 px unter Monitorgröße,
  Klick-Durchlass außer über Vic, Hotplug-Poll, fps folgt Vics Monitor (Mixed-Hz) (V-003).
- **Welt in Metern** (`OverlayManager.PX_PER_M`, px_to_world/world_to_px), sonst stimmt die Federphysik nicht (V-010).
- `character/vic.gd`: Figur. Zustand in Desktop-Pixeln (`pos` = Punkt unter den Füßen). Schweben, Drift,
  Greifen/Ziehen, Klick-Hülle aus dem Skelett (V-006), Federn mit weltfestem Zentrum (V-010).
- `character/model_loader.gd`: lädt `res://character/model/Victoria-Vane.vrm`, misst Größe, Platzhalter
  wenn es fehlt. Das VRM ist **nicht** in git (V-004), `tools/sync-model.cmd` holt es.
- `os_bridge/os_bridge.gd` (Autoload `OSBridge`): einzige Stelle für Win32, Mock ohne DLL.
  `os_bridge/vicos/`: C++ GDExtension (godot-cpp Submodul), Build `os_bridge/vicos/build.cmd` (V-005).
- `ui/tray.gd`: Menü "Mit Vic reden" / "Vic beenden" über Tray-Symbol und Rechtsklick auf Vic (V-011).
- `os_bridge/vicbrain/`: C++ GDExtension `VicBrain`, lädt die llama.cpp-b10621-DLLs zur Laufzeit (nur Header im
  Repo), Worker-Thread, `poll()`-Ereignisse, Abbruch per Job-ID, KV-Prefix-Wiederverwendung. Build `build.cmd`.
- `core/brain/`: Gehirn (V-012 bis V-014). `local_llm.gd` lädt das Modell über VicBrain und streamt Antworten
  (Zustände off/missing/starting/ready/failed), `gemma_prompt.gd` baut das Gemma-4-Format ohne eigenes BOS, `reply_stream.gd` macht daraus
  Stimmungs-Tag plus saubere Sätze, `repetition_guard.gd` zählt Kopien und Krückenwörter (Standard `guard_mode=observe`, blockiert nichts; `block` sperrt, V-014), `brain.gd` hält
  Verlauf und Wiederholungsschleife. Einstellungen in `user://brain.cfg` (VRAM: `gpu_layers`, `kv_type`).
  Persona: `character/persona/system_prompt.md` (Feyms brain-test v2, unverändert) + `voice_lines.json`.
- `ui/chat_box.gd` (fokussierbares Eingabefenster, Status auf Deutsch), `ui/speech_bubble.gd` (Sprechblase
  über ihr, Satz für Satz). `vic.gd` speichert die Stimmung (`set_mood`), reagiert aber noch nicht darauf.
- Skripte per `preload` verdrahten, **kein `class_name` als Typ in Laufzeitcode**: der globale Klassen-Cache
  existiert erst nach Editor/--import, ein frischer Start scheiterte daran (Parse-Fehler, 2026-12-18).
- Verbotsliste (Code-Review-Kriterium): kein SetWindowsHookEx, kein SendInput/keybd_event/mouse_event, kein
  ReadProcessMemory, keine Audio-Aufnahme, keine Netzwerk-APIs (gilt ohne Ausnahme, auch fürs Gehirn).

## Toolchain

- Godot: `tools\fetch-godot.ps1` lädt 4.4.1 nach `tools\godot\`. Editor nur über `tools\open-editor.cmd`,
  Start über `tools\run-vic.cmd` (erzwingt D3D12).
- Import auf Windows mit GPU (`--import` ohne `--headless`), headless zerlegt Texturen (Dummy-Renderer).
- Cloud-Container: Linux-Godot 4.4.1 headless für `tests/smoke_test.tscn`; Sichtprüfung mit
  `xvfb-run ... --rendering-method gl_compatibility res://tests/preview_capture.tscn`. VicOS lässt sich dort mit
  MinGW kompilieren (`scons platform=windows use_mingw=yes`), nur als Compile-Check.

- Gehirn-Tests im Container: `tests/brain_test.tscn` (ohne Modell, mit Fakes), `tests/brain_live_test.tscn` mit
  VicBrain + echtem llama.cpp (`VIC_TEST_LLAMA_LIB` = Ordner mit libllama.so, `VIC_TEST_MODEL`; im Container
  llama.cpp b10621 als CPU-Build mit `-DBUILD_SHARED_LIBS=ON` plus ein Spielzeugmodell mit Gemmas Tokenizer,
  gebaut aus `models/ggml-vocab-gemma-4.gguf`). VicBrain für Linux: `scons platform=linux` in os_bridge/vicbrain. `tests/guard_replay.gd` spielt aufgezeichnete Antworten durch die Sperre.
  Auf Feyms Rechner: `tools\fetch-llama.ps1` (SHA-256 gepinnt), A/B mit `tools\brain-eval.cmd`.

## Offen

- Feyms Bestätigung der Annahmen V-001 bis V-004.
- Windows-Test 2026-12-18: Transparenz, Klick-Durchlass, Ziehen ok. Kritik: "starre Puppe" (Federn jetzt
  gefixt, V-010; Körper braucht echte Animationsclips), heller Saum an der Silhouette (Hypothese in decisions).
- Ziel laut Feym: deutlich höhere Production Quality als Fey.
- Gehirn: Sperre beobachtet nur; ob und was blockiert wird, entscheidet Feym nach echten Gesprächen (Log `user://logs/brain.jsonl`); VRAM mit Render und
  Stimme zusammen ungemessen; Stimmung steuert noch keine Körpersprache; Verlauf nur pro Sitzung.
- Vollbild-Apps: Vic soll ausweichen statt sich zu verstecken (Fey D-041), noch nicht gebaut.
- Modell-Befunde: V-007 (v0.2), V-008 (v0.3), V-009 (v0.4, aktuell).
