# Vics Eigenleben (core/life)

Stand 2026-12-18. Technische Kurzfassung des Zustandsmodells. Code: `core/life/`, Tests: `tests/life_test.gd`,
Zeitraffer: `tests/life_sim.gd`.

## Grundsatz

Das Leben ist Code, das LLM ist die Stimme. `VicLife` entscheidet, was Vic tut, wie sie sich fühlt, ob und worüber
sie von sich aus spricht. Gemma formuliert nur die Zeile zu einer konkreten Initiative, aus einem kompakten
Kontextblock ohne Beispielsätze. Fällt das LLM aus, lebt sie weiter.

## Module

| Datei | Aufgabe |
| --- | --- |
| `life_clock.gd` | Phase aus Uhrzeit und Anwesenheit: asleep, dozing, snooze, groggy, awake, prime, winding. Drei Profile (siehe unten) |
| `temper.gd` | Vier träge Achsen (Energie, Stimmung, Beleidigtsein, Interesse) und neun Launen mit 90 s Mindestdauer |
| `activities.gd` | 15 eigene Beschäftigungen als Daten, gewichtete Zufallswahl mit Neuheitsabschlag |
| `trust.gd` | Vertrautheit, nie sinkend, sechs Stufen, nur freiwillige Zuwendung zählt, Tagesdeckel |
| `speech_policy.gd` | Wann sie von sich aus spricht; jedes Nein mit Grund (asleep, pride, you_are_focused ...) |
| `remark_memory.gd` | Beiläufige Bemerkungen: Datensätze, Halbwertszeit je Art, Abruf in festem Token-Budget |
| `vic_life.gd` | Orchestrierung, Events, Kontextblock fürs Gehirn, Speichern/Laden |
| `life_driver.gd` | Node im App-Start: 1-Hz-Timer, Wahrnehmung über `OSBridge`, `user://life.json`, Signal `life_event` |

## Schnittstellen für die anderen Stränge

- Gehirn: auf Event `initiate` eine Zeile aus `life.brain_context()` plus `topic` formulieren, danach
  `life.on_she_volunteered(now, topic, reason != "volunteer")`. Chat des Nutzers: `LifeDriver.user_message(text)`,
  eigene Antwort: `life.on_she_replied(now)`. Bemerkungen: `life.note_remark(text, kind, salience, due_unix)`.
  Nutzer greift etwas von ihr auf: `life.on_user_remembered(date)`.
- Körper/Gesicht: Events `activity` (body, place, distance), `mood`, `phase`, `ritual`, `silence`.
- Wahrnehmung: `OSBridge` braucht noch `user_idle_seconds`, `foreground_class`, `foreground_fullscreen`,
  `music_playing`. Solange sie fehlen, gilt "Nutzer da, nichts Besonderes".

## Rhythmus-Profile (Wecker 20:45)

`LifeClock.profile`, `protest` (von Feym entschieden 2026-12-18, V-013):

- `protest`: nachtaktiv, tagsüber wach unter Protest solange du da bist, nickt nach Vertrautheit ein, Mittagsschlaf.
- `literal`: schläft tagsüber.
- `anchored`: Wecker wandert vor deine typische erste Ankunft.

## Messwerte (Simulation, angenommener Nutzer, 150 Tage)

| Profil | Wach während Schreibtischzeit | Eigeninitiativen/Tag | Stufe 3 an Tag |
| --- | --- | --- | --- |
| protest | 85 % | 13,3 | 26 |
| literal | 29 % | 7,0 | 34 |
| anchored | 64 % | 8,5 | 32 |

Größter Kontextblock fürs Gehirn: ca. 220 Tokens (Schätzung über Zeichen/3,6, nicht mit Gemmas Tokenizer gemessen).
