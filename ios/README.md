# Reseller – iOS/iPadOS-App (SwiftUI)

Native App für iPhone und iPad. Sie speichert die Artikel wahlweise **auf dem Gerät** (Standard, ohne Server)
oder auf dem eigenen **Reseller-Dashboard-Server** (Node + SQLite, REST-API). Mit Server arbeiten alle Geräte
und die Webapp mit denselben Daten; unterwegs wie bei der Webapp zuerst das VPN verbinden.

**Stand:** Artikelliste mit Suche, Filter, Anlegen, Bearbeiten, Löschen und Fotos, in beiden Speicherorten.
Fotos kommen über Apples Foto-Auswahl (höchstens 60 pro Artikel) und werden vor dem Speichern auf 1800 px
verkleinert und als JPEG gespeichert. Das **Dashboard** zeigt den laufenden Monat, Kennzahlen, Diagramme,
Monatsübersicht und Ladenhüter, berechnet wie in der Webapp (siehe
[Konzept](../docs/superpowers/specs/2026-12-03-ios-dashboard-design.md)). Der Tab **Verkäufe** zeigt Kennzahlen,
kumulierten Gewinn, Einkauf gegen Verkauf, Gewinn nach Plattform, Kategorie oder Marke, beste und schwächste
Verkäufe und die Liste mit Suche, Filter, Sortierung und Summe (siehe
[Konzept](../docs/superpowers/specs/2026-12-04-ios-verkaeufe-design.md)). Umzug zwischen Gerät und Server,
Versandvorlagen und CSV folgen in den nächsten Phasen (siehe
[Konzept](../docs/superpowers/specs/2026-11-05-lokaler-modus-design.md)).

## Voraussetzungen

- Mac mit **Xcode 16 oder neuer**
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`
- iPhone/iPad mit iOS bzw. iPadOS 17 oder neuer (Entwicklermodus eingeschaltet:
  Einstellungen → Datenschutz & Sicherheit → Entwicklermodus)
- Eine Apple-ID (die kostenlose reicht zum Ausprobieren, siehe unten)

## Projekt erzeugen und starten

```bash
git clone https://github.com/MySquat516/Reseller-Dashboard.git
cd Reseller-Dashboard/ios
xcodegen generate          # erzeugt ResellerApp.xcodeproj aus project.yml
```

**Eigenes Team und Bundle-ID** (einmalig): Apple-ID in Xcode → Settings → Accounts anmelden, dort steht beim
Team auch die Team-ID. Dann die Datei `Config/Local.xcconfig` anlegen:

```
DEVELOPMENT_TEAM = ABCDE12345
APP_BUNDLE_ID = de.deinname.reseller
```

Die Bundle-ID muss weltweit eindeutig sein. `Local.xcconfig` wird von git ignoriert, damit Team-ID und
Bundle-ID nicht im (öffentlichen) Repo landen; ohne die Datei gelten die Platzhalter aus `Config/Signing.xcconfig`.
Team und Bundle-ID **nicht** in Xcode unter Signing & Capabilities oder in `project.yml` eintragen: Dort
überschreiben sie die xcconfig bzw. gehen beim nächsten `xcodegen generate` verloren.

Danach:

1. `open ResellerApp.xcodeproj`
2. iPhone oder iPad per Kabel anschließen, oben als Ziel auswählen, **Run** (⌘R).
3. Beim ersten Start auf dem Gerät: Einstellungen → Allgemein → VPN & Geräteverwaltung →
   Entwicklerzertifikat vertrauen.
4. Ohne Server ist die App sofort einsatzbereit („Auf diesem Gerät“). Für den Server im Tab **Einstellungen**
   „Mein Server“ wählen, die Adresse eintragen (z. B. `http://192.168.1.20:3000`) und **Verbindung testen**.
   Erst nach einem erfolgreichen Test schaltet die App auf den Server um.

Beim ersten Bauen fragt Xcode, ob es die Makros der Pakete SQLiteData/StructuredQueries ausführen darf
(„Trust & Enable“). Die lokale Datenbank braucht sie.

Tests: ⌘U in Xcode oder

```bash
xcodebuild test -project ResellerApp.xcodeproj -scheme ResellerApp \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro'
```

### Ohne XcodeGen

In Xcode ein neues Projekt „App“ (SwiftUI, Swift) anlegen, den Ordner `ResellerApp/` hineinziehen
(Standard-`ContentView` und -`App`-Datei löschen), iOS 17 als Mindestversion und iPhone+iPad als Geräte
einstellen. Zusätzlich in den Target-Einstellungen unter **Info**:
`App Transport Security Settings → Allow Arbitrary Loads = YES` und
`Privacy – Local Network Usage Description` setzen.

## Hinweise

- **Daten auf dem Gerät:** liegen in `reseller.sqlite` im App-Ordner, die Fotos im Ordner `uploads/` daneben.
  Bis die Umzugs- und Sicherungsfunktion kommt, sind sie nur über das iCloud- bzw. Mac-Backup des Geräts gesichert.
  Gerät und Server sind bis dahin getrennt: Beim Umschalten wird nichts kopiert.
- **HTTP:** Der Server läuft im Heimnetz ohne HTTPS. Die App erlaubt deshalb unverschlüsselte Verbindungen
  (App Transport Security, siehe `project.yml`). Vor einer Veröffentlichung auf HTTPS umstellen und die
  Ausnahme entfernen.
- **Kostenlose Apple-ID:** Die App läuft 7 Tage und muss dann neu aus Xcode installiert werden.
  Mit dem Apple Developer Program (99 $/Jahr) gibt es TestFlight: Updates ohne Kabel, Builds halten 90 Tage.
- **Kein Login:** Die App hat noch keine Anmeldung. Der Server gehört ins Heimnetz/VPN. Der optionale Passwortschutz des Servers
  (`APP_PASSWORD`) funktioniert mit der App erst, wenn sie die Anmeldung kann (geplant zusammen mit der Face-ID-Sperre);
  bis dahin den Passwortschutz nicht einschalten, wenn du die App nutzt.

## Aufbau

```
ios/
├── project.yml              XcodeGen-Konfiguration
├── Config/                  Signing.xcconfig (Platzhalter), Local.xcconfig (eigene Werte, nicht im Repo)
├── ResellerApp/
│   ├── ResellerApp.swift    App-Einstieg (ResellerAppMain)
│   ├── Models/              Item, ItemStatus, ItemInput (JSON ↔ Swift), DashboardStats, DashboardSettings,
│   │                        SalesStats, SalesQuery
│   ├── Services/            APIClient (REST), ItemRepository (Speicher-Schicht), ItemStore (Zustand),
│   │                        LocalRepository (Gerät), PhotoEditor (Fotos im Formular)
│   ├── Support/             Zahlen-, Währungs- und Datumshilfen, Bildaufbereitung
│   ├── Views/               Oberfläche
│   └── Assets.xcassets/     App-Icon, Akzentfarbe
└── ResellerAppTests/        Unit-Tests (Modelle, API-Client mit Stub, Speicher-Varianten, Fotos, Dashboard,
                             Verkäufe)
```
