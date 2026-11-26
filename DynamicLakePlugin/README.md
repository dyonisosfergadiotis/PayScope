# PayScope für DynamicLake – 1.7

Mac-App und Plugin müssen gemeinsam aktualisiert werden. Das Mac-Target allein aktualisiert das in DynamicLake installierte Plugin nicht. Version 1.0.1 liest einen anderen Pfad.

Die Mac-App exportiert bei aktivierter Freigabe ausschließlich Schichtzeiten in ihren eigenen Benutzercontainer. Das Plugin ermittelt das Home-Verzeichnis des angemeldeten macOS-Benutzers über dessen UID und liest:

`~/Library/Containers/DyonisosFergadiotis.PayScope/Data/Library/Application Support/PayScope/DynamicLake/shifts-v1.json`

Verzeichnisrechte 0700, Dateirechte 0600. Andere Prozesse desselben Benutzers können die freigegebenen Zeiten lesen, soweit macOS deren Zugriff erlaubt. Kein gemeinsamer Keychain-Zugriff und keine zusätzliche Plugin-Provisionierung erforderlich. Ein Export älter als drei Minuten wird verworfen. Abschalten und iCloud-Kontowechsel leeren den Export.

## Installation

1. Aktuelles Mac-Target regulär signiert bauen und starten.
2. Im Puzzleteil-Menü „Schichten für DynamicLake freigeben“ aktivieren.
3. `dist/PayScope.dynamiclakeplugin` über DynamicLakes lokale Plugin-Installation erneut importieren und aktivieren. Alternativ `dist/PayScope-1.7.zip` entpacken.
4. PayScope neu laden. Für eine Activity muss eine laufende Arbeitsschicht vorhanden sein.

## Änderung in 1.7

Die Activity für kommende Schichten ist vorerst deaktiviert. Nur laufende Schichten erzeugen eine Activity; die Schichtübersicht im Lake bleibt verfügbar.

## Prüfung

`dist/PayScope.dynamiclakeplugin/payscope-dynamiclake --diagnose` zeigt Pfad, Lesbarkeit und Schichtstatus. Dieser Terminal-Test beweist keine Leseberechtigung des DynamicLake-Prozesses. macOS kann den Zugriff auf einen fremden App-Container einschränken; der echte Host-Test ist noch offen.

Build: `bash scripts/build-plugin.sh` (Universal-Binary, standardmäßig ad-hoc signiert; optional PAYSCOPE_SIGNING_IDENTITY). Tests: `swift test --disable-sandbox`; Runtime-Test: `python3 scripts/test-runtime.py <Plugin-Binary>`.

Sechs Modelltests bestanden. In der Entwicklungsumgebung ist das Binden des Test-Sockets gesperrt. Vollständiger signierter Mac-/iOS-Build, echter Push-Empfang auf mehreren Geräten und Rendering im DynamicLake-Host sind noch nicht bestätigt.

## Layout in 1.0.6

Erweitert: Schichtsymbol und `EE, dd.MM` oben links, nativer Countdown oben rechts, automatisch laufender Schichtfortschritt darunter, kleine Start-/Endzeiten am unteren Rand. Benötigt das Host-Feature `lakeLayout`; ältere Hosts behalten die einfache Textansicht. Kommende Schichten haben bis zum Start einen leeren Fortschrittsbalken. Nachtschichten zeigen am Ende zusätzlich das Datum.

Kompakt: Bei kommenden Schichten links nur `dd.MM`, rechts das Schichtsymbol. Mit `numericText` wird das Datum nativ gerendert, ältere Hosts erhalten ein quadratisches Bild. Während aktiver Schichten links Symbol und rechts Countdown, mit großer Host-Breite. Preview: `dd.MM: HH:mm → HH:mm`, bei Nachtschichten zusätzlich Enddatum. Darstellung im Host noch zu prüfen.

## Notch-Anpassung in 1.0.6

Aktive Schichten fordern die große kompakte Host-Breite für den nativen Stunden-/Minuten-/Sekunden-Countdown an. Kommende Schichten behalten die kleine Breite. Das Plugin muss neu importiert werden; ein Mac-App-Build allein übernimmt diese Änderung nicht.
