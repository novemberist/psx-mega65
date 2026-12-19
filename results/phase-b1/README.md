<!-- page decision -->

# Phase B1 · PSX-GPU in Vivado

[PDF](phase-b1.pdf) · [Arbeitsmappe](status.xlsx) · [Quellcode und Ausführung](../../phase-b1/README.md) · [Arbeitsplan](../../work-plan.md#stage-b) · [Phase A](../phase-a/README.md)

## B1 abgeschlossen · GPU in Vivado geprüft · Weiter zu B2

**Freigabe für B2.** Die originale PSX-GPU ist auf dem Artix-7 des MEGA65 R6 synthetisierbar. Der Aufbau mit Registern an den Anschlüssen erreicht nach Platzierung und Routing +1,505 ns Setup und +0,057 ns Hold (NTSC) sowie +0,710 ns und +0,048 ns (PAL). Der offene OOC-Aufbau ohne Gegenstellen verfehlt intern Setup um −0,349 ns (21 Endpunkte) und meldet 962 Eingangs-Hold-Fehler an den unplatzierten Pins. Ein zweiter Lese-/Schreibschutz verhindert BRAM-Kollisionen im Zeilenpuffer und Texturcache.

| B1 laut Arbeitsplan | Befund |
|---|---|
| RAM und FIFOs | Acht RAM-Geometrien und 19 FIFO-Konfigurationen im direkten Vergleich. Zusätzlich neun synchrone Speicher, ein asynchroner Speicher und sechs FIFO-Fälle als synthetisierte Schaltung geprüft. |
| Takte und Reset | 33,8688, 67,7376 und 101,6064 MHz aus 100 MHz. Je ein separater Build für NTSC und PAL. Anlauf, Warmstart und Verlust der Taktverriegelung simuliert. |
| GPU | 8.797 LUTs, 7.032 Flipflops, 45 DSPs und 12,5 BRAM36 nach Routing, einschließlich des Taktbaums. Alle 14 Lastfälle, 64 GPUREAD-Fälle und XSim-Netzlisten laufen kollisionsfrei; im 1-Bank-SDRAM-Modell erzwingt Stress 13 bei 100 MHz ein `errorRECT`-Timeout. |
| Reduzierter Kern | Erste Synthese mit 38.737 LUTs und 89,5 BRAM36. Mit lokalen Puffern für SPU und CD steigt der Speicherbedarf auf 220,5 von 365 BRAM36. |
| Nächste Entscheidung | B2: GPU mit dem 2-Bank-SDRAM-Controller aus Phase A verbinden |

### Was hier getestet wurde

Alle Versuche liefen am Rechner. Der Test verwendet [PSX_MiSTer, Commit 94c0dec](https://github.com/MiSTer-devel/PSX_MiSTer/tree/94c0dec69e6c062b0790851d1ea0e68974f80726), Vivado 2026.2 Build 6713330 und `xc7a200tfbg484-2`. Die GPU wird separat mit ihren eigenen Taktgeneratoren implementiert. Die Synthese des reduzierten PSX-Kerns dient der Größenabschätzung. Sie enthält eine weitere GPU-Instanz mit den ursprünglichen Funktionspfaden.

> Es gibt noch keinen PSX-Bitstream für den R6. B1 benötigt weder BIOS noch Spieldaten. Der letzte reale Boardnachweis bleibt der SDRAM-Test aus Phase A. Der gemeinsame Entwurf mit SDRAM, Scaler und PSX-Kern steht aus.

[HDL aufbereiten](../../phase-b1/prepare.py) · [Vivado-Ablauf](../../phase-b1/flow/build.tcl) · [Prüfprotokolle](sim/summary.json) · [Ressourcenmodell](budget.json)

<!-- page clocking -->

## Takte und Reset

Aus einem **durchgehenden 100-MHz-Takt** erzeugt [clocks.sv](../../phase-b1/rtl/clocks.sv) drei phasengekoppelte Systemtakte und einen getrennten Videotakt. Die Kaskade setzt die rechnerisch exakte Variante aus der [Studie](../../feasibility-study.md) um. Bei 768 CPU-Takten pro SPU-Sample ergibt das nominal 44.100 Samples/s. Die Genauigkeit der Referenzquelle geht proportional ein.

![Systemtakte aus einer Kaskade, Videotakt direkt aus der Referenz](../../assets/phase-b1-clocks.svg)

| MMCM | Eingangsteiler D | Faktor M | Ausgangsteiler O | PFD / VCO in MHz |
|---|---:|---:|---|---:|
| A | 5 | 63 | 15,625 | 20 / 1.260 |
| B | 5 | 63 | 30, 15, 10 | 16,128 / 1.016,064 |
| Video NTSC | 2 | 23,625 | 22 | 50 / 1.181,25 |
| Video PAL | 5 | 34,25 | 12,875 | 20 / 685 |

Für den Baustein mit Geschwindigkeitsklasse −2 liegen die Werte innerhalb der Bereiche aus [AMD DS181, S. 38](https://docs.amd.com/api/khub/documents/iAkxxTOk96ANLJqYf2hgrQ/content#page=38). Pro Build wird genau eine Videozeile der Tabelle verwendet. Ein Normwechsel im Betrieb ist offen. Die Vorgabe von 100 ps Eingangsjitter in [gpu.xdc](../../phase-b1/flow/gpu.xdc) ist eine Annahme für die Zeitanalyse.

### Anlauf und Wiederanlauf

A und Video bleiben beim Start 16 Referenztakte im Reset. B folgt nach synchronisiertem `LOCKED` von A. Bei Verlust einer Verriegelung setzt die Überwachung die Kette erneut zurück. Bleibt die Verriegelung aus, startet der nächste Versuch nach 131.072 Takten. Für die sechs Reset-Ursachen hat die GPU getrennte Freigabeketten. Erst am 1×-Register werden sie zusammengeführt. Das beseitigt die kombinatorische Logik vor der asynchronen Rücksetzung der ersten Fassung. Der Index für den 2×-Takt folgt [psx_top.vhd](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/psx_top.vhd#L697-L726). Siehe auch [AMD UG472 zum Wiederanlauf](https://docs.amd.com/api/khub/documents/1kFbRqzm2fhwGy~cLQG2yA/content#page=91).

Die XSim-Modelle bestehen [NTSC](sim/clocks-ntsc.log) und [PAL](sim/clocks-pal.log) mit je 128 gemittelten Perioden, 175 Indexprüfungen, Warmstart und erzwungenem Verlust des Video-Locks. [Icarus](sim/guard.log) prüft zusätzlich alle drei Lock-Signale einzeln und den Zeitablauf bei fehlender Verriegelung. Die 1-ps-Auflösung begrenzt die Simulation. Reale Phasenstreuung, Ausfall der Referenz und Temperaturverhalten bleiben am Board zu messen.

<!-- page ram -->

## Speicher und FIFOs

Die GPU verwendet verschiedene Lesesemantiken. Besonders kritisch ist der Unterschied zwischen einem nach der Anforderung gelesenen Wort und einem bereits vor dem Lesepuls gültigen Wort. Eine zusätzliche Registerstufe würde die Interpretation der Befehle ändern.

| Upstream | Umsetzung und beobachtbares Verhalten |
|---|---|
| [dpram.vhd](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/dpram.vhd#L8-L74) | [Zwei synchron lesende Ports](../../phase-b1/rtl/memories.vhd) mit eigenem Takt und Enable. Beim Schreiben liefert derselbe Port den neuen Wert. Ohne Enable bleiben die Ausgänge stehen. |
| [dpram_dif](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/dpram.vhd#L92-L171) | Unterschiedliche Breiten mit gleicher Bitkapazität. Die kleinste Teiladresse liegt im niederwertigen Teil des breiten Worts. Inaktives Chip-Select sperrt das Schreiben und maskiert den Ausgang mit Einsen. |
| [RamMLAB](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/RamMLAB.vhd) | Asynchrones Lesen aus LUT-RAM, synchrones Schreiben. Betrifft unter anderem die [Textur-Tags](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu_pixelpipeline.vhd#L338-L394). |
| [SyncFifo](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/SyncFifo.vhd#L38-L88) | Registrierter Ausgang nach gültigem Lesen. Ein Platz bleibt frei. `NearFull` verwendet den Füllstand vor der Taktflanke. |
| [SyncFifoFallThrough](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/SyncFifoFallThrough.vhd#L50-L112) | [Vorgeholtes Wort](../../phase-b1/rtl/fifos.vhd) mit einem zusätzlichen Leertakt nach dem ersten Eintrag und beim Ersetzen des letzten Worts. `Full` bleibt nach der ersten Entnahme aus vollem Zustand einen Takt aktiv. |

### Vergleich mit dem Original

Die [RAM-Testbench](../../experiments/ram_probe.vhd) läuft mit der Simulationsbibliothek des Originals und dem Ersatz. **Alle acht Geometrien** ergeben das [identische Protokoll](sim/ram.log) der Studie. Der [Zusatztest](sim/ports.log) umfasst 256 × 64 Bit, 256 × 10 Bit sowie Chip- und Taktfreigaben. Die Inferenz folgt dem Prinzip der [Vivado-RAM-Vorlagen](https://docs.amd.com/r/en-US/ug901-vivado-synthesis/Inference-Capabilities). Die Speicher verwenden gemeinsame Variablen nach VHDL-93. GHDL braucht dafür im VHDL-2008-Modus `-frelaxed`.

Der Abgleich mit einem unabhängigen Warteschlangenmodell umfasst [19 Konfigurationen für 21 Instanzen](sim/fifo.csv). In **193.302 Takten** wurden 190.430 gültige Datenausgaben, 710 Zeigerumläufe und 57.940 gleichzeitige Ein- und Ausgaben geprüft. Die MLAB-Variante im Speichermultiplexer behält ihre eigene Steuerung. Für sie gelten nur zulässige Anfragen.

Die [Z3-Prüfung](sim/model.log) untersucht Füllstand, Zeigerdifferenz und Lesekollisionen für gültige Ausgaben. Sie zeigt auch einen erreichbaren Überlappungsfall bei ungültigem Ausgang. Das erklärt, warum die Testbench nur gültige Wörter vergleicht. [Modell und Annahmen](../../phase-b1/sim/invariants.smt2).

### Nach der Synthese

Der [XSim-Lauf](sim/storage.log) prüft neun synchrone Speicherbreiten, das asynchron gelesene MLAB und sechs FIFO-Fälle im Modell der erzeugten Netzliste. In 23.586 FIFO-Takten werden 23.009 gültige Ausgaben geprüft. Die Ports erhalten getrennte Takte und schreiben nur in verschiedene Speicherstellen. Die [20,5 BRAM36](memory/utilization.rpt) sind die Summe der isolierten Testinstanzen. Sie werden im GPU-Budget nicht erneut addiert.

<!-- page logic -->

## GPU-Änderungen und Gegenproben

[graphics.vhd](../../phase-b1/rtl/graphics.vhd) bindet den ursprünglichen Grafikprozessor mit GP0, GP1, GPUSTAT, VRAM-Port und RGB-Ausgabe ein. DMA-Einspeisung, Savestate-Ladevorgänge, Filter, Debug-Anzeigen und zusätzliche Renderziele sind deaktiviert. Die [Aufbereitung](../../phase-b1/specialize.py) prüft die erwarteten Quellstellen und bearbeitet nur Kopien im Build-Verzeichnis.

### Zeichenzeit eines Polygons

Im [Original](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu_poly.vhd#L588-L642) liegen drei Koordinatendifferenzen, Betragsbildung, Maximum, Multiplikation und Addition im Pfad zu `targetTiming`. Die größte horizontale Differenz der drei Eckpunkte ist unabhängig von der Reihenfolge. Deshalb wird diese Breite bereits im vorhandenen Zustand `SORTVERTICES` berechnet und für `CALCBOUNDARY1` registriert. Die maximale Differenz beträgt 4.095. Das Register benötigt zwölf Bit und fügt dem Ablauf keinen Takt hinzu.

[Z3](sim/model.log) prüft Wertebereich und alle sechs Permutationen. [Die GPU-Simulation](sim/polygons.json) vergleicht zwölf Kommandos mit dem unveränderten Polygonpfad, jeweils mit und ohne emulierte Zeichenzeit. Beide Varianten stimmen in den beobachteten Takten und jeweils 295 Schreibzugriffen überein. Die beiden Zeitmodi liefern unterschiedliche Laufzeiten, sodass auch die optionale Wartezeit tatsächlich geprüft wird.

### Linker Bildrand

Bei negativem `xStart` [bricht GHDL](controls/ghdl.log) in [Zeile 1024](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu_poly.vhd#L1024) ab. Die gemischte Vergleichsoperation verlangt links einen nichtnegativen Wert. Die explizite Umwandlung von `drawingAreaRight` nach `integer` lässt beide Seiten als Ganzzahlen vergleichen. Diese Typkorrektur erhält für den Zusatztest auch die Vergleichsversion. Die ursprüngliche [Vivado-Netzliste](controls/xsim.log) schreibt nur drei Pixel in zwei Wörtern. Ein Fehler auf dem MiSTer ist damit nicht belegt.

Für die Punkte (−4, 9), (6, 12) und (0, 19) bleiben von Zeile 11 bis 18 **3, 6, 6, 5, 4, 3, 2 und 1 Pixel** sichtbar. Die [Übertragungen](sim/polygons-traces.json) ergeben exakt diese 30 roten Pixel in elf 64-Bit-Wörtern. Die unabhängige Prüfung berechnet die Fläche über orientierte Dreieckskanten. Auch die [korrigierte Netzliste](sim/graphics.log) liefert alle 30 Pixel.

[Separat synthetisiert](sim/clipping.log) wich der ursprüngliche Vergleich für alle 2.097.152 Wertepaare mit negativer X-Koordinate ab. Die Korrektur stimmt für alle **4.194.304** Kombinationen aus X = −2.048 bis 2.047 und rechter Kante = 0 bis 1.023 mit der Ganzzahlrechnung überein.

### Optionaler Framebuffer

Die [480p-Sonderfunktion](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu.vhd#L704-L761) zählt geänderte Bildbereiche und kann zusätzliche Zeilen löschen. Trotz fest deaktivierter Option blieben [Zustände des VRAM-Automaten](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu.vhd#L1863-L1888) in der Netzliste. B1 entfernt die Zähler, den Eintritt in diese Zustände und die Löschschleife. Die normale Interlace-Ausgabe und der native 24-Bit-Auslesemodus bleiben im Quellpfad. Die Interlace-Fälle prüfen die Speicheranfragen. Eine Bildprüfung folgt später.

<!-- page timing -->

## Kritische Pfade nach Routing

Die [erste Fassung](baseline/summary.json) verwendet bereits die neuen Speicher und den Taktbaum. Die Polygonberechnung, der optionale Framebuffer, die ursprünglichen Mehrbit-Abtastungen und die erste Reset-Schaltung dienen als Kontrolle. Alle Varianten sind getrennte Implementierungen im Modus `out_of_context`.

| Aufbau | LUT | FF | Setup WNS | Hold WHS | Fehler Setup / Hold |
|---|---:|---:|---:|---:|---:|
| [Erster Aufbau](baseline/route/timing.rpt) | 9.229 | 7.255 | −7,637 ns | −3,429 ns | 273 / 1.126 |
| [GPU mit offenen Anschlüssen](gpu/route/timing.rpt) | 8.797 | 7.032 | −0,349 ns | −3,418 ns | 21 / 962 |
| [Mit Registern, NTSC](fixture/route/timing.rpt) | 8.835 | 7.324 | +1,505 ns | +0,057 ns | 0 / 0 |
| [Mit Registern, PAL](pal/route/timing.rpt) | 8.835 | 7.325 | +0,710 ns | +0,048 ns | 0 / 0 |

Positive Werte sind Zeitreserven. WNS beschreibt den ungünstigsten Setup-Pfad, WHS die kürzeste Hold-Reserve. Beim offenen OOC-Aufbau betragen TNS −3,306 ns (21 Endpunkte auf `vram_WE` → `vram_BURSTCNT`, 20 Logikstufen, 73,5 % Routinganteil) und THS −1.240,852 ns; bei beiden registrierten Aufbauten sind TNS und THS exakt 0.

### Ursachen und Abhilfe

Die [273 internen Setup-Verletzungen](checks/baseline/endpoints.tsv) des ersten Aufbaus entfallen auf drei Gruppen. 139 verlaufen vom Video- zum 2×-Takt, 70 zum 1×-Takt und 64 innerhalb des 2×-Takts. Die [ungünstigsten Pfade](baseline/route/paths.csv) führen von `xmax` zur Burstlänge (−7,637 ns), von `vramRange` zum Zeilenzähler (−6,715 ns) und von der X-Koordinate nach `targetTiming` (−4,177 ns). Die ersten beiden liegen in der deaktivierten 480p-Sonderfunktion. Für den dritten genügt das Vorziehen der Breitenberechnung.

Bei der offenen GPU wird die Ankunft der Bus- und VRAM-Eingänge 0,3 bis 2 ns nach der Bezugsflanke angenommen. Ausgänge erhalten −0,1 bis 2 ns. Die Eingänge haben dabei keine real platzierte Quelle. Schon in der ersten Fassung starten alle 1.126 Hold-Verletzungen dort. Die erneute [Pfadprüfung](checks/gpu/summary.json) ergibt 962 Hold-Verletzungen ausschließlich an offenen Eingängen (`697 vram_input`, `265 bus_input`; interne Register `+0,055 ns`) sowie 21 interne Setup-Verletzungen bis −0,349 ns.

### Timing mit platzierter Gegenstelle

[Die Messumgebung](../../phase-b1/rtl/timing_fixture.sv) platziert Register an beiden Seiten der Schnittstellen. Die Stimuli erzeugen beliebige Bitmuster. Geprüft wird die Signallaufzeit, das Protokoll wird separat simuliert. NTSC erreicht `+1,505 ns` Setup (`igpu_poly/state` → `reqVRAMremain2`, 20 Stufen) und `+0,057 ns` Hold; PAL erreicht `+0,710 ns` Setup (`igpu_pixelpipeline/state` → `reqVRAMremain2`, 19 Stufen) und `+0,048 ns` Hold. Der 20-stufige `reqVRAMremain2`/`vram_BURSTCNT`-Pfad bleibt für B2/C1 ein Beobachtungspunkt.

Alle drei Aufbauten (`gpu`, `fixture`, `pal`) melden `0` Routing-Fehler, `0` unbeschränkte interne Endpunkte und bestandene Bus-Skew-Prüfungen (1,375–1,833 ns Reserve); kritische Vivado-Warnungen treten nicht auf. Bei der späteren Integration sind die [Zeitvorgaben](../../phase-b1/flow/crossings.tcl) durch die tatsächlichen Register und Übergänge des Gesamtdesigns zu überprüfen.

<!-- page domains -->

## Zusammengehörige Bits über Taktgrenzen

Eine Kette aus zwei Flipflops pro Bit kann bei einem Binärwechsel kurz ein drittes Wort bilden. Deshalb überquert bei den beiden betroffenen Bussen jeweils ein einzelnes Steuersignal die Synchronisierkette. Die Daten bleiben bis zur getakteten Übernahme stabil. Die [Vorgaben für die Datenpfade](../../phase-b1/flow/crossings.tcl) folgen der [AMD-Anleitung zu asynchronen Übergängen](https://docs.amd.com/r/2026.1-English/ug903-vivado-using-constraints/Constraining-Asynchronous-Signals?contentId=OovwFkRvfW4fkfPcqosAzg).

### GP1-Einstellungen vom CPU- zum Videotakt

[Im Original](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu_videoout_async.vhd#L170-L178) wird der gesamte Registerstand direkt abgetastet. Im [Störtest](settings/gp1.csv) änderte sich der Stand bei jedem CPU-Takt. Ein um 2,3 ns verzögertes Bit erzeugte 6.044 gemischte Beobachtungen. Die Zahl ist keine Fehlerrate für reale Spiele.

[Die neue Schaltung](../../phase-b1/settings_bridge.py) markiert bei jeder steigenden 1×-Flanke abwechselnd eine von zwei Bänken. Die fallende Flanke übernimmt den neuen Stand. Der Videotakt lädt die markierte Bank nach zwei Synchronisierstufen. Bei zwölf Testläufen mit NTSC und PAL kamen alle **49.152 Registerstände** in Reihenfolge an. Das gilt auch bei 4 ns Steuer- und 8 ns Datenverzögerung. Bei unveränderter Steuerlaufzeit stimmt die Ausgabe taktgenau mit dem ungestörten Original überein.

### VRAM-Anforderung vom Video- zum GPU-Takt

Bei Zeile 9 → 10 erschien mit 2,3 ns Verzögerung von Bit 0 im [Empfänger](lines/changes.csv) kurz die 11. Die [Wartezeit vor der Adressübernahme](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu_videoout.vhd#L310-L347) fing diesen Zwischenwert ab. Die [neue Schaltung](../../phase-b1/line_bridge.py) übergibt Anforderung, Breite und Zeilennummer gemeinsam als 20 Bit pro Zeilenwechsel. Bei 320 Pixeln progressiv und 640 Pixeln im Zeilensprung mit 15 oder 24 Bit ergaben sich in `toggle` mit 2,3 ns Verzögerung 0 Zwischenwerte und 0 Taktverschiebungen (Kontrolle `original`: 4 gemischte Wörter).

![Mögliche Abtastzeitpunkte und frühester Datenwechsel unter den Modellannahmen](../../assets/phase-b1-windows.svg)

Die [Zeitfenster](../../phase-b1/sim/crossing_windows.smt2) gelten bei laufenden Takten, maximal 1 ns zusätzlicher Flankenunsicherheit im Modell und rechtzeitiger Auflösung der ersten Synchronisierstufe. [Z3](settings/windows.log) schließt unter diesen Voraussetzungen Abtastungen außerhalb des stabilen Bereichs aus. Die [Messung nach Routing](checks/fixture/summary.json) liefert bei NTSC maximal `1,060 ns` für `line_tag`, `1,350 ns` für `payload`, `1,905 ns` für `settings_tag` und `1,199 ns` für `settings_a/b` (PAL: `0,605`, `1,083`, `2,258` und `1,192 ns`). Ein stehender Videotakt oder dynamischer Normwechsel ist damit nicht abgedeckt.

<!-- page profile -->

## Reduzierter PSX-Kern

[B1 bindet psx_mister ein](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/psx_mister.vhd). Die [Portprüfung](profile-audit.json) vergleicht die VHDL-Hülle mit dem unabhängigen GHDL-Import aus der Studie. Alle 259 Zuordnungen stimmen überein. 57 Eingänge und 51 Ausgänge bleiben sichtbar, 117 Eingänge liegen auf 0 und acht auf 1. 26 Ausgänge sind offen. Die externe Speicheranbindung und das Board fehlen noch.

| Bereich nach Synthese | LUT | FF | DSP | BRAM36 inkl. Hälften |
|---|---:|---:|---:|---:|
| [Vivado, Profil gesamt](profile/synth/utilization.rpt) | 38.737 | 25.124 | 100 | 89,5 |
| GPU mit ursprünglichem Polygonpfad | 9.773 | 7.692 | 45 | 15,5 |
| Geometrieprozessor | 6.274 | 2.927 | 17 | 0,5 |
| SPU | 4.769 | 2.915 | 13 | 21 |
| CPU | 4.538 | 3.285 | 8 | 20 |
| CD-Steuerung | 3.865 | 3.002 | 10 | 18 |
| Savestates | 3.526 | 773 | 0 | 0 |
| MDEC | 1.051 | 755 | 7 | 7 |

Die Zeilen unter der Summe zeigen einen [Auszug der Hierarchie](profile/synth/hierarchy.csv). Darin bleiben Teile des Savestate-Pfads und beide Karteninstanzen erhalten. Das bestätigt nur ihre Belegung. Ein funktionierender Karten- oder Savestate-Dienst gehört noch nicht zu diesem Aufbau.

### Woher kommen 16 zusätzliche RAM-Blöcke?

Die [Yosys-Schätzung](../xc7-profile.json) aus der Studie ist reproduzierbar. Sie enthält 44.559 LUT2 bis LUT6, 26.789 FF, 110 DSP und 73,5 Block-RAMs. Vivado zählt belegte LUT-Plätze einschließlich Speicher und Schieberegistern. Eine direkte Prozentangabe für die LUT-Ersparnis wäre irreführend.

Der [Abgleich aller 203 RAM-Instanzen](bram/cells.csv) erklärt die [Differenz je Modul](bram/blocks.csv). GPU und MDEC tragen +6,5 und +4,5 bei. Je +2 entfallen auf SPU und zweite Karte, +1,5 auf DMA, +1 auf CD und +0,5 auf GTE. Die Joystick-Logik belegt zwei Blöcke weniger. Beide Werkzeuge belegen im CPU-Bereich 20 Blöcke. Quellaufbereitung, Speichervorlagen und Optimierung unterscheiden sich.

### Grenzen der Messung

Die [Timing-Analyse](profile/synth/timing.rpt) des Profils lässt 316 Eingänge und 433 Ausgänge ohne externe Laufzeitannahmen. 407 der 420 Setup-Verletzungen betreffen [Übergänge zum oder vom Videotakt](profile/synth/interaction.rpt). Die übrigen 13 liegen im 2×-Takt mit bis zu −2,939 ns am Polygonpfad. Vor der CPU-Integration ist auch [cpu.vhd, Zeile 1102](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/cpu.vhd#L1102) zu prüfen. Vivado meldet `gte_cmdEna` und `gte_writeEna` als fehlende Signale in der Sensitivitätsliste.

<!-- page capacity -->

## Ressourcen des MEGA65 R6

Die [zweite Profilsynthese](buffers/synth/utilization.rpt) ergänzt die lokalen Speicher aus der Studie. Der bestehende [SPU-Pfad](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/spu_ram.vhd#L143-L238) enthält 4 KiB für Capture und 64 KiB für Reverb. Für die verbleibenden 444 KiB reserviert [spu_local](../../experiments/local_buffers.v) sieben gleich große Bänke mit insgesamt 448 KiB. Der CD-Puffer hält 32 × 2.352 Byte. Die Zuordnung zu Sektoren, die Freigabe belegter Plätze und der SD-Dienst fehlen noch.

| Entwurf bzw. Rechenmodell | LUT | FF | DSP | BRAM36 |
|---|---:|---:|---:|---:|
| Kapazität des XC7A200T | 134.600 | 269.200 | 740 | 365 |
| [Phase A bei 100 MHz](../phase-a/vivado/100/summary.json) ohne Demo | 18.754 | 16.569 | 58 | 57,5 |
| GPU mit Taktbaum | 8.797 | 7.032 | 45 | 12,5 |
| Phase A ohne Demo plus GPU | 27.551 | 23.601 | 103 | 70 |
| Reduzierter Kern mit lokalen Puffern | 39.146 | 25.313 | 101 | 220,5 |
| Phase A ohne Demo plus Kern, Puffer und Taktlogik | 57.947 | 41.966 | 159 | 278 |

![Belegung im additiven Modell mit separatem Audiofilter](../../assets/phase-b1-budget.svg)

### Was die Rechnung erlaubt

Das [Modell](budget.json) zieht aus Phase A lediglich den Demo-Core ab. Der Lastgenerator bleibt in der Summe. Im reduzierten Kern ist die GPU enthalten. Daher kommen in der letzten Zeile nur die Ressourcen außerhalb der GPU-Instanz hinzu. Die GPU im Profil hat einen anderen Funktionsumfang als der B1-Teilaufbau. Zusammen mit der M2M-Vorlage ergeben sich rechnerisch 7 von 10 MMCMs, 1 von 10 PLLs und 23 von 32 globalen Taktpuffern.

Mit dem [separat geschätzten Audiofilter](../audio-fir-112.json) bleiben **77,5 BRAM36** übrig. Für das komplette VRAM wären bei 16 Datenbits 256 nötig. Der externe VRAM-Pfad bleibt damit erforderlich. Platzierung, erreichbare Taktregionen, zusätzliche Steuerlogik und Timing im gemeinsamen Entwurf sind offen. Die Summen sind eine Planungshilfe.

<!-- page load -->

## Lastfälle und Übergabe an B2

Die [sechs Vergleichsläufe](sim/replay.json) mit der angepassten GPU reproduzieren 2.902 Protokollzeilen der Studie einschließlich der Zeitangaben. [Sechs ergänzende Läufe](model/summary.json) vervollständigen den Frequenzvergleich. Der [Dienst im Simulator](../../experiments/sdr_service.vhd) trennt CPU und VRAM auf zwei Bänke, gruppiert Zugriffe und liefert konstante Lesedaten. Scaler und SPU erzeugen auf diesem Pfad keine Last.

| GPU-Aufgabe | CPU | 100 MHz | 110 MHz | 162 MHz | Ziel R6 |
|---|---:|---:|---:|---:|---:|
| 7 · Textur | 32 MB/s | 6,42 ms | 6,07 ms | 4,69 ms | 4,54 ms anstreben |
| 10 · Gemischt | 32 MB/s | 14,66 ms | 13,41 ms | 9,90 ms | < 12 ms |
| 11 · Interlace | 48 MB/s | 28,76 ms | 19,80 ms | 11,14 ms | < 14 ms |
| 13 · Stress | 48 MB/s | Timeout | 34,61 ms | 19,79 ms | Engpass messen |

Die [Zeiten](model/comparison.csv) reichen vom ersten Befehl bis zur Leerlaufkontrolle mit geleertem Schreibpuffer. Die MHz-Angabe gilt für den **modellierten SDRAM**, die GPU läuft mit 67,7376 MHz. Im blockierenden 1-Bank-Modell halten Fall 7 und Fall 10 bei 100/110 MHz das Feldbudget, während Fall 11 (1 Feld Überlauf) und Stress 13 (100 MHz: `errorRECT`-Watchdog-Abbruch nach 15,48 ms in `draw(8)`, 110 MHz: 2 Felder) erschöpfen. 162 MHz sind nur die Referenz der Studie. Der entsprechende [Boardentwurf aus Phase A](../phase-a/routed.csv) verfehlte die Zeitvorgaben.

### Was die B2-Anbindung übernehmen muss

In [14 kurzen Vergleichen](sim/transactions.json) stimmen alle 692 angenommenen VRAM-Transaktionen überein, darunter 510 Schreibzugriffe. Beim Zusammentreffen von Schreib- und Leseflanken derselben Speicherstelle wurden 256 Cache- und 22 Zeilenpufferwerte auf undefiniert gesetzt. Die geprüften Transaktionen blieben identisch. Für reale Inhalte gelten die [Kollisionsgrenzen von AMD](https://docs.amd.com/api/khub/documents/9gZGbqBxtlKXxBfkBt~lAg/content#page=19).

1. Eine aktive Anforderung bei `vram_busy` halten und mit dessen Freigabe einmal je aktivem Takt annehmen. Adresse in Byte, Länge in 64-Bit-Wörtern. Bei Schreibzugriffen alle acht Bytefreigaben erhalten.
2. **Jedes angeforderte Wort beantworten.** Bei Startpixel 1 und Breite 6 erwartet [die GPU](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu.vhd#L1718-L1758) drei Wörter, obwohl zwei genügen. In [64 Fällen](sim/readback.csv) standen 204 angeforderten Wörtern 184 geometrisch benötigte gegenüber. GPUREAD lieferte 288 korrekte 32-Bit-Wörter.
3. **BRAM-Kollisionen und 2-Bank-SDRAM.** [port_guard.py](../../phase-b1/port_guard.py) beseitigt alle gleichzeitigen Lese-/Schreibkollisionen ([14 Lastfälle + 64 GPUREAD](hazards/summary.json); [Negativkontrolle mit 2 RAMB36E1-Kollisionen](hazards/control/summary.json)). B2 muss nun den 2-Bank-SDRAM-Controller aus Phase A anschließen. Zuerst mit speicherndem VRAM-Modell und den [Testkommandos](../../experiments/gpu_probe.vhd) prüfen. Anschließend die reale Bankbelegung und Zeilenfolge bewerten. Freigabekriterium für C bleiben die Dauerläufe in B4.
