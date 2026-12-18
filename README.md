# Vic

Victoria Vane als Desktop Mate: eine aristokratische Vampirin, die auf deinem Windows-Desktop schwebt.
Godot 4.4.1, eigenes Projekt, viele Muster aus Fey übernommen (siehe `docs/decisions.md`).

## Stand

Grundgerüst: Vic schwebt als transparentes Overlay über allen Monitoren, driftet langsam herum,
lässt Klicks überall durch außer auf sich selbst und lässt sich mit der linken Maustaste greifen
und auf jeden Monitor ziehen. Beenden über das Tray-Symbol (rosa Punkt). Gehirn: Gemma 4 12B lokal, Text rein
über "Mit Vic reden" (Rechtsklick auf Vic oder Tray), Antwort als Sprechblase. Noch keine Stimme.

## Erster Start auf Windows

```bat
git submodule update --init
powershell -ExecutionPolicy Bypass -File tools\fetch-godot.ps1
os_bridge\vicos\build.cmd
os_bridge\vicbrain\build.cmd
tools\sync-model.cmd
powershell -ExecutionPolicy Bypass -File tools\fetch-llama.ps1
tools\run-vic.cmd
```

1. `git submodule update --init` holt godot-cpp (gepinnt auf `godot-4.4.1-stable`).
2. `fetch-godot.ps1` lädt Godot 4.4.1 nach `tools\godot\` (nicht in git).
3. `build.cmd` baut VicOS (Klick-Durchlass, kein Taskleisten-Eintrag). Braucht MSVC und `py -m pip install scons`.
   Ohne VicOS läuft Vic auch, fängt dann aber alle Klicks auf dem Desktop ab.
4. `sync-model.cmd` kopiert das aktuelle Modell aus `%USERPROFILE%\Cowork\Projects\Vic\Victoria-Vane.vrm`
   nach `character\model\` und importiert es. Ohne Modell erscheint eine rosa Kapsel als Platzhalter.
5. `vicbrain\build.cmd` baut die Gehirn-Erweiterung (gleiches Werkzeug wie VicOS). `fetch-llama.ps1` lädt die
   llama.cpp-DLLs b10621 (Vulkan) nach `tools\llama\` und prüft die SHA-256. Kein Server, alles läuft in Vic. Das Modell
   `gemma-4-12B-it-Q4_K_M.gguf` sucht Vic in `%USERPROFILE%\Cowork\Projects\Vic\brain\` und
   `...\brain-test\models\`, oder dort, wo `model=` in `%APPDATA%\Vic\brain.cfg` hinzeigt. Fehlt eins von
   beiden, schwebt Vic trotzdem, das Chatfenster sagt dann, was fehlt.
6. `run-vic.cmd` startet Vic auf D3D12. Editor nur über `tools\open-editor.cmd`.

## Modell tauschen

Neue VRM in den Arbeitsordner legen, `tools\sync-model.cmd` erneut ausführen. Der Code misst Größe
und Fußpunkt beim Laden und nutzt nur humanoide Knochennamen; Ohrknochen und Blinzel-Shape sind
optional. Vertrag steht in `character/model_loader.gd`.

## Tests

```bash
godot --headless --path . res://tests/smoke_test.tscn   # Exit 0 = bestanden
godot --headless --path . res://tests/brain_test.tscn   # Gehirn ohne Modell (Prompt, Sperre, Antwortschleife)
```

Mit Modell (nur wenn die GPU frei ist): `tools\brain-eval.cmd <scenarios.json> <ausgabe-ordner>` fährt den Testsatz
des Gehirn-Tests einmal ohne und einmal mit blockierender Sperre und druckt den Vergleich.

`tests/preview_capture.tscn` rendert Vic einmal als PNG (für Cloud-Container mit Xvfb).
