<!-- page decision -->

# Phase A · SDRAM auf dem MEGA65 R6

**Messbericht vom 16. Dezember 2026** · [PDF](phase-a.pdf) · [Arbeitsmappe](status.xlsx) · [Hardwaremessungen](board.csv) · [Prüfaufbau](../../phase-a/README.md) · [Messverfahren](../../phase-a/measurement.md) · [Abnahmekriterien](../../work-plan.md#test-a)

## Empfehlung für die nächste Phase

> **Mit B1 beginnen und U44 zunächst bei 100 MHz betreiben.** Auf dem geprüften R6 versorgt der Controller CPU und VRAM unter der vereinbarten synthetischen Mischlast gleichzeitig. Die mittlere Lesezeit liegt 24,3 % unter dem Zielwert. Bei stärkerer Last reicht der Durchsatz für mehrere Verkehrsklassen nicht mehr aus.

Der [Dauerlauf](vivado/100/20261216T042720Z/01-D.json) erreichte 30 Minuten lang **98,944 MB/s**. Alle vier Klassen erhielten 100 % ihrer Nutzbytes. Die Warteschlangen waren an allen 1.800.000 Millisekundengrenzen leer. Es traten keine erkannten Daten-, FIFO- oder Refreshfehler auf. Der Speicherpfad erfüllt die Kriterien der Phase A für diesen R6.

| Schritt | Auf dem R6 nachgewiesen | Reichweite des Ergebnisses |
|---|---|---|
| A1 · Referenz | Unveränderte Demo mit Vivado 2026.2 gebaut, per JTAG geladen, UART und VGA bestätigt | HDMI offen |
| A2 · U44 | Alle 39 Pins überprüft. CL3, BL4 und erster Lesezugriff korrekt. | Ausgegebener CK bei 253,125° |
| A3 · Integrität | 64 MiB in vier Bänken, drei Muster und alle 256 Schreibmasken | 25.166.849 Vergleiche je Grundprüfung |
| A4 · Konkurrenz | Mischlast und Überlast gemessen. Eingespeister Vergleichsfehler genau einmal erkannt. | S dient der Diagnose |
| A5 · Dauerlauf | 2,592 Milliarden kurze Lesezugriffe in 30 Minuten, Ø 178,766 ns | 12,11 von 16 GPU-Takten im Mittel |

### Warum die Original-GPU als Nächstes folgen sollte

Bei 110 MHz und **132,168 MB/s** Zusatzlast entscheidet die VRAM-Aufteilung mit über den Erfolg. Abwechselnde Zeilen in zwei Bänken beseitigten im [100-ms-Vergleich](interlace/board.csv) einen Rückstand von 29.951 CPU-Aufträgen. Der Vorteil hängt von der Adressfolge ab.

In der Mischlast dauerten 1,56 % der kurzen Lesevorgänge mindestens 280 ns. Ob das die GPU aufhält, hängt vom jeweiligen Auftrag ab. In [B1 und B2](../../work-plan.md#stage-b) sind die Intel-Speicherbausteine im GPU-Pfad zu ersetzen und die Zugriffe des Arbiters in [`gpu.vhd`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu.vhd#L1726-L1797) an U44 anzubinden. Dabei Wartezeiten der [Texturzugriffe](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu_pixelpipeline.vhd#L331-L367) und Fristen des [Zeilenabrufs](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu_videoout.vhd#L313-L355) getrennt messen.

Der Versuch gilt für ein Board und den geprüften Speicherpfad. Die offene [Framework-Prüfung](../../phase-a/cdc-review.md) betrifft vor allem HyperRAM, Scaler und HDMI. Der Entschluss über den vollständigen Port folgt nach B. BIOS, CD-ROM, Spiel und PSX-Controller waren in Phase A nicht angeschlossen.

<!-- page board -->

## Was der R6 in 30 Minuten geleistet hat

Der Test nutzt die erste SDRAM-Bank für ein 2-MiB-Fenster der CPU und die zweite für 1 MiB VRAM. Die synthetischen Quellen erzeugen ununterbrochen Last. Alle anderen Bänke wurden in der vorherigen Integritätsprüfung getestet. Der Stand `a9e38a75fded9771` lief während der gesamten Messung stumm. Die SD-Takte waren inaktiv. Die JTAG-Konfiguration gilt bis zum Ausschalten oder erneuten Laden.

![Lesezeitverteilung des Dauerlaufs und Erfüllung der vier Sollraten](../../assets/phase-a-board.svg)

| Verkehr im Dauerlauf | Aufträge | Nutzdaten je Sekunde | Höchstens offen | Am Ende jeder ms |
|---|---:|---:|---:|---:|
| CPU, fünf Aufträge je Gruppe | 9.000.000.000 | 32,000 MB | 5 | 0 |
| VRAM lesen, 8 Byte | 2.592.000.000 | 11,520 MB | 1 | 0 |
| VRAM lesen, 64 Byte | 518.400.000 | 18,432 MB | 1 | 0 |
| VRAM schreiben, 64 Byte | 1.040.400.000 | 36,992 MB | 1 | 0 |

**Datenvolumen** · 178,0992 GB Nutzdaten beanspruchten 206,8992 GB physische Busübertragungen einschließlich 14,4 GB maskierter Schreibbytes. Im Lastfenster wurden 180 Milliarden Takte gezählt. Der größte Abstand zwischen Refresh-Befehlen lag bei 758 von erlaubten 781 Takten. Die [Aufnahme](vivado/100/20261216T042720Z/run.json) enthält neben der Last rund zwei Sekunden für die Grund- und Abschlussprüfung sowie die Übertragung des Ergebnisses.

**Kurze Lesezugriffe** · Die Hälfte war nach 190 ns abgeschlossen, 99 % nach 280 ns. Der langsamste Zugriff dauerte 430 ns. Der Grenzwert 236,2 ns gilt für den Mittelwert. 7,06 % der einzelnen Zugriffe lagen darüber. Alle 256 Histogrammzähler sind aus dem [CRC-gesicherten Rahmen](vivado/100/20261216T042720Z/01-D.frame) rekonstruierbar.

**Überlast** · Im [ersten 10-ms-Stresstest](vivado/100/20261216T042644Z/04-S.json) erreichte der Controller 107,071 der angebotenen 170,112 MB/s. Kurze Reads hatten Vorrang. Am Fensterende warteten allein 30.033 CPU-Aufträge. Nach Ende der Angebote waren weitere 4,572 ms nötig. Das ist für Dauerbetrieb mit dieser Last zu langsam.

<!-- page series -->

## Wiederholbarkeit und zweite Taktstufe

Bei 100 und 110 MHz folgten auf den ersten Kurztest und den Dauerlauf jeweils zwölf weitere Paare aus M und S. Vor jedem Fenster lief die vollständige Grundprüfung. In allen [52 Kurztests](windows.csv) blieben die Daten fehlerfrei. [Die Auswertung](../../phase-a/campaign.py) prüft Sequenznummer und CRC. Eine im Leerlauf wiederholte Meldung muss bytegleich sein und zählt nur einmal.

| Je 13 Fenster à 10 ms | Nutzdaten in MB/s | Ø Lesen je Fenster in ns | Nachlauf in ms |
|---|---:|---:|---:|
| 100 MHz · Mischlast M | 98,944 | 178,757 bis 178,918 | 0 |
| 100 MHz · Stress S | 106,716 bis 108,778 | 207,952 bis 209,702 | 4,328 bis 4,600 |
| 110 MHz · Mischlast M | 98,944 | 151,147 bis 151,337 | 0 |
| 110 MHz · Stress S | 119,453 bis 119,922 | 192,320 bis 192,703 | 3,267 bis 3,299 |

### Wie der Refresh die Ergebnisse verändert

Ein Refresh unmittelbar vor einer Leseanforderung kann die folgenden Zeilenwechsel und die Reihenfolge der Aufträge verändern. Das [Vergleichsmodell](../../phase-a/sim/schedule.cpp) berechnet die Abläufe für 754 mögliche Anfangslagen bei 100 MHz. Es nutzt dafür keine gemessenen Lastwerte. Für den Langlauf werden wiederkehrende Zustände in 16-ms-Blöcken zusammengefasst. Die direkte Rechnung über 64 ms liefert dieselben Zähler. Auf dem R6 verstrichen die vollen 30 Minuten.

Die [Prognose vom 16. Dezember um 04:37 UTC](refresh/prediction.json) lag vor dem Empfang der Messdaten um 04:57 UTC vor. Sie erwartete einen Mittelwert zwischen 178,7604 und 178,7657 ns, p99 von 280 ns und null Rückstau an den Millisekundengrenzen. Der Messwert 178,765625 ns liegt nahe der Obergrenze. Bei den Startlagen 531 bis 546 stimmen alle [300 Lastfelder](refresh/matches.csv) einschließlich sämtlicher Histogrammzähler gleichzeitig überein. Welche dieser 16 Lagen tatsächlich vorlag, bleibt offen.

### Was 110 MHz bringen

Auch der [zweite Dauerlauf](vivado/110/20261216T050020Z/01-D.json) erreichte 30 Minuten lang 98,944 MB/s ohne erkannte Datenfehler oder Rückstau. Bei 110 MHz sank die mittlere Lesezeit um **15,4 % auf 151,214 ns**. 99 % der Zugriffe dauerten höchstens 245,455 ns. Der längste benötigte 354,545 ns. Der Anteil über 16 GPU-Takten sank von 7,06 auf 1,78 %. Für B bleibt 100 MHz wegen der höheren internen Setup-Reserve der Ausgangspunkt.

Der UART-Empfang am PC brach um 05:23 UTC aus ungeklärter Ursache ab. Ab 05:28 UTC lauschte der PC erneut. Um 05:30 UTC traf [Rahmen 6](vivado/110/20261216T050020Z/run.json) mit gültiger CRC ein. Es wurde kein zweiter Startbefehl gesendet. Erstsendung und Wiederholung sind dabei ununterscheidbar. Die 198 Milliarden Lasttakte und alle 300 Lastfelder passen zur [110-MHz-Prognose](refresh/prediction-110.json) für die Startlagen 230 bis 233.

### Grenze des Tests

Alle gelesenen Wörter werden geprüft. Nach jedem Lastlauf werden zusätzlich 8.192 CPU-Schreibpositionen und 32.768 VRAM-Wörter zurückgelesen. Da wiederholte Schreibvorgänge denselben Wert setzen, kann eine einzelne verlorene Wiederholschreibung unentdeckt bleiben. Adressfolgen werden aus Zählern rekonstruiert. Die Größe echter FIFOs ist in B aus den tatsächlichen Anforderungen abzuleiten.

<!-- page bounds -->

## Wie lange darf ein einzelner Auftrag warten?

Bei 100 MHz liegt ein vollständiges 64-Bit-Lesewort spätestens **320 ns** nach dem ersten stabilen Angebot direkt am SDRAM-Controller vor. Der Dauerlauf misst ab einem früheren Zeitpunkt, dem planmäßigen Angebot an der Lastquelle. Dort dauerte der längste Zugriff 430 ns. Für diesen Zugriff entfielen folglich mindestens 110 ns auf die Strecke außerhalb des Controllers, einschließlich Wartezeit und Übergabe.

![Erreichter Grenzfall eines Leseauftrags bei 100 MHz](../../assets/phase-a-service.svg)

Der längste Ablauf beginnt direkt nach einem READ auf eine andere Zeile derselben Bank. Zunächst muss diese Zeile offen bleiben. Nach dem Wechsel zur Zielzeile wird ein Refresh fällig. Er erzwingt das Schließen aller Bänke und das erneute Öffnen der Zielzeile. Erst dann geht der READ an U44.

| Takt | Annahme bis Takt | 64 Bit gelesen bis Takt | Lesezeit | Schreibzeit |
|---|---:|---:|---:|---:|
| 100 MHz | 23 | 32 | 320,0 ns | 270,0 ns |
| 110 MHz | 24 | 33 | 300,0 ns | 254,5 ns |
| 133 MHz | 29 | 38 | 285,7 ns | 248,1 ns |
| 162 MHz | 32 | 41 | 253,1 ns | 222,2 ns |

Die [Grenzen](service/limits.csv) gelten für die digitale Logik ab Takt 0 bei abgeschlossenem Start, gehaltenem Auftrag und ohne Reset. Ein SAT-Solver prüft, ob irgendein zulässiger Ausgangszustand die Annahme länger verzögern kann. Jede Grenze wurde auch durch eine [konkrete Befehlsfolge](service/commands.csv) aus einem echten RTL-Reset erreicht. Die beiden höheren Frequenzen sind Rechenfälle ohne Hardwarefreigabe.

### Weitere Invarianten

[Zeitliche Induktion über neun Schritte](formal/proofs.csv) belegt 52 Prüfbedingungen je Taktstufe für beliebig lange digitale Abläufe nach einem Reset. Dazu gehören die Abstände der Speicherbefehle, Refresh-Frist, Masken und Reihenfolge der Daten sowie die Zuordnung der Antworten. Zwei [absichtlich veränderte Kopien](formal/witnesses.csv) mit verfrühtem WRITE oder verspätetem Refresh verletzen die erwarteten Bedingungen.

Die Prüfung umfasst weder das Verhalten des externen Chips noch konkurrierende Quellen vor dem Controller. Für eine Zusage an die PSX-GPU ist die Wartezeit der Zuteilung mit einzurechnen.

<!-- page budget -->

## Warum die Überlast eine Grenze setzt

Auf dem 16-Bit-Bus sind bei 100 MHz theoretisch 200 MB/s möglich. Die Stresslast verlangt 170,112 MB/s Nutzdaten. Wegen der 32-Bit-Zugriffe der CPU entstehen weitere 24 MB/s durch überlesene oder maskierte Bytes. Für Zeilenwechsel, Richtungswechsel und Refresh verbleiben rechnerisch nur 2,94 % der Takte.

![Untere Grenze des nötigen Taktbudgets für M und S](../../assets/phase-a-budget.svg)

Allein die CPU erzwingt im Stressprofil 1.500 Wechsel von Lesen auf Schreiben je Millisekunde. Ein Wechsel benötigt nach den vier Grundtakten mindestens fünf zusätzliche Takte. Bereits 97.056 Datentakte und 7.500 zusätzliche Takte ergeben 104.556 Takte je Millisekunde. Bei 100 MHz sind nur 100.000 verfügbar.

### Zusätzliche Kosten der CPU-Zeilen und des Refresh

Die [Untergrenze](budget.csv) setzt ideale VRAM-Zeilentreffer voraus. Sie zählt die Kosten eines Zeilenwechsels und des Richtungswechsels im selben Intervall nur einmal, soweit sie sich überlappen. Das [Rechenmodell](../../phase-a/budget.py) lässt beliebige dazwischenliegende VRAM-Befehle zu. Es erhält die Reihenfolge der CPU-Aufträge, die heutige BL4-Aufteilung und die Sperrzeiten des Controllers.

| Profil und Takt | Mindestbedarf für alle Daten in 10 ms | Verfügbar | Überschreitung |
|---|---:|---:|---:|
| M bei 100 MHz | 664.889 Takte | 1.000.000 | keine |
| S bei 100 MHz | 1.101.979 Takte | 1.000.000 | 101.979 Takte |
| S bei 110 MHz | 1.103.258 Takte | 1.100.000 | 3.258 Takte |

Bei 100 MHz erfordert selbst das reduzierte Ziel von 99 % je Klasse für S mindestens 1.091.050 Takte. Bei 110 MHz lässt die Rechnung 99 % rechnerisch offen. Die Messung verfehlt auch dort dieses Ziel. S ist eine Diagnose für den Architekturentwurf.

Für B lohnt es sich, direkt am GPU-Anschluss die tatsächlich nötigen Daten, Zeilentreffer und Wartezeiten zu messen. Bei Überlast zuerst die Anzahl physischer Zugriffe reduzieren, etwa durch zusammengefasste Schreibvorgänge und einen lokalen Lesepuffer. Dabei ist zu prüfen, ob unmittelbar folgende Lesezugriffe bereits die neuen Daten sehen.

<!-- page interlace -->

## Reicht eine andere Priorität für Interlace?

[Fall 11 der Studie](../sdr-probe.csv) zeichnet und liest abwechselnd gerade oder ungerade Zeilen. In einem Feld von 16,654 ms kamen dort 21.600 kurze Lesezugriffe, 96.004 weitere Lesewörter und 57.600 Schreibwörter zusammen. Das damalige GPU-Zeitmodell lieferte konstante Lesedaten. Für diesen Zusatztest verwenden wir nur die mittleren Raten aus dem Versuch.

Der [Lastgenerator](../../phase-a/sim/load11.py) fordert je Millisekunde 1.297 einzelne 8-Byte-Wörter, 721 längere Leseabschnitte und 432 Schreibabschnitte mit je 64 Byte an. Das sind 84,168 MB/s VRAM und mit der vorgesehenen CPU-Last von 48 MB/s zusammen **132,168 MB/s**. Die Rate liegt zwischen M und S. Alle VRAM-Zugriffe nutzen hier dieselbe Bank.

![Beste Mindestversorgung aller vier Klassen für jede der 16 Prioritäten](../../assets/phase-a-priority.svg)

In jedem 10-ms-Fenster zählt die niedrigste Bedienrate der vier Klassen. Die Grafik zeigt für jede Priorität die günstigste der untersuchten Refresh-Lagen. Bei [25.376 Berechnungen](interlace/priority/summary.csv) erreichte keine Kombination die 99 % je Klasse. Die Lasten im Diagramm sind reine Zeitmodelle. Die Einstellungen 0 und 5 wurden zusätzlich gegen RTL-Zähler der ursprünglichen Lastprofile geprüft.

| Takt | Vorrang für fünf CPU-Aufträge | Für sechs | Für zehn |
|---|---:|---:|---:|
| 100 MHz | 76,79 % | 84,93 % | 60,80 % |
| 110 MHz | 96,16 % | 97,63 % | 94,99 % |

Bei 110 MHz und sechs CPU-Aufträgen begrenzt die CPU-Rate das Ergebnis. Mit zehn schaffen die längeren VRAM-Lesevorgänge selbst im günstigsten Fenster nur 94,99 %. Eine höhere CPU-Priorität kann also den Engpass verschieben.

Der nächste Versuch hält die Gewichtung bei fünf und verteilt den VRAM auf zwei physische Bänke desselben U44. Damit kann eine Zeile in der zweiten Bank geöffnet bleiben, während die erste Bank eine andere Zeile bedient.

<!-- page banks -->

## Zwei Bänke am selben Datenbus

Für den [Vergleich der Adressierung](interlace/summary.csv) greifen wir bei gleicher Last entweder auf eine Bank zu, teilen den VRAM in zwei Hälften oder verteilen seine 2-KiB-Zeilen abwechselnd auf Bank 1 und 2. Die CPU bleibt in Bank 0. Die [Abbildung](../../phase-a/measurement.md#vergleich-der-vram-adressierung) vertauscht vollständige Zeilen mit einem freien Bereich ab MiB 33. Karten, BIOS und Hauptspeicher behalten ihre Adressen.

Die zwölf RTL-Simulationen umfassen jeweils den 64-MiB-Speichertest und 100 ms Last. Die ersten beiden Messspalten zeigen die erzielte Nutzrate und die mittlere kurze Lesezeit im RTL. Für die letzten beiden Spalten berechnet das Zeitmodell **alle** Refresh-Startlagen. Angegeben sind die niedrigste Bedienrate einer Klasse und der größte Rückstand einer einzelnen Klasse an einer Millisekundengrenze.

| MHz | CPU in MB/s | VRAM | RTL in MB/s | Ø Lesen | Minimum | Rückstand |
|---:|---:|---|---:|---:|---:|---:|
| 100 | 32 | Eine Bank | 116,168 | 209,8 ns | 100 % | 0 |
| 100 | 32 | Hälften | 116,168 | 143,0 ns | 100 % | 0 |
| 100 | 32 | Abwechselnd | 116,168 | 178,4 ns | 100 % | 0 |
| 110 | 32 | Eine Bank | 116,168 | 175,4 ns | 100 % | 0 |
| 110 | 32 | Hälften | 116,168 | 126,7 ns | 100 % | 0 |
| 110 | 32 | Abwechselnd | 116,168 | 154,0 ns | 100 % | 0 |
| 100 | 48 | Eine Bank | 120,264 | 218,6 ns | 76,290 % | 177.825 |
| 100 | 48 | Hälften | 131,710 | 161,1 ns | 98,994 % | 7.544 |
| 100 | 48 | Abwechselnd | 126,955 | 192,6 ns | 89,139 % | 81.459 |
| 110 | 48 | Eine Bank | 130,251 | 200,3 ns | 95,996 % | 30.031 |
| 110 | 48 | Hälften | 132,168 | 133,7 ns | 100 % | 0 |
| 110 | 48 | Abwechselnd | 132,168 | 169,4 ns | 100 % | 15 |

### Warum die beste Zahl täuschen kann

Bei 100 MHz und 48 MB/s CPU-Anforderung liefert die Variante mit zwei Hälften im einzelnen RTL-Lauf 99,045 % der CPU-Nutzbytes. Unter den 754 möglichen Startlagen sinkt der Wert auf 98,994 %. Selbst bei erfülltem Mittelwert für die kurzen Lesezeiten reicht der Durchsatz hier nicht zuverlässig aus.

Der Vorteil der Hälften entsteht durch getrennte Adressbereiche. Alle kurzen Reads liegen in der unteren Hälfte, alle langen Reads und Writes in der oberen. Bei echten Texturen und Zeichenflächen kann sich das ändern. Deshalb verwendet der zusätzliche R6-Prüfaufbau die abwechselnde Verteilung. Bei 110 MHz sinkt damit die Zahl der Zeilenöffnungen im simulierten Fenster von 397.482 auf 298.002. Das sind 25,0 % weniger.

Für jede Simulation stimmt der vollständige Lastdatensatz mit mindestens einer Startlage überein. Das ergibt [9.516 berechnete Fenster](interlace/summary.csv). Die beiden Stellungen des umschaltbaren Aufbaus liefern jeweils [318 identische Zählerwörter](interlace/comparison.csv) gegenüber der separat erzeugten Schaltung. Nur die beiden Protokollfelder für Kennung und Modus werden getrennt geprüft.

<!-- page stride -->

## Weshalb jede zweite Zeile kritisch ist

Eine VRAM-Zeile umfasst 1.024 Halbwörter und passt genau in eine SDRAM-Zeile. Über Bit 11 der Byteadresse lässt sich zwischen geraden und ungeraden Zeilen unterscheiden. Beim Abruf nur gerader Zeilen bleibt dieses Bit aber immer null. Für diesen Datenstrom verschwindet der Vorteil der zweiten Bank.

![Folge der physischen Bänke für drei mögliche Adressfunktionen](../../assets/phase-a-stride.svg)

Der [zusätzliche Modellversuch](../../phase-a/sim/stride.py) ändert nur den Zeilenabstand und die Auswahl der Bank. Jede VRAM-Klasse behält ihren Adressbereich. Bei 110 MHz werden 132,168 MB/s über 100 ms angeboten. Die Tabelle zeigt den **höchsten Rückstand einer Klasse an einer Millisekundengrenze** unter allen [14.976 berechneten Fenstern](interlace/stride/summary.csv).

| Logische Zeilenfolge im VRAM | Bit 11 | Bit 12 | Bit 11 XOR Bit 12 |
|---|---:|---:|---:|
| Alle Klassen fortlaufend | 15 | 15 | 30 |
| Alle nur gerade oder alle nur ungerade | 30.031 | 15 | 15 |
| Kurze Reads fortlaufend, lange Transfers gerade | 62 | 11 | 4 |
| Kurze Reads fortlaufend, lange Reads gerade, Writes ungerade | 4 | 11 | 5 |
| Alle nur jede vierte Zeile | 30.031 | 30.031 | 30.031 |

Bei Zugriff nur auf gerade oder nur auf ungerade Zeilen ergibt sich mit Bit 11 in allen 832 Startlagen dieselbe Zählerfolge wie mit einer VRAM-Bank. Bit 12 und XOR liefern dieselben Zähler wie die ursprünglich abwechselnde Verteilung. Jeder vierte Zeilenanfang ab Zeile 0 fällt bei allen Verfahren in Bank 1. Bit 12 und XOR sind ausschließlich Modellvarianten.

### Folgerung für die Original-GPU

Die GPU kann je nach Zeichenbefehl und [Halbbild](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu_rect.vhd#L280-L285) einzelne Zeilen auslassen. Dass dann sämtliche Textur-, Bild- und Zeichenaufträge dieselbe Zeilenfolge verwenden, ist eine Testannahme. Für B2 sollten die logischen VRAM-Adressen der drei Klassen vor der Zuordnung zu den Bänken protokolliert werden. Entscheidend sind der reale Rückstau und die Fristen der GPU bei derselben Folge von Zeichenbefehlen.

<!-- page paired -->

## Gleiche Last, andere VRAM-Adressen

Auf demselben R6 lief ein [umschaltbarer Speichertest](interlace/board/summary.json) bei 110 MHz. Der erste Build scheiterte mit [elf internen Setup-Verletzungen](interlace/board-first/lanes.json). Mit [Performance_Explore](https://docs.amd.com/r/2026.1-English/ug904-vivado-implementation/Implementation-Strategies-7-Series-UltraScale-and-UltraScale) erreichte Vivado bei identischem HDL und gleichen Zeitvorgaben WNS +0,014 ns und WHS +0,025 ns. Die knappe interne Reserve und der synthetische Verkehr begrenzen die Übertragbarkeit.

Für den direkten Vergleich bleibt derselbe Bitstream geladen. Der Prüfkern legt die Adressierung jeweils vor dem vollständigen Speichertest fest. Danach fordert er 48 MB/s CPU- und 84,168 MB/s VRAM-Verkehr an. Alle geprüften Daten stimmten. Die Fehlereinspeisung vor den Lastläufen erzeugte genau eine Meldung.

![Anteil abgeschlossener kurzer Reads in den ersten beiden Messfenstern](../../assets/phase-a-banks.svg)

| Erste Messung je Anordnung | [Eine Bank](interlace/board/20261216T064025Z/03-S.json) | [Zeilen abwechselnd](interlace/board/20261216T064025Z/04-M.json) |
|---|---:|---:|
| Nutzrate in 100 ms | 130,251 MB/s | 132,168 MB/s |
| CPU-Nutzbytes im Fenster | 96,007 % | 100 % |
| CPU-Aufträge am Ende offen | 29.951 | 0 |
| Nachlauf | 1,771 ms | 0 ms |
| SDRAM-Zeilenöffnungen | 397.445 | 297.919 |
| Ø Lesen / p99 | 200,318 / 272,727 ns | 169,497 / 272,727 ns |

Die drei VRAM-Klassen erhielten jeweils 100 %. Die andere Anordnung spart ein Viertel der Zeilenöffnungen und senkt die mittlere Lesezeit um 15,4 %. P99 und Maximum (400 ns) bleiben gleich. Über [13 Messpaare](interlace/windows.csv) standen am Ende mit einer VRAM-Bank 29.717 bis 29.991 CPU-Aufträge aus, mit abwechselnden Zeilen stets null.

### Zusätzliche 30 Minuten mit abwechselnden Zeilen

Im [Dauerlauf](interlace/board/20261216T064055Z/01-D.json) schloss der R6 **237.902.399.964 von 237.902.400.000 Byte** rechtzeitig ab. Für sechs CPU-Aufträge mit 36 Byte benötigte er weitere 30 Takte oder 273 ns. An einer Millisekundengrenze waren höchstens 15 CPU-Aufträge offen. Die 2.334.600.000 kurzen Lesezugriffe dauerten im Mittel 169,523 ns. Alle 300 Lastzähler stimmen für die Startlagen 180 bis 186 mit der [vorher erstellten Prognose](interlace/prediction.json) überein.

<!-- page packets -->

## Wenn die Bilddaten auf einmal anfallen

Die R6-Versuche verteilen die Last gleichmäßig. Eine 640-Pixel-Zeile mit 24 Bit Farbe benötigt jedoch 1.920 Byte. Für diesen [Simulationstest](../../phase-a/measurement.md#gebündelte-leseaufträge) fordern wir 30 Abschnitte zu je 64 Byte in 30 aufeinanderfolgenden Takten an. Adressen, Reihenfolge und Gesamtmenge je Klasse bleiben erhalten. Die kurzen Lesezugriffe haben weiter Vorrang.

Im Fenster von 100 ms beginnen 1.440 Gruppen im Abstand von 69,44 µs. 43.200 der 72.100 langen Leseaufträge gehören zu diesen Gruppen. Die anderen behalten ihre ursprünglichen Zeitpunkte.

### Zeit bis zum letzten Datenwort

Die [6.344 Modellfenster](interlace/packets/summary.csv) liefern die längste Gruppendauer und den höchsten CPU-Rückstand am Ende. „Überlappung“ zählt je Fenster die bei Beginn der nächsten Gruppe noch offenen Gruppen. Für die letzte Gruppe gilt das Fensterende.

| MHz | CPU in MB/s | VRAM | Gruppe max. | Überlappung | CPU offen |
|---:|---:|---|---:|---:|---:|
| 100 | 32 | Eine Bank | 37,44 µs | 0 | 0 |
| 100 | 32 | Abwechselnd | 36,96 µs | 0 | 0 |
| 110 | 32 | Eine Bank | 29,17 µs | 0 | 0 |
| 110 | 32 | Abwechselnd | 28,01 µs | 0 | 0 |
| 100 | 48 | Eine Bank | 1.270,43 µs | 1.217–1.411 | 177.910 |
| 100 | 48 | Abwechselnd | 43,79 µs | 0 | 78.193 |
| 110 | 48 | Eine Bank | 36,77 µs | 0 | 15.565 |
| 110 | 48 | Abwechselnd | 36,11 µs | 0 | 0 |

**Ein rechtzeitiger Bildabruf allein genügt nicht.** Bei 110 MHz mit 48 MB/s CPU-Last gibt es keine Überschneidungen. Die CPU bekommt bei einer VRAM-Bank dennoch weniger als 98 % ihrer Nutzbytes. Mit abwechselnden Zeilen erhält sie alle.

### Startzeiten aus dem Halbbild der Studie

Die [240 Zeilenstarts](../gpu-traces/11-162-48-8-true.log) aus dem früheren GHDL-Versuch liegen während der aktiven Bildausgabe nur 63,55 bis 63,57 µs auseinander. Wir wiederholen diese Folge mit Austastpause sechsmal und prüfen erneut beide Anordnungen bei 110 MHz und 48 MB/s CPU-Anforderung.

Über jeweils [832 Refresh-Lagen](interlace/cadence/summary.csv) beträgt die längste Gruppendauer mit einer Bank 36,65 µs, mit zwei Bänken 35,86 µs. Bei einer Bank sind am Ende noch 13.575 bis 14.021 CPU-Aufträge offen, mit zwei Bänken durchweg null. Bis zu 31 lange Leseaufträge waren gleichzeitig im System. Das ist bei der späteren Pufferung zu berücksichtigen.

Verilator prüft die Angebote und Abschlüsse [ohne](interlace/packet-rtl/summary.csv) und [mit Austastpause](interlace/cadence/lines.csv). Die Zeilenfolge stammt aus dem GPU-Protokoll. Echte VRAM-Adressen, Pufferfüllstand und Zeichenzeit sind in B zu messen.

<!-- page hardware -->

## Referenzmessung auf dem R6

Am 16. Dezember 2026 um 03:14:21 UTC wurde die unveränderte M2M-Demo mit openFPGALoader 1.2.0 über JTAG in den flüchtigen FPGA-Speicher geladen. Der [JTAG-Scan](vivado/demo/20261216T031421Z/jtag.log) bei 6 MHz identifiziert einen Artix-7 200T, IDCODE `0x03636093`. Die Boardrevision wurde separat am Gerät bestätigt. Das Laden verwendete `--write-sram`. Es erfolgte kein Flash-Programmiervorgang.

Der [Lauf](vivado/demo/20261216T031421Z/run.json) ist über die SHA-256 des Bitstreams mit dem [Vivado-Bericht](vivado/demo/summary.json) verknüpft. In zwölf Sekunden wurden 397 Byte bei 115.200 Baud erfasst. Der [Konsolenauszug](vivado/demo/20261216T031421Z/demo.uart) enthält die Startmeldung der Firmware und den Core-Namen `M2M DEMO CORE V1.0`. Das englische Begrüßungsbild über VGA wurde am Gerät bestätigt. HDMI wurde nicht geprüft.

### Ressourcen mit und ohne Speichertest

Vivado 2026.2, Build 6713330, verwendete den Baustein `xc7a200tfbg484-2`. Die Untergruppen sind im jeweiligen Gesamtwert enthalten. Die [100-MHz-Fassung](vivado/100/summary.json) lässt den Audiopfad teilweise entfallen und enthält den Messkern. Das erklärt den Rückgang der DSP-Zahl.

| Stand | LUTs | Flipflops | RAMB36 | RAMB18 | DSPs |
|---|---:|---:|---:|---:|---:|
| Demo nach Synthese | 15.831 | 15.700 | 47 | 17 | 63 |
| Demo nach Routing | 15.059 | 12.305 | 47 | 17 | 63 |
| Davon Framework | 14.220 | 11.657 | 47 | 17 | 58 |
| Test nach Routing | 19.482 | 17.109 | 49 | 17 | 61 |
| Davon Messkern | 4.619 | 4.983 | 2 | 0 | 0 |

### Timing und Taktübergänge

Alle 28.550 zu routenden Netze sind verbunden. Für die erfassten Pfade beträgt [WNS +0,205 ns und WHS +0,012 ns](vivado/demo/20261216T031421Z/reports/timing.tsv), TNS und THS sind null. Es gibt keine internen Endpunkte ohne Zeitvorgabe. Beim Prüfen der externen Signale nennt Vivado 25 Eingangs- und 57 Ausgangsfälle ohne Delay-Angabe. Die Demo hält U44 inaktiv.

Der [CDC-Bericht der Vorlage](vivado/demo/critical.csv) enthält 86 kritische Befunde. Davon betreffen 33 die Übertragung von HyperRAM-Zählern an QNICE, 27 den HyperRAM-Empfang, 18 die Bild- und Tonpipeline und acht weitere Steuer-, Zähler- und Audiopfade. Die VHDL-Quellen enthalten [Stabilitätsprüfungen](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/cdc_stable.vhd#L53-L68) und einen [HyperRAM-FIFO](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/controllers/hyperram/hyperram_fifo.vhd#L92-L150). Das allein belegt keine fehlerfreie Übertragung sämtlicher Daten und Reset-Signale.

Hinzu kommen acht DRC-Hinweise `REQP-1580` zur [HDMI-Taktführung](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/controllers/HDMI/video_out_clock.vhd#L577-L605). Die Bildausgabe über HDMI steht noch aus.

<!-- page routing -->

## Vom ersten Routing zur Messschaltung

Blatt 8 des [R6-Schaltplans TE0765-06](https://github.com/MEGA65/mega65-user-guide/blob/master/assets/TE0765-06.PDF) weist U44 als IS42S16320F-6BL aus. Der unabhängige [Pinabgleich](r6-u44.csv) bestätigt alle 39 Verbindungen zwischen FPGA und SDRAM. Dazu gehören 16 bidirektionale Datenleitungen, 22 weitere Ausgänge und der ausgegebene Takt CK. Die Schaltung legt beide PCM-Kanäle auf null, aktiviert Mute und hält die Taktausgänge beider SD-Anschlüsse inaktiv.

### Erster Versuch bei 100 MHz und 180°

Die [erste Implementierung](vivado/100-first/summary.json) scheiterte mit WHS −1,545 ns und THS −24,376 ns. Alle 16 DQ-Eingänge waren betroffen. Vivado beendete den Lauf vor der Bitstream-Erzeugung. Dieser Stand wurde nie auf das Board geladen.

Der Syntheselauf hatte je Datenleitung zwei Abtastregister erzeugt. Eine Kopie lag am Pin, die andere weiter im FPGA. Für die späteste Kopie blieben nur +0,148 ns Setup-Reserve. Die früheste Kopie brauchte mindestens 1,545 ns mehr Hold-Reserve. Eine gemeinsame Phasenänderung allein konnte [beide Bedingungen](vivado/100-first/io-paths.csv) bei dieser Platzierung nicht erfüllen.

Zusätzlich meldete Vivado 16 Konflikte des Typs `AVAL-250`. Ausgangsdaten und Treiberfreigabe hatten verschiedene Reset-Signale. Der [überarbeitete Controller](../../phase-a/rtl/u44_controller.sv) nutzt ein gemeinsames Eingangsregister pro Bit und verarbeitet den Reset für die Treiberfreigabe am Dateneingang. Bis zum ersten Schreibzugriff bleiben die Treiber hochohmig.

### Wahl der Phase

Ein MMCM-Schritt bei 100 MHz entspricht 156,25 ps. Mit 15 zusätzlichen Schritten liegt die steigende CK-Flanke bei 264,375° oder 7,344 ns nach der Logikflanke. Am Rückweg ändern sich die Setup- und Hold-Beziehungen damit auf 12,656 und 2,656 ns. In diesem Entwicklungsstand wartete der Controller noch einen Takt zu lange auf die erste Antwort.

Mit 15 Schritten lagen [alle 48 Datenregister](vivado/100-reset/dq-registers.tsv) direkt an den Pins. Die [108 geprüften Pfade](vivado/100-reset/io-paths.csv) bewältigten Setup und Hold. Beim Lesen blieben +1,134 bzw. +0,799 ns, beim Schreiben +4,732 bzw. +0,215 ns. Ein [Reset-Risiko im Histogrammspeicher](vivado/100-reset/summary.json) verhinderte den Einsatz auf dem Board. Der überarbeitete Entwurf synchronisiert Taster und Lock getrennt und verwendet ein weiteres synchrones Reset-Register.

Die Verschiebung von 15 auf 13 Schritte gleicht die beiden kleinsten Reserven rechnerisch an. Bei 253,125° liegt die CK-Flanke 7,031 ns nach der Logikflanke. Die [Vierzustandssimulation](aperture-100-centered.csv) prüft 15 Kombinationen mit 11, 13 und 15 Schritten. Neun Fälle im Modellfenster liefern die erwarteten vier Wörter. In sechs Fällen außerhalb des Fensters erkennt der Test den Abtastfehler.

### Was der Speichertest über den Scaler aussagt

Der Prüfling nutzt vom laufenden Framework nur den 50-MHz-Takt der QNICE-PLL. Im Messkern erkennt Vivado drei synchronisierte Übergänge für Reset, UART und Zeitnormal. Sämtliche 85 kritischen Ziele liegen im Framework und waren bereits in der Demo enthalten. Durch Mute entfällt ein Audiopfad.

Die [Analyse der Taktübergänge](../../phase-a/cdc-review.md) ordnet auch die 21 Eingangs- und 52 Ausgangsmeldungen ohne externes Delay ein. Alle synchronen U44-Datenpfade sind erfasst. Für B3 bleiben besonders die Freigabe am ersten und letzten RWDS-Impuls des HyperRAM und die Übergänge des Scalers beim Moduswechsel offen.

<!-- page alignment -->

## Ein Halbwort zu spät

Der erste R6-Versuch mit gültigem Routing scheiterte bei **allen 25.166.849 Vergleichen**. Die [Timingwerte](vivado/100-alignment/summary.json) waren positiv. Das erste [Fehlerwort](vivado/100-alignment/20261216T040919Z/00-initial.json) an der Adresse `0x001ffff8` lautete `0123 0123 4567 89ab`. Erwartet war `0123 4567 89ab cdef`. Auf dem 16-Bit-Bus kommt das niederwertigste Halbwort zuerst. Das fehlende `cdef` und die Verschiebung der drei Folgewörter grenzten die Ursache auf die zeitliche Zuordnung ein.

![Erster READ bei 100 MHz und Abtastung der vier Halbwörter](../../assets/phase-a-alignment.svg)

### Korrektur des Lesezeitpunkts

Die anfängliche RTL-Fassung und beide Speichermodelle enthielten dieselbe falsche Annahme. Bei CL3 beginnt die Ausgabe des ersten Worts laut [ISSI, Seite 26](https://datasheet.lcsc.com/datasheet/pdf/263f4748638457a6dececb347c992d4d.pdf?productCode=C1352204#page=26) bereits nach der zweiten Taktflanke hinter READ. Bis zur dritten Flanke muss das Wort gültig sein.

Der [Controller](../../phase-a/rtl/u44_controller.sv) stellt den Befehl am Logiktakt n bereit. Der Speicher übernimmt ihn am verzögerten CK. Das Eingangsregister erfasst die Halbwörter bei n+4 bis n+7. Bei n+8 steht das vollständige 64-Bit-Wort im Ausgangsregister, bei n+9 übernimmt es der Verbraucher. Die Zuordnung der Daten wurde um eine Flanke vorgezogen. Die externen Delay-Grenzen blieben bestehen.

### Gegenprobe ohne das ursprüngliche Speichermodell

Die [separate Testbench](../../phase-a/sim/alignment_tb.sv) legt vier Werte zu festen Zeitpunkten an. Bei der alten Zuordnung reproduziert sie die Abweichung exakt, wenn der Bus den letzten Wert beibehält. Bei hochohmigem Bus ist das oberste Halbwort undefiniert. Mit dem korrigierten Ablauf ergeben [beide Gegenproben](alignment.csv) das vollständige Sollwort. Die tatsächliche Spannung auf dem ungetriebenen Bus bleibt unbekannt.

Auf demselben R6 lief der [korrigierte Integritätstest](vivado/100/20261216T042644Z/00-initial.json) fehlerfrei. Ein absichtlich um ein Bit abweichender [Sollwert](vivado/100/20261216T042644Z/01-F.json) erzeugte genau eine Meldung an der vorgesehenen Adresse. Direkt danach lieferte ein erneuter [Kontrolllauf](vivado/100/20261216T042644Z/02-I.json) null Fehler.

<!-- page clocks -->

## Wie viel Spielraum bleibt beim Takt?

Das [100-MHz-Projekt](vivado/100/summary.json) verbindet alle 37.770 Netze. Die 108 Prüfungen für Setup und Hold umfassen 16 Dateneingänge und 38 Ausgänge. Die [64 Wege der Datenregister und Treiberfreigaben](vivado/100/drive-paths.csv) wurden zusätzlich einzeln geprüft.

| Vollständiges Design | 100 MHz | 110 MHz |
|---|---:|---:|
| Phase des Speichertakts | 253,125° | 243,000° |
| WNS / WHS, gesamtes FPGA | +0,249 / +0,040 ns | +0,093 / +0,044 ns |
| TNS / THS | 0 / 0 ns | 0 / 0 ns |
| Setup / Hold intern in U44-Logik | +0,298 / +0,076 ns | +0,093 / +0,121 ns |
| Setup / Hold am Eingang | +1,446 / +0,486 ns | +0,533 / +0,510 ns |
| Setup / Hold an den DQ-Ausgängen | +4,446 / +1,081 ns | +3,561 / +1,077 ns |
| Setup / Hold der Treiberfreigabe | +4,419 / +0,528 ns | +3,534 / +0,524 ns |

Der [110-MHz-Entwurf](vivado/110/summary.json) erreicht seine kleinste Setup-Reserve in einem Zählerpfad der Lastmessung. Die Reserven für die künftige GPU sind erst nach ihrer Integration messbar. Die Ergebnisse setzen eine geschätzte Platinendifferenz von ±0,30 ns beim Schreiben und 0 bis 1 ns für Hin- und Rückweg beim Lesen voraus.

### Zeitfenster bei 133 und 162 MHz

Der [isolierte Controller](pads/summary.csv) liefert bei 100 und 110 MHz dieselben schlechtesten Ein- und Ausgangszeiten wie der vollständige Entwurf. Bei 133 und 162 MHz vergleichen wir zwei globale Taktpuffer mit einem gemeinsamen Puffer für Logik und invertierten ODDR-Takt. Alle vier Versuche verwenden 180°.

| Takt | Taktpuffer | Setup Eingang | Hold Eingang | Spielraum für Phasenlage |
|---|---|---:|---:|---:|
| 133 MHz | getrennt | −0,329 ns | −0,389 ns | −0,718 ns |
| 133 MHz | gemeinsam | −0,095 ns | −0,189 ns | −0,284 ns |
| 162 MHz | getrennt | −2,323 ns | +0,309 ns | −2,014 ns |
| 162 MHz | gemeinsam | −2,089 ns | +0,509 ns | −1,580 ns |

Eine negative Breite schließt unter diesen Annahmen bei gleicher Platzierung einen gemeinsamen Abtastzeitpunkt aus. Beim gemeinsamen Puffer ist die Phase fest.

Bei [133 MHz](vivado/133-first/clock-groups.txt) scheitern 921 Setup- und 16 Hold-Prüfungen. Bei [162 MHz](vivado/162-first/clock-groups.txt) betreffen 6.290 Setup-Verletzungen die U44-Logik, 16 die Eingänge und neun das HyperRAM. WNS und WHS liegen bei [−1,001 / −0,389 ns und −3,141 / +0,029 ns](routed.csv). Beide Builds endeten ohne Bitstream. Der [kritischste Pfad](vivado/162-first/logic-paths.csv) verbindet Grundprüfung und Rückstandszähler. Für höhere Taktraten den Befehlspfad mit Registern aufteilen und die Abtastung mit gemessenen Platinenlaufzeiten neu auslegen.

<!-- page margin -->

## Drei Phasenlagen auf demselben R6

Bei 100 MHz wurde der Speichertakt in drei eigenen Implementierungen um 11, 13 oder 15 MMCM-Schritte gegenüber 180° verzögert. Die Vorgaben für die Leiterplatte, die Ausgangstreiber und der Controller blieben gleich. Beide äußeren Punkte liegen 312,5 ps vom gewählten Arbeitspunkt entfernt.

![Rechnerische Zeitreserve bei drei gemessenen Takteinstellungen](../../assets/phase-a-margin.svg)

Die Punkte zeigen die gerouteten Einstellungen. Die Balken geben an, wie weit sich die Flanke bei unveränderten Signalwegen und Taktunsicherheiten rechnerisch verschieben ließe. Eine frühere Flanke verkürzt die Hold-Reserve am Dateneingang. Eine spätere verkürzt die Hold-Reserve der Treiberfreigabe. Die [140 einzelnen Prüfungen je Entwurf](margin.csv) folgen der erwarteten Verschiebung bis auf 0,5 ps Rundung.

| Schritte | WNS | WHS | Ø Lesen im ersten M-Lauf | Ergebnis |
|---|---:|---:|---:|---|
| [+11](vivado/100-p11/20261216T054413Z/03-M.json) | +0,151 ns | +0,049 ns | 178,826 ns | Bestanden |
| [+13](vivado/100/20261216T042644Z/03-M.json) | +0,249 ns | +0,040 ns | 178,863 ns | Bestanden |
| [+15](vivado/100-p15/20261216T060913Z/03-M.json) | +0,225 ns | +0,040 ns | 178,793 ns | Bestanden |

In jeder äußeren Stellung liefen zwei Integritätstests, die Fehlereinspeisung sowie M und S. Je Stellung wurden in den vier regulären Grundprüfungen 100.667.396 Vergleiche ohne Abweichung durchgeführt. F erkannte genau einen Fehler. Die Überlast in S bleibt bestehen.

Die drei Punkte belegen funktionsfähige Einstellungen auf einem R6. Die äußeren Punkte sind Kurztests. Für den Abstand zur tatsächlichen Fehlergrenze fehlen Messungen der Leiterbahnen sowie Versuche über mehrere Boards, Temperaturen und Versorgungsspannungen.

### Zweiter Build mit den gleichen Quellen

Ein [neuer Durchlauf](vivado/100-repeat/summary.json) vom Quelltext bis zur Konfigurationsdatei ergab bei +13 mit Vivado 2026.2 dieselben Ressourcen und Zeitreserven. Der [Bytevergleich](reproducibility.json) schließt sämtliche 4.159.040 Bytes des Konfigurationsblocks ein. Sie stimmen vollständig überein. Allein die Uhrzeit im Dateikopf änderte sich. Die Messungen am Gerät stammen aus dem ersten Build.

Nach den Zusatzversuchen lud der R6 nochmals den stummen 100-MHz-Test. Die [letzte Grundprüfung](vivado/100/20261216T071214Z/00-initial.json) ergab null Fehler bei 25.166.849 Vergleichen. Aus- und Einschalten lädt wieder den regulären Start-Core. Der Reset-Taster startet die Prüfung erneut.

<!-- page simulation -->

## Ergebnisse aus der digitalen Simulation

Verilator führt dasselbe synthetisierbare Kern-RTL wie das Board aus. Eine unabhängige C++-Referenz prüft die Befehle für den x16-Bus sowie die Zähler. Vor jeder 10-ms-Last wird der volle 64-MiB-Test wiederholt. Jeder Lastlauf endet mit 40.960 Kontrollen der Schreibbereiche. Die folgende Tabelle zeigt die gewichtete Zuteilung `q5`.

Die [Messreihe als CSV](full/summary.csv) und [Detailwerte als JSON](full/metrics.json) enthalten 17 Läufe. In allen 15 regulären Läufen stimmten die Daten. Zwei absichtliche Fehler prüften die Erkennung. Das [Manifest](full/manifest.json) hält Werkzeugstände und SHA-256-Prüfsummen fest. Für [110 MHz](full-110/summary.csv) liegen zusätzlich drei Läufe vor.

![Simulierte Lesezeiten und Durchsatz je Verkehrsklasse](../../assets/phase-a-simulation.svg)

| Profil | MHz | MB/s im Fenster | Niedrigste Bedienrate | Ø Lesen | Median | p99 | Maximum | Ø GPU-Takte | Nachlauf |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| M | 100 | 98,944 | 100 % | 178,8 ns | 190,0 ns | 280,0 ns | 390,0 ns | 12,11 | 0 ms |
| M | 133 | 98,944 | 100 % | 131,6 ns | 127,8 ns | 225,6 ns | 338,3 ns | 8,91 | 0 ms |
| M | 162 | 98,944 | 100 % | 102,0 ns | 104,9 ns | 172,8 ns | 265,4 ns | 6,91 | 0 ms |
| S | 100 | 108,778 | 53,1 % | 208,0 ns | 210,0 ns | 300,0 ns | 360,0 ns | 14,09 | 4,328 ms |
| S | 133 | 133,230 | 67,8 % | 180,5 ns | 172,9 ns | 263,2 ns | 368,4 ns | 12,23 | 2,027 ms |
| S | 162 | 170,112 | 100 % | 133,3 ns | 142,0 ns | 209,9 ns | 314,8 ns | 9,03 | 0 ms |

**Latenz** · Das Ziel von 16 GPU-Takten bei 67,7376 MHz gilt für den Mittelwert. Einzelne Zugriffe überschreiten 236,2 ns bei jedem Takt. Bei 100 MHz zeigt die Verteilung mit p99 = 280 ns besonders deutlich, warum die echten GPU-Fristen in Phase B separat geprüft werden müssen.

**Bandbreite** · In 10 ms M stehen 989.440 Nutzbytes insgesamt 1.149.440 physischen Bytes gegenüber. 80.000 Byte entstehen durch maskierte 32-Bit-Schreibzugriffe und weitere 80.000 durch überlesene Halbwörter der 32-Bit-Lesezugriffe. Der Bus transportiert also 114,944 MB/s. Seine theoretischen 200 MB/s bei 100 MHz enthalten auch die Zeit für Zeilenwechsel, Richtungswechsel und Refresh.

**Rückstau** · In M waren bei 100, 133 und 162 MHz höchstens fünf, vier bzw. drei CPU-Aufträge gleichzeitig offen. Die drei VRAM-Klassen blieben bei höchstens einem offenen Auftrag. In S bei 100 MHz stieg die CPU-Warteschlange dagegen bis auf 29.147 Aufträge. Der Generator kann die Ankunftsfolge nachträglich rekonstruieren. Eine reale FIFO für 29.147 CPU-Aufträge ist für den Port keine sinnvolle Lösung. Bei Überlast müssen Dienstzeiten verkürzt, GPU-Schreibvorgänge zusammengefasst oder Zugriffe lokal gepuffert werden.

<!-- page arbitration -->

## Zuteilung unter Last

Die einfache Rotation `q0` wechselt nach jedem vollständigen Auftrag die Klasse. Das benachteiligt die CPU, deren Aufträge im Schnitt wesentlich kürzer als ein 64-Byte-Abschnitt sind. `q5` erlaubt bis zu fünf CPU-Aufträge pro langem VRAM-Auftrag. Kurze Reads können in beiden Varianten an jeder BL4-Grenze Vorrang erhalten.

| Stress | CPU mit q0 | CPU mit q5 | Gesamtrate q0 | Gesamtrate q5 |
|---|---:|---:|---:|---:|
| 100 MHz | 9,1 % | 61,1 % | 112,022 MB/s | 108,778 MB/s |
| 133 MHz | 46,4 % | 78,1 % | 144,389 MB/s | 133,230 MB/s |
| 162 MHz | 100 % | 100 % | 170,112 MB/s | 170,112 MB/s |

Für die Hardware ist q5 voreingestellt. Entscheidend dafür war die bessere Mindestversorgung der einzelnen Klassen bei Überlast. Der Rückgang der Gesamtrate in den ersten beiden Stressfällen ist der Preis dafür. Die Gewichtung bleibt eine Hypothese für die spätere GPU-Anbindung.

### Daten und Gegenproben

- [Einzeltest des Controllers](controller.csv) mit je 32.112 Aufträgen, vier Bänken, Masken und Zufallszugriffen. Die längsten beobachteten Refresh-Abstände betrugen 758, 1.017 und 1.243 Takte. Erlaubt sind 781, 1.039 und 1.265.
- [Volle Integritätsprüfung und Mischlast](full/raw/) mit 50.334.722 BL4 im reinen I-Lauf. Jede der drei Speicherpassagen beschreibt alle 8.388.608 Wörter und liest sie anschließend zurück. Zusätzlich prüft das Modell am Ende des I-Laufs unabhängig den gesamten RAM-Inhalt.
- [Gegenprobe F](full/raw/q5-100-F.bin) ändert ein Bit des Sollwerts. Der Test meldet genau einen Unterschied bei `0x001ffff8`. [Gegenprobe X](full/raw/q5-100-X.bin) hält eine Bankleitung im Speichermodell auf 0. Dadurch teilen sich jeweils zwei Bänke dieselben Speicherzellen. Der erste Fehler liegt bei `0x00000000`. Über drei Passagen werden genau 12.582.912 Abweichungen erkannt, die Hälfte der geprüften Wörter pro Passage.
- [Abtastphase](aperture.csv) mit 44 Kombinationen aus Takt, Phasenlage und Laufzeit. 27 Fälle innerhalb des Modellfensters lieferten korrekte Wörter. 17 außerhalb liegende Gegenproben lieferten erwartungsgemäß fehlerhafte Wörter. Hier wurde nur eine Zeile unter festgelegten Zeitannahmen simuliert.
- [Frequenzzähler](meter.log) mit drei korrekten Verhältnissen und je einer künstlich um 200 ns verlängerten Referenzperiode.
- [Grenzwerte des Dauerlaufs](long-boundaries.log) im RTL mit gezielt vorbelegten Zählern. Bei 162 MHz lassen sich nach dem letzten Takt 291,6 Milliarden Takte, neun Milliarden CPU-Aufträge und 206,8992 GB physische Busdaten auslesen. Dieser Test prüft den Übertrag und die letzte Quittung. Die dazwischen liegende Laufzeit wird übersprungen.
- [Zwölf kurze UART-Tests](uart/) aus der Simulation bei 115.200 Baud mit CRC-32, vier Befehlen und drei Frequenzen. Die reduzierten Adressdurchläufe setzen das FAST-Bit. F meldet genau einen Fehler an `0x001ffff8`.
- [Simulierter Vollstart bei 100 MHz](uart/simulated-boot.frame) einschließlich Reset, Frequenzzähler, vereinfachter I/O-Bausteine und serieller Ausgabe. Der erste Rahmen enthält das erwartete Taktverhältnis und 50.334.722 BL4 ohne Fehler. Gegenüber dem direkten Zählerabgriff startet die automatische Messung einen Takt später. Der Vollstart setzt kein FAST-Bit. Die Herkunft eines Messwerts ist daher über das Laufarchiv zu prüfen.

<!-- page implementation -->

## Referenz und Synthese

Das [Demo-Manifest](demo-manifest.json) dokumentiert den unveränderten R6-Quellstand und beide ROMs. Die [100-MHz](probe-100-manifest.json)-, [133-MHz](probe-133-manifest.json)- und [162-MHz-Projekte](probe-162-manifest.json) ersetzen die ruhenden U44-Anschlüsse in getrennten Kopien. GHDL prüft die VHDL-Top-Schnittstellen. Verilator prüft die SystemVerilog-Logik. Beide Schritte ersetzen keine vollständige Mixed-Language-Implementierung in Vivado.

Die Yosys-Abbildung umfasst nur die zusätzliche Prüfschaltung einschließlich Frequenzzähler. Die Abweichungen zwischen den Taktstufen entstehen durch die festen Zeitparameter. Alle Varianten enthalten 16 IOBUF, eine ODDR, vier BUFG und eine MMCM.

| Takt und Synthesedaten | LUT2 bis LUT6 | Flipflops | CARRY4 | RAM32M | RAMB36E1 |
|---|---:|---:|---:|---:|---:|
| [100 MHz](probe-100-xc7.json) | 4.860 | 5.041 | 1.002 | 19 | 1 |
| [133 MHz](probe-133-xc7.json) | 4.799 | 5.045 | 1.003 | 19 | 1 |
| [162 MHz](probe-162-xc7.json) | 4.845 | 5.043 | 1.003 | 19 | 1 |

Die Zahlen dienen der Größenabschätzung der 180°-Varianten. Für den Ressourcenbedarf im Gesamtsystem sind die gerouteten Vivado-Projekte maßgeblich.

### Timing der Speicheranschlüsse

Das [Datenblatt des IS42S16320F-6BL](https://datasheet.lcsc.com/datasheet/pdf/263f4748638457a6dececb347c992d4d.pdf?productCode=C1352204#page=17) gibt für CL3 eine minimale Periode von 6 ns, eine maximale Zugriffszeit von 5,4 ns und eine minimale Datenhaltezeit von 2,5 ns vor. Ausgangsregister und Abtastung laufen auf dem Logiktakt. Der ausgegebene Speichertakt ist zunächst um 180° verzögert.

| Parameter | 100 MHz | 110 MHz | 133 MHz | 162 MHz |
|---|---:|---:|---:|---:|
| Taktperiode | 10,000 ns | 9,091 ns | 7,519 ns | 6,173 ns |
| tRCD und tRP in Takten | 2 | 2 | 3 | 3 |
| Refresh spätestens nach Takten | 781 | 859 | 1.039 | 1.265 |
| Ideales Abtastfenster | 7,100 ns | 6,191 ns | 4,619 ns | 3,273 ns |
| Schrittweite für CK | 156,25 ps | 113,64 ps | 187,97 ps | 154,32 ps |

Der Eingang erfasst das erste Halbwort vier Logikflanken nach READ. Das ideale Abtastfenster berücksichtigt nur die Speicherwerte. Die [Zeitvorgaben](../../phase-a/board/u44.xdc) setzen ±0,30 ns relativen Versatz auf dem Hinweg und 0 bis 1 ns für beide Leiterplattenwege beim Lesen an. Die Versuche können diese Annahmen für ein einzelnes Board stützen. Eine Messung der tatsächlichen Leiterbahnlaufzeiten steht aus.

Die Frequenzkontrolle vergleicht den Logiktakt mit dem 50-MHz-Takt von QNICE über je 10 ms. Beide teilen sich den Boardquarz. Die Messung kann einen falschen Teiler oder ausgefallene Takte erkennen. Die Signalqualität am Speicherpin bleibt damit offen.
