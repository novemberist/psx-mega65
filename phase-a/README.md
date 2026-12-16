# Phase A · SDRAM auf dem MEGA65 R6

[Arbeitsplan und Abnahmekriterien](../work-plan.md#stage-a) · [Messergebnisse](../results/phase-a/README.md) · [Register und Messverfahren](measurement.md)

Der Versuchsaufbau prüft den 64-MiB-SDRAM U44 eines R6. Die PSX-GPU, BIOS, Spielmedien, Karten und externe Controller sind für diese Versuche entbehrlich. Der Test überschreibt **sämtliche Daten in U44**. Der Test-Bitstream ersetzt den laufenden FPGA-Inhalt bis zur nächsten Konfiguration. Der Ablauf enthält keinen Flash-Schreibvorgang.

**Zurück zum normalen Betrieb** · Aus- und Einschalten lädt den regulären Start-Core. Der Reset-Taster behält die flüchtige FPGA-Konfiguration bei. Bei der Demo beginnt der Ton erneut. Beim stummen Speichertest verwirft ein Reset die laufende Messung und startet die Integritätsprüfung neu. Bereits abgeschlossene, auf dem PC gesicherte Messungen bleiben erhalten.

## 1 · A1 reproduzieren

Alle Befehle beginnen im Projektverzeichnis. `build/phase-a` ist der lokale Arbeitsbereich. Neue Build- oder Messläufe erhalten jeweils ein leeres Ziel. Vorhandene Verzeichnisse bleiben erhalten. Für weitere Stände unterstützt `prepare.py` die Option `--out PFAD`.

```bash
python3 -B -m unittest discover -s tests -q
phase-a/bootstrap.sh
python3 -B phase-a/prepare.py demo
python3 -B phase-a/check_project.py build/phase-a/demo
```

- `bootstrap.sh` prüft die SHA-256 der [OSS CAD Suite für Linux x86-64](https://github.com/YosysHQ/oss-cad-suite-build/releases/tag/2026-12-15) vor dem Entpacken. Eine vorhandene Installation von Verilator, Yosys, Icarus, GHDL und openFPGALoader im Suchpfad ist ebenfalls verwendbar.
- `prepare.py` holt beim ersten Aufruf [MiSTer2MEGA65](https://github.com/sy2002/MiSTer2MEGA65/tree/7096eea23c72f0538783e0c6087b0ca4a0f607bd) und den festgelegten [QNICE-Stand](https://github.com/sy2002/QNICE-FPGA/tree/2eb27dd58967dd95ffdce15304eb5b7143f14d4d). Es archiviert beide Git-Bäume für jede Variante separat. Lokale Änderungen im Referenz-Checkout fließen dabei nicht ein. Ein vorhandener passender Checkout lässt sich mit `--source` angeben.
- Python ab 3.10, Git, Bash, GNU tar, ein C/C++-Compiler, make, awk, sed und Perl genügen für die Vorbereitung. Der QNICE-Assembler und der Monitor erzeugen `dist_kit/sysdef.asm` sowie `monitor.def`. Ohne diese Dateien kann der originale ROM-Build mit leerer Ausgabe und Rückgabewert 0 enden. Der Prüfer fordert 6.866 Monitorwörter und 22.911 M2M-Wörter mit den festgelegten SHA-256-Werten.
- Die R6-Projektdatei enthält 97 HDL-Dateien, drei Constraints-Dateien und einen Vorlauf für die Synthese. Das Manifest enthält die U44-Pinliste und die Hashes. `check_project.py` analysiert das VHDL-Top gegen die originalen Entity-Deklarationen. Der GHDL-Test lässt die von XPM und UNISIM abhängigen Architekturen aus. Die vollständige Bindung aller Module ist Aufgabe von Vivado.

### Vivado

Das [Originalprojekt](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/CORE/CORE-R6.xpr) wurde mit 2022.2 angelegt. Eine neuere Version darf nur die jeweilige Arbeitskopie aktualisieren. Vivado 2026.2 [BASIC unterstützt alle Artix-7-Geräte](https://docs.amd.com/r/en-US/ug973-vivado-release-notes-install-license/Device-Availability-by-Subscription-Tier). Dafür ist eine [jährlich erneuerbare Lizenz](https://www.amd.com/en/products/software/adaptive-socs-and-fpgas/vivado/vivado-licensing-options.html) vorgesehen. Lab Edition allein enthält keine Synthese. Der [M2M-Portierungsleitfaden](https://github.com/sy2002/MiSTer2MEGA65/wiki/The-Ultimate-MiSTer2MEGA65-Porting-Guide) beschreibt Projekt- und Versionsfragen.

```bash
# Set only if Vivado is outside PATH and the detected installation locations.
# export VIVADO_SETTINGS=/path/to/Vivado/settings64.sh
phase-a/vivado.sh build/phase-a/demo
```

`vivado.sh` setzt ein temporäres Verzeichnis auf dem Build-Laufwerk und protokolliert die Ausgabe. `prepare.py` kopiert für A1 das ursprüngliche [Demo-Skript](board/demo.tcl) und für die Speichertests das [erweiterte Skript](board/build.tcl) als `build.tcl` ins Projekt. Die beiden Skripte stimmen bis einschließlich Routing überein. Für die spätere Messschaltung kamen Berichte zu Taktversatz und Platzierung der I/O-Register hinzu.

Das Skript prüft FPGA und Top. Ein Hilfsskript begrenzt die Synthese auf einen Arbeitsprozess, ruft den unveränderten M2M-Vorlauf auf und prüft das neu erzeugte ROM sofort. Vor der Implementierung wird die Prüfsumme erneut verglichen. Vivado erstellt Berichte in `reports/` und bei erfüllten Timingkriterien einen `.bit`-Bitstream samt Prüfsumme. Die eigentliche Programmierung erfolgt separat.

### Lokaler Aufbau auf Fedora 45

Auf diesem Rechner lief Vivado 2026.2, Build 6713330, mit einer BASIC-Lizenz. Fedora 45 löst eine Warnung zum Hostbetriebssystem aus. Für den Batch-Start fehlte `libncurses.so.5`. Der Build-Wrapper ergänzt auf Fedora bei fehlender Systembibliothek den Suchpfad um das mitgelieferte Verzeichnis `$XILINX_VIVADO/lib/lnx64.o/Rhel/10`. Das gilt ausschließlich für diesen Prozess und seine Kindprozesse. Eine Ein-Register-Synthese für `xc7a200tfbg484-2` lief so ohne Fehler oder Warnungen. Die Versionsausgabe allein hatte zuvor trotz fehlender Bibliothek funktioniert.

Der erste Installationsversuch wurde unter Speicherdruck beim parallelen Entpacken beendet. Beim zweiten Versuch genügten die bereits geladenen 971 Archive. Folgender Start im Verzeichnis des entpackten AMD-Installers reduzierte die Zahl der gleichzeitig entpackten Archive auf eins. Die CPU-Nummern gelten für den verwendeten Rechner. Die Begrenzung auf 3 GiB betrifft den Java-Heap. Native Bibliotheken belegen zusätzlich Speicher.

```bash
env JAVA_TOOL_OPTIONS='-Xmx3072m -XX:ActiveProcessorCount=2 -XX:+UseSerialGC' \
    taskset -c 4,5 nice -n 10 ionice -c 2 -n 7 ./xsetup
```

Diese Optionen sind nur für eine Installation gedacht. Den Build startet man aus einer normalen Shell mit `taskset -c 4,5 ionice -c 2 -n 7 phase-a/vivado.sh build/phase-a/demo`. Die HDL-Prüfungen benötigen keine Änderungen an den Systembibliotheken.

Im originalen M2M-Vorlauf startet das Assemblerskript `cc -E`. Die von Vivado mitgebrachte C++-Bibliothek ist zu alt für das hier vorgeschaltete Fedora-Programm `ccache`. Das kann ein leeres ROM erzeugen, obwohl der Aufruf erfolgreich zurückkehrt. Das projektspezifische Hilfsskript `helpers/cc` startet den Systemcompiler mit dessen Standardbibliotheken. Der Referenzwert nach dem Zusammenbau ist in [prepare.py](prepare.py) festgehalten.

### Referenz auf dem Board

**Hinweis zum Ton** · Die unveränderte Demo erzeugt einen hörbaren Testton. Vor dem Referenztest die Lautstärke am Monitor reduzieren. Ein Reset startet dieselbe Konfiguration erneut. Durch Aus- und Einschalten wird der reguläre Start-Core wieder geladen. Die nachfolgenden U44-Messvarianten sind stumm.

Vor dem Laden die R6-Revision am Gerät bestätigen. Die JTAG-ID `0x03636093` bezeichnet den FPGA-Typ. Allein daraus lässt sich die Boardrevision nicht ermitteln. Die Konsolenschnittstelle des Trenz-Adapters ist Kanal 1, JTAG liegt auf Kanal 0. Für die serielle Kommunikation wird zusätzlich pySerial benötigt.

```bash
python3 -B phase-a/hardware.py build/phase-a/demo --program-r6
```

Das Skript kontrolliert die Bitstream-Prüfsumme, den FPGA-Typ, die Timingwerte sowie die eindeutige JTAG-Kette. Es lädt ausschließlich mit `openFPGALoader --write-sram` und zeichnet bei der Demo zwölf Sekunden lang die Konsole auf. Es erkennt die [Startmeldung der Firmware](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/rom/strings.asm#L41-L47) und den [Core-Namen](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/CORE/vhdl/config.vhd#L271) bei 115.200 Baud.

Nach dem Start Bild über HDMI oder VGA am Gerät prüfen. Die [Demo-Konfiguration](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/CORE/vhdl/config.vhd#L77-L90) sieht einen englischen Begrüßungsbildschirm vor. Die Demo nutzt den unveränderten SD-Pfad und kann beim Verlassen des Einstellungsmenüs Änderungen speichern. Beim Referenztest keine Einstellungen ändern. Wer SD-Zugriffe vollständig ausschließen muss, startet die Demo mit leeren Steckplätzen.

## 2 · A2 bis A4 ohne Board prüfen

```bash
phase-a/sim/controller.sh
phase-a/sim/alignment.sh
python3 -B phase-a/sim/formal.py build/phase-a/formal
python3 -B phase-a/sim/service.py build/phase-a/service
python3 -B phase-a/sim/phase.py
phase-a/sim/meter.sh
phase-a/sim/long.sh
python3 -B phase-a/sim/record.py build/phase-a/quick --fast --faults --compare
python3 -B phase-a/sim/record.py build/phase-a/full --faults --compare
python3 -B phase-a/sim/record.py build/phase-a/full-110 --clocks 110
python3 -B phase-a/sim/load11.py build/phase-a/load11
python3 -B phase-a/sim/load11.py build/phase-a/load11-halves --layout halves
python3 -B phase-a/sim/load11.py build/phase-a/load11-stripes --layout stripes
python3 -B phase-a/sim/quotas.py build/phase-a/quotas11
python3 -B phase-a/sim/stride.py build/phase-a/stride11
python3 -B phase-a/sim/packets.py build/phase-a/packets
python3 -B phase-a/sim/packet_rtl.py build/phase-a/packet-rtl --models build/phase-a/packets
python3 -B phase-a/sim/cadence.py build/phase-a/cadence
phase-a/sim/serial.sh 100
python3 -B phase-a/measure.py build/phase-a/sim/serial-100/captures/M.frame
```

- `controller.sh` prüft an den Speicherpins 32.112 Aufträge je Frequenz. Die C++-Referenz prüft Zeitabstände in Nanosekunden und kontrolliert DQ, DQM, die Viererbursts, offene Bänke und Refresh. Dieser Check setzt den ersten gültigen Rücklesewert an der vierten Logikflanke nach READ voraus.
- `formal.py` führt die zeitliche Induktion mit Yosys SAT und drei Icarus-Simulationen pro Frequenz aus. `service.py` berechnet die [maximale Bedienzeit eines stabil anliegenden Auftrags](measurement.md#formale-prüfung-und-grenze-der-bedienzeit) und erreicht den Grenzfall aus einem regulären Reset. Beide Programme nutzen eine eigene Arbeitskopie und greifen auf keine Hardware zu.
- `alignment.sh` legt für das erste Wort eine feste CL3-Zeitfolge an und prüft zusätzlich die absichtlich um einen Takt verspätete Übernahme aus dem [ersten Hardwareversuch](../results/phase-a/vivado/100-alignment/). Optional kann man den Dateipfad des alten Controllers als Argument übergeben.
- `phase.py` prüft diese Annahme separat mit vierwertiger Logik und expliziten Signalverzögerungen. Die Verifikation der tatsächlichen Laufzeiten benötigt das geroutete Design und das Board.
- `long.sh` prüft Modus D, die Zählerüberträge bei 2³² und 2³³, den letzten Takt des 30-Minuten-Fensters und die Ausgabe der 64-Bit-Register. Der Test setzt gezielt Zwischenstände im RTL. Für den Langzeitnachweis braucht es weiterhin einen vollständigen Lauf auf dem Board.
- `record.py` erzeugt pro Lauf eine Rohdatei, einen Messbericht als JSON, eine CSV und ein Manifest. `--fast` beschränkt die drei Durchläufe auf die ersten und letzten zwei Zeilen je Bank. Vor der Lastprüfung wird auch im Schnelltest das gesamte CPU- und VRAM-Fenster vorbelegt. Ohne `--fast` laufen alle drei Muster über 8.388.608 Wörter. `--compare` ergänzt den Vergleichsarbiter. `--faults` testet einen falschen Vergleichswert und eine fest auf 0 liegende Bankleitung. `--jobs 1` ist die Voreinstellung. Für geringe CPU-Last unter Linux kann man `chrt -i 0 taskset -c 0` voranstellen.
- [load11.py](sim/load11.py) simuliert das [synthetische Interlace-Profil](measurement.md#interlace-als-zusatzlast) bei 32 und 48 MB/s CPU-Anforderung mit drei [Varianten der VRAM-Adressierung](measurement.md#vergleich-der-vram-adressierung). Das Skript benötigt G++ und Verilator und verändert nur temporäre Kopien. Die Zähler dieser Simulation sind mit `load11.py --collect` und dem zugehörigen `--layout` in einer Kopie des Ergebnisordners zu lesen. Für die Modi M und S der unveränderten Board-Fassung gelten andere Raten.
- [quotas.py](sim/quotas.py) vergleicht alle 16 Einstellungen der CPU-Priorität im [direkten Zeitmodell](measurement.md#isolierter-vergleich-der-cpu-priorität). Es benötigt für die Neuberechnung G++. Die mitgelieferten RTL-Zähler für die Standardlasten dienen als Gegenprüfung für die Werte 0 und 5.
- [stride.py](sim/stride.py) vergleicht sechs Zeilenfolgen mit drei Verfahren zur Auswahl der VRAM-Bank. Der Lauf prüft die Kontrollfälle gegen die mitgelieferten Zeitmodelle. Die Rechenzeit hängt von der verfügbaren Leistung eines einzelnen CPU-Kerns ab.
- [packets.py](sim/packets.py) vergleicht gleichmäßige und [gebündelte Leseaufträge](measurement.md#gebündelte-leseaufträge). [packet_rtl.py](sim/packet_rtl.py) kontrolliert alle acht Varianten mit Verilator und dem SDRAM-Modell. [cadence.py](sim/cadence.py) verwendet für zwei weitere Simulationen die in der Studie protokollierten Startzeiten der Zeilenabrufe. Die Zuordnung zu den einzelnen VRAM-Adressen bleibt synthetisch. Die Programme erzeugen keine Bitstreams.
- `serial.sh` simuliert die vollständige serielle Schnittstelle mit kurzen Adressdurchläufen. Die vier Pakete prüfen den automatischen Start, die Befehle F, M und S sowie die Prüfsumme bei echter Baudrate. `measure.py --raw` liest direkt abgegriffene Zähler. Rohdaten ohne UART-Prüfsumme gelten ausschließlich als Simulation.
- Die Auswertung der hinterlegten Simulation ist auch ohne HDL-Werkzeuge wiederholbar. Dazu den Ordner `results/phase-a/full` kopieren und `python3 -B phase-a/sim/record.py KOPIE --collect` aufrufen.

## 3 · A2 bis A5 auf dem R6

Zuerst den 100-MHz-Stand prüfen. Für 133 und 162 MHz dieselben Schritte erst nach einer gültigen Grundprüfung wiederholen. `--phase-steps` verschiebt den ausgegebenen Takt gegenüber 180° in Achteln einer VCO-Periode. Die steigende CK-Flanke muss zwischen zwei aufeinanderfolgenden Datenflanken bleiben. Jede Einstellung braucht einen separaten Build mit eigenem Timingbericht.

```bash
python3 -B phase-a/prepare.py probe --mhz 100
python3 -B phase-a/check_project.py build/phase-a/probe-100 --synth build/phase-a/estimate.json
phase-a/sim/board.sh build/phase-a/probe-100
python3 -B phase-a/sim/phase.py --mhz 100 --steps 11 13 15

# Independent pin cross-check with the published PDF and Poppler.
python3 -B phase-a/pinmap.py TE0765-06.PDF build/phase-a/probe-100/manifest.json

# Build 253.125 degrees for the R6. The zero-offset stage above is for simulation.
stage=build/phase-a/probe-100-p+13
python3 -B phase-a/prepare.py probe --mhz 100 --phase-steps 13
python3 -B phase-a/check_project.py "$stage"
phase-a/vivado.sh "$stage"
python3 -B phase-a/io_review.py "$stage"
phase-a/vivado.sh --lanes "$stage"
python3 -B phase-a/lanes.py "$stage"
```

Der Test `board.sh` simuliert den vollständigen automatischen Start des SystemVerilog-Moduls `u44_r6` bei 100 MHz und 180°. Ideale Ersatzmodelle für MMCM, BUFG, ODDR und IOBUF prüfen die Taktpolarität und die Richtung der Datenleitungen. Die unabhängige Speicherreferenz sieht alle U44-Anschlüsse. Das Ergebnis kommt als serielles Paket aus dem TX-Pin. Das Modell bildet weder Verzögerungen im Xilinx-Chip noch die umgebende VHDL-Logik ab.

Die Änderungen im [R6-Top](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/top_mega65-r6.vhd#L557-L583) betreffen U44, UART, beide SD-Steckplätze und den Ton. Der Messaufbau hält die SD-Takte auf 0, Chip-Select und MOSI auf 1. Das Framework sieht beide Karten als abwesend. Die beiden PCM-Eingänge liegen auf null und die [Stummschaltung für DAC und HDMI](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/av_pipeline/av_pipeline.vhd#L345-L359) ist dauerhaft aktiv. Video und HyperRAM laufen weiter. Der Messkern braucht keine Kommunikation mit dem QNICE-Programm. Dessen separate 50-MHz-PLL liefert ein Zeitnormal.

Für den separaten Pinabgleich liegt der [R6-Schaltplan TE0765-06](https://github.com/MEGA65/mega65-user-guide/blob/master/assets/TE0765-06.PDF) als Eingabe zugrunde. Die [bereits extrahierte Zuordnung](../results/phase-a/r6-u44.csv) ist ohne Poppler nutzbar.

Vor dem Laden `reports/timing.rpt`, `check-timing.rpt`, `drc.rpt`, `cdc.rpt`, `clocks.rpt`, `bus-skew.rpt`, `dq-registers.tsv` und die vier Min-/Max-Berichte prüfen. Dabei beide Flankenbeziehungen der DQ-Eingänge sowie alle ausgehenden Signale, Platzierung der I/O-Register, die CK-Impulsbreite und den [Synchronisierer des Zeitnormals](cdc-review.md) beachten. WNS und WHS müssen mindestens 0 ns, TNS und THS jeweils 0 sein. Die geschätzten Leiterplattenzeiten in [u44.xdc](board/u44.xdc) als Annahme dokumentieren und durch eine Phasenmessung absichern.

```bash
# Volatile configuration and short tests. I runs automatically after programming.
python3 -B phase-a/hardware.py "$stage" --program-r6 --commands FIMS
# Only after inspecting A3, M, S and timing. Keep the chosen probe running.
python3 -B phase-a/hardware.py "$stage" --commands D
```

Der Test wiederholt seine letzte vollständige Meldung im Leerlauf. Vor dem ersten Befehl erwartet das Skript einen gültigen Messrahmen mit passendem Takt und Phasenwert. Das Programmieren bleibt ohne `--program-r6` aus. Der 30-Minuten-Lauf gibt sein Ergebnis nach der Abschlussprüfung aus. Bei einem Verbindungsabbruch kann der zuletzt abgeschlossene Lauf ohne neuen Befehl erneut erfasst werden.

Mit `--expect-running PFAD_ZUM_LETZTEN_FRAME` wird die vollständige letzte Meldung einschließlich Laufnummer und CRC vorausgesetzt. Vor einem Variantenwechsel prüft das Skript die Identität vor und nach dem JTAG-Scan. Bei fehlendem oder verändertem Rahmen endet die Folge ohne Programmieren oder neuen UART-Befehl. Die Option schützt vor dem versehentlichen Fortsetzen einer früheren Messreihe nach einem Neustart.

Bei 100 MHz sind +13 Schritte der untersuchte Arbeitspunkt. Für den Vergleich der Phasenlage die Takte mit +11 und +15 in eigenen Verzeichnissen erzeugen. Das entspricht ±312,5 ps gegenüber der Mitte. Die zusätzliche 110-MHz-Variante verwendet +14 Schritte bei einer anderen VCO-Frequenz. Jede Variante separat durch Synthese, Routing, Timingkontrolle, Registerprüfung und Integritätstest führen. Für alle Messungen bleibt die Stärke der Ausgangstreiber auf 16 mA bei `SLEW FAST`.

[margin.py](margin.py) vergleicht bei 100 MHz die Quellen der gerouteten Projekte mit dem mittleren Arbeitspunkt. Der Prüfaufbau bleibt gleich. Nur die beiden Phasenparameter im erzeugten Board-Modul dürfen abweichen. Von den 108 Standard-Zeitpfaden entfallen die 32 zusammengefassten DQ-Ausgänge. An deren Stelle treten 64 getrennte Pfade für die Datenregister und die Treiberfreigabe. Damit liegen je Entwurf 140 unterschiedliche Prüfungen vor. Die Spalten `earlier_ps` und `later_ps` in [margin.csv](../results/phase-a/margin.csv) gelten bei unveränderter Platzierung und Taktunsicherheit. Die Zahl der Vergleiche umfasst nur die vollständige Grundprüfung jeder Messung und lässt den Fehlerlauf F aus.

**Abnahme** · Nach A3 müssen alle Daten stimmen, die Gegenprobe F muss genau einmal an `0x001ffff8` anschlagen. M muss im Dauertest in jeder Klasse mindestens 99 % liefern, verlustfrei arbeiten, ohne anwachsenden Rückstau auskommen und innerhalb einer Millisekunde vollständig abfließen. Die mittlere Lesezeit darf 16 GPU-Takte bei 67,7376 MHz nicht überschreiten. S ist ein Diagnoselauf. Für B bleibt eine dokumentierte gemeinsame Bewertung der Hardwarewerte, I/O-Zeiten und Taktübergänge erforderlich. Das Feld `long_run_candidate` markiert nur auswertbare Langzeitdaten.

Die Hardwaredateien liegen unter `runs/<bitstream-hash>/<UTC-zeit>/`. Die Referenzdateien im Ordner [results/phase-a](../results/phase-a/) trennen die Herkunft der Messungen. Programmierbefehle nur ausführen, wenn die laufende Sitzung ersetzt werden darf.

## 4 · Messblatt aktualisieren

`status.py` schreibt eine neue Kopie der [Planung](../work-plan.xlsx). Ohne weitere Argumente bleiben alle Messfelder leer. Die Vorlage und vorhandene Ergebnisse werden nicht überschrieben.

```bash
python3 -B phase-a/status.py build/phase-a/initial.xlsx
# Use the archive paths printed by hardware.py.
python3 -B phase-a/status.py build/phase-a/measurements.xlsx \
    --demo "$demo_run" --frame "$probe_run/00-initial.frame" \
    --frame "$probe_run/01-F.frame" --frame "$probe_run/02-I.frame" \
    --frame "$probe_run/03-M.frame" --frame "$probe_run/04-S.frame"
```

Jeder Import prüft die archivierten UART-Daten, Zähler, den Takt und die Timingwerte erneut. Eine gleichnamige Datei mit der Endung `.runs.json` ordnet Lauf-IDs den Rohdateien zu. Bei sichtbarem Startbild kann man `--screen-confirmed` ergänzen. `--reviewed SHA256` bestätigt nach fachlicher Kontrolle die I/O- und CDC-Berichte des betreffenden Bitstreams. Dazu muss ein gültiger I-Lauf desselben Bitstreams vorliegen. Für den Rückstau ergibt sich ein automatisches „Ja“ nur, wenn alle Warteschlangen an jeder Millisekundengrenze leer waren. Andernfalls bleibt die Beurteilung im Messblatt offen.

Mit `--qualified SHA256` lässt sich A5 nach fachlicher Prüfung als erledigt eintragen. Dazu müssen A1 einschließlich Bild, alle fünf Laufarten auf demselben geprüften Bitstream sowie für M und D die Zielwerte und leeren Warteschlangen an den Millisekundengrenzen vorliegen. Der S-Lauf ist eine Diagnose. Bei mehr als 1 ms Nachlauf wird sein Rückstau in dieser Auswertung als „Nein“ markiert. Der Projektentscheid zum Beginn von B bleibt separat.

Die folgende Anweisung reproduziert die [ausgefüllte Arbeitsmappe](../results/phase-a/status.xlsx) aus den archivierten Messungen des 16. Dezember. Sie übernimmt die damalige VGA-Bestätigung und die beiden bereits geprüften Implementierungen. Die kurzen 110-MHz-Versuche stehen in [windows.csv](../results/phase-a/windows.csv). Bei 133 und 162 MHz übernimmt `--routing-stop` nur WNS und WHS aus der statischen Zeitanalyse. Die Felder für Messungen am Gerät bleiben leer.

```bash
mkdir -p build/phase-a
base=results/phase-a/vivado
primary="$base/100/20261216T042644Z"
sha100=a9e38a75fded977173834f29436449fbfeae41ab457234161d8a1a2a393ad91d
sha110=c1b50af390a2b53531c738bf498c6d9a5a9a06d21160acf75bf071cad9673304
python3 -B phase-a/status.py build/phase-a/replayed.xlsx \
    --demo "$base/demo/20261216T031421Z" --screen-confirmed \
    --reviewed "$sha100" --qualified "$sha100" --reviewed "$sha110" \
    --routing-stop "$base/133-first" --routing-stop "$base/162-first" \
    --frame "$primary/00-initial.frame" --frame "$primary/01-F.frame" \
    --frame "$primary/02-I.frame" --frame "$primary/03-M.frame" \
    --frame "$primary/04-S.frame" --frame "$base/100/20261216T042720Z/01-D.frame" \
    --frame "$base/110/20261216T045943Z/00-initial.frame" \
    --frame "$base/110/20261216T050020Z/01-D.frame"
cmp build/phase-a/replayed.runs.json results/phase-a/status.runs.json
```

## 5 · Prüfdaten weitergeben

`evidence.py` liest den Build-Ordner und kann mehrere Laufarchive desselben Bitstreams aufnehmen. Die Ausgabe enthält die Timingwerte und Quellenprüfsummen, die kritischen Taktübergänge und für U44 die belegten I/O-Register, die einzelnen Zeitpfade und die empfangenen CRC-Rahmen. Für die Demo werden nur die beiden öffentlichen Startmeldungen ausgegeben. Bitstreams und vollständige UART-Mitschnitte verbleiben lokal.

```bash
python3 -B phase-a/evidence.py "$stage" build/phase-a/export-100 \
    --run "$probe_run" --run "$long_run"
```

## 6 · Taktvarianten vorab vergleichen

Der [separate Vergleich](screen.py) verwendet dieselben SDRAM-Pins, Register, Laufzeitvorgaben und denselben Controller. Anstelle der M2M-Logik erzeugt ein [Schieberegister](board/screen.sv.in) unterschiedliche Eingangsdaten. Die Testschaltung eignet sich ausschließlich für Synthese, Platzierung und Routing. Das [Tcl-Skript](board/screen.tcl) erzeugt keinen Bitstream. Es prüft weder Datenintegrität noch den Takt des gesamten Designs.

```bash
# Use the existing 100 MHz stage at +13. All other output directories must be new.
base=build/phase-a
python3 -B phase-a/prepare.py probe --mhz 110 --phase-steps 14
python3 -B phase-a/prepare.py probe --mhz 133
python3 -B phase-a/prepare.py probe --mhz 162
python3 -B phase-a/screen.py prepare "$base/pads" "$stage" "$base/probe-110-p+14" \
    "$base/probe-133" "$base/probe-162"
phase-a/vivado.sh --screen "$base/pads"
python3 -B phase-a/screen.py collect "$base/pads"
```

`standard` hat zwei MMCM-Ausgänge mit getrennten globalen Taktpuffern. Bei 180° kommt `shared` hinzu. In diesem Versuch liefert derselbe BUFG den Takt an Datenregister und ODDR. Durch Vertauschen der ODDR-Datenwerte entsteht die steigende Speicherflanke an der fallenden Logikflanke. Die XDC bildet dies mit `-edges {2 3 4}` ab. So kann Vivado die Unsicherheit im gemeinsamen Taktweg berücksichtigen. Siehe [AMD UG903 zum weitergeleiteten Takt](https://docs.amd.com/r/en-US/ug903-vivado-using-constraints/Example-Six-Forwarded-Clock-Driven-by-ODDR) und [UG906 zum gemeinsamen Taktpfad](https://docs.amd.com/r/en-US/ug906-vivado-design-analysis/Clock-Pessimism-Removal).

`summary.csv` enthält die ungünstigsten Reserven pro Richtung, `paths.csv` alle 108 Pfade je Variante. `sources.json` hält die Zuordnung zu den Quellständen und Berichten fest. Die berechnete Fensterbreite gilt nur für die angenommene lineare Verschiebung am jeweiligen Arbeitspunkt. Bei `shared` ist die 180°-Flanke konstruktiv fest.

Für den **vollständigen** R6-Build öffnet `vivado.sh --lanes` den gesicherten Routingstand in einem eigenen Prozess. [lanes.py](lanes.py) prüft 16 Datenpfade sowie 16 Freigabepfade jeweils für Setup und Hold. Es vergleicht Taktgruppen und Zahl der Endpunkte mit dem ursprünglichen Timingbericht. `evidence.py` übernimmt diese Daten in das Prüfarchiv. Ohne die getrennten Berichte zeigt [Vivados report_timing](https://docs.amd.com/r/en-US/ug835-vivado-tcl-commands/report_timing) im Normalfall nur den ungünstigsten Weg eines Pins.

## 7 · Hardware und Modell vergleichen

[campaign.py](campaign.py) liest die einzelnen `.frame`-Dateien neu ein. Es verknüpft die Rohzähler mit dem jeweiligen Vivado-Projekt über Prüfsummen, prüft alle I/O-Mindestwerte und vergleicht die kritischen CDC-Ziele mit der Demo. Bei einer Fortsetzung muss der erste, vom FPGA wiederholte Rahmen mit dem letzten des vorangegangenen Laufs übereinstimmen. Diese Wiederholung zählt nicht als neue Messung. Die erste fehlgeschlagene Messung der alten CL3-Abtastung bleibt als Fehlerfall in der CSV erhalten.

Die Spalte `after_uart_gap` in [board.csv](../results/phase-a/board.csv) kennzeichnet einen [unterbrochenen Empfang](../results/phase-a/vivado/110/20261216T050020Z/run.json) beim zweiten Dauerlauf. Vor dem Abbruch waren für das D-Ergebnis null Bytes eingegangen. Der PC hat den seriellen Port zum passiven Empfang erneut geöffnet. Der exportierte Mitschnitt dieses Ergebnisses umfasst ausschließlich die 2.568 wieder empfangenen Bytes. Das erste Paket des anschließenden Kurztests bestätigt diesen Rahmen erneut. Die Prüfung kontrolliert die zeitliche Reihenfolge und die vollständige Paketgröße. Der Abstand der Dateizeitstempel enthält zusätzlich die Grundprüfung, Abschlussprüfung und serielle Übertragung.

[recovery.py](recovery.py) deckt diesen Sonderfall für eine bereits gestartete Einzelmessung D ab. Das ursprüngliche Programm muss beendet und die Datei `01-D.uart` leer sein. Bei einem bekannten Neustart die Messung als abgebrochen behandeln. `listen` liest den seriellen Port, sendet keine Zeichen und lässt JTAG unberührt. Es akzeptiert ausschließlich einen vollständigen CRC-Rahmen mit der nächsten Laufnummer, richtigem Takt, richtiger Phase und passendem Langlauf. Andere Daten werden verworfen. Ein erkannter Neustart führt zum Abbruch. Die Messung kann dabei auch eine identische Wiederholung im Leerlauf sein.

```bash
# Only for an interrupted single D with no received bytes. This sends no command.
python3 -B phase-a/recovery.py listen "$session" "$session/reception"

# Offline reconstruction, preserving the original files and timestamps.
python3 -B phase-a/recovery.py merge "$session" "$session/reception" "$fresh_directory" \
    --interrupted "$observed_iso8601_time" --reason "$actual_reason"
```

Zeitpunkt mit Zeitzone und Grund der Unterbrechung müssen aus dem ursprünglichen Protokoll stammen. Der zusammengeführte Ordner dient als Eingabe für `evidence.py --run`. Beim vorhandenen 110-MHz-Archiv ließen sich so alle acht exportierten Dateien bytegenau aus den lokalen Rohdaten rekonstruieren.

[series.py](series.py) führt die Histogramme je Bitstream und Lastprofil zusammen. Die [Ergebnistabelle](../results/phase-a/windows.csv) enthält die Zahl der einzelnen Zugriffe über 16 GPU-Takten sowie die Verteilung und die kleinste Bedienrate aller Klassen. Die Grenze ist ein Mittelwertziel. Auch vollständige Einzelmessungen werden gesondert geführt, etwa 10 ms M und 30 Minuten D mit demselben Lastprofil.

Der Vergleich in [schedule.py](sim/schedule.py) berechnet die [Lastprofile für alle anfänglichen Refresh-Lagen](measurement.md) mit einem separaten C++17-Programm. Nur für die Neuberechnung ist G++ nötig. Die Ausgabe enthält die berechneten Zähler jeder Lage in einem gzip-Archiv pro Frequenz und Profil. Zur Auswertung anhand der mitgelieferten Daten genügt Python. Die folgenden Befehle verwenden ein leeres Zielverzeichnis und lassen die gespeicherten Messergebnisse unverändert.

```bash
verify=$(mktemp -d)
base=results/phase-a
python3 -B phase-a/campaign.py --out "$verify/board.csv"
cmp "$verify/board.csv" "$base/board.csv"
python3 -B phase-a/series.py --out "$verify/windows.csv" --routed "$verify/routed.csv"
cmp "$verify/windows.csv" "$base/windows.csv"
cmp "$verify/routed.csv" "$base/routed.csv"
python3 -B phase-a/margin.py --out "$verify/margin.csv"
cmp "$verify/margin.csv" "$base/margin.csv"
python3 -B phase-a/budget.py --out "$verify/budget.csv"
cmp "$verify/budget.csv" "$base/budget.csv"
cp -r "$base/refresh" "$verify/refresh"
python3 -B phase-a/sim/schedule.py "$verify/refresh" --collect
cmp "$verify/refresh/bounds.csv" "$base/refresh/bounds.csv"
cmp "$verify/refresh/matches.csv" "$base/refresh/matches.csv"
python3 -B phase-a/figures.py alignment --out "$verify/alignment.svg"
python3 -B phase-a/figures.py board --out "$verify/board.svg"
python3 -B phase-a/figures.py service --out "$verify/service.svg"
python3 -B phase-a/figures.py budget --out "$verify/budget.svg"
for plot in margin priority stride banks; do
    python3 -B phase-a/figures.py "$plot" --out "$verify/$plot.svg"
    cmp "$verify/$plot.svg" "assets/phase-a-$plot.svg"
done

# Optional. Generate all schedules from the source and recompute the forecast.
python3 -B phase-a/sim/schedule.py "$verify/new"
python3 -B phase-a/sim/schedule.py "$verify/new" --forecast-for "$base/vivado/100"
```

Die Prognose liest ausschließlich das Simulationsarchiv und die Identität des vorgesehenen Bitstreams. Ein neuer Aufruf gibt den aktuellen UTC-Zeitpunkt aus. In den historischen Prognosen ist der damalige Rechnerzeitpunkt vermerkt. Die lokale Uhr liefert keinen beglaubigten Zeitstempel.

Mit `python3 -B phase-a/sim/export_proofs.py build/phase-a/formal "$verify/formal"` lassen sich die Auszüge und die komprimierten Protokolle der eigenen Beweisläufe erzeugen. Für den zweiten Satz beide Pfade auf `service` umstellen. Die [Induktionsprotokolle](../results/phase-a/formal/) und die [SAT-Läufe zu den Wartezeiten](../results/phase-a/service/) sind bereits im Projekt enthalten. Die Prüfsummen in den Manifesten beziehen sich auf die entpackten Dateien. Die vollständige Konsolenausgabe kann je Rechner und Laufzeit variieren.

## 8 · Build wiederholen

Für den Wiederholungsversuch den Arbeitspunkt mit identischen Quellen in einem frischen Verzeichnis erneut bauen. [reproduce.py](reproduce.py) kontrolliert die Manifeste, Vivado-Version, Timingwerte und Bitstreams. Das Programm vergleicht alle Nutzdaten ab dem Längenfeld des Konfigurationsblocks einschließlich Vorspann und Synchronwort sowie die Angaben zu Design und Baustein. Datum und Uhrzeit der Bitstream-Erzeugung werden separat ausgewiesen. Es findet kein Zugriff auf den R6 statt.

```bash
stage=build/phase-a/probe-100-p+13
repeat=build/phase-a/second-100
python3 -B phase-a/prepare.py probe --mhz 100 --phase-steps 13 --out "$repeat"
phase-a/vivado.sh "$repeat"
phase-a/vivado.sh --lanes "$repeat"
python3 -B phase-a/lanes.py "$repeat"
python3 -B phase-a/reproduce.py "$stage" "$repeat"
```

In den [zwei unabhängigen Builds](../results/phase-a/reproducibility.json) mit Vivado 2026.2 waren alle 4.159.040 Bytes der FPGA-Konfiguration gleich. Die beiden vollständigen Dateien haben wegen unterschiedlicher Uhrzeiten im Kopf getrennte Prüfsummen. Das [zweite Projekt](../results/phase-a/vivado/100-repeat/summary.json) enthält ausschließlich Ergebnisse des Builds. Die Messdaten beziehen sich auf das erste.

## 9 · Zwei VRAM-Aufteilungen bei identischer Last vergleichen

Für den [synthetischen Interlace-Versuch](measurement.md#interlace-als-zusatzlast) gibt es einen getrennten, stummen Prüfaufbau. Er nutzt dieselben R6-Anschlüsse und Taktparameter wie der geprüfte 110-MHz-Stand. Bei identischen Raten legt der Modus S den VRAM in eine Bank, M verteilt aufeinanderfolgende 2-KiB-Zeilen abwechselnd auf zwei Bänke. Beide laufen 100 ms. Bei I, F und dem 30-Minuten-Lauf D ist die Verteilung aktiv. Das Testprogramm überschreibt bei jedem Start den gesamten SDRAM.

Die erste Kennung des Rahmens lautet `R6U44L11`. Die Auswertung trägt `diagnostic=load11` und die jeweilige Adressierung ein. Solche Pakete sind von der Standardmessung `R6U44A_1` und dem Import in die Arbeitsmappe ausgeschlossen. Die Prüfungen für den normalen M- und S-Durchlauf bleiben erhalten.

```bash
# Separate directories. These commands do not access the MEGA65.
pair=build/phase-a/pair-explore
python3 -B phase-a/paired.py stage "$pair" --explore
python3 -B phase-a/check_project.py "$pair"
python3 -B phase-a/paired.py simulate build/phase-a/pair-simulation
python3 -B phase-a/sim/sustain.py build/phase-a/pair-forecast
phase-a/vivado.sh "$pair"
python3 -B phase-a/io_review.py "$pair"
phase-a/vivado.sh --lanes "$pair"
python3 -B phase-a/lanes.py "$pair"
```

Die beiden separaten RTL-Läufe aus Abschnitt 2 verwenden für die CPU-Last von 48 MB/s jeweils die interne Modusnummer 2. Beim umschaltbaren Aufbau wechselt sie für den zweiten Lauf auf 1. Deshalb vergleicht [paired_data.py](sim/paired_data.py) alle 318 Wörter außer der Kennung und der Modusnummer. Die Schaltung legt die Zuordnung vor der Grundprüfung fest und behält sie bis zur letzten Kontrolle der Schreibdaten bei. Beim schnellen Test `smoke` endet die Vorbereitung mit einem Schreibzugriff auf das letzte VRAM-Wort. Der vollständige Lauf endet mit einem Lesezugriff in Bank 3. Nur der volle Lauf wird mit den archivierten Zählern verglichen.

Der [erste Versuch](../results/phase-a/interlace/board-first/summary.json) mit den Standardeinstellungen hat bei 110 MHz elf interne Setup-Verletzungen. Die Option `--explore` wählt [Performance_Explore aus AMD UG904](https://docs.amd.com/r/2026.1-English/ug904-vivado-implementation/Implementation-Strategies-7-Series-UltraScale-and-UltraScale) für die Implementierung. Die übrigen Schritte, einschließlich der Pin- und Registerprüfung, sind identisch. Für ein fehlgeschlagenes Routing die Zeitpfade auswerten und den Boardtest auslassen.

Mit positivem Timing und vollständiger Prüfung lässt sich die Prognose an den neu erzeugten Bitstream binden. Die Verzeichnisse der Einzelmodelle stammen aus Abschnitt 2. Beim erstmaligen Export müssen `$analysis` und das spätere Ziel `$record` neu sein. Die Anweisung für die Prognose legt eine neue Datei an und erhält vorhandene Prognosen.

```bash
analysis=build/phase-a/bank-analysis
mkdir "$analysis"
cp -r build/phase-a/load11 "$analysis/single"
cp -r build/phase-a/load11-stripes "$analysis/stripes"
cp -r build/phase-a/pair-simulation "$analysis/paired"
cp -r build/phase-a/pair-forecast "$analysis/continuous"
python3 -B phase-a/sim/paired_data.py --root "$analysis" --out "$analysis/comparison.csv"
python3 -B phase-a/evidence.py "$pair" "$analysis/board"
python3 -B phase-a/sim/paired_data.py --root "$analysis" --forecast --out "$analysis/prediction.json"
```

Für einen freigegebenen R6 gelten die Kontrollen in Abschnitt 3. Mit der Option `--expect-running` lässt sich ein noch aktiver Standardtest ohne zwischenzeitlichen Reset ablösen. Bei einer Abweichung bricht das Programm vor dem Laden ab. Das Umschalten zwischen den beiden Adressmustern innerhalb der Messreihe braucht keine erneute Konfiguration.

```bash
# This replaces the active configuration in SRAM. Set last_frame to a verified current packet.
python3 -B phase-a/hardware.py "$pair" --program-r6 --expect-running "$last_frame" --commands FISM
```

Nach bestätigtem I/F/I und ausgewerteten S/M-Ergebnissen kann die Zusatzmessung für 30 Minuten beginnen. `short_run` und `long_run` sind die jeweils ausgegebenen Verzeichnisse. Eine Wiederholung der letzten Meldung dient nur der Identitätskontrolle. Diese Befehle setzen voraus, dass der R6 währenddessen für Speichertests frei ist.

```bash
python3 -B phase-a/hardware.py "$pair" --expect-running "$short_run/04-M.frame" --commands D
# After verification of D and while the same test is still running.
python3 -B phase-a/hardware.py "$pair" --expect-running "$long_run/01-D.frame" \
    --commands SMSMSMSMSMSMSMSMSMSMSMSM
# Set repeat_run to the last output directory printed above.
record=build/phase-a/bank-captures
mkdir "$record"
cp -r "$analysis"/{single,stripes,paired,continuous,prediction.json} "$record/"
python3 -B phase-a/evidence.py "$pair" "$record/board" --run "$short_run" --run "$long_run" --run "$repeat_run"
python3 -B phase-a/sim/paired_data.py --root "$record" --board --out "$record/board.csv" \
    --windows "$record/windows.csv"
```

## 10 · Zusatzversuche aus den gespeicherten Rohdaten prüfen

Für diesen Ablauf genügen Python und die mitgelieferten Daten. Die Dateien unter `results/` bleiben unverändert. `interlace.py` kontrolliert alle zwölf RTL-Versuche, die zugehörigen direkten Zeitmodelle und die Varianten der CPU-Priorität. Der [Vergleich der beiden Adressierungen](../results/phase-a/interlace/comparison.csv) und die 30-Minuten-Prognose werden davon getrennt geprüft.

```bash
base=results/phase-a/interlace
check=$(mktemp -d)
python3 -B phase-a/sim/interlace.py --out "$check/summary.csv"
cmp "$base/summary.csv" "$check/summary.csv"
python3 -B phase-a/sim/paired_data.py --out "$check/comparison.csv"
cmp "$base/comparison.csv" "$check/comparison.csv"
cp -r "$base/continuous" "$check/"
python3 -B phase-a/sim/sustain.py "$check/continuous" --collect
cmp "$base/continuous/bounds.csv" "$check/continuous/bounds.csv"
cp -r "$base/stride" "$check/"
python3 -B phase-a/sim/stride.py "$check/stride" --collect
cmp "$base/stride/summary.csv" "$check/stride/summary.csv"
for variant in packets packet-rtl cadence; do
    cp -r "$base/$variant" "$check/"
    python3 -B "phase-a/sim/${variant//-/_}.py" "$check/$variant" --collect
    cmp "$base/$variant/summary.csv" "$check/$variant/summary.csv"
done
cmp "$base/cadence/lines.csv" "$check/cadence/lines.csv"
python3 -B phase-a/sim/paired_data.py --board --out "$check/board.csv" --windows "$check/windows.csv"
cmp "$base/board.csv" "$check/board.csv"
cmp "$base/windows.csv" "$check/windows.csv"
```
