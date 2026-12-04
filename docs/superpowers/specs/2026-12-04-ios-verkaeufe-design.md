# iOS: Verkäufe

Stand: 04.12.2026 · Status: freigegeben und umgesetzt am 04.12.2026 (PR #36)

Grundlage: [Lokaler Modus und Fotos](2026-11-05-lokaler-modus-design.md), Teil 4 („Dashboard, Verkäufe, CSV und
Versandvorlagen in beiden Modi“), und [Dashboard](2026-12-03-ios-dashboard-design.md). CSV und Versandvorlagen folgen
danach, jeweils mit eigenem Konzept.

## Worum es geht

Die App bekommt den Tab „Verkäufe“ der Webapp. Im lokalen Modus gibt es keine Webapp, deshalb muss die App alles
selbst können. Mit Server zeigt sie dieselben Zahlen wie die Webapp.

**Ziele:** dieselben Inhalte wie in der Webapp (Kennzahlen, drei Diagramme, beste und schwächste Verkäufe, Liste mit
Suche, Plattform-Filter, Sortierung und Summe), in beiden Speicherorten, fürs iPhone angeordnet.

**Nicht-Ziele:** neue Kennzahlen, die die Webapp nicht hat; Änderungen an Server oder Webapp; iPad-eigene Anordnung.

**Darf nicht passieren:** andere Zahlen als in der Webapp bei gleichem Zeitraum und gleichen Daten.

## Ansätze

1. **Eigener Tab „Verkäufe“** (gewählt): wie in der Webapp, das Dashboard bleibt so lang wie jetzt.
2. Abschnitt im Dashboard: das Dashboard ist schon lang, Liste und Diagramme würden darunter verschwinden.
3. Filter „Verkauft“ in der Artikelliste: es fehlen Summen, Diagramme sowie beste und schwächste Verkäufe.

## Aufbau

Tabs: Artikel, Dashboard, **Verkäufe**, Einstellungen. Der Tab ist ein `NavigationStack` mit Titel „Verkäufe“.

Von oben nach unten (Karten wie im Dashboard):

1. **Zeitraum** (Monat, 3 Mon., Jahr, Alles) mit Hinweis „Zeitraum: seit …“. Der Zeitraum ist **derselbe wie im
   Dashboard**: wer ihn hier umstellt, sieht ihn dort auch so (wie in der Webapp). Er beginnt mit dem Standard aus
   den Einstellungen und gilt bis zum nächsten Start oder Wechsel des Speicherorts.
2. **Vier Kennzahlen** (2 × 2): Verkäufe („im Zeitraum“), Umsatz („Kosten X + Gebühren/Versand Y“), Gewinn
   („Marge Z“), Ø Gewinn / Verkauf (bei 0 Verkäufen „–“). Gewinn grün oder rot.
3. **Kumulierter Gewinn:** Linie über die Verkaufstage, aufsummierter Gewinn. Datum auf der x-Achse, Nulllinie
   betont. Bedienungshilfe: Zahl der Verkaufstage, letzter Stand, Höchststand.
4. **Einkauf und Verkauf je Artikel:** ein Punkt je Verkauf (x Einkaufspreis, y Verkaufspreis), Gewinn als grüner
   Kreis, Verlust als rotes Dreieck, gestrichelte Linie „Verkauf = Einkauf“. Beide Achsen enden am selben runden
   Wert. Hinweistext wie in der Webapp.
5. **Gewinn nach** Plattform, Kategorie oder Marke (Auswahl in der Karte, wird gemerkt): waagerechte Balken, die
   besten sieben einzeln, der Rest als „Weitere (N)“ (nur wenn es mehr als acht sind). Leere Werte heißen
   „Ohne Angabe“.
6. **Beste Verkäufe** und **Schwächste Verkäufe** (je fünf): Titel, darunter Datum · Plattform · VK, rechts der
   Gewinn. Ein Verkauf steht nie in beiden Listen. Antippen öffnet den Artikel.
7. **Liste aller Verkäufe** im Zeitraum, neueste zuerst. Eine Zeile: Titel, darunter Datum · Plattform ·
   VK; rechts der Gewinn (grün oder rot). Antippen öffnet den Artikel (`ItemDetailView`). Darunter eine
   **Summe**: „Summe (N Verkäufe)“ mit Einkauf, Verkauf, Kosten, Gewinn, Marge und Ø Tage.

```
Verkäufe        ⚙︎ Filter
🔍 Suchen
[Monat|3 Mon.|Jahr|Alles]
Verkäufe 12      Umsatz 840 €
Gewinn 310 €     Ø Gewinn 25,83 €
[Kumulierter Gewinn ── Linie]
[Einkauf ↔ Verkauf  · Punkte]
[Gewinn nach Plattform ▾  Balken]
Beste 5 · Schwächste 5
Alle Verkäufe (12)
Nike Air Max                  +42,00 €
03.12.2026 · Vinted · VK 80,00 €
…
Summe (12 Verkäufe)          310,00 €
```

**Suche, Filter, Sortierung** (wie in der Artikelliste der App):

- Suchfeld oben (`.searchable`), sucht in Titel, Marke, Kategorie und Plattform. Solange gesucht wird, zeigt der
  Tab nur die passenden Verkäufe mit Summe; Kennzahlen und Diagramme treten zurück, damit die Treffer oben stehen.
- Menü in der Leiste oben: **Plattform** (Alle oder eine der Plattformen im Zeitraum) und **Sortieren nach** Datum,
  Titel, Plattform, Einkauf, Verkauf, Kosten, Gewinn, Marge oder Tage, dazu auf- oder absteigend. Beim Wechsel der
  Spalte gilt wie in der Webapp: Text A → Z, Zahlen und Daten groß bzw. neu zuerst. Ein aktiver Plattform-Filter
  steht als Hinweis über der Liste.
- Kennzahlen, Diagramme und beste/schwächste Verkäufe folgen nur dem Zeitraum, nicht Suche und Filter (wie Webapp).
  Die Summe folgt der gefilterten Liste.

**Zustände:** ohne Artikel derselbe leere Zustand wie im Dashboard; ohne Verkäufe im Zeitraum „Keine Verkäufe im
gewählten Zeitraum.“ (Diagramme ausgeblendet); ohne Treffer „Keine Treffer für diese Suche.“; Fehlerleiste und
Aktualisieren durch Herunterziehen wie im Dashboard.

## Rechenregeln

Wie `GET /api/sales` und `saleRow` in `server.js`, in der App aus den geladenen Artikeln berechnet:

- **Verkauf** und **Verkaufstag** wie im Dashboard (`Item.countsAsSale`, `DashboardStats.soldDay`); im Zeitraum,
  wenn der Verkaufstag ≥ Beginn des Zeitraums ist.
- **Gewinn** wie im Dashboard. **Kosten** = Gebühren + Versand. **Marge** = Gewinn / Verkaufspreis, leer bei
  Verkaufspreis 0. **Tage** (Standzeit) = „Online seit“ bis „Verkauft am“, nur wenn beide gesetzt und das Ergebnis
  nicht negativ ist.
- **Summen** der Kennzahlen: Anzahl, Umsatz, Kosten (Einkauf), Gebühren und Versand, Gewinn.
- **Kumuliert:** Gewinn je Verkaufstag addiert, Tage aufsteigend, Werte auf Cent gerundet.
- **Beste/Schwächste:** nach Gewinn absteigend, die ersten fünf; Schwächste von hinten, ohne die besten.
- **Gruppen:** Anzahl, Umsatz, Gewinn, Marge = Gewinn / Umsatz; sortiert nach Gewinn, bei Gleichstand nach Name.
- **Reihenfolge** der Liste: Verkaufstag absteigend. Bei gleichem Tag nimmt der Server die höhere ID; die App nimmt
  den späteren Anlegezeitpunkt, dann den Titel (lokale Artikel haben keine Server-ID).

## Technik (Entscheidungen des Entwicklers)

- Neues Modell `SalesStats` (wie `DashboardStats` ein reiner Wert, „jetzt“ und Kalender von außen, testbar) mit
  Zeilen, Summen, kumulierter Reihe, besten/schwächsten und Gruppen. Gemeinsame Regeln aus `DashboardStats`
  (Verkaufstag, Gewinn, Zeitraumbeginn) werden mitbenutzt, nicht kopiert.
- Der gewählte Zeitraum wandert aus `DashboardView` in den `ItemStore` (`nil` = Standard aus den Einstellungen),
  zurückgesetzt bei `configure`, damit Dashboard und Verkäufe ihn teilen.
- Diagramme mit Swift Charts (`LineMark`, `PointMark`, `BarMark`), Komponenten aus `DashboardComponents` wieder
  verwenden. Gewählte Gruppierung per `@AppStorage("sales.group")`.
- Tests: Rechenregeln mit festen Artikeln (Zeitraum, Sonderfälle wie Verkaufspreis 0, fehlende Daten, negative
  Standzeit, Gleichstände, „Weitere“, beste/schwächste ohne Überschneidung), Filter und Sortierung.
- Ein PR.

## Offen für den Entwickler

Genaue Abstände, Achsenbeschriftung und Farben im Rahmen der bestehenden Dashboard-Karten.
