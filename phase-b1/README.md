# B1 · PSX-GPU und reduzierter Kern für den Artix-7

[Ergebnisse und Grenzen](../results/phase-b1/README.md) · [Arbeitsplan](../work-plan.md#stage-b) · [Quellstand des PSX_MiSTer](https://github.com/MiSTer-devel/PSX_MiSTer/tree/94c0dec69e6c062b0790851d1ea0e68974f80726)

B1 baut Teilentwürfe für `xc7a200tfbg484-2` außerhalb eines Boardprojekts. Vivado erzeugt Checkpoints, Netzlisten und Zeitberichte. Der Ablauf benötigt weder MEGA65 noch PS1-BIOS. Er erzeugt keinen Bitstream und hat keinen Zugriff auf JTAG, Flash oder SD-Karte. Es gibt keinen Testton.

## Voraussetzungen

Die Befehle laufen vom Projektverzeichnis aus unter Linux mit Bash, Git und Python ab 3.10. Für Synthese und XSim wird Vivado Design Suite mit Unterstützung für Artix-7 benötigt. Getestet ist Version 2026.2. Für den HDL-Vergleich wurden GHDL mit LLVM, Icarus Verilog und Z3 aus der [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build/releases/tag/2026-12-15) verwendet. Auf dem Fedora-Host meldet Vivado eine nicht unterstützte Distribution. [environment.sh](flow/environment.sh) lädt bei Bedarf die mitgelieferte ncurses-Bibliothek nur für den jeweiligen Werkzeugprozess.

Alle Ausgabeverzeichnisse müssen neu sein, damit ältere Berichte die Messung nicht beeinflussen. Bei einer Wiederholung ein anderes Arbeitsverzeichnis wählen. Die Synthese läuft mit einem Thread, die Implementierung mit höchstens zwei. Die langen GPU-Simulationen können mehrere Stunden dauern. Sie lassen sich unabhängig vom Vivado-Lauf starten.

```bash
set -eo pipefail
bash phase-b1/bootstrap.sh
base=build/phase-b1/reproduction
mkdir -p "$base"
# Set this only if Vivado is outside the detected locations.
# export VIVADO_SETTINGS=/path/to/Vivado/settings64.sh
python3 -B phase-b1/prepare.py --out "$base/gpu" --target gpu
```

[bootstrap.sh](bootstrap.sh) legt eine lokale Arbeitskopie unter `build/phase-b1/psx` an. Für den Upstream gilt die [Lizenz des Projekts](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/LICENSE). Eine vorhandene Kopie wird nur geprüft. [prepare.py](prepare.py) kontrolliert den Commit und die Eingaben, liest die QIP-Dateiliste und erzeugt separate Kopien im jeweiligen `inputs`-Verzeichnis. Das Manifest enthält SHA-256-Prüfsummen für die Quellen und Werkzeuge. Jeder Vivado-Lauf prüft die vorbereiteten Dateien vor und nach dem Lauf. Für eine andere Arbeitskopie `--source /pfad/zur/kopie` bei der Vorbereitung und den GHDL-Vergleichen mit dieser Option ergänzen.

## 1 · Speicher und GPU-Verhalten prüfen

```bash
(
  export PATH="$PWD/build/phase-a/oss-cad-suite/bin:$PATH"
  nice -n 18 python3 -B phase-b1/sim/compare.py "$base/probes"
  nice -n 18 bash phase-b1/sim/guards.sh "$base/guard"
  nice -n 18 python3 -B phase-b1/sim/transactions.py "$base/transactions"
  nice -n 18 python3 -B phase-b1/sim/hazards.py "$base/hazards" "$base/reports/hazards" \
    --stage "$base/gpu" --transactions "$base/transactions"
  nice -n 18 python3 -B phase-b1/sim/polygons.py "$base/polygons"
  nice -n 18 python3 -B phase-b1/sim/settings.py "$base/settings" "$base/reports/settings"
  nice -n 18 python3 -B phase-b1/sim/replay.py "$base/replay" --stage "$base/gpu"
  nice -n 18 python3 -B phase-b1/sim/scanlines.py "$base/lines" "$base/reports/lines" \
    --stage "$base/gpu" --replay "$base/replay"
  nice -n 18 python3 -B phase-b1/sim/readback.py "$base/readback" \
    --reference "$base/transactions/reference" --replay "$base/replay"
  nice -n 19 python3 -B phase-b1/sim/frequencies.py "$base/frequencies" "$base/reports/model" \
    --stage "$base/gpu" --replay "$base/replay"
)
```

- [compare.py](sim/compare.py) ermittelt Breiten, Tiefen und Schwellwerte aus dem Quelltext. Die unveränderte [RAM-Testbench](../experiments/ram_probe.vhd) vergleicht die beiden Bibliotheken. [port_probe.vhd](sim/port_probe.vhd) ergänzt symmetrischen Speicher, Portfreigaben und asynchrones Lesen. [fifo_probe.vhd](sim/fifo_probe.vhd) vergleicht das Original, die Ersatzschaltungen und eine Warteschlange.
- [guards.sh](sim/guards.sh) prüft das Verhalten bei ausbleibender oder verlorener Taktsynchronisation. [invariants.smt2](sim/invariants.smt2) prüft Rechenregeln für Zeiger, Kollisionen und Polygonbreite mit Gegenbeispielsuchen und erreichbaren Kontrollfällen. Das ist ein Beweis für diese Regeln unter ihren Voraussetzungen. Die vollständige GPU ist nicht formal verifiziert.
- [transactions.py](sim/transactions.py) vergleicht angenommene VRAM-Transaktionen bei zwei Bedienabständen. Es wertet Zeit, Richtung, Adresse, Burstlänge, Bytefreigaben und aktive Schreibdaten aus. Ein dritter Lauf setzt bei exakt gleichzeitigen, kollidierenden RAM-Flanken den gelesenen Wert auf `X`. Das deckt weder die analoge Kollisionszeit noch alle Spielzugriffe ab.
- [hazards.py](sim/hazards.py) wiederholt die Störung mit den Dateien des GPU-Entwurfs. Die Kontrollvariante `--legacy-reads` verwendet die ursprünglichen [Freigaben](port_guard.py) für Zeilenspeicher, Texturcache und den in B1 ungenutzten 24-Bit-Ausgabedither. Das Skript vergleicht zusätzlich die 64 GPUREAD-Fälle beider Varianten mit dem Original.
- [polygons.py](sim/polygons.py) prüft alle sechs Eckpunktreihenfolgen, ein Viereck, Gouraud-Schattierung und Grenzfälle jeweils mit und ohne emulierte Zeichenzeit. Bei den ersten zwölf Kommandos bleibt der Polygonpfad der Referenz unverändert. Für das zusätzliche Dreieck links vom Bildrand erhält auch die Referenz die einzelne Typkorrektur aus [signed_clip](specialize.py).
- [settings.py](sim/settings.py) entnimmt dem ursprünglichen Modul und der [Anpassung](settings_bridge.py) die Übernahme der GP1-Einstellungen. Die [Testbench](sim/settings_tb.vhd) wechselt die Registerwerte bei jedem 1×-Takt und prüft sechs Phasenlagen pro Fernsehnorm. Die verzögerte Datenleitung erhält wahlweise 2,3 ns oder 8 ns. Im letzten Versuch kommt das Steuersignal um 4 ns später an. [Die Z3-Prüfung](sim/crossing_windows.smt2) bestimmt die Abstände zwischen Datenwechsel und Abtastung für die angenommenen Takt- und Laufzeitbereiche.
- [replay.py](sim/replay.py) verwendet die GPU-VHDL-Dateien aus der Vivado-Vorbereitung einschließlich der Speicher. Die vorhandene [Testumgebung](../experiments/build_gpu.sh) liefert Takte und Befehle. Beobachter, deaktivierte Dateiausgaben, expliziter Neun-Bit-Überlauf während der Austastung und typisierte Y-Koordinaten bleiben auf die Simulation beschränkt. Der Vergleich mit den [Studienprotokollen](../results/gpu-traces/) ignoriert allein die Dateipositionen der VHDL-Meldungen. Ohne `--stage` wird der Effekt des reinen Speicheraustauschs isoliert. `--collect` prüft bestehende Protokolle erneut.
- [scanlines.py](sim/scanlines.py) protokolliert Quellwert, empfangene Zeilennummer und die ersten 24 angenommenen VRAM-Leseaufträge pro Lauf. Im Vergleich zum [neuen Übergang](line_bridge.py) behält eine Kontrollversion mit `--legacy-lines` den ursprünglichen Empfänger. Für 320 Pixel wird Bit 0, für die beiden Interlace-Fälle mit 640 Pixeln Bit 1 der Zeilennummer um 2,3 ns verzögert. Die Verzögerung ist eine gezielte Störung im digitalen Modell. Sie bildet keine statistische Metastabilität nach.
- [readback.py](sim/readback.py) verwendet die bereits kompilierten Bibliotheken aus dem Transaktionsvergleich und dem abschließenden GPU-Lauf. [Der Test](sim/readback.vhd) vergleicht GP0-Kommando C0h und GPUREAD für vier Startpositionen und 16 Breiten. Die Daten entstehen aus dem Index des jeweiligen Pixels. Die Testbench enthält keinen VRAM-Speicher.
- [frequencies.py](sim/frequencies.py) verwendet dieselbe ausführbare GPU-Simulation für sechs zusätzliche Fälle. Zusammen mit den sechs Referenzläufen ergeben sich je vier GPU-Aufgaben bei 100, 110 und 162 MHz im [Dienstmodell](../experiments/sdr_service.vhd). Die Takte bezeichnen die simulierte Speicherbedienung. Der Controller aus Phase A ist dabei nicht eingebunden.

## 2 · Synthese und Timing

```bash
python3 -B phase-b1/prepare.py --out "$base/baseline" --target gpu --baseline
python3 -B phase-b1/prepare.py --out "$base/fixture"  --target fixture
python3 -B phase-b1/prepare.py --out "$base/pal"      --target fixture --standard pal
python3 -B phase-b1/prepare.py --out "$base/profile"  --target profile
python3 -B phase-b1/prepare.py --out "$base/buffers"  --target buffers
python3 -B phase-b1/prepare.py --out "$base/memory"   --target memory
for design in memory gpu fixture pal baseline profile buffers; do
  bash phase-b1/vivado.sh "$base/$design"
  python3 -B phase-b1/collect.py "$base/$design" "$base/reports/$design"
done
for design in baseline gpu fixture pal; do
  bash phase-b1/review.sh "$base/$design" "$base/check-$design"
  python3 -B phase-b1/review.py "$base/check-$design" "$base/reports/$design" \
    "$base/reports/checks/$design"
done
```

| Ziel | Zweck |
|---|---|
| `gpu` | [b1_gpu](rtl/graphics.vhd) mit externen GP0/GP1-, VRAM- und Videosignalen, [Taktbaum und Reset](rtl/clocks.sv), Platzierung und Routing |
| `gpu --baseline` | Negative Kontrolle mit [erster Reset-Schaltung](sim/baseline_clocks.sv), ursprünglicher Polygonberechnung und der optionalen Logik für einen zweiten Framebuffer. Nur zur Reproduktion der Fehler verwenden. |
| `fixture` | [Registrierte Messumgebung](rtl/timing_fixture.sv) mit echten Sende- und Empfangsregistern. Die Schieberegister erzeugen beliebige Bitmuster. Sie dienen nur der statischen Laufzeitprüfung. |
| `profile` | Erste Synthese von `psx_mister` mit [denselben 259 Portentscheidungen](profile.py) wie in der Studie, ohne Boardlogik und ohne die lokalen GPU-Optimierungen |
| `buffers` | Profil mit [SPU-Zusatzspeicher und CD-Puffer](../experiments/local_buffers.v). Die Zuordnung von Sektoren zu Plätzen und deren Freigabe bleiben externe Aufgaben. |
| `memory` | [Isolierte Speicher](sim/storage.sv) für die Simulation der synthetisierten RAMs und FIFOs |

Der [Tcl-Ablauf](flow/build.tcl) beendet die Synthese bei ungebundenen Instanzen. Ein erfolgreicher Programmlauf kann negative Zeitreserven enthalten. Zur Beurteilung die Zeitberichte, die Zahl fehlerhafter Endpunkte und die einzelnen Taktdomänen prüfen. Der [Export](collect.py) bewahrt negative Werte, die Anzahl der protokollierten Warnungen und die Herkunft der Messdaten. Ein Teil der Vivado-Meldungen wird vom Werkzeug nach 100 Wiederholungen unterdrückt.

[review.sh](review.sh) öffnet den gerouteten Checkpoint erneut. Der [Tcl-Ablauf](flow/review.tcl) erfasst pro fehlerhaftem Endpunkt den ungünstigsten Pfad sowie die Grenzfälle der Bus-, VRAM- und Videosignale. Die Abfragen verwenden [get_timing_paths](https://docs.amd.com/r/en-US/ug835-vivado-tcl-commands/get_timing_paths). [review.py](review.py) vergleicht Anzahl und schlechteste Reserve gegen den ursprünglichen Zeitbericht. Alle Laufzeitvorgaben bleiben unverändert.

## 3 · XSim und Nachweise

```bash
nice -n 15 bash phase-b1/sim/clocks.sh "$base/clocks"
nice -n 15 bash phase-b1/sim/clipping.sh "$base/clipping"
nice -n 15 bash phase-b1/sim/netlist.sh "$base/memory" "$base/storage"
nice -n 15 bash phase-b1/sim/netlist.sh "$base/gpu" "$base/graphics"
python3 -B phase-b1/sim/evidence.py "$base/reports/sim" \
  --probes "$base/probes" --guard "$base/guard" --clocks "$base/clocks" \
  --transactions "$base/transactions" --polygons "$base/polygons" \
  --storage "$base/storage" --memory-stage "$base/memory" --graphics "$base/graphics" \
  --stage "$base/gpu" --replay "$base/replay" --readback "$base/readback" \
  --clipping "$base/clipping"
```

Die [Taktprüfung](sim/clocks_tb.sv) läuft mit den AMD-Modellen für beide Fernsehnormen. [storage_tb.sv](sim/storage_tb.sv) und [graphics_tb.sv](sim/graphics_tb.sv) verwenden funktionale Netzlisten nach Synthese. In der GPU prüft XSim die GP1-Statuswechsel, zwei Füllungen mit Warmstart, die sichtbaren Pixel eines beschnittenen Dreiecks, einen GPUREAD mit Rückstau und die ersten beiden Zeilenanforderungen im 320-Pixel-Modus. Die Testbench beantwortet sie mit konstanten Daten. Dieses Verfahren ergänzt die statische Laufzeitprüfung. Es enthält keine rückannotierten Routing-Verzögerungen.

[clipping.py](sim/clipping.py) extrahiert die ursprüngliche und die korrigierte Grenzprüfung für die Synthese. [clipping_tb.sv](sim/clipping_tb.sv) vergleicht beide Netzlistenausgänge für alle 4.194.304 Wertepaare mit einer Ganzzahlrechnung.

Zur optionalen Gegenprobe lässt sich der ursprüngliche Fehler mit demselben Dreieck erneut auslösen. Der erste Befehl muss im dokumentierten Werkzeugstand am Pixelzähler scheitern. Das zweite Skript prüft gezielt auf diesen Fehler und den GHDL-Bereichsfehler. Ein beliebiger Programmabbruch reicht dafür nicht.

```bash
if nice -n 15 bash phase-b1/sim/netlist.sh "$base/baseline" "$base/negative-gpu"; then
  echo "Baseline clipping result has changed" >&2
  exit 1
fi
(
  export PATH="$PWD/build/phase-a/oss-cad-suite/bin:$PATH"
  nice -n 18 python3 -B phase-b1/sim/negative.py "$base/negative-rtl" "$base/reports/controls" \
    --reference "$base/transactions/reference" --polygons "$base/polygons" \
    --baseline-graphics "$base/negative-gpu"
)
```

Für den ursprünglichen RAM-Konflikt ist eine zweite Kontrolle möglich. Dieser Zwischenstand enthält bereits die korrigierte Polygonberechnung. XSim liefert die erwarteten GPUREAD-Daten und protokolliert zugleich die beiden kollidierenden Block-RAMs. Das Simulationsskript wertet auch solche Kollisionen als Fehler. [hazard_log.py](sim/hazard_log.py) verifiziert die konkrete Signatur.

```bash
python3 -B phase-b1/prepare.py --out "$base/old-reads" --target gpu \
  --legacy-lines --legacy-settings --legacy-reads
bash phase-b1/vivado.sh "$base/old-reads"
if nice -n 15 bash phase-b1/sim/netlist.sh "$base/old-reads" "$base/collision"; then
  echo "Expected collision was absent" >&2
  exit 1
fi
python3 -B phase-b1/sim/hazard_log.py "$base/old-reads" "$base/collision" \
  "$base/reports/hazards/control"
```

## Schnittstelle für den Folgeschritt

| Domäne | Festlegung der B1-Grenze |
|---|---|
| `clk100` | Durchgehende 100 MHz. `reset_request` ist ein asynchroner Neustartwunsch. Seine Freigabe wird lokal synchronisiert. Die Taktüberwachung benötigt einen laufenden Referenztakt. |
| `clk1x` | CPU-Anschluss mit 32 Datenbits. GP0 liegt bei Offset 0 und GP1 bei 4. `bus_stall` und die Bereitschaftsbits von GPUSTAT beachten. `reset_out` gilt in dieser Domäne. |
| `clk2x` | VRAM-Anfragen mit Byteadresse, 64 Datenbits, acht Bytefreigaben und acht Bit Burstlänge. Eine aktive Anforderung kann über mehrere Takte mit `vram_busy=1` stehen bleiben. Bei `vram_busy=0` genau einmal je aktivem Takt übernehmen. Für jedes angeforderte Lesewort eine Antwort mit `vram_dout_ready` liefern. Die Burstlänge kann über den Nutzdatenbedarf hinausgehen. |
| `clk3x` | Schneller Takt für den späteren PSX-Kern. In der isolierten GPU nur herausgeführt. |
| `clkvid` | RGB888, Pixel-Freigabe, HSync, VSync, Austastung, Interlace und PAL-Status. Pro Build gilt eine feste Taktvariante. Die Integration in den M2M-Scaler folgt in B3. |

Die äußeren Zeitannahmen und die gezielten Ausnahmen für Synchronisierer stehen in [crossings.tcl](flow/crossings.tcl). Es gibt keine pauschale Trennung der 1×-, 2×- und 3×-Domänen. Bei der Integration müssen die realen Register, die Taktquelle und der SDRAM-Übergang die isolierten Annahmen ersetzen. Die OOC-Zeitvorgaben sind keine XDC-Datei für Boardpins.

Der Transfer der GP1-Register setzt kontinuierliche Takte mit den geprüften Verhältnissen voraus. Eine der beiden Quellbänke übernimmt die Einstellungen an der fallenden 1×-Flanke. Frühestens zwei Videoperioden nach der markierenden steigenden Flanke wird die entsprechende Zielbank freigegeben. Der Quelltakt darf beim Anhalten der Emulation weiterlaufen. Die Freigabe über `ce` ist dafür vorgesehen. Ein angehaltener Videotakt oder eine Änderung des Frequenzverhältnisses erfordern eine neue Prüfung. `--legacy-settings` schaltet für Vergleichsläufe auf die ursprüngliche Abtastung zurück.

## 4 · Befunde und Bericht nachvollziehen

Die unabhängige Portprüfung nutzt den GHDL-Import des reduzierten Profils. Der zusätzliche Yosys-Lauf gibt die tatsächlich erzeugten RAM-Instanzen je Modul aus und kontrolliert die Zellzahlen gegen die Studie. Die Verteilung hängt auch von den RAM-Vorlagen und der HDL-Aufbereitung ab.

```bash
(
  export PATH="$PWD/build/phase-a/oss-cad-suite/bin:$PATH"
  nice -n 18 bash experiments/build_xc7.sh build/phase-b1/psx "$base/import" import
  python3 -B phase-b1/profile_audit.py "$base/profile" "$base/import/work" "$base/reports/profile-audit.json"
  nice -n 18 python3 -B phase-b1/bram_compare.py "$base/import/work" \
    "$base/reports/profile/synth/memory.tsv" "$base/reports/bram"
)
python3 -B phase-b1/budget.py "$base/reports"
python3 -B phase-b1/diagrams.py --out "$base/reports" --budget "$base/reports/budget.json"
python3 -B -m unittest discover -s tests -q
```

[budget.py](budget.py) setzt die Teilergebnisse mit den früheren [Phase-A-Zahlen](../results/phase-a/vivado/100/summary.json) zusammen. [status.py](status.py) übernimmt den geprüften Stand der Arbeitsmappe aus Phase A. Der Testlauf prüft die archivierten Daten im Projektverzeichnis. Eine eigene Messreihe unter `$base` bleibt dabei unverändert.

Für eine neue Druckfassung der archivierten [Ergebnisse](../results/phase-b1/README.md) werden zusätzlich Python-Markdown 3.11.4, WeasyPrint 70.0 und die Schriften Inter und Fira Code verwendet.

```bash
python3 -B phase-b1/diagrams.py
python3 -B phase-b1/status.py "$base/status.xlsx"
python3 -B phase-b1/report.py --out "$base/phase-b1.pdf"
```

Die ersten Läufe von `profile` und `gpu --baseline` entstanden vor der Ergänzung des separaten Ziels `fixture`. Ihre Manifeste dokumentieren die ursprünglichen Tcl- und Werkzeugstände. Die neu vorbereiteten HDL-Dateien beider Varianten wurden byteweise mit den damals verwendeten Dateien verglichen. Zeitpunkt, Rechnerangaben, Werkzeugspeicher und absolute Buildpfade können Rohdateien und ihre Prüfsummen beeinflussen. Die exportierten Berichte enthalten getrennte Prüfsummen für Rohdaten und bereinigte Dateien.
