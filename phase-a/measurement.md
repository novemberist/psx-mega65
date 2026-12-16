# U44 · Messverfahren und Protokoll

## Speicher und Zeitbeziehungen

Die [R6-Belegung](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/MEGA65-R6.xdc#L321-L364) führt 13 Adressleitungen, zwei Bankleitungen und einen 16-Bit-Datenbus zum IS42S16320F-6BL. Eine Zeile hat 1.024 Spalten zu je zwei Bytes. Die vier Bänke haben je 8.192 Zeilen. Der [Controller](rtl/u44_controller.sv) erwartet 8-Byte-ausgerichtete Wortadressen. Die Byteadresse zerfällt gemäß [Adressmodell](../tools/memory_map.py) in Bank A25..24, Zeile A23..11, Spalte A10..1 und Byte A0. Am Spaltenbefehl trägt der **physische** Pin A10 das Auto-Precharge-Bit und bleibt 0.

Die [R6-Vorlage im MEGA65-Core](https://github.com/MEGA65/mega65-core/blob/6c7cae53a41e229df7ab3e75b0313debf3ebc6ee/src/vhdl/mega65r6.vhdl#L898-L952) verwendet ODDR für CK und einen separaten Lesetakt. Die dortige [Controller-Implementierung](https://github.com/MEGA65/mega65-core/blob/6c7cae53a41e229df7ab3e75b0313debf3ebc6ee/src/vhdl/sdram_controller.vhdl#L196-L218) platziert die DQ-Register im I/O-Block. Wir verwenden diese Prinzipien mit einem eigenen 64-Bit-Port. Um den Schaltzeitpunkt kontrolliert zu verändern, verschiebt das MMCM den ausgegebenen Takt gegenüber den Datenregistern. Die Messung des [z486-Ports](https://github.com/TiwazM/z486MEGA65/blob/f4259d912565909c486e6d231f11f41e9cc4777c/doc/sdram-clock.md) gilt für dessen Takt, CAS-Latenz und Board.

### Abgleich mit dem Schaltplan

Blatt 8 des [R6-Schaltplans TE0765-06](https://github.com/MEGA65/mega65-user-guide/blob/master/assets/TE0765-06.PDF) enthält die Signale auf beiden Bausteinen. [Alle 39 Netze](../results/phase-a/r6-u44.csv) sind mit den FPGA-Kontakten des R6-XDC abgeglichen. Der [Prüfer](pinmap.py) liest die beiden Beschriftungen je Netz unabhängig aus dem PDF und vergleicht sie über die Signalnamen. Er akzeptiert nur den geprüften PDF-Stand mit SHA-256 `ac5d1675e82394631371e00c59390c10952e2caed382f9a0103022137b3cab2a`. Die Pinliste bestätigt die logische Zuordnung. Tatsächliche Leiterbahnlängen und physikalische Verzögerungen bleiben offen.

### Vorgaben des Bausteins

Mindestzeiten werden je Takt auf ganze Zyklen aufgerundet. Für den Refresh-Grenzwert wird abgerundet. Quelle ist das [ISSI-Datenblatt, Revision B1, Seiten 17–20](https://datasheet.lcsc.com/datasheet/pdf/263f4748638457a6dececb347c992d4d.pdf?productCode=C1352204#page=17) für die Geschwindigkeitsklasse −6, CL3 und höchstens 70 °C Umgebungstemperatur.

| Größe | Ansatz | 100 MHz | 110 MHz | 133 MHz | 162 MHz |
|---|---|---:|---:|---:|---:|
| tCK | mindestens 6 ns | 10,000 ns | 9,091 ns | 7,519 ns | 6,173 ns |
| tRCD, tRP | je 18 ns | 2 | 2 | 3 | 3 |
| tRC, REF zu REF | 60 ns | 6 | 7 | 8 | 10 |
| tRAS | 42 ns | 5 | 5 | 6 | 7 |
| tRRD, tDPL, tMRD | je 12 ns | 2 | 2 | 2 | 2 |
| Anlauf | 120 µs vorgesehen | 12.000 | 13.200 | 15.960 | 19.440 |
| Refresh spätestens | 64 ms / 8.192 | 781 | 859 | 1.039 | 1.265 |
| Refresh anfordern ab | 32 Takte Vorlauf | 749 | 827 | 1.007 | 1.233 |
| MMCM, 100 MHz Eingang | Multiplikator / Eingangsteiler / Ausgangsteiler | 8 / 1 / 8 | 11 / 1 / 10 | 33,25 / 5 / 5 | 40,5 / 5 / 5 |
| VCO | MHz | 800 | 1.100 | 665 | 810 |
| Ein Phasenschritt | 1/8 VCO-Periode | 156,25 ps | 113,64 ps | 187,97 ps | 154,32 ps |

Der Start besteht aus NOP, PRECHARGE ALL, zwei AUTO REFRESH und MODE REGISTER SET mit `0x032` für sequenzielle BL4 und CL3. Eine Spaltenanforderung bleibt bis zur Annahme stabil. Jede Bank merkt sich ihre offene Zeile. Ein Zeilenwechsel schließt nur die betroffene Bank. Vor dem Refresh werden alle Bänke geschlossen. Der Controller verwendet konservative gemeinsame Sperrzeiten. Gleichgerichtete BL4 können im Abstand von vier Takten beginnen. Nach einem READ wartet der Controller mindestens neun Takte bis zum nächsten WRITE.

### Warum das Lesen am Pin gesondert geprüft wird

Am internen Takt `n` legt das FPGA den READ-Befehl an. Bei 180° folgt die steigende CK-Flanke nach einer halben Periode. Nach [ISSI, Seite 26, CAS Latency](https://datasheet.lcsc.com/datasheet/pdf/263f4748638457a6dececb347c992d4d.pdf?productCode=C1352204#page=26) beginnt der SDRAM bei CL3 die Ausgabe von D0 nach der Speicherflanke `CK(n+2)`. D0 muss bis `CK(n+3)` gültig sein. Die Eingangszellen erfassen D0 bis D3 an den Logikflanken `n+4` bis `n+7`. Das Ausgangsregister des Controllers übernimmt das komplette Wort bei `n+8`, der Verbraucher bei `n+9`. Ein WRITE überträgt das erste Halbwort mit dem Befehl und quittiert bei `n+4`. Die maximal drei offenen Leseaufträge werden in Reihenfolge abgeschlossen.

Der [erste R6-Messlauf](../results/phase-a/vivado/100-alignment/20261216T040919Z/00-initial.json) deckte einen gemeinsamen Fehler von RTL und beiden Simulationsmodellen auf. Alle drei hatten den Beginn der Ausgabe eine Flanke zu spät angesetzt. Die [separate Zeitfolge](sim/alignment_tb.sv) prüft nun den ersten WRITE und setzt vier feste Antwortzeiten für den READ. Bei 100 MHz sind es 25,4, 35,4, 45,4 und 55,4 ns ab READ am Baustein. Mit der alten Abtastung fehlt `cdef`, das letzte gelesene Halbwort hängt vom bereits freigegebenen Bus ab. Der [Vergleich](../results/phase-a/alignment.csv) prüft hochohmiges Verhalten und das beispielhafte Beibehalten des letzten Werts. Nur letzteres erklärt auch die Doppelung von `0123`. Die tatsächliche Busspannung wurde nicht gemessen.

Seien `T` die Periode und `φ` die Verzögerung von CK gegenüber der Logikflanke als Zeit innerhalb einer Periode. Die idealisierte Summenverzögerung `D` umfasst die Laufzeit des ausgegebenen Takts, beide Leiterplattenwege und den Eingangspfad relativ zur internen Abtastflanke. Der [Vierzustandstest](sim/phase_tb.sv) prüft mit tOH ≥ 2,5 ns und tAC ≤ 5,4 ns das folgende offene Intervall.

```text
T − φ − 2,5 ns < D < 2T − φ − 5,4 ns
```

| Bei 180° | Untere Modellgrenze | Obere Modellgrenze | Breite |
|---|---:|---:|---:|
| 100 MHz | 2,500 ns | 9,600 ns | 7,100 ns |
| 110 MHz | 2,045 ns | 8,236 ns | 6,191 ns |
| 133 MHz | 1,259 ns | 5,878 ns | 4,619 ns |
| 162 MHz | 0,586 ns | 3,859 ns | 3,273 ns |

Die Breite ergibt sich für einen idealen Abtaster. Taktunsicherheit, Setup und Hold des FPGA sowie Unterschiede zwischen den 16 Leitungen verkleinern die tatsächlich nutzbare Reserve. Die [XDC-Datei](board/u44.xdc) rechnet mit ±0,30 ns relativem Versatz auf dem Hinweg und 0 bis 1 ns für beide Leiterplattenwege beim Lesen. Diese Werte sind Schätzungen. Der auf zwei gesetzte Setup-Multicycle verschiebt den Capture-Zeitpunkt **einschließlich** der zugehörigen Hold-Prüfung um eine Periode. Bei 180° sind 1,5 T für Setup und 0,5 T für Hold zu prüfen. Siehe [AMD UG903 zu Phasenverschiebungen](https://docs.amd.com/r/en-US/ug903-vivado-using-constraints/Multicycle-Paths-and-Clock-Phase-Shift). An den U44-Datenpfaden gibt es keine False-Path-Ausnahme.

### Auswertung nach dem Routing

Der [Prüfer](io_review.py) kontrolliert den Takt am ODDR-Ausgang, die Belegung der I/O-Zellen und die Flankenbeziehungen jedes erfassten Pfads. Für ein einfaches Eingangsregister pro DQ ergibt sich ein Sollumfang von 108 Pfaden. Die 16 Eingänge und 38 Ausgänge sind jeweils mit Minimum und Maximum vertreten. Am bidirektionalen Ausgang steht der jeweils ungünstigste Daten- oder Freigabepfad im Bericht. Die 39. Leitung ist CK selbst und dient als erzeugter Referenztakt. Sie benötigt keinen Ausgangsdelay relativ zu sich selbst.

| Beziehung | Setup | Hold |
|---|---:|---:|
| Rückweg vom Speicher | 2T − φ | T − φ |
| Hinweg zum Speicher | φ | φ − T |

Eine spätere CK-Flanke verbessert Eingangs-Hold und Ausgangs-Setup. Sie verkleinert die Reserven bei Eingangs-Setup und Ausgangs-Hold. Unter der Annahme gleichbleibender Platzierung und Taktunsicherheit ergibt sich für die nächste Verschiebung Δφ das Intervall `−min(Hold_in, Setup_out) ≤ Δφ ≤ min(Setup_in, Hold_out)`. Die Differenz der Grenzen ist in `io-review.json` als `width_ns` enthalten. Ein negativer Wert zeigt einen Konflikt der Bedingungen. Jede geänderte Phasenlage benötigt eine neue Implementierung und eine eigene Timingprüfung.

Der [Frequenzzähler](board/u44_meter.sv) zählt interne Arbeitstakte pro 500.000 Zyklen des [50-MHz-QNICE-Takts](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/clk_m2m.vhd#L69-L83). Alle 10 ms überquert ein Toggle einen zweistufigen Synchronisierer. Der letzte vollständige Zeitraum und jede Abweichung von mehr als einem Zähltakt werden gemeldet. Beide Taktgeneratoren haben denselben Quarz als Basis. Die Messung prüft das Teilerverhältnis. Für die absolute Frequenz, Phase und Signalqualität an U44 ist ein externes Messgerät nötig. Die [Analyse der Taktübergänge](cdc-review.md) dokumentiert die übrigen asynchronen Übergänge und die Grenzen der Aussage.

## Datenintegrität

1. An `0x001ffff8` wird `0x0123456789abcdef` geschrieben und wieder gelesen. F invertiert nur das niedrigste Bit des Sollwerts.
2. An der letzten 64-Bit-Adresse jeder Bank werden nacheinander alle 256 Masken ausgeführt. Vor jeder Maske wird das Ausgangswort vollständig geschrieben, danach folgt der beschränkte Komplementwert und dann die Kontrolle. Ein gesetztes Enable schreibt das Byte. DQM ist dazu invertiert.
3. Jeweils alle 64 MiB mit Byteadresse und Komplement, dem invertierten Muster und [adressabhängigen xorshift32-Daten](rtl/pattern.svh) beschreiben und getrennt zurücklesen. Seed `0x65a15eed`. Die Reihenfolge erkennt gespiegelte Speicherbereiche. Im schnellen Modell werden vier Zeilen pro Bank verwendet. Die Hardwarevariante hat immer den vollen Umfang.
4. Vor jeder Lastprüfung laufen diese drei Schritte erneut. Bei einem Fehler endet der Test vor der Last. Die letzte Prüfpassage definiert den erwarteten Anfangszustand. In der Lastphase werden gelesene 64-Bit-Wörter vollständig verglichen. Nach dem Leeren werden sämtliche 8.192 CPU-Schreibpositionen und 32.768 VRAM-Schreibwörter kontrolliert. Die Schreibdaten sind bei Wiederholungen identisch. Eine einzelne verlorene Wiederholschreibung kann deshalb unentdeckt bleiben.

## Formale Prüfung und Grenze der Bedienzeit

Der [Beobachter](sim/controller_assertions.svh) wird nur für die Prüfung in eine Kopie des Controllers eingefügt. Er zeichnet Befehle und Daten auf und hält unabhängig die offenen Zeilen sowie das Alter seit dem letzten REF fest. Der erste synchrone Reset aktiviert die Prüfung. Danach bleiben Anforderungsleitungen, gelieferte Werte und weitere Reset-Anforderungen frei. Ein Reset verwirft ausstehende Aufträge. Die Prüfung umfasst Befehlsabstände, Zeilenwahl, maximale Refresh-Lücke, vier Ausgangshalbwörter und Bytemasken, Treiberfreigabe, Rückgabe der vier erfassten Eingänge und getrennte Quittungen bei n+4 bzw. n+9. Sie bildet den Speicherinhalt des Bausteins nicht nach.

[formal.py](sim/formal.py) setzt für jede Frequenz die originalen Parameter ein. Yosys SAT prüft den Induktionsanfang und zeigt dann, dass aus neun aufeinanderfolgenden gültigen Schritten die Gültigkeit des nächsten folgt. Die Aussage gilt damit auch über neun Schritte hinaus. Die Zahl von 52 bezeichnet unterschiedliche nach der Optimierung an SAT übergebene Prüfausdrücke einschließlich der Hilfsinvarianten. Die [Testbench](sim/formal_witness.sv) durchläuft die volle Startdauer, erreicht alle drei gleichzeitig offenen Aufträge und wechselt in beide Richtungen. Nur für zwei Gegenproben verändert das Skript je eine Zeile in der Arbeitskopie. Der Abstand von READ zu WRITE sinkt von neun auf acht Takte bzw. der Refresh-Vorlauf von 32 auf null. Die jeweiligen Fehler werden bei allen vier Frequenzen erkannt.

### Obere Grenze für einen gehaltenen 8-Byte-Auftrag

Der [zweite Nachweis](sim/service.py) untersucht die Wartezeit vom ersten stabil anliegenden `valid` am Controller bis zur Annahme mit `ready`. Takt 0 ist bereits eine mögliche Annahmeflanke. Die [Hilfsbedingung](sim/service_assumptions.svh) über Zustand, Bankfreigaben und verbleibende Sperrzeiten gilt nach einem Reset. Der SAT-Solver prüft zusätzlich, dass sie bei jedem Übergang mit beliebigen Eingängen erhalten bleibt. Sie kann daher für beliebige spätere Startpunkte vorausgesetzt werden.

Für den Einzelauftrag gelten abgeschlossene Initialisierung, kein erneuter Reset, durchgehend gültige Anforderung, konstante Adresse und unveränderte Richtung. Die Nutzdaten beeinflussen die Zuteilung nicht. Der überprüfte Grenzwert für die Annahme ist `H = 6 + 3 × RP + RAS + RC` Takte. Hier gilt `RCD = RP`. Vor dem ersten PRE sind nach einem unmittelbar vorhergehenden READ noch sechs weitere Takte abzuwarten. Es folgen RP bis zum ACT, RAS bis zum vorgezogenen Schließen aller Bänke für den Refresh, RP bis zum REF, RC bis zum neuen ACT und RCD bis zum Spaltenbefehl.

| Takt | Erster PRE | ACT | PRE ALL | REF | Neuer ACT | Annahme H | Lesedaten H+9 | Schreibquittung H+4 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 100 MHz | 6 | 8 | 13 | 15 | 21 | 23 | 32 | 27 |
| 110 MHz | 6 | 8 | 13 | 15 | 22 | 24 | 33 | 28 |
| 133 MHz | 6 | 9 | 15 | 18 | 26 | 29 | 38 | 33 |
| 162 MHz | 6 | 9 | 16 | 19 | 29 | 32 | 41 | 36 |

Der Solver findet [keinen gültigen Ablauf](../results/phase-a/service/limits.csv), in dem die Annahme auf allen Flanken 0 bis H ausbleibt. Bei einer einzigen erlaubten Annahme genau auf H findet er für beide Richtungen je Frequenz ein Beispiel. Die [RTL-Simulation vom Reset an](sim/service_witness.sv) erreicht dieselben [Befehle](../results/phase-a/service/commands.csv) ohne Eingriff in die Zählerstände. Damit ist die Grenze für das digitale Modell scharf. Sie enthält weder vorgeschaltete Schlangen und Arbiter noch die Aufteilung eines längeren Auftrags auf mehrere BL4. Das Ergebnis bei 133 bzw. 162 MHz setzt ideal getaktete digitale Logik voraus.

## Last und Zählweise

| Klasse je ms | M | S | Fenster innerhalb der Bank |
|---|---:|---:|---|
| CPU-Aufträge | 5.000 | 7.500 | Bank 0, erste 2 MiB |
| Kurze Leseaufträge | 1.440 | 2.592 | Bank 1, 0 bis 512 KiB |
| Lange Leseaufträge | 288 | 864 | Bank 1, 512 bis 768 KiB |
| Lange Schreibaufträge | 578 | 720 | Bank 1, 768 bis 1.024 KiB |

Ein CPU-Zyklus von fünf Aufträgen liest 16, 4 und 4 Byte und schreibt 4 und 4 Byte. Die Zeile wechselt nach acht Aufträgen. Die CPU nutzt acht 16-Byte-Positionen pro Zeile und getrennte Hälften zum Lesen und Schreiben. Die kurzen 8-Byte-VRAM-Reads haben an BL4-Grenzen Vorrang. Ein 64-Byte-Abschnitt besteht aus acht BL4 und kann für einen kurzen Read unterbrochen werden. Bei gleichzeitigem Rückstau gewährt der Standard-Arbiter `q5` bis zu fünf CPU-Aufträge je langem VRAM-Auftrag. `q0` rotiert pro vollständigem Auftrag. Der Vergleich prüft den Einfluss der Zuteilung auf die am schlechtesten bediente Klasse.

Jede der vier Quellen bietet den k-ten Auftrag bei `ceil(k × Takte_pro_ms / Aufträge_pro_ms)` ab k = 0 an. Zähler für ausstehende Anforderungen und deterministische Adressfolgen gestatten das Nachholen ohne verworfene Einträge. Die Architektursimulation enthält keine PSX-Befehls- oder GPU-Spur. Auch eine endliche reale FIFO mit variablen Auftragsdaten muss in B gesondert dimensioniert werden.

Ein vollständiger Auftrag zählt am letzten quittierten BL4 als nützlich. Bereits quittierte Teilbursts zählen zur physischen Übertragung. Die Zeit für kurze Reads reicht vom planmäßigen Angebot bis zur vollständigen Rückgabe und schließt die Nachlaufzeit ein. Mittelwert und Maximum werden exakt gezählt. Median und p99 nutzen den nächsthöheren Rang im Histogramm. Takte über 255 werden gesondert gezählt. Liegt ein Quantil darüber, gibt der Auswerter `null` aus.

### Notwendiges Taktbudget

[budget.py](budget.py) setzt die heutige BL4-Aufteilung, die im [Lastgenerator](rtl/u44_source.sv) beibehaltene CPU-Reihenfolge und die Sperrzeiten des Controllers voraus. Die Rechnung gibt dem VRAM ideale Zeilentreffer und dem Arbiter freie Wahl aller Einschübe. Sie liefert eine Untergrenze der benötigten Zeit. Eine positive Differenz zwischen verfügbaren Takten und dieser Untergrenze garantiert keinen realen Durchsatz.

1. Jeder Spaltenbefehl belegt vier Takte. Das gilt auch für 32-Bit-Zugriffe. Selbst die früheste Schreibquittung erfolgt erst vier Takte nach dem Befehl. In einer CPU-Gruppe kosten drei Lese- und zwei Schreibaufträge deshalb sechs BL4. Im Stressprofil sind mit den VRAM-Aufträgen 24.264 BL4 je ms nötig.
2. Der Abstand vom letzten globalen READ bis zum folgenden WRITE beträgt mindestens neun Takte. Gegenüber vier Grundtakten kostet dieser Wechsel mindestens fünf weitere. Die CPU erzwingt in jeder Gruppe genau einen solchen Wechsel in ihrer eigenen Folge. Eingeschobene VRAM-Zugriffe können die letzte Leseoperation verschieben, aber zwischen den CPU-Lese- und Schreibvorgängen jeder Gruppe bleibt mindestens ein globaler Wechsel nötig.
3. Nach jedem achten CPU-Auftrag ändert sich die Zeile in Bank 0. Die aktuelle Zeile muss geschlossen, die nächste geöffnet werden. Vor PRE verbleiben nach den vier Grundtakten eines READ noch mindestens drei, nach einem WRITE mindestens ein Takt. PRE und ACT belegen anschließend je zwei Takte bei 100 und 110 MHz. Daher sind beim Zeilenwechsel mindestens sieben bzw. fünf zusätzliche Takte nötig. Sind Zeilenwechsel und Übergang READ → WRITE im selben Intervall nötig, stecken die fünf Takte für den Richtungswechsel bereits in den sieben.
4. Die [Rechnung](../results/phase-a/budget.csv) betrachtet die voneinander getrennten Intervalle zwischen dem letzten Spaltenbefehl eines CPU-Auftrags und dem ersten des nächsten. Ein kürzester Pfad über offene, geschlossene und gewünschte Zeile sowie die Restzeiten bis PRE und WRITE liefert die Zusatzkosten. Weitere VRAM-Spalten dürfen kostenlos eingeschoben werden, weil ihre vier Grundtakte separat zählen. Für REF bei geschlossener CPU-Bank entfällt in dieser Suche jede weitere Wartezeit. Die Übergänge der CPU wiederholen sich nach 40 Aufträgen.
5. REF blockiert jeden weiteren Speicherbefehl für tRC. Dieser Anteil wird gesondert gezählt. Ein REF nach READ erfordert zuvor PRE ALL und dessen Sperrzeit. Er kann frühestens neun Takte nach READ beginnen. Für ein Fenster von W Takten und ein maximales Intervall von L sind mindestens `max(0, floor(W/L) − 1)` vollständige REF-Sperrzeiten anzusetzen. Die Subtraktion berücksichtigt einen möglicherweise nur teilweise im Fenster liegenden letzten REF.

| S in 10 ms | Daten | Wechsel | Zusätzliche Zeilenkosten | Refresh | Mindestens nötig | Verfügbar |
|---|---:|---:|---:|---:|---:|---:|
| 100 MHz, volle Last | 970.560 | 75.000 | 48.745 | 7.674 | 1.101.979 | 1.000.000 |
| 110 MHz, volle Last | 970.560 | 75.000 | 48.745 | 8.953 | 1.103.258 | 1.100.000 |

Die Rechnung schließt bei 100 MHz sogar 99 % je Klasse für S aus. Bei 110 MHz schließt sie die vollen 100 % aus. Die Messung liefert die tatsächlichen deutlich niedrigeren Raten. Eine geänderte Abbildung der CPU-Zugriffe, lokale Puffer oder veränderte Befehlssperren erfordern eine neue Rechnung. Für die spätere PSX-GPU ist die gemessene reale Folge entscheidend.

### Warum zwei Läufe mit gleicher Last unterschiedliche Zähler liefern

Der Controller führt auch während der UART-Ausgabe und der Wartezeit zwischen Befehlen Refreshs aus. Die Prüfsequenz beginnt nach einem Hostbefehl an einer anderen Stelle dieses Taktrasters als nach einem Reset. Ein Refresh kann auf eine gerade begonnene Lesefolge treffen. Dadurch verschieben sich die nächsten Entscheidungen über Zeilenwechsel, Lese- und Schreibfolgen. Beim Stressprofil bleibt die Last groß genug, dass sich solche Unterschiede durch das gesamte Zeitfenster fortsetzen.

Das [ereignisbasierte Vergleichsmodell](sim/schedule.cpp) berechnet die Ankunftszeiten und die nächste zulässige Speicheroperation direkt in C++. Es nutzt keine RTL-Simulation und liest keine Messdaten zum Erzeugen des Ablaufs. Es bildet die Zuteilung mit CPU-Quote fünf, offene Zeilen, die Sperrzeiten, Richtungswechsel, Refresh und Abschlusszeiten nach. Adressinhalte, Signalpegel und die Datenprüfung gehören nicht zu diesem Modell.

Bezugspunkt 0 ist das erste Angebot im Lastfenster. Elf Takte vorher geht der letzte READ der Grundprüfung an Bank 3. Frühestens bei −4 kann der Controller alle Bänke schließen. Bei 100 MHz erreicht der Refresh-Zähler seinen Schwellenwert 749 spätestens 750 Takte nach einem Refresh. Das Modell verschiebt den ersten fälligen Abschluss der offenen Zeilen von −4 bis +749, insgesamt 754 Startlagen. Dies ist eine konservative Obermenge. Sie enthält auch Lagen, die die vorangegangene Grundprüfung eventuell nicht erzeugen kann. `first_refresh_due_ck` nennt zum Ergebnis passende Modellparameter. Die Messung bestimmt die genaue Lage nicht.

Für den langen M-Lauf berechnet das Modell Blöcke von 16 ms. Alle vier Klassen erreichen dann eine Zeilengrenze. Die CPU rückt 10.000 Zeilen vor, die drei VRAM-Klassen 90, 144 und 289. Innerhalb der getrennten Adressbereiche ändert eine zyklische Umnummerierung der Zeilen die Gleichheitsprüfung beim nächsten Zugriff nicht. Ein Block darf nur abgeschlossen werden, wenn alle angebotenen Aufträge quittiert sind. Für den nächsten Block bleiben beide offenen Zeilen, Befehls- und Schreibsperren, Refresh-Lage und noch zu zählende Refresh- oder Precharge-Befehle, letzte Übertragungsrichtung und Zuteilungszustand erhalten.

Erst wenn dieser vollständige Zustand wiederkehrt, darf die Berechnung die wiederholten Zählerdifferenzen summieren. Maxima bleiben Maxima. Für 64 ms vergleicht das [Prüfprogramm](sim/schedule.py) die beschleunigte mit der durchgehenden Rechnung bitgenau. Das gilt für alle 754 Startlagen bei 100 MHz und 832 bei 110 MHz. Die Berechnung der 30 Minuten benötigt bis zur Zustandswiederholung höchstens zwei bzw. zwölf unterschiedliche Blöcke je Startlage.

Zur [Zuordnung der Aufnahmen](../results/phase-a/refresh/matches.csv) müssen 300 Felder gleichzeitig bei derselben Startlage übereinstimmen. Das betrifft die Wörter 18–29 und 32–319 einschließlich aller 256 Histogrammzähler. Es genügt nicht, dass die einzelnen Messwerte zwischen den jeweiligen [Extremwerten](../results/phase-a/refresh/bounds.csv) liegen. Die Grundprüfung vor der Last, das Nachlesen der Schreibbereiche und die UART-Laufnummer sind bei diesem Vergleich ausgeklammert. Die Vorhersagen für 30 Minuten bei [100 MHz](../results/phase-a/refresh/prediction.json) und [110 MHz](../results/phase-a/refresh/prediction-110.json) enthalten die Prüfsumme des gewählten Bitstreams und diejenige der unkomprimierten Modellwerte. Der R6 durchläuft die ganze Messzeit in Echtzeit.

### Interlace als Zusatzlast

Für den [Fall 11 der vorangehenden Studie](../results/sdr-probe.csv) liegen 1.128.101 GPU-Takte bei 67,7376 MHz zugrunde. Das entspricht 16,653985 ms. Der betrachtete Versuch ist das 162-MHz-Zeitmodell mit separatem Scaler, Zeilenauswahl und 48 MB/s CPU-Anforderung. Er hat im Fenster 240 Zeilen abgerufen. Die GPU musste beim Lesen auf konstante Daten zugreifen. Aus der Anzahl der Zugriffe lässt sich ein synthetischer Verkehrsmix für U44 ableiten.

| VRAM-Klasse | Wörter zu 8 Byte je Fenster | Aufträge je ms, gerundet | MB/s im Test |
|---|---:|---:|---:|
| Einzelwort lesen | 21.600 | 1.297 | 10,376 |
| Längere Folge lesen | 117.604 − 21.600 = 96.004 | 721 | 46,144 |
| Schreiben | 57.600 | 432 | 27,648 |

Die beiden letzten Klassen fassen je acht Wörter zu einem 64-Byte-Auftrag zusammen. Die gerundeten Raten ergeben 84,168 MB/s gegenüber 84,162 MB/s in der Vorlage. Die Zeiten einzelner Aufträge, Adressen und Schreibmasken der GPU lassen sich aus den Summen nicht zurückgewinnen. Wie in M und S erzeugt die Schaltung gleichmäßig verteilte Angebote in getrennten Adressbereichen. Eine langsamere CPU-Variante mit 32 MB/s grenzt den Einfluss des Hauptspeichers ein.

[load11.py](sim/load11.py) erzeugt temporäre Kopien der RTL-Lastquelle, der Latenzmessung und der beiden C++-Modelle mit den neuen Raten. In der Variante mit einer Bank ändern sich im RTL ausschließlich die VRAM-Raten und die Rekonstruktion des Ankunftszeitpunkts. Controller und Zuteilung mit fünf CPU-Aufträgen bleiben identisch. Die beiden lokalen Varianten nutzen die Modusnummern 1 und 2 nur zur Unterscheidung der CPU-Raten. Diese Dateien sind außerhalb des normalen M/S-Archivs zu halten. Der Test erzeugt keinen Bitstream.

Verilator simuliert für jede Kombination aus Takt und CPU-Last den vollständigen 64-MiB-Durchlauf, 100 ms Last und die Abschlussprüfung. Der Zeitvergleich berechnet für dieselben 100 ms alle anfänglichen Refresh-Lagen ohne periodische Abkürzung. Je RTL-Lauf müssen die 300 Lastfelder gleichzeitig zu mindestens einer Lage passen. Die Modellrechnung prüft weder den Zeilenabruf innerhalb eines Halbbilds noch die Zeichenzeit der GPU. Für beides ist die Messung mit der Original-GPU in Phase B nötig.

### Vergleich der VRAM-Adressierung

Für den [Bankvergleich](sim/bank_mapping.py) werden vollständige 2-KiB-Zeilen vertauscht. Ein Zugriff bleibt auf demselben x16-Datenbus. Die Änderung erlaubt dem Controller, in zwei verschiedenen Bänken je eine Zeile offenzuhalten. Refresh schließt weiterhin alle Bänke. Der 64-MiB-Speicher bleibt lückenlos und ohne Aliase adressierbar.

| Variante | Auswahl über die Byteadresse | Verteilung |
|---|---|---|
| `single` | keine Änderung | VRAM vollständig in Bank 1 |
| `halves` | Bit 19 gesetzt | Untere 512 KiB in Bank 1, obere 512 KiB in Bank 2 |
| `stripes` | Bit 11 gesetzt | Gerade 2-KiB-Zeilen in Bank 1, ungerade in Bank 2 |

Die beiden Tauschfenster beginnen bei den Byteadressen `0x01000000` und `0x02100000`. Jedes ist 1 MiB groß. Für eine ausgewählte Zeile wird die Adresse mit `0x03100000` exklusiv verodert. Das entspricht einer Verschiebung um 17 MiB zum jeweils anderen Fenster. Das zweite Fenster liegt zwischen den [Bereichen für virtuelle Karten und EXE](../tools/memory_map.py). CPU, BIOS, Karten, EXE und Savestates behalten ihre Adressen. Der erneute Tausch liefert die ursprüngliche Adresse.

Das VHDL-Top des Boards bleibt unverändert. Im simulierten SystemVerilog-Pfad sitzt der Tausch unmittelbar am Adresseingang des Controllers. Die C++-Gegenprobe berechnet für **jeden BL4** die physische Byteadresse aus den Speicherpins und der geöffneten Zeile. Sie prüft diese gegen einen unabhängigen Bereichsvergleich mit Addition oder Subtraktion. Der Python-Test kontrolliert für alle 32.768 Zeilen die Umkehrbarkeit und die reservierten Bereiche. Die gleichen Datenmuster werden vor und nach dem Tausch über logische Adressen angesprochen.

Die rein simulierte Variante `halves` trennt in diesem Versuch sämtliche kurzen VRAM-Lesezugriffe von den längeren Transfers. Reale Daten können sich überlappen. `stripes` dient als Gegenprobe, die bei linearer Adressfolge alle drei VRAM-Klassen über beide Bänke verteilt. Beide Abbildungen setzen für künftige Bursts eine Zerlegung an Zeilengrenzen voraus. Bei einer GPU-Integration sind dieselbe Abbildung für alle Zugriffswege und ein erneuter Timingnachweis erforderlich.

### Einfluss der logischen Zeilenfolge

[stride.py](sim/stride.py) ändert im direkten Zeitmodell nur die logische Zeilenfolge und die Auswahl der zweiten Bank. CPU, Adressbereiche, Übertragungslänge, Zuteilung, 110 MHz und 48 MB/s CPU-Anforderung bleiben fest. Jeder der 18 Fälle läuft 100 ms mit 832 möglichen Startlagen. Es gibt keine zeitliche Abkürzung. Es handelt sich um eine Modellrechnung ohne Datenvergleich.

| Folge | Kurzes Lesen | Langes Lesen | Schreiben |
|---|---|---|---|
| `linear` | alle Zeilen | alle | alle |
| `even` | gerade | gerade | gerade |
| `odd` | ungerade | ungerade | ungerade |
| `long_even` | alle | gerade | gerade |
| `opposite` | alle | gerade | ungerade |
| `fourth` | jede vierte ab 0 | jede vierte ab 0 | jede vierte ab 0 |

Die drei Adressbereiche beginnen in den Zeilen 0, 256 und 384 des VRAM. Eine Folge der Schrittweite s ab p verwendet relativ zum Bereich die Zeilennummer `(s × n + p) mod Breite`. Die Breite beträgt 256, 128 bzw. 128 Zeilen. Eine Zeile besteht aus 256 kurzen oder 32 langen Aufträgen. Der Inhalt und die reale Reihenfolge von PSX-Zeichenbefehlen sind unbekannt. Die Muster untersuchen, welche Wirkung ein konstanter Adressabstand haben kann.

Als Bankauswahl dienen Bit 11 der Byteadresse, Bit 12 oder deren XOR. Nur die erste Auswahl entspricht dem umschaltbaren Prüfaufbau. Die Spalte `identical_to` bedeutet, dass der gesamte Satz von Zählern für alle 832 Lagen bytegleich mit der genannten Kontrollrechnung ist. `all_99` zählt, in wie vielen der 832 Lagen alle vier Klassen gleichzeitig mindestens 99 % erhalten.

### Eigene Kennung für den Bankvergleich

[paired.py](paired.py) erzeugt einen separaten Aufbau mit der Kennung `R6U44L11`. Die 110-MHz-Vorlage bleibt bis auf die drei Module `u44_source.sv`, `u44_metrics.sv` und `u44_probe.sv` unverändert. Insbesondere gelten dieselben Pinvorgaben, Taktschritte, Mute- und SD-Signale. Jede Messung beginnt mit der Grundprüfung aller 64 MiB in der gewählten Adressierung. Die Zuordnung bleibt bis zum Ende der letzten Nachkontrolle konstant. Ein Umschalten bei erhaltenem Speicherinhalt würde die logischen Daten vertauschen.

| Befehl für `R6U44L11` | Anordnung | Zeitfenster mit Last |
|---|---|---:|
| I, F | Zeilen abwechselnd in Bank 1 und 2 | keines |
| S | Nur Bank 1 für den VRAM | 100 ms |
| M | Zeilen abwechselnd in Bank 1 und 2 | 100 ms |
| D | Wie M | 1.800.000 ms |

S, M und D fordern jeweils 7.500 CPU-Aufträge und 1.297 / 721 / 432 VRAM-Aufträge je ms an. Die Programme [measure.py](measure.py) und [paired_data.py](sim/paired_data.py) prüfen Kennung, Länge und Datenraten. Die beiden getrennt simulierten Adressierungen müssen mit der umschaltbaren RTL-Schaltung in 318 von 320 Wörtern übereinstimmen. Die beiden ausgenommenen Felder sind die vorher separat geprüfte Kennung und der Modus. Die Auswertung vergleicht 300 Lastzähler gemeinsam mit jeder zulässigen Refresh-Lage. Die Standardabnahme verwendet ausschließlich die Kennung `R6U44A_1`.

### Zeitmodell bei offenen Aufträgen über Millisekundengrenzen

Für den Zusatzversuch kann an einer Millisekundengrenze noch Arbeit ausstehen. Das [Modell für die 30 Minuten](sim/sustain.cpp) sichert deshalb nach jeweils 4 ms den Zustand aller vier Quellen. Dazu zählen die Zahl der begonnenen oder ausstehenden Aufträge relativ zum Soll, das nächste Ankunftsdatum in Takten, der laufende BL4 innerhalb eines Auftrags, die Zuteilung und die letzte Übertragungsrichtung. Beim Controller bleiben drei geöffnete Zeilen, die Sperrzeiten, der nächste Refresh und die letzte Quittung erhalten. Ein bereits eingeplanter Transfer mit späterer Quittung wird genau einmal gezählt.

Nach einem ganzzahligen Vielfachen von 512 ms sind die vier logischen Adressfolgen jeweils um eine gerade Zahl vollständiger Zeilen vorgerückt. Eine zyklische Umnummerierung innerhalb der getrennten Bereiche erhält Bank und Zeilengleichheit. Nur wenn alle 25 Zustandswerte danach übereinstimmen, wird ein Abschnitt übersprungen. Summen und Histogramme wachsen um die Anzahl der Wiederholungen, Spitzenwerte bleiben erhalten. Die letzten 1 bis 4 ms einschließlich Nachlauf werden immer einzeln berechnet.

Die [Gegenrechnung](sim/sustain.py) vergleicht alle Zähler mit dem direkten Zeitmodell für 100 ms bei jeder der 832 Lagen und zusätzlich für 8.192 ms bei den Lagen −4, 137 und 827. Die längste dabei tatsächlich übersprungene Zeit beträgt 7.168 ms. Das Verfahren setzt diesen gleichmäßigen Testverkehr voraus. Es lässt sich nicht ohne Weiteres auf wechselnde GPU-Aufträge übertragen.

### Gebündelte Leseaufträge

Eine Zeile mit 640 Pixeln zu 24 Bit belegt 1.920 Byte. Im [Zusatzversuch](sim/packets.py) bilden 30 aufeinanderfolgende Aufträge zu je 64 Byte diese Datenmenge. In 100 ms werden 1.440 solcher Gruppen angeboten. Das entspricht sechs Halbbildern zu je 240 aktiven Zeilen. Die übrigen 28.900 der 72.100 langen Leseaufträge behalten ihren ursprünglichen Zeitpunkt. Jeder Auftrag behält seine Ordnungsnummer und damit seine logische Adresse. Die Gruppen können über SDRAM-Zeilengrenzen laufen.

Mit `P` Takten pro Millisekunde beginnt Auftrag `j` ursprünglich bei `ceil(j × P / 721)`. Die erste Gruppe beginnt bei Takt 0. Für Gruppe `g` beginnt der erste Auftrag mit der Nummer `ceil(g × 72.100 / 1.440)` bei Takt `floor(g × 100 × P / 1.440)`. Die weiteren 29 folgen im Abstand von je einem Takt. Der Generator prüft die Reihenfolge und schließt verspätete oder doppelte Angebote aus. Ohne Verschiebung muss die vollständige Ausgabe des Zeitmodells für jede Startlage bytegleich mit den bereits gespeicherten Werten sein.

Für den [zweiten Versuch](sim/cadence.py) gelten 110 MHz und 48 MB/s CPU-Anforderung. Das [GHDL-Protokoll von Fall 11](../results/gpu-traces/11-162-48-8-true.log) enthält nach `START` die Zeiten von 240 Meldungen `FETCH`. Der [Beobachter](../experiments/build_gpu.sh) zählt ab der Anforderung bis zum Ende des letzten Lesevorgangs. Die Differenz aus dem Meldungszeitpunkt und dieser Dauer in Takten zu 14.762.850 fs ergibt den Beginn relativ zu `START`. Der genaue Zeitschritt stammt aus [gpu_probe.vhd](../experiments/gpu_probe.vhd). Die Folge wiederholt sich im Versuch sechsmal im Abstand von 1.128.101 dieser Takte. Jeweils die erste U44-Flanke ab dem rekonstruierten Beginn ist der Bezugspunkt. Es wurden weder sechs verschiedene Halbbilder aufgezeichnet noch die ursprünglichen Adressen rekonstruiert.

Für jeden solchen Bezugspunkt `t > 0` wird wieder der erste reguläre Auftrag mit Zeitpunkt mindestens `t` und die Folge von 29 Aufträgen vorgezogen. Der Index ist `floor((t−1) × 721 / P) + 1`. Das berücksichtigt auch Aufträge, die wegen der ganzzahligen Rundung schon genau auf der gesuchten Flanke liegen. Das C++-Modell verwendet die Formel, die Python-Gegenrechnung sucht in der vollständigen Liste. Beide Folgen müssen in sämtlichen 72.100 Einträgen übereinstimmen.

Die Simulation tauscht in einer temporären Kopie der Lastquelle nur das Angebot der langen Leseaufträge aus. Der [RTL-Test](sim/packet_rtl.py) überwacht die tatsächlichen Angebote sowie die vollständige Rückgabe des letzten 64-Byte-Abschnitts. Die Gruppendauer reicht vom ersten Angebot bis zur letzten Quittung. `overlaps` zählt Quittungen ab dem nächsten Gruppenstart, für die letzte Gruppe ab dem Fensterende. Das ist eine Diagnose des Verkehrs. Die tatsächliche Frist hängt unter anderem von Zeilenpuffer und Bildausgabe ab.

Die Dateien `*.bin.groups` enthalten 1.440 einzelne Dauern in U44-Takten als vorzeichenlose 64-Bit-Werte, niederwertigstes Byte zuerst. Zu jeder RTL-Simulation muss eine Refresh-Lage in den [Modellwerten](../results/phase-a/interlace/packets/summary.csv) gleichzeitig zu den 300 Lastfeldern und den sieben Gruppenkennzahlen passen. Die zusätzlichen Modellwörter 1–7 enthalten Anzahl, Summe, Median, 99. Perzentil, Maximum, Überschneidungen und Abschlüsse ab Fensterende. Die 64-MiB-Grundprüfung bleibt im RTL-Test aktiv.

### Isolierter Vergleich der CPU-Priorität

Der Vergleich in [quotas.py](sim/quotas.py) ändert ausschließlich die Wahl der nächsten Klasse im direkten Zeitmodell. Alle vier Anforderungsraten bleiben fest. Die CPU fordert 48 MB/s an, der VRAM liegt vollständig in Bank 1. Für jede der 16 möglichen Einstellungen wird in 10 ms bei jeder Refresh-Lage zuerst die kleinste Bedienrate der vier Klassen bestimmt. Das Maximum dieses Werts über alle Lagen ist die für die Einstellung günstigste Mindestversorgung. Ein Ergebnis unter 99 % schließt für diese Kombination bereits das Teilziel der Datenrate aus. Die Rechnung ist auf dieses Zeitfenster und diesen synthetischen Test beschränkt.

Bei 0 rotiert die Auswahl nach einem vollständigen Auftrag zwischen CPU, langen Reads und Writes. Die Werte 1 bis 15 setzen die Zahl der CPU-Aufträge, die bei Konkurrenz vor dem nächsten langen VRAM-Auftrag an die Reihe kommen dürfen. Kurze Reads bleiben vorrangig. Für 0 und 5 werden die vorhandenen RTL-Aufnahmen der Standardprofile herangezogen. Für 5 müssen zusätzlich alle vorher berechneten M- und S-Zähler jeder möglichen Refresh-Lage stimmen.

## Serielle Schnittstelle

Die [UART](rtl/u44_serial.sv) nutzt 115.200 Baud, acht Datenbits, keine Parität und ein Stoppbit. Nach dem automatischen Startlauf I folgt im Leerlauf rund eine Sekunde nach dem letzten Paket eine Wiederholung mit gleicher Laufnummer. Einzelne ASCII-Zeichen starten bei ruhender Verbindung jeweils einen Lauf. Während der Messung oder Ausgabe werden weitere Befehle ignoriert. Diese Tabelle gilt für die Standardkennung `R6U44A_1`.

| Zeichen | Modus | Wirkung |
|---|---:|---|
| I | 0 | Grundprüfung |
| M | 1 | Grundprüfung plus 10 ms Mischlast |
| S | 2 | Grundprüfung plus 10 ms Stress |
| D | 3 | Grundprüfung plus 1.800.000 ms Mischlast |
| F | 4 | Grundprüfung mit genau einem falschen Vergleichswert |

Ein Paket umfasst 2.568 Byte Little Endian. Es enthält 320 Wörter zu 64 Bit, eine Laufnummer zu 32 Bit und die CRC-32/ISO-HDLC über die ersten 2.564 Byte. Die Laufnummer beginnt bei 1. Auf dem Zählerbus liegen die Histogrammbins bei 256 bis 511. Auf der Leitung folgen sie direkt nach Wort 63.

| Wort | Bedeutung |
|---|---|
| 0 | Kennung `R6U44A_1` |
| 1 | Bit 31..0 Soll-MHz, Bit 62..32 Takte je 10 ms, Bit 63 Abweichung. Ohne Board-Zähler ist die obere Hälfte 0. |
| 2 | Modus |
| 3 | Bit 0 Datenfehler, 1 offene Antworten, 2 Reihenfolge/Zähler, 3 Refresh, 4 Anforderungszähler, 5 initialisiert, 6 Schnelltest |
| 4–6 | Ausgegebene BL4, quittierte BL4, Zahl der Datenfehler |
| 7–10 | Erster Fehler mit Byteadresse, Sollwert, Istwert und Prüfschritt |
| 11–15 | BIST-Lesewörter, Refreshs, größter Refresh-Abstand seit Reset, ACT, PRE |
| 16–17 | Seed unten, vorzeichenbehaftete Phasenschritte oben, danach gesamte Laufzeit in Takten |
| 18–23 | Fenster, Nachlauf, kurze Reads, Latenzsumme, Maximum, Anzahl über 255 Takte |
| 24–29 | Physische Bytes, ausgeblendete Schreibbytes, Refreshs, ACT, PRE und Richtungswechsel im Fenster |
| 30–31 | Abschlussprüfungen, maximal gleichzeitig offene BL4 |
| 32–63 | Vier Blöcke in der Reihenfolge CPU, kurzer Read, langer Read, langer Write |
| 64–319 | Histogramm der Lesezeiten in Takten, Bin 255 einschließlich Überlauf |

Jeder Klassenblock enthält Angebot, Abschlüsse im Fenster, Nutzbytes im Fenster, Spitzenrückstand, Rückstand am Fensterende, Abschlüsse inklusive Nachlauf, Nutzbytes inklusive Nachlauf und höchsten Rückstand an einer Millisekundengrenze. `measure.py` prüft die Konsistenz gegen die Sollraten, die physische Übertragung und den Abschluss aller Aufträge.
