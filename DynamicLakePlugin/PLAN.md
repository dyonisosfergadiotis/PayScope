# Ursprünglicher Umsetzungsplan

Dieser Entwurf beschreibt den Ausgangsplan. Der aktuelle Implementierungs- und Prüfstand steht in [README.md](README.md); Abweichungen sind dort dokumentiert.

## 1. Ziel und Umfang

Eine kompakte Anzeige für laufende und zukünftige Arbeitsschichten. Keine Zeiterfassung, Lohnberechnung oder Bearbeitung von Schichten im Plugin. Die Mac-App bleibt für CloudKit und die fachliche Normalisierung der Schichtdaten zuständig.

Vorgesehene Implementierung: kleines kompiliertes Swift-Kommandozeilenprogramm mit Foundation und lokalem Socket. Dadurch brauchen Nutzer keinen separat installierten Python- oder Node-Runtime. Eigenständiges Swift-Paket und Build-/Paketierungsskript im Unterordner `DynamicLakePlugin`; nur der Export benötigt später einen gezielten Integrationspunkt in der Mac-App. Unterstützte Architekturen und Mindest-macOS-Version werden beim Build festgelegt und dokumentiert; die vorhandene Mac-App zielt derzeit auf macOS 26.0.

## 2. Befunde im bestehenden Projekt

- `PayScope for Mac/CloudKitReadService.swift`: `CloudSnapshot.DayEntryPayload` enthält Typ, Datum, Änderungszeit, Schichtbeginn/-ende und Pausenlänge. Legacy-Zeitsegmente werden für Arbeitseinträge bereits in Schichtgrenzen überführt.
- `PayScope for Mac/Persistence.swift`: `LocalCloudSnapshotStore` speichert ein ISO-8601-JSON mit `snapshot` und `savedAt` unter Application Support/PayScopeForMac/cloud_snapshot.json. Dieser Cache enthält auch nicht benötigte Angaben wie Lohneinstellungen.
- `PayScope for Mac/ContentView.swift`: Der Hintergrundabruf verwendet `fetchMenuBarSnapshot()` und speichert nur bei geändertem Inhalt. `savedAt` ist daher **kein** zuverlässiger Zeitpunkt des letzten erfolgreichen Cloud-Abgleichs.
- `fetchMenuBarSnapshot()` sucht in Zweiwochenfenstern, höchstens 26 Fenster. Ein Treffer für Urlaub/Krankheit/Feiertag kann die Suche vor der nächsten Arbeitsschicht beenden. Der Start an der aktuellen Wochengrenze kann zudem eine noch laufende Sonntag-Nachtschicht auslassen.
- `PayScope for Mac/PayScope_for_MacApp.swift`: Ein Timer fordert alle 15 Sekunden einen Abgleich an. Das ist kein Beleg für erfolgreiche oder vollständige Synchronisation.

Konsequenz: Den heutigen Cache nicht ungeprüft als vollständigen Plugin-Zeitplan behandeln und seine Speicherzeit nicht als Cloud-Frische ausgeben.

## 3. Datenzugriff und iCloud

Empfohlen wird ein separater, atomar geschriebener Export in einem gemeinsam lesbaren lokalen Application-Support-Verzeichnis des angemeldeten Nutzers. Vorgeschlagener Ort: `~/Library/Application Support/PayScope/DynamicLake/shifts-v1.json`. Der tatsächliche Zugriff aus der verteilten Mac-App und dem DynamicLake-Prozess ist zu testen; Sandbox- und Dateizugriffsbedingungen dürfen nicht aus dem Pfad abgeleitet werden.

Eine optionale Einstellung in PayScope für Mac aktiviert die lokale Freigabe. Die App exportiert ausschließlich normalisierte Schichtintervalle und Synchronisationsstatus, keine Gehälter, Trinkgelder, Notizen oder Kontodaten. Datei nur für den aktuellen macOS-Nutzer zugänglich machen. Ein eigener CloudKit-Client im Plugin ist nicht vorgesehen: DynamicLake verleiht dem Plugin nicht die CloudKit-Entitlements von PayScope.

Geplanter Exportvertrag:

| Feld | Bedeutung |
| --- | --- |
| `schemaVersion` | Zunächst 1, unbekannte Versionen ablehnen |
| `generation` | Neue Kennung je Export; verhindert Vermischung von Datenständen |
| `generatedAt` | Zeitpunkt der lokalen Erstellung |
| `lastSuccessfulSyncAt` | Letzter erfolgreicher relevanter Cloud-Abgleich, auch bei unveränderten Daten aktualisieren |
| `syncState` | `ready`, `offline`, `signedOut`, `disabled`, `error` |
| `coverageStart`, `coverageEnd` | Tatsächlich vollständig gelesener Suchbereich, Ende exklusiv |
| `shifts` | Liste mit stabiler Quellen-ID, `start`, `end`, optional `updatedAt` |

Alle Zeitpunkte als ISO-8601 mit Zeitzone, vorzugsweise UTC. Keine Umwandlung von `DayEntry.date` in vermeintliche Startzeiten. Quellen-ID aus der owning Datenquelle erhalten; nicht bei jedem Export neu erzeugen.

Der Export benötigt einen eigenen Abruf, der laufende Schichten über Tages-/Wochen-/Monatsgrenzen einschließt und nur wegen einer echten Arbeitsschicht stoppen darf. Die Abfrage muss auch vor dem Suchbeginn gestartete, noch nicht beendete Intervalle berücksichtigen. Suchhorizont zunächst bis 52 Wochen, aber nur vollständig gelesene Abschnitte als Abdeckung melden. Leere Treffer innerhalb begrenzter Abdeckung bedeuten „Keine Schicht im geladenen Zeitraum“.

Kontowechsel, Abmeldung und deaktivierte Freigabe invalidieren den Export ausdrücklich. Alte Kontodaten dürfen danach nicht weiter angezeigt werden. Fehler bei der Synchronisation überschreiben einen nutzbaren Plan nicht mit einem scheinbar erfolgreich leeren Plan.

## 4. Auswahl und Zeitverhalten

1. Nur normalisierte Arbeitsschichten mit gültigen absoluten Zeiten und `end > start` berücksichtigen. Urlaub, Feiertag, Krank und manuelle Stundensummen sind keine Schichten.
2. Aktiv ist `start <= now && now < end`. Alle geladenen Intervalle durchsuchen, nicht nur „heute“.
3. Bei mehreren aktiven Intervallen den zuletzt begonnenen Eintrag anzeigen; Gleichstände deterministisch nach Änderungszeit und Quellen-ID lösen. Den Konflikt im Detail kenntlich machen.
4. Ohne aktive Schicht die früheste Schicht mit `start > now` wählen. Während einer aktiven Schicht darf die darauffolgende zusätzlich im Detail stehen.
5. Genau am Ende neu auswählen. Direkt anschließende Schichten wechseln ohne leeren Zwischenzustand.
6. Bei Start, Ende, Datenänderung, Zeitzonen-/Uhränderung und Aufwachen aus dem Ruhezustand neu berechnen. Die aktuelle Uhr ist maßgeblich, nicht die Anzahl abgelaufener Timer-Ticks.
7. Keine pauschalen 86.400 Sekunden zur Reparatur ungültiger Intervalle addieren. Nächte und Sommer-/Winterzeit ergeben sich aus den gespeicherten absoluten Start-/Endzeitpunkten.
8. Pause und 15-Minuten-Vergütungspuffer verändern nicht die angezeigten geplanten Schichtgrenzen. Aus einer Pausensumme lässt sich keine „gerade Pause“-Anzeige ableiten.

Frische ist unabhängig von der Schichtauswahl: nach fünf Minuten ohne erfolgreichen Abgleich den gespeicherten Plan als veraltet markieren (anfängliche Produktentscheidung). „Gespeicherter Plan · Stand …“ in den Details anzeigen, kompakt ein Warnsymbol statt eines unqualifizierten Aktivsymbols. Bei ungültiger/fehlender Datei keine erfundene Schicht anzeigen. Die Anwendung kann beendet worden sein; ein alter Zeitstempel allein beweist keinen bestimmten Fehler.

## 5. Oberfläche

| Zustand | Kompakt | Sneak Peek / optionaler Lake |
| --- | --- | --- |
| Laufende Schicht | `briefcase.fill` + Restzeit | „Aktuelle Schicht“, Datum und Start–Ende, Zeitfortschritt, nächste Schicht |
| Nächste Schicht | `calendar` + Zeit bis Start | „Nächste Schicht“, eindeutiges Datum und Start–Ende |
| Veralteter Plan | Warnsymbol + aus dem Plan berechnete Zeit | Deutlicher Hinweis auf gespeicherten Stand |
| Keine Schicht | Aktivität ausblenden | Keine Schicht im geladenen Zeitraum |
| Keine Freigabe / keine Daten | Aktivität ausblenden | PayScope öffnen und lokale Freigabe/Synchronisation prüfen |

Kompakte Slots enthalten gemäß DynamicLake-Vorgaben nur Symbol und Dauer, keine beschreibenden Sätze. Lange Angaben gehören in die Mitte des Sneak Peek. „Morgen“ nur bei tatsächlich folgendem lokalem Kalendertag; weiter entfernte Schichten mit Datum. Eine Nachtschicht zeigt im Detail beide Daten, wenn sie verschieden sind.

Native Host-Komponenten, keine nachgebauten Glasflächen oder verschachtelten Karten. Priorität `low` für die dauerhafte Schichtanzeige; kein `high`. Keine permanenten Popups oder dekorativen Zahlenanimationen. Initial `size: normal`, anhand echter Darstellung prüfen. Optionaler Lake mit `lake`/`lakeLayout` nur auf unterstützten Hosts; Basisausführung funktioniert mit Compact und Sneak Peek.

## 6. Laufzeit und Paket

Geplante Struktur nach Implementierung:

```text
DynamicLakePlugin/
  README.md, PLAN.md, INSTALLATION.md
  Package.swift
  Sources/PayScopeDynamicLake/   # Exportleser, Auswahl, Socket, Darstellung
  Tests/                       # Zeitfälle, Datenfehler, Socket-Framing
  Packaging/plugin.json
  scripts/build-plugin.sh
  dist/PayScope.dynamiclakeplugin/
    plugin.json
    payscope-dynamiclake
    icon.png                   # optional
```

Stabile geplante Paketkennung: `de.dyonisosfergadiotis.payscope.dynamiclake`. Manifest mit `schemaVersion: 1`, relativer ausführbarer Datei und `autoStart: true`. Keine unnötigen macOS-Berechtigungen deklarieren. Alle veränderlichen Daten außerhalb des installierten Pakets halten.

Der Host liefert `DYNAMICLAKE_JSON_SOCKET`. Das Plugin hält eine Unix-Socket-Verbindung und sendet 4-Byte-Big-Endian-Länge plus UTF-8-JSON. Antworten und Aktionen laufend lesen, Teilreads/-writes korrekt behandeln und Payloadgrößen begrenzen. Eine feste `activityID` verhindert doppelte Aktivitäten; `create`, `update`, `dismiss` nach Zustandswechseln verwenden. Nach Neuverbindung den aktuellen Zustand neu erstellen, Wiederholungen mit begrenztem Backoff. Beim Disconnect entfernt der Host Aktivitäten.

Native `timer`-Komponenten zählen selbst herunter. Für eine künftige Schicht beginnt der Countdown am Zeitpunkt der Auswahl und endet am Schichtstart; für eine laufende Schicht sind es deren Start-/Endzeit. Kein sekündlicher Cloud-Abruf und kein sekündliches erneutes Senden des gesamten Layouts. Export per Dateibeobachtung plus langsamem Kontrollabruf lesen, Zeitgrenzen gesondert planen. Einstellungen aus `DYNAMICLAKE_PLUGIN_SETTINGS_PATH` aktualisieren, optionale Features anhand `DYNAMICLAKE_PLUGIN_FEATURES` prüfen.

## 7. Umsetzung und Abnahme

1. Minimalen Socket-Client in Playground starten und eine Testdatei aus dem vorgesehenen Übergabeverzeichnis lesen. Zugriff in Pro ebenfalls prüfen. Erst danach den Dateivertrag endgültig festlegen.
2. Exportdienst an den Cloud-Abgleich der Mac-App anbinden: vollständige Schichtsuche, stabile IDs, Abdeckung, Löschungen, Frische und Abmeldung korrekt abbilden. Bestehende Menüleistenlogik nicht ungefragt ersetzen.
3. Reinen Auswahlkern und Exportleser implementieren und testen.
4. Host-Oberfläche, Lifecycle und Paketierung ergänzen; echte Host-Anzeige prüfen.
5. Installierbares Paket erzeugen und die Anleitung um den tatsächlich getesteten Buildbefehl, Architektur und Host-Version ergänzen.

Pflichttests: vor/exakt bei Start, exakt bei Ende, direkt anschließende Schichten, Sonntag–Montag-Nachtschicht, Monats-/Jahreswechsel, beide DST-Wechsel in Europe/Berlin, geänderte Zeitzone, Überschneidungen, Krankheit vor einer späteren Arbeitsschicht, keine Schicht innerhalb der Abdeckung, spätere Schicht außerhalb des ersten Suchfensters, Löschung/Verschiebung, unveränderte erfolgreiche Synchronisation, Offline/Abmeldung/Kontowechsel, beschädigtes JSON, atomarer Dateiaustausch, Sleep/Wake und Host-Neustart.

Visuelle Abnahme: Notch und Pill, kleine Breite, Light/Dark, System-Textskalierung soweit vom Host unterstützt, VoiceOver und Reduce Motion. Lange Countdown-Dauern müssen ohne Abschneiden lesbar sein. iPhone-Änderung → iCloud → Mac → Plugin auf echten Geräten prüfen; Unit-Tests und erfolgreicher Build beweisen diese Kette nicht.

Derzeit offen: tatsächlicher Dateizugriff im Host, installierte DynamicLake-Version, echte Cloud-Latenz und gerenderte UI. Es wurde noch kein Plugin gebaut oder installiert.
