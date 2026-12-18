# Entscheidungslog Vic

Format: Was, Warum, Belege, Status. "Annahme" heißt: begründete Vorgabe, von Feym noch nicht bestätigt.

## V-001 Godot 4.4.1-stable gepinnt (Annahme)

**Was:** Engine-Version fest 4.4.1-stable, godot-cpp-Submodul auf Tag `godot-4.4.1-stable` (e4b7c25).
**Warum:** Vics Modell v0.2 ist mit 4.4.1 und VRM-Plugin 2.0.1 geprüft. Alle Fenster-, Transparenz- und
Klick-Durchlass-Erkenntnisse aus Fey (D-006, D-007, D-011) sind auf 4.4.1 gemessen. Ein Versionssprung
würde genau diese Messungen entwerten. Fey D-005: eine andere Editor-Version migriert project.godot und
den Import-Cache und hat dort das VRM-Rendering kaputt gemacht.
**Gegenargument:** 4.5/4.6 bringen Verbesserungen. Ein Wechsel ist möglich, dann aber als eigener Schritt
mit Neumessung der Overlay-Regeln.

## V-002 Forward+ auf D3D12, 2x MSAA, 60 fps Deckel (Annahme)

**Was:** `rendering_device/driver.windows="d3d12"`, Forward+, pro Overlay 2x MSAA, FXAA/TAA aus,
`Engine.max_fps` höchstens 60.
**Warum:** Fey D-006: unter Vulkan werden die Overlays auf Windows opak schwarz. Fey D-033: 2x MSAA und
60 fps reichen für eine langsam schwebende Figur und lassen Platz für das lokale LLM (Gemma 4 12B Q4_K_M
braucht rund 8 GB VRAM). Bewegung ist zeitbasiert, also sieht 60 fps nicht anders aus als 240.
**Alternative:** `gl_compatibility` (OpenGL), wie in Chattys Demo. Transparenz dort auf Windows nicht gemessen.

## V-003 Ein Vollmonitor-Overlay pro Bildschirm (Annahme)

**Was:** Pro Monitor ein randloses, transparentes, immer obenauf liegendes, nicht fokussierbares Fenster,
1 px kleiner als die nutzbare Fläche, alle teilen eine 3D-Welt, 1 Welteinheit = 1 Desktop-Pixel.
**Warum:** In Fey bewährt; Vic kann ohne Sonderfall über Monitorgrenzen gezogen werden und hängt zur
Hälfte auf beiden. Der folgende Viewport (kleines Fenster, das ihr folgt) spart GPU, braucht aber
Fenster-Verschieben pro Frame und Übergänge an Monitorgrenzen; das ist eine spätere Optimierung.
**Übernommene Regeln aus Fey:** Flags nur beim Erzeugen (#91588); 1 px unter Monitorgröße gegen DWM
Independent Flip (D-011); Alpha-0-Hintergrund; Unterfenster bekommen explizit die gemeinsame World3D.
**Monitore mit verschiedener Hz-Zahl:** `Engine.max_fps` folgt der Bildwiederholrate des Monitors, auf
dem Vic gerade ist; hängt sie über zwei Monitoren, gewinnt der schnellere. Mit dem 60-fps-Deckel greift das
erst, wenn ein Monitor unter 60 Hz läuft oder der Deckel angehoben wird (Konstante `FPS_CAP`). VSync ist pro
Fenster an.

## V-004 Das VRM liegt nicht im Repo (Annahme)

**Was:** `character/model/*.vrm` ist in `.gitignore`. `tools/sync-model.cmd` kopiert die aktuelle Datei aus
`%USERPROFILE%\Cowork\Projects\Vic\` (die neueste `Victoria-Vane*.vrm`) und importiert sie neu. Fehlt das Modell, zeigt die App eine Kapsel.
**Warum:** Das Modell wird parallel weiterbearbeitet (16,7 MB je Version, Binärdatei), Feyms Regel: was nicht
ins Repo gehört, liegt im Working Folder. Der Code kennt nur einen Pfad und einen kleinen Vertrag
(humanoide Knochennamen, optionale Extras), deshalb bricht ein Tausch nichts.
**Preis:** Cloud-Threads und CI sehen das Modell nicht automatisch; die Tests laufen dann mit Platzhalter.
Wenn das Modell final ist, kann es per Git LFS doch ins Repo.

## V-005 VicOS: minimale native Brücke

**Was:** C++-GDExtension `VicOS` mit genau vier Funktionen (Klick-Durchlass, Toolwindow-Stil,
Single-Instance-Mutex, Selbsttest). Zugriff nur über die Fassade `OSBridge` mit Mock.
**Warum:** Fey D-007: unter D3D12/DWM lassen `mouse_passthrough_polygon`/SetWindowRgn keine Klicks durch,
nur `WS_EX_TRANSPARENT | WS_EX_LAYERED`. Das geht nicht aus GDScript. Verbotsliste aus Fey gilt weiter
(keine Hooks, kein SendInput, keine Audio-Aufnahme, kein Netzwerk).
**Hinweis:** Ein MinGW-Build heißt `libvicos...dll`; `vicos.gdextension.in` erwartet den MSVC-Namen.

## V-006 Klick-Hülle aus dem Skelett

**Was:** Die Fläche, auf der Vic Klicks fängt, ist das Rechteck um die aktuellen Bildschirmpositionen von
Kopf, Händen, Hüfte und Füßen plus Polster (oben extra für Dutts und Ohren).
**Warum:** Folgt der Pose, ohne Annahmen über Mesh-Namen. Fey hatte ein festes Körperband und das Skelett
als offenen Punkt (#15).

## V-007 Modell v0.2: Befund beim Einbinden (nur notiert, nicht umgangen)

Gemessen 2026-12-18 im Container (glTF-JSON und Godot-Import):
- 88 Knochen, alle humanoiden Pflichtknochen da; Ohrknochen `VicEarBase/Tip_L/R` da.
- Shapes da: `Fcl_EYE_Close`, `VicSmirkL/R`, `VicBrowUpL/R`, `VicFang`, `VicBlush` (Blush nur binär).
- Spring Bones: 4 Ketten, 0 Collider.
- Materialien mit Alpha: BLEND bei EyeIris, EyeHighlight, FaceBrow, FaceEyelash, FaceEyeline (VRoid-Gesicht)
  und `Rose Cheeks`; MASK (Cutout 0.5) bei Body, FaceMouth, Face, EyeWhite. Alle 14 neuen Vic-Materialien
  außer `Rose Cheeks` sind OPAQUE.
- Die 15 neuen Materialien (Index 9 bis 23) haben **keine MToon-Erweiterung**; Godot importiert sie als
  `StandardMaterial3D` (PBR), das Fey-Gesicht als MToon. Licht wirkt deshalb auf Kleidung und Haare anders
  als auf das Gesicht.
- 171k Dreiecke (Fey 44,6k).

## V-008 Modell v0.3 eingebaut (2026-12-18)

Tausch nur über `tools/sync-model.cmd`, kein Code geändert. Smoke-Test grün, Render unter Xvfb korrekt.
Gemessen:
- 112 Knochen (v0.2: 88), alle Pflichtknochen und `VicEarBase/Tip_L/R` da. Die Ohren federn jetzt über
  `Vic_EarFlex_*` als Kinder von `VicEarTip`; Vics Ohr-Idle dreht Base/Tip und bleibt damit verträglich.
- 16 Spring-Ketten, 8 Collider (v0.2: 4 und 0): Dutts, Haare, Kragen, Ärmel, Rüschen, Ohrenden schwingen beim
  Schweben und Ziehen mit.
- 16 Materialien. Alpha: BLEND bei EyeHighlight, FaceBrow, FaceEyelash, FaceEyeline, `Rose Cheeks`; MASK bei Body,
  FaceMouth, Face, EyeWhite und `Victoria Garnet` (Iris, Cutout 0.45). Die 7 Vic-Materialien (Index 9 bis 15)
  haben weiter kein MToon und kommen als PBR an.
- `VicBlush` ist jetzt stufenlos: Morph plus UV-Verschiebung auf `Rose Cheeks`. godot-vrm backt beides in die
  Ausdrucks-Animation `VicBlush` (`textureTransformBinds`, setzt `uv1_offset`). Wer später nur den Morph setzt,
  bekommt keine Farbe; Blush also über die Ausdrucks-Animation steuern.
- Shape-Indizes haben sich verschoben; der Code löst Shapes nur über Namen auf.
- Größe: Hülle 137 x 355 px, praktisch gleich wie v0.2.

## V-009 Modell v0.4 eingebaut (2026-12-18)

Tausch über `tools/sync-model.cmd` (nimmt `Victoria-Vane-v04.vrm` als neueste Datei), kein Code geändert.
Smoke-Test grün, Render unter Xvfb korrekt, Hülle 138 x 356 px.
- **Alle 16 Materialien kommen jetzt als MToon an** (15 davon doppelseitig, `mtoon_cull_off`). Licht wirkt auf
  Kleidung, Haare und Gesicht gleich; der PBR-Bruch aus V-007/V-008 ist weg.
- Alpha unverändert zu v0.3 (BLEND: Gesichtsteile und `Rose Cheeks`, MASK: Haut, Gesicht, Augenweiß, Iris).
- 14 Collider (8 Kugeln plus 6 Kapseln an Unterarmen und Beinen), 16 Spring-Ketten, 112 Knochen.
- Blush: `Rose Cheeks` ist jetzt ein ShaderMaterial. godot-vrm backt den Texturversatz in die Ausdrucks-Animation
  `VicBlush` (`shader_parameter/_MainTex_ST`). Wenn Vic den Blush später über diese Animation steuert, darf die
  Kopplung aus Chattys `Victoria.gd` NICHT zusätzlich laufen, sonst wird der Versatz doppelt gesetzt.
- Lizenz-Metadaten: onlyAuthor, personalNonProfit, allowRedistribution=false, modification=prohibited. Bestätigt
  V-004: das VRM gehört nicht ins Repo.

## V-010 Welt in Metern, Federn im Weltraum (2026-12-18)

**Befund (Feym, erster Windows-Test):** Transparenz, Klick-Durchlass und Ziehen gehen, aber nichts schwingt,
"starre Puppe". Gemessen im Container: eine Haarspitze bewegte sich bei einem schnellen Ziehen um 3 mm.
**Ursachen:**
1. godot-vrm rechnet die Federn im Raum des Skeletts, wenn das Modell kein Zentrum setzt. Bewegt sich die
   ganze Figur (Schweben, Drift, Ziehen), bewegt sich das Haar starr mit. Das war der Hauptgrund.
2. v0.1 rechnete 1 Welteinheit = 1 Pixel und skalierte das Modell ~194-fach. Schwerkraft und Trägheit der
   Federn sind in Metern definiert und wären damit ~194-fach zu schwach gewesen.
**Was:** Die 3D-Welt ist jetzt in Metern (`OverlayManager.PX_PER_M = 200`), die Kameras skalieren, das Modell
läuft mit Maßstab ~0,97. Vic setzt einen weltfesten Anker als Feder-Zentrum
(`default_springbone_center` + `override_springbone_center`).
**Beleg:** Smoke-Test zieht Vic in 0,25 s um 300 px: Haarspitze schwingt bis 0,81 m nach, kehrt ohne
Explosion zurück, nach 1,5 s unter 1 cm. `tests/motion_capture.tscn` rendert das als Bildstreifen.

## V-011 Ausschalter per Rechtsklick (2026-12-18)

Feym fand den Tray-Eintrag nicht. Rechtsklick auf Vic öffnet jetzt dasselbe Menü mit "Vic beenden".

## V-020 Gehirn: Gemma 4 12B im Prozess über llama.cpp (Feym, 2026-12-18)

**Entschieden (Feym, Karte 2026-12-18):** Gehirn im Prozess, kein lokaler Server. Vorher gebaut und verworfen:
llama-server als Kindprozess auf 127.0.0.1 (hätte eine Ausnahme von "keine Netzwerk-APIs" gebraucht).
**Was:** GDExtension `VicBrain` (`os_bridge/vicbrain/`). Sie linkt llama.cpp **nicht**, sondern lädt die offiziellen
Release-DLLs von llama.cpp b10621 (Vulkan, `tools\fetch-llama.ps1`, SHA-256 gepinnt) zur Laufzeit per
`LoadLibraryExW`/`GetProcAddress`; im Repo liegen nur die passenden Header (MIT, `include/`). Folgen:
- Build ohne Vulkan SDK und ohne llama.cpp-Build, gleicher Werkzeugsatz wie VicOS (MSVC + SCons + godot-cpp).
- Fehlt die Laufzeit, die Erweiterung oder das Modell, ist das ein Zustand ("missing") mit Klartext im Chatfenster,
  kein Ladefehler beim Start. Vic schwebt dann ohne Gehirn weiter.
- Alle 35 benutzten Funktionen sind in Feyms vorhandener `llama.dll`/`ggml.dll` exportiert (per PE-Exporttabelle
  geprüft). Header und DLLs müssen dieselbe Version haben, sonst passen die Strukturen nicht; deshalb der Pin.
Ein Worker-Thread lädt, liest den Prompt ein und sampelt; GDScript (`core/brain/local_llm.gd`) holt Ereignisse per
`poll()` ab, solange etwas läuft. Der Render-Thread wartet nie. Abbruch über Job-IDs (ein einfaches Flag würde von
der nächsten Anfrage zurückgesetzt, bevor der alte Job es sieht). KV-Prefix wird zwischen Zügen wiederverwendet;
dafür `swa_full=true` (voller Sliding-Window-Cache), sonst müsste Gemma bei jedem Zug das ganze Gespräch neu lesen.
Sampler-Kette wie llama.cpp selbst: Logit-Bias, DRY, top-k, top-p, min-p, Temperatur; der Prompt wird in die
Sampler-Historie gegeben, damit DRY auch ihn sieht.
**Preis:** Ein Absturz im Modellcode reißt Vic mit (bei Fey zweimal passiert, D-084/D-098, dort in der Stimme).
Kein Absturzschutz durch Prozessgrenze. Gegenmittel: die Release-DLLs sind dieselben, die im Gehirn-Test 204
Antworten ohne Absturz liefen.
**Zweiter Rechner (Feym, 2026-12-18):** erst standalone, eine ressourcensparende Remote-Variante später, wenn es sich
bewährt hat. Dafür wäre ein eigener Transport nötig (mit fester Bind-Adresse, Schlüssel, Firewall-Regel auf eine
Quelle, verschlüsselt); `brain.gd` hängt nur an der Schnittstelle von `local_llm.gd`, ein Remote-Transport kann sie
später ersetzen.
**VRAM:** gemessen 7,8 GB bei 8k Kontext, alle Schichten auf der GPU (Gehirn-Test, llama-server derselben Version).
`gpu_layers` in brain.cfg lässt Schichten auf der CPU; die Faustregel in der Vorlage (etwa 0,15 GB pro Schicht von 48)
ist hochgerechnet, nicht gemessen. `kv_type=q8_0` spart KV-Speicher. Was `swa_full` zusätzlich kostet, ist offen.

## V-021 Gemma-Format nach Googles Doku, ohne eigenes BOS

Gegengeprüft am 2026-12-18 (ai.google.dev Prompt-Formatting Gemma 4, Model Card google/gemma-4-12B-it, und das
Chat-Template im Tokenizer von llama.cpp): Turns `<|turn>ROLLE\n ... <turn|>`, Rollen system/user/model. Ohne
Thinking gibt Gemma 4 trotzdem einen leeren Thought-Block aus; der Prompt füllt ihn vor
(`<|channel>thought\n<channel|>`), genau wie das offizielle Template. Frühere Gedanken kommen nie zurück in den
Verlauf. Sampling laut Model Card: temp 1.0, top_p 0.95, top_k 64. **Korrektur zum Gehirn-Test:** das Testskript
schrieb `<bos>` selbst, der Server setzte es zusätzlich (`add_bos_token=true`); das Server-Log warnte bei jeder
Anfrage vor doppeltem BOS. Vic schreibt es nicht selbst, VicBrain tokenisiert mit `add_special`. Ob das doppelte BOS die Testergebnisse verzerrt hat,
ist offen.

## V-022 Sperre gegen kopierte Prompt-Sätze und Lieblingswörter

**Befund aus dem Gehirn-Test:** Gemma kopiert Beispielsätze wörtlich ("The room was just unusually quiet" in 3
von 4 langen Läufen, "I'm not going anywhere" mehrfach) und greift zu Krückenwörtern ("I suppose" 24 von 117).
**Stand 2026-12-18, Feym:** Standard ist **Beobachten** (`guard_mode="observe"` in `brain.cfg`). Begründung von
Feym: er hat noch nie mit Vic gesprochen und kann nicht beurteilen, was nervt; vorab wird kein Satz gesperrt, auch
"You're late." nicht. Im Beobachtungsmodus prüft die Sperre jeden Satz und zählt Kopien und Krückenwörter
(`user://logs/brain.jsonl`: `guard_hits`, `crutch`), blockiert aber nichts, drückt keine Wörter und lässt DRY aus.
Der Prompt ist wieder Feyms brain-test v2, unverändert. `guard_mode="block"` schaltet alles unten ein, wenn echte
Gespräche zeigen, dass es nötig ist; `off` schaltet die Sperre ganz ab. Das Gedankenstrich-Verbot ist keine
Sperre im Sinne dieses Eintrags und bleibt immer an.
**Was der Blockiermodus tut** (`core/brain/repetition_guard.gd`, Daten in `character/persona/voice_lines.json`):
1. (Verworfen: Prompt v3 mit "verbrauchten" Beispielen. Zurück auf v2.)
2. Vor dem Sampling: DRY-Sampler über den ganzen Kontext (bestraft lange Token-Folgen, die schon im Kontext stehen,
   Prompt eingeschlossen), plus negativer Logit-Bias auf Krückenwörter, die sie in den letzten 4 Antworten benutzt
   hat. Der Bias geht nur über Token-IDs, die nach dem Laden mit Gemmas eigenem Tokenizer aufgelöst werden, und nur, wenn das erste
   Token mindestens 60 % des Worts trägt. Grund: llama.cpp drückt bei String-Bias jedes Teil-Token; bei Gemmas
   Vokabular wäre "Tedious" = " Ted"+"ious" und "droll" = " d"+"roll", der Bias hätte jedes " d" getroffen.
3. Beim Streamen, Satz für Satz, bevor ihn jemand sieht: 5 Wörter am Stück aus einer geschützten Zeile (Bibel,
   alte Prompt-Beispiele) oder 6 Wörter am Stück aus ihren letzten 60 Antworten führen zum Abbruch. Die Antwort
   wird ab dem letzten akzeptierten Satz fortgesetzt (vorgefüllt im Model-Turn), die markanten Wörter des
   Treffers werden zusätzlich gedrückt. Höchstens 2 Versuche, dann endet die Antwort beim letzten sauberen Satz;
   kam gar keiner durch, schweigt sie demonstrativ ("...").
4. Gedächtnis über Sitzungen: nur Hashes ihrer 6-Gramme (`brain_fingerprints.bin`), kein Text. Fängt
   "Lieblingsantworten" über Neustarts hinweg, ohne zu speichern, was gesagt wurde.
**Belege:** Replay der 204 echten Antworten aus dem Gehirn-Test durch die Sperre (`tests/guard_replay.gd`):
v1 7 von 117 Antworten gestoppt (2 Bibel-Kopien, 5 Wiederholungen zwischen Durchläufen), v2 13 von 87 (10 Kopien,
davon 6 Mal "I'm not going anywhere", 3 Wiederholungen). Echtes llama.cpp im Prozess mit Testmodell:
siehe `tests/brain_live_test.tscn` (Krückenwort und Gedankenstrich mit Bias auf null). Ob Gemma danach genauso gut klingt, ist auf echter Hardware
offen: `tools\brain-eval.cmd` fährt den Testsatz einmal ohne und einmal mit Sperre.
**Preis (nur Blockiermodus):** Eine Wiederholung kostet einen neuen Anlauf ab dem letzten Satz (bei 55 Token/s typisch unter einer
Sekunde, nicht gemessen). Im Replay hätte jede 7. (v2) bis 17. (v1) Antwort einen Anlauf gebraucht.

## Offen: heller Saum an der Silhouette (Hypothese, nicht getestet)

Im Windows-Screenshot hat Vic einen hellen, gezackten Rand. Vermutung: Godot liefert Farbe mit geradem Alpha,
DWM erwartet vormultipliziertes Alpha; halbtransparente Kantenpixel (MSAA) werden dadurch aufgehellt. Prüfen
braucht einen kurzen Start unter Windows (A/B: MSAA aus vs. an). Erst wenn Feyms Rechner Luft hat.

## V-014 Körper über echte Mocap-Clips, nicht von Hand (2026-12-18)

**Entschieden (Feym):** Mixamo, Clips außerhalb des Repos. Bei Fey sind handgebaute Gesten gescheitert
(Fey D-047/D-048); deshalb gilt: **keine Körperanimation als handgesetzte Keyframes oder Ein-Achsen-Posen.**
**Was:** `character/body_animator.gd`. Ein AnimationPlayer im MANUAL-Modus, von vic.gd jedes Bild zuerst
weitergeschaltet; danach kommen nur kleine additive Schichten (Beine hängen leicht, entspannte Finger, Ohren),
danach der Ausdrucks-Layer. Ein Idle-Loop ist immer die Basis, Gesten werden 0,45 s ein- und 0,6 s
ausgeblendet. Ohne Clips bleibt die alte prozedurale Pose (nichts bricht).
**Quelle der ersten Clips:** Feys 32 gebackene Mixamo-Clips. Vics Skelett ist knochengleich mit Feys
(V-007), die Spuren (`GeneralSkeleton:<Bone>`) passen ohne Umbacken. Sie liegen im Working Folder unter
`anim\`, `tools/sync-model.cmd` kopiert sie nach `character/anim/` (gitignored, das Repo ist öffentlich).
**Finger:** Mixamo-Clips haben keine Fingerspuren; eine leichte, gestaffelte Krümmung ersetzt die flachen
T-Pose-Hände.
**Prüfwerkzeug:** `tests/clip_capture.tscn -- <clip|idle> <sek> <n> <zoom>` rendert Bildfolgen mit festem
30-fps-Takt (Xvfb, OpenGL), daraus MP4.
**Offen:** schwebespezifischer Idle statt Steh-Idle, Vic-typische Gesten (Arme verschränken, Nägel
betrachten) als Clips statt IK.
