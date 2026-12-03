# Dashboard in der iOS-App (Teil 4, erster Abschnitt)

Stand: 03.12.2026 · Status: freigegeben am 03.12.2026, Umsetzung läuft (PR 1: Berechnung und Einstellungen)
Grundlage: [Lokaler Modus und Fotos](2026-11-05-lokaler-modus-design.md), dort Teil 4 („Dashboard, Verkäufe, CSV und
Versandvorlagen in beiden Modi“).

## Ziel

Der Tab „Dashboard“ der App ist bisher leer. Er soll dieselben Zahlen zeigen wie das Dashboard der Webapp, in beiden
Speicherorten, und für das iPhone aufbereitet sein: eine Spalte, das Wichtigste oben, Details zum Aufklappen.

Verkäufe-Liste, CSV und Versandvorlagen bleiben für spätere Abschnitte von Teil 4.

## Entscheidungen

| Thema | Entscheidung |
|---|---|
| Wo wird gerechnet | In der App, aus den geladenen Artikeln, in beiden Modi. Ein einziger Rechenweg, der auch ohne Server funktioniert. `/api/stats` wird nicht genutzt. |
| Formeln | Genau wie `/api/stats` in `server.js`. Abweichungen wären Fehler. |
| „Heute“ | Zeitzone des iPhones (der Server nutzt `TZ`, bei dir beides Europe/Berlin). |
| Einstellungen | Standard-Zeitraum, Ladenhüter-Grenze und Monatsziel. Mit Server: dieselben Werte wie in der Webapp (`/api/settings`), in beide Richtungen. Lokal: auf dem Gerät gespeichert. |
| Diagramme | Swift Charts (ab iOS 16, also vorhanden). Keine zusätzliche Bibliothek. |
| Aktualisieren | Das Dashboard rechnet neu, sobald sich die Artikel ändern. Ziehen zum Aktualisieren lädt neu wie in der Artikelliste. |

## Inhalt, von oben nach unten

1. **Monatskarte** (immer der laufende Monat, unabhängig vom Zeitraum):
   - Gewinn im laufenden Monat, darunter die Zahl der Verkäufe und der Umsatz.
   - Vergleich mit dem Vormonat bis zum gleichen Tag, zum Beispiel „▲ +42 € (+18 %) gegenüber 1.–3. November“.
     Gab es im Vormonat keine Verkäufe, steht dort „Kein Vergleich möglich“.
   - Vormonat gesamt.
   - Fortschrittsbalken zum Monatsziel, wenn eines gesetzt ist.
2. **Zeitraum:** Dieser Monat, 3 Monate, Dieses Jahr, Alles. Beim Öffnen gilt der Standard aus den Einstellungen.
3. **Vier Kernzahlen** (2 × 2): Gewinn (mit Anzahl verkauft), Umsatz (mit Kosten und Gebühren), Marge (mit ROI),
   Lagerwert (unverkaufte Artikel, immer aktueller Stand).
4. **Hinweis „offene Zahlungen“**, nur wenn es verkaufte, noch nicht bezahlte Artikel gibt (über alle Zeiträume).
5. **Mehr Kennzahlen** (aufklappbar, bleibt offen oder zu): Ø Gewinn je Artikel, Ø Verkaufspreis, Ø Standzeit,
   Ø Preisabschlag, Trefferquote, Ø Gewinn je Gewinn-Verkauf, Ø Verlust je Verlust-Verkauf, Gewinn pro Standtag,
   erwarteter Gewinn offen.
6. **Umsatz und Gewinn pro Monat:** Balkendiagramm, darunter „Monatsübersicht“ als eigene Seite (Tabelle mit
   Verkäufen, Umsatz, Kosten, Gewinn und Marge je Monat, mit Summe).
7. **Gewinn nach Plattform**, **Marge nach Kategorie**, **Zahlungsarten**, **Bestand nach Status:** jeweils ein
   waagerechtes Balkendiagramm. Negative Werte sind rot.
8. **Marken-Ranking:** die Marken nach Gewinn, mit Anzahl und Marge.
9. **Ladenhüter:** unverkaufte Artikel (ohne „Reserviert“), die länger als die Grenze liegen. Wahl 30, 60 oder
   90 Tage (plus der eigene Wert aus den Einstellungen). Darüber Anzahl und gebundenes Kapital, darunter die
   10 ältesten. Antippen öffnet den Artikel.

Ohne Verkäufe im Zeitraum zeigen die Diagramme einen kurzen Hinweis statt leerer Achsen. Ohne Artikel zeigt der Tab
„Noch keine Artikel“ mit einem Knopf zur Artikelliste.

## Berechnung

`DashboardStats` ist ein reiner Wert, berechnet aus `[Item]`, dem Zeitraum, der Ladenhüter-Grenze und „jetzt“. Er
kennt weder Server noch Datenbank und lässt sich deshalb direkt testen. Die Regeln aus `server.js`:

- **Verkauft** heißt Status „Noch nicht versendet“, „Versendet“ oder „Verkauft“ und ein Verkaufspreis ist gesetzt.
  **Unverkauft** heißt Lager, Online oder Reserviert.
- **Verkaufstag** ist „Verkauft am“, ersatzweise der Anlegetag.
- **Gewinn** = Verkaufspreis − Einkaufspreis − Gebühren − Versandkosten (leere Werte zählen als 0).
- **Zeitraum:** ab dem 1. des Monats, ab dem 1. des vorletzten Monats (3 Monate), ab dem 1. Januar, oder alles.
- **Monatsliste:** Monate ohne Verkäufe werden mit 0 aufgefüllt, höchstens 240 Monate.
- **Vormonatsvergleich:** bis zum gleichen Tag, höchstens bis zum letzten Tag des Vormonats.
- **Standzeit:** „Online seit“ bis „Verkauft am“ in Tagen, nur nicht negative Werte. Für den Gewinn pro Standtag
  zählt jeder Artikel mindestens 1 Tag.
- **Ladenhüter-Tage:** ab „Online seit“, sonst ab „Gekauft am“, sonst ab dem Anlegetag.
- **Gruppen** (Plattform, Kategorie, Marke, Zahlungsart): leere Werte als „—“, sortiert nach Gewinn.

## Einstellungen

- Die Speicher-Schicht bekommt `loadSettings()` und `saveSettings(_:)`. Server: `GET` und `PUT /api/settings`.
  Lokal: UserDefaults (wandert mit Teil 3 in die Sicherungsdatei).
- Tab „Einstellungen“, neuer Abschnitt „Dashboard“: Standard-Zeitraum, Ladenhüter ab (7–365 Tage), Monatsziel
  (leer = aus). Gespeichert wird beim Verlassen des Feldes, wie in der Webapp.
- Ein Server ohne `/api/settings` (sehr alte Version) gilt als „Standardwerte“, das Dashboard funktioniert trotzdem.

## Fehlerverhalten

- Artikel konnten nicht geladen werden: dieselbe Meldung mit „Erneut“ wie in der Artikelliste.
- Einstellungen konnten nicht geladen werden: Standardwerte (Alles, 60 Tage, kein Ziel), kleiner Hinweis.
- Einstellungen konnten nicht gespeichert werden: Meldung, der alte Wert bleibt.

## Tests

- `DashboardStats` mit festen Artikeln und festem „jetzt“: Summen, Marge, ROI, Zeiträume (auch Jahreswechsel bei
  „3 Monate“), Monatsliste mit Lücken, Vormonatsvergleich am 31. (Vormonat mit 30 Tagen), Standzeit, Ladenhüter
  (reservierte ausgenommen, Reihenfolge, Grenze), Gruppen mit leeren Werten, offene Zahlungen, ohne Verkäufe.
- Einstellungen: Server (Stub) liest und schreibt `/api/settings`, lokal UserDefaults, Standardwerte bei Fehler.
- Von Hand: Zahlen in der App und in der Webapp mit demselben Server vergleichen.

## Umsetzung in Pull Requests

1. **Berechnung und Einstellungen:** `DashboardStats`, Einstellungen in beiden Speicher-Varianten, Abschnitt
   „Dashboard“ in den Einstellungen, Tests.
2. **Dashboard-Ansicht:** Monatskarte, Kennzahlen, Diagramme, Monatsübersicht, Ladenhüter.
