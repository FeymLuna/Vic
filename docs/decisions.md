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

## V-030 Ausdrucks-Controller: Stimmungen als Körpersprache (2026-12-18)

**Was:** `character/expression/` übersetzt benannte Stimmungen in Gesicht, Kopf, Blick, Ohren und zwei
Gesten. Spezifikation ist der Abschnitt "Verhalten und Körpersprache" der Charakterbibel.
- `mood_library.gd`: das Vokabular als Daten. 13 Stimmungen (composed, bored, skeptical, curious, scheming,
  embarrassed, offended, fond, smug, delighted, wistful, annoyed, sleepy) und 18 kurze Reaktionen.
- `expression_controller.gd`: drei Schichten. (1) Stimmung: jeder Kanal folgt einer kritisch gedämpften Feder
  (exakter Schritt, bildratenunabhängig, kein Überschwingen) mit eigener Verzögerung und Anstiegszeit; so
  kommt das einseitige Grinsen zuerst und der Fangzahn 0,9 s später. (2) Reaktionen: Keyframes, die auf die
  Stimmung addiert werden; Stimmungen planen eigene "Beats" (gelangweilt: Fingernägel betrachten, beleidigt:
  kurz zurückspähen), damit eine Stimmung ein Verhalten ist und kein Standbild. (3) Unwillkürlich: Blinzeln
  (auch doppelt, beim Stimmungswechsel), Sakkaden, eine langsame Kopfdrift, Ohrzucken.
- **Ohren sind ehrlich:** Sie folgen `felt`, nicht der gezeigten Stimmung. `set_mood("offended", 1, "fond")`
  zeigt Arme verschränkt und weggedreht, die Ohren stehen trotzdem auf. Ohne Maske verraten die Ohren die
  Wahrheit hinter der Pose (beleidigt: Gesicht hochmütig, Ohren hängen = gekränkt).
- `face_rig.gd`: löst alles über Namen auf (VRM-Ausdrücke aus den Ausdrucks-Animationen, rohe Blendshapes),
  fehlende Kanäle werden übersprungen. `body_rig.gd`: Kopf/Wirbelsäule/Augen/Ohren relativ zur Ruhepose um
  Achsen im Elternraum; Arme per analytischer Zwei-Knochen-IK mit Zielen im Brustraum (dreht sich mit).
- Schnittstelle fürs Gehirn: `apply_brain({"mood", "intensity", "felt", "react"})`, nur Namen aus der
  Bibliothek, Unbekanntes wird abgelehnt und gemeldet. Flags `stay_near` / `seek_near` für später (Drift).
- Gezeichnet wird nach vic.gd (Kindknoten), vic.gd macht nur noch Arme/Beine/Atmung, Ohren und Blinzeln
  sind umgezogen.

**Befund Blush (gemessen):** godot-vrm baut die Ausdrucks-Animationen, solange die Materialien noch
StandardMaterial3D sind, und wandelt sie erst danach in MToon. Die Spur von `VicBlush` zielt deshalb auf
`uv1_offset`/`uv1_scale`, die das MToon-ShaderMaterial nicht hat: über den AnimationPlayer abgespielt bliebe
die Röte unsichtbar. Das widerspricht der Notiz in V-009 (`_MainTex_ST`), die so nicht gemessen war.
`FaceRig` liest die Spur und schreibt den Versatz nach `shader_parameter/_MainTex_ST`, gewichtet und genau
einmal. Die Textur von "Rose Cheeks" ist eine Alpha-Rampe (256 x 128, Alpha 0 bis 129 von links nach rechts),
der Versatz 191/256 mal Gewicht wählt also die Stärke: stufenlos. Chattys `Victoria.gd`-Kopplung darf
weiterhin NICHT zusätzlich laufen. Beleg: `tests/expression_test.tscn` ("embarrassed: blush offset 0.634").

**Grenzen (ehrlich):**
- Die Stirnfransen verdecken die Brauen fast ganz. `VicBrowUp*` ist kaum sichtbar; "skeptisch" trägt deshalb
  zusätzlich ein einseitig engeres Auge.
- Arme verschränken und Fingernägel betrachten sind prozedural (IK). Für Fey hatte Feym prozedurale Gesten als
  unnatürlich verworfen (Fey D-048). Sobald es echte Clips gibt, ersetzen sie die Gesten; die Kanäle
  `arms_cross`/`nails` bleiben als Gewicht für die Clip-Mischung.
- Geprüft nur im Container (gl_compatibility unter Xvfb), nicht unter D3D12 auf Windows.

**Werkzeug:** `tests/expression_capture.tscn` rendert jede Stimmung als Bildfolge (Körper und Gesicht
nebeneinander, 30 fps, deterministisch), `tools/expression_sheets.py` macht daraus beschriftete Streifen und MP4.

## Offen: heller Saum an der Silhouette (Hypothese, nicht getestet)

Im Windows-Screenshot hat Vic einen hellen, gezackten Rand. Vermutung: Godot liefert Farbe mit geradem Alpha,
DWM erwartet vormultipliziertes Alpha; halbtransparente Kantenpixel (MSAA) werden dadurch aufgehellt. Prüfen
braucht einen kurzen Start unter Windows (A/B: MSAA aus vs. an). Erst wenn Feyms Rechner Luft hat.

## V-031 Silhouette statt Gesicht, Anbindung an die Körper-Clips (2026-12-18)

**Befund (gemessen):** In echter Desktop-Größe (Figur ~320 px, Gesicht ~40 px) sahen composed, smug,
scheming, skeptical, curious, fond und embarrassed praktisch gleich aus; nur "offended" (Arme, Drehung) war
erkennbar. Gesichtswerte allein reichen nicht. `tests/expression_capture.tscn -- --desktop` rendert seither
jede Stimmung 1:1 aus der Overlay-Ansicht nebeneinander, das ist die Prüfung.
**Was:** Jede Stimmung hat jetzt eine eigene Silhouette: Haltungskanäle `slouch` (Rücken rund / Brust raus) und
`shoulders_up`, dazu Armgesten (smug: Hand an der Hüfte, zurückgelehnt, Kinn hoch; scheming: Hände vor der
Brust, vorgebeugt, Blick von unten; skeptical: Hand am Kinn, Kopf zurück und schief, ein Auge enger, weil die
Stirnfransen die Braue verdecken; embarrassed: Hände unten zusammen, Schultern hoch; fond: Hände hinter dem
Rücken; delighted: Hände unter dem Kinn; annoyed: beide Hände an den Hüften). Gesichtswerte kräftiger.
**Körper-Clips (V-014, body_animator.gd):** Reihenfolge pro Frame: Clip-Pose, dann vic.gds Schwebe-Additive,
dann der Ausdruck. `body_rig.gd` komponiert deshalb auf die Pose der Schichten darunter statt auf die
Ruhepose; hält ein Knochen noch genau den eigenen Wert vom letzten Frame, hat ihn niemand darunter gesetzt,
dann gilt die Basis vom letzten Frame (sonst würde sich der Versatz aufstapeln). Gestenkanäle lösen
`body.play(clip)` aus, sobald der Animator einen passenden Clip hat (`GESTURE_CLIPS`, Kandidatennamen, erster
vorhandener gewinnt), sonst bleibt der IK-Platzhalter. Die Eigen-Beats des Animators laufen nur in der
Ruhestimmung. Das Ohr-Idle aus vic.gd ist raus, die Ohren gehören dem Ausdruck.
Gesten aus Stimmungen laufen gehalten (`play(clip, true)`, letzter Frame bleibt bis `stop_gesture()`); wird sie
gegriffen und der Clip dadurch gestoppt, spielt der Ausdruck ihn erneut, solange die Stimmung ihn will.
Reaktionen mit passendem Mocap-Clip aus Feys Satz (`REACTION_CLIPS`: startle -> surprised, scoff ->
dismissing_gesture, sigh -> relieved_sigh, laugh -> laughing, yawn, head_shake, nod, clap, blow_kiss, wave)
spielen den Clip einmal, aber nie über eine gehaltene Geste. Neue Clips `arms_crossed`, `look_at_nails` sind
bereits eingetragen; chin -> `thinking`.

## V-032 Ausdruck auf Vics eigene Mixamo-Clips abgestimmt (2026-12-18)

- **Was:** Mixamo hat weder Arme-verschränken noch Nägel-betrachten (Katalog durchsucht, V-016). Diese
  beiden Gesten bleiben IK-Platzhalter. Neu: `MOOD_CLIPS` im Controller, ein Ganzkörper-Clip pro Stimmung,
  solange keine Gesten-Clip den Körper hat: beleidigt `hips_over_shoulder` (gehalten, die IK-Arme bleiben
  verschränkt darüber), wehmütig `sad_idle`, neugierig `look_around` (beide loopen). Neue Reaktionen mit
  Clip: shrug, sarcastic_nod, cocky, bashful, disappointed (sonst rejected), bow (formal_bow),
  neck_stretch; als Beats in skeptisch, verlegen, selbstgefällig, genervt, gelangweilt.
- **Warum:** Die Silhouette trägt die Stimmung in Desktop-Größe (V-031); echte Mocap-Körper schlagen IK.
- **Regeln:** Ein laufender Reaktions-Clip wird nicht von einem Stimmungs-Clip abgeschnitten, der wartet,
  bis der Körper wieder im Idle ist. Hält ein Gesten- oder Stimmungs-Clip den Körper, spielen Reaktionen
  nur Gesicht und Ohren (ein Schmollen wird nie unterbrochen). Fehlt ein Clip, bleibt alles prozedural.
- **Ungetestet:** die neuen Clips liegen nicht im Container, also kein Render. Nur Logik im Test (Fake-Animator).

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
**Halten:** `play(clip, true)` friert den letzten Frame ein, bis `stop_gesture()` kommt (Player schreibt weiter jedes Bild, die Zusatzschichten summieren sich nicht auf). Smoke-Test prüft das.
**Offen:** schwebespezifischer Idle statt Steh-Idle, Vic-typische Gesten (Arme verschränken, Nägel
betrachten) als Clips statt IK.

## V-015 Licht: ein Key, Ambient, kein Gegenlicht (2026-12-18)

**Befund:** MToon addiert für jedes gerichtete Licht die Schattenfarbe, auch für Licht von hinten. Das alte
Gegenlicht (cyan, 1,3) machte die Figur flach und blass und hellt die Silhouettenkante auf. Das kann ein Teil
des hellen Saums unter Windows sein (Hypothese neben dem Alpha-Thema aus V-011, nicht gemessen).
**Was:** `OverlayManager.LIGHT_RIG`: ein Key von vorn links oben (fbf1f6, 1,45), Ambient lavendel 0,5.
`apply_light_rig()` tauscht das Rig zur Laufzeit (später z. B. Tag/Nacht).
**Verworfen:** Fresnel-Rim im MToon-Material. Macht den Satin milchig und zeichnet genau die helle Kante.
**Prüfwerkzeug:** `tests/light_capture.tscn -- <zoom>` rendert alt gegen aktuell nebeneinander.
**Offen:** Werte sind unter gl_compatibility beurteilt; Forward+/D3D12 rechnet linear mit Tonemapping und
kann etwas anders aussehen. Beim nächsten ohnehin nötigen Windows-Blick mitprüfen.

## V-016 Eigene Mixamo-Clips und Backwerkzeug (2026-12-18)

**Was:** `tools/retarget_anim.gd` backt ein Mixamo-FBX ("Without Skin", 60 fps) direkt auf Vics Skelett.
Das FBX wird zur Laufzeit über FBXDocument gelesen, es muss nie ins Projekt (Working Folder reicht).
Gegenüber Feys Werkzeug: alle 60 Bilder pro Sekunde, Finger werden mit übertragen, und unter den nicht
animierten Schlüsselbeinen wird die animierte Brust berücksichtigt (Fey nahm dort die Ruhepose, dadurch
rechnete der Arm die Brustbewegung falsch ein).
**Geladen (Feyms Mixamo-Konto, 2026-12-18):** 18 Clips. Gebacken unter festen Namen: female_idle (neuer
Standard-Idle), bashful, cocky, formal_bow, sarcastic_nod, shrug, disappointed, rejected, hand_on_hip und
hips_over_shoulder (Posen zum Halten), look_around und sad_idle (Stimmungs-Loops), neck_stretch,
talk_question, talk_side, happy_gesture.
**Verworfen:** "Flying" (Superhelden-Flug, Körper waagerecht) und "Treading Water" (paddelt). Mixamo hat
keinen eleganten Schwebe-Idle; das Schweben bleibt Steh-Idle plus additive Beine.
**Fehlt bei Mixamo:** Arme verschränken, Nägel betrachten. Bleibt bis auf Weiteres IK im Ausdrucks-Teil.
**Finger:** Wenn der aktive Clip Finger animiert, steht die prozedurale Fingerkrümmung still.
