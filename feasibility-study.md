<!-- page 01 -->

# PSX_MiSTer auf dem MEGA65

**Technische Machbarkeitsstudie · Artix-7 XC7A200T · Stand 16. Dezember 2026**

## Empfehlung für die Entwicklung

> **Prototyp für R6 entwickeln.** Die untersuchte PSX-Logik lässt auf dem Artix-7 genügend Spielraum für die nächste Entwicklungsphase erwarten. Entscheidend ist, wie schnell der neue Speichercontroller kurze GPU- und CPU-Zugriffe neben längeren Transfers erledigt. Eine Freigabe für allgemeine Spielkompatibilität wäre verfrüht.

| Ziel | Urteil | Voraussetzung |
|---|---|---|
| R6 | **Bedingt machbar** | SDRAM für CPU und VRAM, HyperRAM für HDMI, Block-RAM für SPU und CD-Ring |
| R4 und R5 | **Übertragbar mit Boardtests** | Gleiche Speicheraufteilung, eigene Pin-, Timing- und Funktionstests |
| R3 und R3A | **Kein Erstziel** | Für einen eingeschränkten Versuch Cache und VGA priorisieren. Im untersuchten Mischfall reicht der gemeinsame HyperRAM-Bus nicht aus. |

### Drei Befunde tragen die Entscheidung

**Der Kern passt voraussichtlich.** Auf dem Cyclone V belegt das komplette Projekt 98 % der ALMs und alle 112 DSP-Blöcke. Der Referenzlauf verfehlt zwei Zeitvorgaben. Auf dem Artix-7 ergibt das reduzierte Profil mit SPU- und CD-Speicher in der Logiksynthese **44.656 LUTs**. Mit Audiofilter und geschätztem Framework-Bedarf sind rund **258 von 365 BRAM-Kacheln** verplant.

**Die Aufteilung entlastet den Bus.** Im synthetischen Stressfall sinkt der Bedarf von 231,4 auf 170,1 MB/s. Bei 162 MHz dauert das Zeichnen im Modell mit getrennten Speichern im gemischten Fall **9,90 ms** und bei voller Stresslast **19,79 ms**. Bei gemeinsamem SDRAM steigen die Zeiten auf 11,08 und 29,81 ms. Das Feldbudget liegt bei rund 16,7 ms.

**Das CD-Protokoll funktioniert im Einzeltest.** QNICE soll die Dateien verwalten, ein Hardwarepfad die Sektoren liefern. Mit dem vorgeschlagenen PC-Format verarbeitete der originale CD-Baustein Daten und Stereo-Audio korrekt. Die Anbindung an die reale SD-Karte steht aus.

### Entscheidungsrahmen

Für den ersten BIOS-Boot sind **11–19 Personenwochen**, für das erste über SD spielbare Programm insgesamt **20–34 Personenwochen** angesetzt. Vor dem Ausbau auf weitere Boards und Zusatzfunktionen müssen Speicherstress, Taktabschluss und CD-Latenz auf einem realen R6 nachgewiesen sein.

Der vollständige Vivado-Build und ein Test auf dem MEGA65 stehen aus. Die Lasten kombinieren RTL-Simulation und Modellannahmen. Es wurden keine Spieletraces ausgewertet.

<!-- page 02 -->

## 0.1  Zielplattform und Prüfumfang

Untersucht wird ein eigenständiger FPGA-Core für den MEGA65. Die erste Zielkonfiguration umfasst eine PS1 mit 2 MiB RAM, ein regional passendes 512-KiB-BIOS, 1 MiB VRAM, 512 KiB SPU-Speicher, zwei digitale Pads, eine Memory Card und CD-Betrieb bis 2×. BIOS und Datenträger müssen separat bereitgestellt werden. Als Integrationsbasis dient **MiSTer2MEGA65 (M2M)** mit QNICE und der AV-Pipeline. Die Board-Anbindung wird zusätzlich mit dem offiziellen MEGA65-Core und dem Amiga-Port AExp abgeglichen.

### Welche Hardware steht zur Verfügung?

| Board | Bestückung und Nachweis | Konsequenz für die Portierung |
|---|---|---|
| R3 / R3A | [R3-Top, U29](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/top_mega65-r3.vhd#L111-L122) mit 8 MiB HyperRAM, kein U44-SDRAM im Top | Ein gemeinsamer Bus für Core und HDMI. Nur separates Experiment. |
| R4 | [U44 im R4-Top](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/top_mega65-r4.vhd#L239-L250), 32 M × 16 plus HyperRAM | Eigene Pins und Laufzeiten prüfen. Prototyp. |
| R5 | [U29](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/top_mega65-r5.vhd#L123-L134) und [U44](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/top_mega65-r5.vhd#L248-L259) | Eigener Build und Hardwaretest. Prototyp. |
| R6 | [U29](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/top_mega65-r6.vhd#L123-L134) und [IS42S16320F-6BL, U44](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/top_mega65-r6.vhd#L248-L259) | **Erstziel** mit 64 MiB SDRAM und unabhängigem 8-MiB-HyperRAM. |

Die [MEGA65-Benutzerdokumentation](https://files.mega65.org/files/m/mega65-userguide_IiMViY.pdf#page=65), die [Revisionsübersicht des C64-Ports](https://kugelblitz360.github.io/C64MEGA65DOCS/installation.html) und der [M2M-Portierungsleitfaden](https://github.com/sy2002/MiSTer2MEGA65/wiki/The-Ultimate-MiSTer2MEGA65-Porting-Guide) ordnen die Revisionen ein. Das [R6-Vivado-Projekt](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/CORE/CORE-R6.xpr#L7-L14) nennt `xc7a200tfbg484-2`. R3A nutzt die R3-Projektfamilie. Die jeweilige Bestückung ist vor Freigabe am Testgerät zu bestätigen.

### Wo der Port ansetzt

Die M2M-Top-Levels enthalten SDRAM-Pins. Die Vorlage legt sie auf Ruhepegel oder hochohmig, wie [R4](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/top_mega65-r4.vhd#L518-L528), [R5](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/top_mega65-r5.vhd#L557-L567) und [R6](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/top_mega65-r6.vhd#L557-L567) zeigen. Ein neuer Controller muss diese Zuweisungen ersetzen. [R6-XDC](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/MEGA65-R6.xdc#L321-L364) liefert die Pinbelegung. Der [MEGA65-Core](https://github.com/MEGA65/mega65-core/blob/6c7cae53a41e229df7ab3e75b0313debf3ebc6ee/src/vhdl/mega65r6.vhdl#L890-L952) liefert einen erprobbaren Ausgangspunkt für die elektrische Anbindung. Seine [Byte- und Cache-Schnittstelle](https://github.com/MEGA65/mega65-core/blob/6c7cae53a41e229df7ab3e75b0313debf3ebc6ee/src/vhdl/sdram_controller.vhdl#L10-L73) erfordert eine neue Frontend-Logik für PSX-Transfers.

[AExp](https://github.com/sy2002/AExp/blob/1bd608c3cc0d80d8f215b7948b7fdb05f7e4f71f/CORE/vhdl/globals.vhd#L96-L136) zeigt, wie ein realer Port Scaler- und Laufwerksspeicher trennt und mit [Assertions](https://github.com/sy2002/AExp/blob/1bd608c3cc0d80d8f215b7948b7fdb05f7e4f71f/CORE/vhdl/mega65.vhd#L1969-L1989) absichert. Dieses Vorgehen lässt sich übernehmen. Ein PSX-CD-Image wird gestreamt, da es die Größe des gesamten Arbeitsspeichers übersteigen kann.

> **Leseschlüssel** · MiB und KiB bezeichnen Zweierpotenzen. MB/s sind 10⁶ Byte/s. Messwerte sind im Text als Synthese oder RTL-Simulation gekennzeichnet. Lastszenarien, Reserven und Meilensteine sind Entwurfsannahmen.

<!-- page 02a -->

## 0.2  Zielarchitektur und Lesepfad

Die Datenpfade für R6 lassen sich getrennt entwickeln und vermessen. Die blauen Blöcke stammen aus der PSX-Logik. Die mittlere Spalte verbindet sie mit den Ressourcen des MEGA65. QNICE steuert Menüs, BIOS-Laden, Disc-Wechsel und das Schreiben der Karten. Zeitkritische Übertragungen verbleiben im RTL.

![Blockdiagramm des vorgeschlagenen R6-Ports](assets/target-architecture.svg)

**Wichtige Trennung** · Der PSX-Scanout liest das gerenderte Bild aus dem VRAM im SDRAM. Erst das daraus erzeugte RGB-Signal geht an ASCal. Der Scaler schreibt seinen eigenen Bildspeicher ins HyperRAM und erzeugt daraus HDMI. Die analoge Ausgabe kann direkt vom RGB-Pfad abzweigen. Die Slot-Verwaltung und der SD-DMA-Pfad in der Grafik sind Entwurfsteile.

### Orientierung im Report

| Abschnitt | Kernfrage |
|---|---|
| [1 · Ressourcen](#s03) | Welche Teile passen auf den Artix-7 und welche IP muss ersetzt werden? |
| [2 · Speicher](#s06) | Welcher Datenverkehr entsteht und wo liegen die Grenzen der Revisionen? |
| [3 · HPS-Ersatz](#s12) | Wie werden Disc, Karten und Zustände ohne ARM-Linux verwaltet? |
| [4 · Bild und Ton](#s17) | Wie gelangen Halbbilder und SPU-Samples in die M2M-Pipeline? |
| [5 · Eingabe](#s19) | Wie werden Tastatur, Joysticks und echte Pads angebunden? |
| [6 · Risiken und Plan](#s20) | Welche Nachweise sind vor BIOS-Boot und erstem Spiel nötig? |
| [Anhang](#s22) | Welche Quellen, Tools und Versuche tragen die Einschätzung? |

<!-- page 03 -->

<a id="s03"></a>

## 1.1  FPGA-Ressourcen im Vergleich

Der [Quartus-Fitter](results/quartus-fit.txt) platziert das [MiSTer-Projekt](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/sys/sys.tcl#L1-L5) auf dem 5CSEBA6U23I7. Die [Aufteilung nach Instanz](results/quartus-entities.csv) zählt jeweils alle Untereinheiten mit. `psx_mister` ist also in `sys_top` enthalten.

| Ressource | Cyclone V SE A6 | `sys_top` | `psx_mister` | Artix-7 XC7A200T |
|---|---:|---:|---:|---:|
| Logik | 41.910 ALMs | 40.994 (98 %) | ca. 30.901 | 134.600 LUT6 |
| Register | 166.036 | 43.833 | 30.035 | 269.200 |
| DSP | 112 variabel | 112 (100 %) | 83 | 740 DSP48E1 |
| Block-RAM | 553 M10K verfügbar | 406 (73 %) | 343 | 365 RAMB36 |
| Block-RAM-Bits | 5.662.720 | 2.535.807 | 2.144.844 | 13.455.360 |

Die [Altera-Familie](https://docs.altera.com/api/khub/documents/s60vJiu_kjIh2yag_Ea_yg/content#page=2) nennt 557 M10K und bis zu 224 Multiplikatoren mit 18 × 18 Bit. Hier zählt das Fitter-Limit. Die 43.833 Register enthalten 102 I/O-Register. Auf die GPU entfallen rund 7.788 ALMs und 34 DSPs. Von 59.095 kombinatorischen ALUTs nutzt `psx_mister` 44.348. **ALMs, ALUTs und LUT6 sind nicht direkt umrechenbar.** [AMD UG474](https://docs.amd.com/r/en-US/ug474_7Series_CLB/7-Series-FPGA-CLB-Resources) und [DS180](https://docs.amd.com/api/khub/documents/2LByHkO~nSZXcei2D55fTg/content#page=3) nennen 33.650 Slices und 13.140 Kibit Block-RAM einschließlich Parität.

**Timing des Referenzlaufs** · [TimeQuest](results/quartus-timing.txt) meldet −0,077 ns Setup-Slack für die HDMI-PLL und −0,300 ns Hold-Slack für die 67,74-MHz-Domäne. [23 Eingänge und 91 Ausgänge](results/quartus-constraints.csv) sind ohne vollständige Zeitvorgaben. Der Lauf belegt die Platzierbarkeit. Eine Timing-Freigabe lässt sich daraus nicht ableiten.

### Eigene XC7-Synthesen

| Messung | LUT1…6 | Flip-Flops | DSP48E1 | RAMB36 + RAMB18 | Kacheln |
|---|---:|---:|---:|---:|---:|
| [`psx_mister`, offen](results/xc7-full.json) | 52.146 | 31.734 | 124 | 71 + 93 | 117,5 |
| [Reduziertes Profil](results/xc7-profile.json) | 44.559 | 26.789 | 110 | 50 + 47 | 73,5 |
| [SPU-Zusatzspeicher](results/spu_local.json) | 70 | 4 | 0 | 112 + 0 | 112 |
| [32 CD-Sektoren](results/cd_local.json) | 278 | 54 | 1 | 19 + 0 | 19 |
| [Profil mit beiden Speichern](results/xc7-buffers.json) | **44.656** | **26.803** | **110** | **181 + 47** | **204,5** |

Im offenen Lauf sind die Optionen frei beschaltbar. Der Kern belegt rechnerisch 38,7 % der LUTs, 11,8 % der FFs, 16,8 % der DSPs und 32,2 % der RAM-Kacheln. Hinzu kommen u. a. 106 RAM32M, 245 RAM64M und 228 SRL16E in Logikressourcen. Vor der Optimierung umfasst er 149 Speicher mit 2.268.520 Bit.

Das [reduzierte Profil](experiments/make_profile.py) setzt digitale Pads und `SPUSDRAM=1`, belässt CD und eine Karte. Das Auflösen der Hierarchie beeinflusst ebenfalls das Ergebnis. Die letzte Zeile ist eine gemeinsame Synthese. In allen Läufen fehlen `PSX.sv`, M2M, SDRAM-Controller, SD-DMA und Audio-Wandlung. Die Gesamtplatzierung in Vivado bleibt offen.

<!-- page 04 -->

## 1.2  Was in Vivado ersetzt werden muss

Die sinnvolle Schnittstelle ist [`psx_mister`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/psx_mister.vhd#L10-L153) mit dem eigentlichen [`psx_top`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/psx_top.vhd#L13-L129). Den Kern gemäß [Framework-Vorlage](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/README.md#L19-L26) in `CORE/vhdl/main.vhd` einbetten. Die Anbindung in [`CORE/vhdl/mega65.vhd`](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/CORE/vhdl/mega65.vhd#L60-L162) übersetzt Board-, Speicher- und Menüsignale. Teile von [`PSX.sv`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L895-L1050) bleiben als Spezifikation für Parameter, Adressen, Region und Reset wichtig.

| Fundstelle im Ausgangsprojekt | Erforderliche Arbeit und Abnahme |
|---|---|
| [`dpram.vhd`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/dpram.vhd#L31-L75) und [`dpram_dif`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/dpram.vhd#L96-L172) | `altsyncram` im bidirektionalen Dual-Port-Modus durch inferiertes True-Dual-Port-RAM oder `xpm_memory_tdpram` ersetzen. Pro Port Schreibdurchgriff, Leselatenz, Clock Enable und Initialwerte prüfen. Für `dpram_dif` Wortbreiten, niedrige Adressbits und CS-Verhalten erhalten. |
| [`RamMLAB.vhd`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/RamMLAB.vhd#L29-L58) | `altdpram` schreibt flankengesteuert und liest kombinatorisch. Als verteiltes RAM in LUTs abbilden. Ein zusätzliches Leseregister verschiebt z. B. [CPU-Zugriffe](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/cpu.vhd#L531-L597) und [Texturzugriffe](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu_pixelpipeline.vhd#L331-L367). |
| [`SyncFifoFallThroughMLAB`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/SyncFifoFallThroughMLAB.vhd#L40-L82), [`mem.qip`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/mem.qip#L1-L7) | FIFO-Steuerung ist eigenes RTL. MLAB-Speicher ersetzen, erstes Wort vor dem Lesen, Full/Empty, Bypass und gleichzeitiges Lesen/Schreiben testen. Nur für neue asynchrone Übergänge eine Dual-Clock-FIFO einsetzen. |
| [`SyncRamDualByteEnable`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/SyncRamDualByteEnable.vhd#L108-L146) und [`spu_ram`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/spu_ram.vhd#L1-L16) | Die erste Datei enthält einen Intel-Zweig, im untersuchten aktiven Baum fand sich keine Instanz. Aus der Dateiliste nehmen oder Byte-Write-Inferenz verwenden. Den ungenutzten `altera_mf`-Import der SPU entfernen. |
| [`mul32u`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/mul32u.vhd#L5-L20), [`mul9s`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/mul9s.vhd#L5-L20), [`gte_mac123`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gte_mac123.vhd#L45-L68) | VHDL-Operatoren erlauben DSP48E1-Inferenz. Das 32×32-Produkt wird gekürzt, der zweite Multiplizierer ist signed 9×13. Vorzeichen, Überlauf und Pipeline-Takte mit Grenzwerten vergleichen. |
| [`sdram.sv`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/sdram.sv#L552-L571) und [PLL-Instanzen](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L62-L156) | `altddio_out` durch ODDR mit geprüfter Flanke und Phase ersetzen. `altera_pll` und Rekonfiguration auf MMCM, BUFG und kontrollierte Umschaltung abbilden. |
| [`sys_top.v`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/sys/sys_top.v#L596-L631), [HPS-SPI](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/sys/sys_top.v#L1620-L1640) und [`hps_io`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L395-L434) | MiSTer-Systemhülle einschließlich `sysmem_lite`, HPS-Peripherie, HDMI-PLL und Scaler aus dem Projekt entfernen. M2M übernimmt Bild, Ton, OSD und SD-Zugriff. |

**Vergleichstest** · Das [Bankmodell](experiments/prepare_vhdl.py) stimmt in [allen acht verwendeten Breiten- und Tiefenkombinationen](results/ram-probe.log) mit der [Upstream-Simulation](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/sim/system/src/mem/dpram.vhd#L294-L378) überein. Die [Testbench](experiments/ram_probe.vhd) prüft Nullen am Start, Schreiben und Lesen beider Ports, Clock Enable, Bytefolge und parallele Zugriffe auf getrennte Hälften. Im aktiven Baum bleibt CS auf 1. Kollisionen auf derselben Adresse im Port explizit verhindern oder mit Forwarding auflösen. Das resultierende Vivado-Netz ist separat zu testen.

<!-- page 05 -->

## 1.3  Taktplan und Speicherbudget

Die [MiSTer-PLL](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/pll/pll_0002.v#L23-L36) erzeugt 33,8688, 67,7376 und 101,6064 MHz aus 50 MHz. Alle drei Ausgänge haben dieselbe Sollphase. [`psx_top`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/psx_top.vhd#L697-L726) bildet daraus Taktindizes. Der 3×-Takt bleibt für [CPU-Cache](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/cpu.vhd#L614-L644) und [DMA-FIFO](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/dma.vhd#L1012-L1034) relevant, auch wenn der physische SDRAM-Bus später mit 133 oder 162 MHz arbeitet.

### Ein berechenbarer Startpunkt aus 100 MHz

| Domäne | Teiler D · Faktor M · Ausgangsteiler O | Resultat | Fehler zum Soll |
|---|---|---|---|
| PSX 1× / 2× / 3× | 9 · 54,875 · 18 / 9 / 6 | 33,873457 / 67,746914 / 101,620370 MHz | +137,5 ppm |
| Video NTSC | 2 · 23,625 · 22 | 53,693182 MHz | +0,13 ppm |
| Video PAL | 5 · 34,25 · 12,875 | 53,203883 MHz | +8,62 ppm |

Es gilt `f = 100 MHz × M / (D × O)`. Die Zeilen für Video sind alternative Konfigurationen. Bezug sind [PLL2](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/pll2/pll2_0002.v#L23-L34) und die [GPU-Testbench](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/sim/gpu/src/tb/tb.vhd#L69-L82). Die VCO-Frequenzen liegen bei 609,72 / 1.181,25 / 685 MHz. Der gebrochene Ausgangsteiler gehört auf CLKOUT0. Diese Rechenbeispiele sind im Clocking Wizard auf Jitter, zulässige Kombinationen und verfügbare Taktregionen zu prüfen. Siehe [AMD UG472, Tabelle 3-7](https://docs.amd.com/api/khub/documents/1kFbRqzm2fhwGy~cLQG2yA/content#page=84) und [DS181, Tabelle 37](https://docs.amd.com/api/khub/documents/iAkxxTOk96ANLJqYf2hgrQ/content#page=38).

**Audio** · Die erste Variante erzeugt 44.106,06 Samples/s. Eine feste 160/147-Wandlung würde langfristig überlaufen. Eine zweite, rechnerisch exakte Lösung benötigt zwei MMCMs. `100 × 63 / 5 / 15,625 = 80,64 MHz`. Daraus mit `M = 63` und `D = 5` eine VCO-Frequenz von 1.016,064 MHz erzeugen. Die Teiler 30, 15 und 10 liefern alle drei Solltakte. Stufe 1 arbeitet bei 1.260 MHz. [Gebrochene Teilung](https://docs.amd.com/api/khub/documents/1kFbRqzm2fhwGy~cLQG2yA/content#page=73), Jitter der Kaskade, Routing und Lock-Folge gesondert bewerten.

Die [M2M-Systemtakte](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/clk_m2m.vhd#L67-L122) bleiben bestehen. Nur den Core-Taktgenerator ersetzen. Für Video zuerst eine feste Region, später zwei Konfigurationen mit geordnetem Stopp, PLL-Lock und synchroner Resetfreigabe. Auflösung in derselben Region über Pixel-Enable wechseln. Die [SDC-Ausnahmen](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sdc#L4-L15) sind für die neue XDC einzeln zu begründen. 1×/2×/3× gemeinsam analysieren. Für asynchrone Nutzdaten FIFOs, für stabile Steuerdaten Handshakes einsetzen.

### Wie viel BRAM bleibt?

Die [internen Bereiche](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/spu_ram.vhd#L143-L238) decken bereits 4 KiB Capture und 64 KiB Reverb ab. Für 0x01000…0x6FFFF bleiben 444 KiB. Sieben 64-KiB-Bänke zu je 16 RAMB36 vereinfachen die Dekodierung. Den [SDRAM2-Schalter](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L955) auf aktiv setzen und das 16-Bit-Ergebnis mit `done` aus lokalem BRAM zurückgeben.

**204,5 + 9,5 + rund 43,5 = 257,5 von 365** Kacheln. Der erste Wert stammt aus der gemeinsamen Synthese von Profil, SPU und CD-Puffer. Hinzu kommen das separat synthetisierte lange Audiofilter (Abschnitt 4.3) und die QNICE-/Video-Schätzung aus [M2M-Abschnitt 1.4.2](https://github.com/sy2002/MiSTer2MEGA65/wiki/The-Ultimate-MiSTer2MEGA65-Porting-Guide). Es bleiben rechnerisch 107,5 Kacheln, im offenen Profil 63,5. 1 MiB VRAM mit 16-Bit-Nutzdaten würde 256 weitere Kacheln erfordern. Daher Zeilenpuffer und gezielte Caches vorziehen.

<!-- page 06 -->

<a id="s06"></a>

## 2.1  Speicher im MiSTer-Original

Zwei physisch unabhängige Pfade laufen gleichzeitig. Ein externer SDR-SDRAM-Bus bedient den Prozessor. Die DDR3-Schnittstelle des Hard Processor System (HPS) bedient vor allem die GPU. Der ARM übernimmt Dateizugriffe. Ein VRAM-Lesezugriff löst keinen Linux-Aufruf aus.

| Bereich | Tatsächlicher Pfad und logische Byteadresse | RTL-Beleg |
|---|---|---|
| Haupt-RAM | 2 MiB ab `0x00000000` im SDRAM. CPU und DMA teilen die Schnittstelle. Standardmäßig maskieren 21 Adressbits die RAM-Spiegel. Die 8-MiB-Option entfällt zunächst. | [`psx_top`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/psx_top.vhd#L1329-L1351), [`memorymux`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/memorymux.vhd#L574-L604) |
| BIOS und EXE | PSX-BIOS-Fenster `0x1FC00000–0x1FC7FFFF`. SDRAM-Ziel `0x00800000 + Slot × 0x80000`. Optionaler EXE-Zwischenspeicher ab `0x01000000`. | [`memorymux`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/memorymux.vhd#L661-L669), [Loader](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L481-L498), [Adressbildung](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L546-L559) |
| VRAM | 1 MiB, 1.024 × 512 × 16 Bit ab `0x30000000` in DDR3. 64 Bit Daten, acht Byte-Enables, Burstlänge in 64-Bit-Wörtern. | [`psx_mister`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/psx_mister.vhd#L290-L298), [GPU-Arbiter](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu.vhd#L1726-L1797) |
| Memory Cards | Je 128 KiB Nutzdaten in DDR3, getrennte Fenster ab `0x30100000` und `0x30200000`. Das Kartenprotokoll und die Dateisynchronisation teilen diese Kopien. | [Arbiter](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/psx_top.vhd#L885-L941), [`memcard`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/memcard.vhd#L130-L244) |
| SPU-RAM | 512 KiB logisch. Standardpfad über DDR3 ab `0x30300000` mit Cache. Unten 4 KiB Capture und oben 64 KiB direkt im FPGA. Optional eigener zweiter SDRAM. | [`spu_ram`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/spu_ram.vhd#L143-L236), [SDRAM2](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L1290-L1359) |
| Zusätzliche Bilddaten | `render24` verwendet ein weiteres Fenster ab `0x30400000`. Der 480p-Hack adressiert dort zusätzliche Bildseiten. Beide Funktionen im Erstziel aus. | [`gpu.vhd`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu.vhd#L1780-L1824), [Bildindex](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu.vhd#L1666-L1704) |

### Adressfehler, die beim Umbau leicht entstehen

[`psx_mister`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/psx_mister.vhd#L294-L296) bildet **64-Bit-Wortadressen** aus dem Präfix `0011` und den Adressbits 27…3. Erst der Linksschub um drei ergibt die Byteadresse der Tabelle. Für den neuen Decoder sind außerdem die getrennten SDRAM- und DDR3-Adressräume zu berücksichtigen. Einfaches Abschneiden oberer Bits erzeugt Aliase.

[`psx_top`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/psx_top.vhd#L869-L966) pausiert den GPU-Pfad für Karten und SPU. [Savestates](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/psx_top.vhd#L1990-L1995) haben einen eigenen Multiplexer davor. Die in [`files.qip`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/files.qip#L1-L9) aufgeführte `rtl/ddram.sv` ist hier kein aktiver Ersatz für die HPS-Brücke.

Der [MiSTer-Framebuffer](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L48-L58) kann mit 2.048 Byte Zeilenabstand direkt in das VRAM zeigen. Die reguläre [Bildausgabe](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu_videoout.vhd#L303-L360) holt selbst Zeilendaten. Eine weitere Vollbildkopie entsteht beim vorgeschlagenen Port für den M2M-Scaler.

<!-- page 07 -->

## 2.2  Was die GPU tatsächlich anfordert

Die [GHDL-Testbench](experiments/gpu_probe.vhd) sendet GP0-Kommandos an die echte [GPU](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu.vhd#L1589-L1644). Ein Verhaltensmodell akzeptiert je ein 64-Bit-Wort alle 1, 3 oder 5 Takte von 67,7376 MHz. Der erste Lesewert wird nach acht Takten bereitgestellt. Gelesen wird ein konstantes, von null verschiedenes Muster. Bei den Zeichentests ist die Bildausgabe aus. Die Messung endet nach einer kurzen Leerlaufkontrolle.

### Ein 320 × 240 Pixel großes Rechteck

| Operation | Leseaufträge | Lesen / Schreiben in 64-Bit-Wörtern | ms bei 1 Takt | ms bei 3 | ms bei 5 |
|---|---:|---:|---:|---:|---:|
| Füllen | 0 | 0 / 19.200 | 0,28 | 0,85 | 1,42 |
| VRAM-Kopie | 240 | 19.200 / 19.200 | 1,46 | 2,02 | 2,86 |
| Halbtransparent | 240 | 19.200 / 19.200 | 1,46 | 2,02 | 2,86 |
| Deckend ab x = 1 | 0 | 0 / 19.440 | 1,13 | 1,13 | 1,44 |
| 4-Bit-Textur mit Palette | 4.801 | 4.804 / 19.200 | 1,99 | 1,99 | 2,20 |
| 15-Bit-Textur | 19.200 | 19.200 / 19.200 | 4,54 | 4,54 | 4,54 |
| Texturiert und halbtransparent | 19.440 | 38.400 / 19.200 | 4,86 | 5,43 | 6,01 |

Beim Füllen folgen 19.200 Schreibwörter unmittelbar aufeinander. Das ergibt kurzzeitig **541,90 MB/s** am logischen Port. Bei x = 1 belegen 153.600 gültige Bytes bereits 155.520 Busbytes. Eine 64→16-Bit-Brücke muss die acht Schreibmasken auswerten. Sie darf insbesondere beim Lesen direkt nach dem Schreiben keinen alten Wert liefern.

Die [Texturpipeline](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu_pixelpipeline.vhd#L536-L578) fordert kleine Datenstücke bei Cache-Fehlzugriffen an. Für die direkte Textur bewirkt **ein zusätzlicher Takt pro Leseantwort etwa 0,283 ms** pro Rechteck. Bei einem festen Wortabstand von drei Takten ergeben sich folgende [Latenzmessungen](results/gpu-latency.csv).

| Takte bis zum ersten Datenwort | 4 | 8 | 16 | 24 |
|---|---:|---:|---:|---:|
| Dauer in ms | 3,40 | 4,54 | 6,80 | 9,07 |

Die [Rohdaten](results/gpu-probe.csv) belegen Zugriffsmuster und Empfindlichkeit gegenüber Wartezeiten. Das Modell bildet weder SDRAM-Zeilenwechsel noch einen realen Spielverlauf ab. Ein Textur-Miss kann die GPU trotz vieler freier Buszyklen bremsen. Für den Controller sind die Verteilung der Antwortzeiten und der längste Stillstand entscheidend.

<!-- page 08 -->

## 2.3  Reicht ein einzelner SDRAM-Bus?

**Für einfache Lasten ja. Für das gesamte Zielspektrum lässt sich ein einzelner Bus nicht freigeben.** Ein 16-Bit-SDR-Bus überträgt maximal zwei Byte je Takt. Bankwechsel, Precharge, Refresh, Lese-/Schreibwechsel und ungenutzte Datenleitungen reduzieren den Durchsatz. Die Wirkungsgrade unten sind Rechenannahmen.

| SDRAM-Takt | Theoretisch | Bei 55 % | Bei 70 % | Bei 85 % |
|---|---:|---:|---:|---:|
| 100 MHz | 200 | 110,0 | 140,0 | 170,0 |
| 133 MHz | 266 | 146,3 | 186,2 | 226,1 |
| 162 MHz | 324 | 178,2 | 226,8 | 275,4 |
| 166 MHz | 332 | 182,6 | 232,4 | 282,2 |

### Lasten in MB/s

Die separate NTSC-Simulation zählt zwischen zwei VBlank-Ereignissen 19.200, 38.400 bzw. 57.600 gelesene 64-Bit-Wörter. Bei gerundeten 60 Bildern bzw. Halbbildern/s entsprechen sie 9,216 / 18,432 / 27,648 MB/s. Für Interlace werden 240 Zeilen je NTSC-Halbbild gerechnet. Die [ASCal-Zeile](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/av_pipeline/ascal.vhd#L1259-L1270) hat bei RGB888 `128 × ceil(3 × Breite / 128)` Byte. Der Ansatz berücksichtigt einmal Schreiben und einmal Lesen pro Eingabezeile, ohne zusätzliche Wiederholungslesevorgänge.

| Szenario | CPU + DMA | GPU-Zeichnen | Scanout | SPU | Scaler | Alles auf SDRAM | Geteilt, nur SDRAM |
|---|---:|---:|---:|---:|---:|---:|---:|
| Menü | 12 | 18,55 | 9,22 | 2 | 29,49 | **71,25** | 39,76 |
| Gemischt | 32 | 57,72 | 9,22 | 6 | 29,49 | **134,42** | 98,93 |
| PAL | 32 | 48,10 | 16,38 | 6 | 49,15 | **151,63** | 96,48 |
| Stress | 48 | 94,47 | 27,65 | 6 | 55,30 | **231,41** | 170,11 |

- **Menü** · 320 × 240p60, Füllen und deckendes Rechteck ab x = 1.
- **Gemischt** · Gleicher Modus, zusätzlich 4-Bit-Textur und halbtransparente 15-Bit-Textur.
- **PAL** · Dieselben Kommandos bei 640 × 512i50, 16 Bit, 256 Zeilen pro Feld.
- **Stress** · 640 × 480i60, 24-Bit-Ausgabe. Pro Feld Füllen, 4-Bit-Textur, zweimal halbtransparente 15-Bit-Textur und Kopie. Alle Testprimitive bleiben 320 × 240 groß.

CPU inklusive BIOS, DMA und CD-Nutzlast sowie SPU sind gesetzte Größen. GPU-Werte stammen aus der Simulation. Der Stressfall kombiniert absichtlich hohe, im Spiel nicht zwingend gleichzeitige Lasten. Er benötigt bei 162 MHz **71,4 %** Nutzungsgrad, geteilt **52,5 %**. Schon bei 133 MHz liegen alle Bereiche gemeinsam mit 87,0 % über der optimistischen 85-%-Annahme. [Modell](tools/bandwidth.py) und [Ergebnisse](results/bandwidth.csv) erlauben andere Lastannahmen.

<!-- page 09 -->

## 2.4  SDRAM-Controller für R4 bis R6

**Vorschlag für eine neue Byteadressierung** · Die vier SDRAM-Bänke erhalten je 16 MiB. Bei der hier gewählten linearen Abbildung wählen A[25:24] die Bank, A[23:11] die Zeile, A[10:1] die Spalte und A[0] die Byteposition. Das gilt im Adapter vor dem Multiplexen der Adresspins. Pro offener Zeile stehen 2 KiB bereit, passend zu einer PSX-VRAM-Zeile.

| Bank und physischer Beginn | Zweck | Umsetzung |
|---|---|---|
| 0 · `0x00000000` | 2 MiB CPU-RAM | 32-Bit-Zugriff, 16-Byte-Cachefüllung, DMA-FIFO |
| 0 · `0x00800000` | BIOS-Slots zu 512 KiB | MiSTer-Offset erhalten, vor Freigabe prüfen |
| 1 · `0x01000000` | 1 MiB VRAM | 64-Bit-Wörter in vier 16-Bit-Transfers zerlegen |
| 2 · `0x02000000` / `0x02020000` | Karten 1 / 2 | Je 128 KiB, auch bei abgeschalteter Karte reserviert |
| 2 · `0x02400000` | Optionaler EXE-Puffer | Loader explizit umsetzen, sonst Kollision mit VRAM |
| 3 · `0x03000000` | Später vier State-Slots | Je 4 MiB, kein paralleler Rewind-Ring im Erstziel |

SPU und CD-Ring liegen in BRAM. Der M2M-Scaler belegt seinen eigenen HyperRAM-Bereich. Das [Adressmodell](tools/memory_map.py) prüft Fenster, Zeilengrenzen und alle 256 Schreibmasken. Beim [MiSTer-Adressaufbau](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/sdram.sv#L430-L455) variieren im Burst nur neun Spaltenbits. Hier sind zehn erforderlich.

### Elektrik und Befehlsfolge

Das [ISSI-Datenblatt, S. 17–20](https://datasheet.lcsc.com/datasheet/pdf/263f4748638457a6dececb347c992d4d.pdf?productCode=C1352204#page=17) nennt für die Variante −6 bei CL2 mindestens 10 ns und bei CL3 mindestens 6 ns. Der [MiSTer-Controller](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/sdram.sv#L88-L105) setzt CL2 ein. Bereits 101,6064 MHz entsprechen nur 9,84 ns. **Mit 100 MHz beginnen, für 133 und 162 MHz CL3 verwenden** und die gesamte Rücklesepipeline anpassen.

| Anforderung | Bei 162 MHz | Folgerung |
|---|---:|---|
| tRCD und tRP je 18 ns | je 3 Takte | Aktivierung und Bankwechsel einplanen |
| tRAS 42 ns, tRC 60 ns | 7 bzw. 10 Takte | Mindestöffnungszeit und Refresh beachten |
| Anlauf mindestens 100 µs | mindestens 16.200 Takte | NOP, Precharge All, mindestens zwei Refreshs, Mode Register setzen |
| 8.192 Refreshs in 64 ms | im Mittel 1.265,625 Takte | Mit Vorlauf planen, z. B. alle 1.250 Takte bei 162 MHz und spezifiziertem Temperaturbereich |

Der [MEGA65-Core](https://github.com/MEGA65/mega65-core/blob/6c7cae53a41e229df7ab3e75b0313debf3ebc6ee/src/vhdl/mega65r6.vhdl#L898-L917) nutzt ODDR und einen gesonderten Abtasttakt, [CL3 und BL4](https://github.com/MEGA65/mega65-core/blob/6c7cae53a41e229df7ab3e75b0313debf3ebc6ee/src/vhdl/sdram_controller.vhdl#L460-L475). Das ist ein sinnvoller Ansatz für 8-Byte-Zugriffe. Unausgerichtete Transfers an Burstgrenzen teilen. DQML/H separat treiben. I/O-Verzögerungen, Phasenreserve und Lese-/Schreibwechsel je Board mit Timing-Analyse und Hardwaretest prüfen.

<!-- page 10 -->

## 2.5  Zeitbudget und Arbitration

Die [SDRAM-Schnittstelle](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L1238-L1279) umfasst drei Kanäle und den DMA-Schreib-FIFO. Kanal 1 liefert CPU-/DMA-Lesedaten, Cache-Wörter und die zugehörigen Quittungen. Kanal 2 schreibt mit Byte-Masken. Kanal 3 lädt BIOS oder EXE und bedient optional Cheats. Eine generische 32-Bit-Quittung würde die Reihenfolge der Cache- und DMA-Signale verlieren.

### Vorschlag für den Datenpfad

1. Die **Core-seitigen Adapter** halten `ram_done`, `cache_wr`, `dma_wr`, `dma_reqprocessed` und die FIFO-Lesepulse taktrichtig. Den DDR3-Port als eigene 64-Bit-Schnittstelle mit `BUSY`, `DOUT_READY`, Burstlänge und Byte-Masken erhalten. Lesewörter dürfen nach der Annahme mit Lücken eintreffen.
2. [Die GPU](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu.vhd#L1753-L1859) kann 128 Wörter, also 1.024 Byte, anfordern. Physisch in **64- bis 128-Byte-Abschnitte** zerlegen. Reihenfolge und Länge des logischen Bursts erhalten. Bei 1.920 Byte je 24-Bit-Zeile sind rund 30,2 MB/s während aktiver NTSC-Zeilen von etwa 63,6 µs nötig. Den [Zeilenabruf](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu_videoout.vhd#L313-L355) mit Füllstand und Deadline markieren.
3. **Refresh** vor Fälligkeit einplanen, drohenden Zeilenunterlauf vorziehen, CPU-Cachefills und Texturfehler zeitnah bedienen. DMA und Schreibwarteschlangen erhalten garantierte Zeitfenster. Offene Zeilen nur unter gleich dringenden Anfragen bevorzugen.
4. Bis zu **acht benachbarte 64-Bit-Wörter** samt Masken zusammenfassen. Überlappende Lesezugriffe ausstehender Schreibdaten durchreichen oder den Puffer vorher leeren. Bei Pause, Kartenwechsel und State-Sicherung vollständig entleeren.

### Wie viel Zusatzaufwand ist tragbar?

Das zweite [Modell](results/bus-service.csv) rechnet pro Transfer `Bytes / 2 + h` SDRAM-Takte und zehn Takte je Refresh. `h` steht für den mittleren unüberdeckten Zusatzaufwand. Es wird **kein** weiterer Wirkungsgrad abgezogen. CPU/DMA entfallen zur Hälfte auf 16-Byte-Lesezeilen, je ein Viertel auf 4-Byte-Lesen und -Schreiben. Kurze Texturreads bleiben einzeln. Lange Reads sind in 128-Byte-Stücke geteilt. Die externe SPU im Ein-Bus-Fall nutzt 16-Bit-Zugriffe.

| Auslastung bei 162 MHz, bis zu acht Schreibwörter gebündelt | h = 2 | h = 4 | h = 8 |
|---|---:|---:|---:|
| Gemischt, alles im SDRAM | 55,1 % | 68,0 % | 93,7 % |
| Gemischt, getrennte Speicher | 40,2 % | 49,0 % | 66,8 % |
| Stress, alles im SDRAM | 90,3 % | **108,5 %** | 144,7 % |
| Stress, getrennte Speicher | 67,2 % | **81,1 %** | 108,8 % |

Ohne Bündelung steigt der letzte Wert bei h = 4 von 81,1 auf 93,5 %. Bei gleichem externem SPU-Volumen und ausschließlich [8- oder 64-Byte-Lesezugriffen](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/spu_ram.vhd#L286-L341) sinken die 108,5 % im Ein-Bus-Fall auf 102,9 bzw. 101,3 %. Bei Wortabstand fünf dauert das Zeichnen im Stressfall 18,50 ms. Ein 60-Hz-Feld bietet nur 16,67 ms.

<!-- page 10a -->

## 2.6  GPU mit konkurrierenden Buszugriffen

Die [zweite GHDL-Probe](experiments/gpu_probe.vhd) koppelt die GPU an ein [SDRAM-Zeitmodell](experiments/sdr_service.vhd). Der Controller hält je eine Zeile für CPU und VRAM offen. Er rechnet mit CL3 und BL4, tRP und tRCD von 18 ns, tRC von 60 ns, Richtungswechseln sowie vorgezogenem Refresh. Die Übergänge kosten zwei SDRAM-Takte hin und zwei GPU-Takte zurück. Verschiedene Aufträge überlappen sich nicht.

Die synthetische CPU-Last folgt dem Mix aus Abschnitt 2.5. Ein 4-Byte-Zugriff belegt ein vollständiges 8-Byte-Burstfenster. Die CPU wechselt nach acht Aufträgen die Zeile, sofern nicht anders angegeben. Die GPU erhält jeweils bis zu 64 Byte. Ein Puffer sammelt 32 Schreibwörter und bündelt davon bis zu acht. Ein Lesezugriff darf nur bei disjunkten Adressen vorbeiziehen.

### 15-Bit-Textur ohne Scanout bei 32 MB/s CPU-Anforderung

| Variante | Antwort in 2×-Takten, Mittel / P99 / Maximum | Belegt | Zeichenzeit |
|---|---:|---:|---:|
| 100 MHz | 15,64 / 26 / 33 | 84,1 % | 6,42 ms |
| 133 MHz | 11,61 / 22 / 29 | 72,1 % | 5,28 ms |
| 162 MHz | 9,53 / 18 / 25 | 63,8 % | 4,69 ms |
| 162 MHz, strikt geordnet | 10,06 / 19 / 24 | 63,2 % | 4,84 ms |
| 162 MHz, CPU-Zeilenwechsel je Zugriff | 10,12 / 20 / 25 | 77,6 % | 4,85 ms |

### Gleichzeitiges Zeichnen und Auslesen eines Bildes

| Fall | SDRAM | Zeichenzeit | Zeilenabruf max. | Bus belegt |
|---|---:|---:|---:|---:|
| Gemischt | 100 MHz | 14,66 ms | 12,34 µs | 86,8 % |
| Gemischt | 133 MHz | 11,35 ms | 7,72 µs | 67,0 % |
| Gemischt | 162 MHz | 9,90 ms | 6,32 µs | 55,4 % |
| Interlace mit Zeilenauswahl | 162 MHz | 11,14 ms | 14,94 µs | 73,9 % |
| Stress, beide Zeilenparitäten | 162 MHz | 19,79 ms | 14,76 µs | 83,9 % |

Die Messung beginnt am zweiten VBlank und endet beim nächsten VBlank oder nach Abschluss des Zeichnens, falls dieser später liegt. Die GPU überspringt bei [Interlace ohne DrawToDisplay](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu.vhd#L1018-L1026) je nach Operation [jede zweite Zeile](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu_rect.vhd#L280-L285). Für den Stressfall ist dieses Überspringen deaktiviert.

Für die [Messreihe](results/sdr-probe.csv) treffen CPU-Anfragen gleichmäßig ein. Es fehlen Nutzdatenprüfung, Board-Timing und die Rückwirkung der Wartezeit auf die CPU. Die Belegung schließt Wartezyklen im Controller ein.

<!-- page 10b -->

## 2.7  Ein Bus oder getrennte Speicher?

Die [gleichen GPU-Kommandos](experiments/run_sdr.py) laufen bei 162 MHz ein zweites Mal. Zusätzlich belegen zwei modellierte Verbraucher die freien SDRAM-Bänke. Der Scaler schreibt und liest abwechselnd je 128 Byte, verteilt auf zwei 64-Byte-Abschnitte. Die SPU fordert ausschließlich volle 64-Byte-Cacheblöcke an. Beide Verbraucher haben zwischen Aufträgen Vorrang. Der Karten- und State-Speicher bleibt während des Tests inaktiv.

![Zeichenzeit im Vergleich mit dem Zeitbudget eines Halbbilds](assets/sdram-comparison.svg)

### Wann die GPU das Feldbudget einhält

**Gemischte Last** · Bei 32 MB/s CPU-Anforderung, 29,49 MB/s für den Scaler und 6 MB/s für die SPU reichen im Modell beide Varianten. Die Belegung steigt von 55,4 % auf 68,3 %. Für einzelne 8-Byte-Leseantworten steigt das 99. Perzentil von 21 auf 37 GPU-Takte.

**Interlace mit Zeilenauswahl** · Bei 48 MB/s CPU-Anforderung und 55,30 MB/s Scaler-Last benötigt die Ein-Bus-Variante **16,86 ms** für ein Feld von 16,65 ms. Sie belegt 95,8 % der verfügbaren SDRAM-Takte. Das 99. Perzentil steigt von 21 auf 57 Takte. Beide Varianten schreiben 57.600 GPU-Wörter. Die 240 Zeilenabrufe bleiben vollständig. Der Engpass liegt hier beim Abschluss der Zeichenarbeit.

**Stress mit allen Zeilen** · 96.000 Schreibwörter und 43.200 einzelne Texturlesevorgänge pro Kommandofolge. Die Zeichenzeit steigt von **19,79 auf 29,81 ms**. Beide Varianten überschreiten das Feldbudget. Die Messung läuft in das folgende Halbbild weiter. Die Busbelegung über dieses verlängerte Zeitfenster kann unter 100 % liegen, auch wenn das Feldbudget überschritten wurde.

> **Entscheidung für R4–R6** · Die Aufteilung bietet im direkten Vergleich die höhere Reserve. Vor dem Ausbau auf weitere Board-Revisionen die Antwortzeiten mit realen CPU-/DMA-Anfragen überprüfen. Bei anhaltenden Engpässen die Überlappung von Befehlen über Bankgrenzen und den Texturcache verbessern.

<!-- page 11 -->

## 2.8  R3 und R3A mit HyperRAM

> **Entscheidung** · Für eine funktionsgleiche PSX mit gemeinsamem HyperRAM und Standard-HDMI ist R3/R3A kein belastbares Erstziel. Ein eingeschränkter Port bleibt technisch denkbar. Die Latenz allein beweist keine prinzipielle Unmöglichkeit.

### Kapazität ist nur der erste Engpass

Der [M2M-Adressplan](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/CORE/vhdl/globals.vhd#L73-L79) setzt den Core-Beginn auf `0x0200` Fenster à 4.096 16-Bit-Wörter, also 4 MiB. In die oberen 4 MiB passen 2 MiB RAM, 1 MiB VRAM, 0,5 MiB SPU und ein BIOS mit 0,5 MiB exakt. Zwei Karten erfordern weitere 0,25 MiB. Mit lokaler SPU bleiben nach beiden Karten 0,25 MiB frei. Scaler-Seiten, Guards und weitere BIOS-Slots sind explizit zu budgetieren. Die Trennung ist eine Konvention des Frameworks und kann bei geändertem Videoaufbau angepasst werden.

### Durchsatz des originalen M2M-Controllers

Der 8-Bit-DDR-Bus überträgt bei 100 MHz maximal 200 MB/s. Die Core-Seite verwendet 16-Bit-Wortadressen. Der [Arbiter](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/framework.vhd#L681-L718) teilt den Bus mit Scaler und QNICE. [Controller](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/controllers/hyperram/hyperram_ctrl.vhd#L103-L230) und [Konfiguration](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/controllers/hyperram/hyperram.vhd#L59-L66) verwenden variable Latenz. Die [ISSI-Korrektur](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/controllers/hyperram/hyperram_errata.vhd#L44-L87) erweitert einzelne Schreibwörter um ein maskiertes zweites Wort.

| Lesen je Auftrag | Kurze Latenz, idealer RX | Lange Latenz, idealer RX | Kurze Latenz, RX +4 Takte |
|---|---:|---:|---:|
| 4 Byte | 36,4 MB/s | 26,7 MB/s | 26,7 MB/s |
| 8 Byte | 61,5 MB/s | 47,1 MB/s | 47,1 MB/s |
| 16 Byte | 94,1 MB/s | 76,2 MB/s | 76,2 MB/s |
| 128 Byte | 175,3 MB/s | 166,2 MB/s | 166,2 MB/s |

Die [RTL-Probe](experiments/hyperram_probe.vhd) misst vom angenommenen Avalon-Auftrag bis zur nächsten Annahmemöglichkeit. Das erste Wort kommt idealisiert nach 7 oder 11 Takten, also 70 oder 110 ns. Der reale [RX-Pfad](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/controllers/hyperram/hyperram_rx.vhd#L96-L149), Taktübergänge und Konkurrenz fehlen. Vier zusätzliche Takte sind eine Sensitivitätsannahme. [Alle 108 Varianten](results/hyperram-probe.csv) enthalten auch Schreibzugriffe.

Selbst bei kurzer Latenz ohne RX-Zuschlag, lokaler SPU und achtfacher Schreibbündelung belegt das Menü 58 %, die gemischte Last 134 % und der Stressfall 222 % der verfügbaren Zeit. Ohne Scaler sinkt die gemischte Last erst auf etwa 117 %. Für einen Versuch wären zusätzlich ein größerer kohärenter CPU-/Texturcache, sequenzielles Vorladen und weniger externe Einzelzugriffe nötig. Start mit VGA, einem BIOS und einem definierten Testprogramm. Erst gemessene Cache-Trefferraten rechtfertigen einen Ausbau.

<!-- page 12 -->

<a id="s12"></a>

## 3.1  MiSTer-HPS durch QNICE und RTL ersetzen

Die [MiSTer-Anbindung](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L395-L434) setzt `WIDE=1`, `VDNUM=4` und `BLKSZ=3`. Das ergibt grundsätzlich 1.024 Byte und 16-Bit-Pufferdaten. Für Laufwerk 1 erzwingt [Main_MiSTer](https://github.com/MiSTer-devel/Main_MiSTer/blob/d15d1b62918e266276cce354813200d3d3459f3e/user_io.cpp#L3213-L3235) ausdrücklich **2.352 Byte**. Die [Datei- und CHD-Schicht](https://github.com/MiSTer-devel/Main_MiSTer/blob/d15d1b62918e266276cce354813200d3d3459f3e/support/psx/psx.cpp#L474-L549) liest den Sektor und behandelt Formatbesonderheiten. Die eigentliche PSX-CD-Steuerung verbleibt in `cd_top`.

| Host-Aufgabe | MiSTer-Schnittstelle | Ersatz auf MEGA65 |
|---|---|---|
| Optionen, Reset und Pads | `status`, Buttons, `joystick_*`, Analogachsen | M2M-Menü und synchroner Optionssatz im Core-Wrapper |
| BIOS und EXE | [`ioctl_download`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L480-L498), `ioctl_index` und `ioctl_wait` | M2M-ROM-Lader, 16→32-Bit-Packer und bestätigte SDRAM-Schreibvorgänge |
| Disc-Informationen | Index 251, [`trackinfo_*`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L995-L1007), `hasCD` und `LIDopen` | Header prüfen, alle 400 Wörter laden, Region übernehmen, erst dann mounten |
| CD-Daten | `sd_rd[1]`, `sd_lba1`, `sd_ack[1]`, `sd_buff_wr` | Eigenes Registergerät für QNICE, SD-Blockleser, Ringpuffer und 16-Bit-Ausgabe |
| Karten | [Laufwerke 2 und 3](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L1016-L1041) mit Lesen und Schreiben | Kartenspeicher im SDRAM, 1-KiB-Puffer, getrennte Dateisynchronisation |
| Savestates | [UI und Status](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L665-L688), DDR3-Slots und Host-Dateien | Lokale Pause, Snapshot-Engine, später geprüfter Datei-Export |

### Aufgaben klar aufteilen

Die **QNICE-Shell bei 50 MHz** übernimmt FAT32, Bedienung und Dateiauswahl. Eine neue Gerätekennung in [`globals.vhd`](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/CORE/vhdl/globals.vhd#L85-L124) erschließt Steuerregister für Image-Länge, Blockbereiche, Disc-Generation, Befehle, Füllstand, Status und Fehler. Die [Firmware](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/rom/vdrives.asm) ist Referenz für Mount und Rückmeldung. Für den Prototyp ist ein zusammenhängendes Image mit geprüfter Clusterfolge zulässig. Später wird eine Liste zusammenhängender Blockbereiche auch für fragmentierte Dateien benötigt.

[`vdrives.vhd`](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/vdrives.vhd#L1-L14) unterstützt nur acht Datenbits und 14 Adressbits. Die [Blockgrößen](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/vdrives.vhd#L114-L122) sind Zweierpotenzen. Deshalb einen speziellen Datenpfad einsetzen. Die CD-Logik erhält nur Daten der passenden Anforderung. Die Quittungen von CD und Karten werden getrennt.

Für die **Regionswahl** kodiert der [Host](https://github.com/MiSTer-devel/Main_MiSTer/blob/d15d1b62918e266276cce354813200d3d3459f3e/support/psx/psx.cpp#L353-L429) unbekannt/JP/US/EU als 0/1/2/3. [`PSX.sv`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L587-L604) wählt dagegen US-/JP-/EU-BIOS in Slot 0/1/2 und ein disc-spezifisches BIOS in Slot 3. Diese Übersetzung gehört in den Loader. Bei unbekannter Region die Menüwahl verwenden.

<!-- page 13 -->

## 3.2  Binärformat P65CD v1

**Entwurf dieser Studie** · Eine Datei pro Disc, vorgeschlagene Endung `.p65`. Alle Integer sind vorzeichenlos und Little Endian. Der Header belegt exakt 4.096 Byte, also acht SD-Blöcke. Der Rest besteht ohne Lücken oder Padding aus Rohsektoren zu je 2.352 Byte. Es gibt keine Kompression. Das Format ist mit einem [PC-Konverter](tools/p65.py) und [synthetischen Testvektoren](tests/test_p65.py) hinterlegt.

| Offset | Länge | Inhalt und Prüfung |
|---|---:|---|
| `0x000` | 8 | ASCII `P65CD1` gefolgt von CR und LF, hex `50 36 35 43 44 31 0D 0A` |
| `0x008` | 8 | Vier u16. Version 1, Headergröße 4096, Sektorgröße 2352, Trackzahl N = 1…99 |
| `0x010` | 4 | u32 Lead-out L, erster ungültiger absoluter Frame, 151…449.999 |
| `0x014` | 4 | CRC-32/ISO-HDLC des Headers mit diesem Feld auf null, wie `zlib.crc32` |
| `0x018` | 4 | CRC-32 über alle Rohsektoren einschließlich der ersten 150 Nullsektoren |
| `0x01C` | 4 | Flags. Bit 0 zeigt mindestens einen von 150 Frames abweichenden Pregap an. Alle übrigen Bits null. |
| `0x040` | 1.600 | Normalisierte MiSTer-TOC aus 100 Datensätzen zu je vier u32 |
| `0x800` | 1.584 | 99 Erweiterungssätze zu je vier u32. Absoluter INDEX 01, Modus 0 Audio / 1 Mode 1 / 2 Mode 2, zweimal null |
| `0x1000` | L × 2352 | Nutzdaten. Alle ungenutzten Headerbytes und unbenutzten Tracks müssen null sein. |

### TOC für den bestehenden Core

Das [Host-Layout `disk_t`](https://github.com/MiSTer-devel/Main_MiSTer/blob/d15d1b62918e266276cce354813200d3d3459f3e/support/psx/psx.cpp#L352-L429) bestimmt den Aufbau. `MMSS(A)` kodiert BCD-Minuten in Bit 15…8 und BCD-Sekunden in Bit 7…0 des absoluten Frames A. Für die Sekunden gilt `floor(A / 75) mod 60`. Die exakten Framepositionen bleiben in den numerischen Feldern erhalten.

- **Satz 0 ab 0x040** · Wort 0 enthält N binär im unteren Byte und BCD(N) im nächsten Byte. Wort 1 enthält L, Wort 2 MMSS(L), Wort 3 die Region in Bits 17…16. Die unteren 16 Bit bleiben null. Bit 18 darf der Loader zum Neustart im Übertragungswort setzen.
- **Satz t ab 0x040 + 16 × t** · t = 1…N. Start einschließlich INDEX 00, Ende einschließlich letztem Frame, MMSS(INDEX 01) mit Audio-Flag in Bit 16, danach null. Der zugehörige Erweiterungssatz liegt bei `0x800 + 16 × (t − 1)`.
- **Laden** · Wörter 0…399 in Reihenfolge auf `trackinfo_addr/data/write` ausgeben. [`cd_top`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/cd_top.vhd#L3141-L3183) schreibt den Track-RAM beim **vierten Wort**. Auch das reservierte Nullwort übertragen. Freie Einträge überschreiben, damit keine Daten der vorigen Disc übrig bleiben.

<!-- page 14 -->

## 3.3  Sektoren, Pregaps und CD-Audio

### Von der Datei zum absoluten Frame

Die Timeline beginnt mit 150 gespeicherten Nullsektoren. `A = (60 × Minute + Sekunde) × 75 + Frame` ist die **absolute** Adresse. Der erste reguläre PSX-Datensektor mit konventioneller LBA 0 liegt bei 00:02:00, also A = 150. [`cd_hps_lba`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/cd_top.vhd#L2577-L2606) liefert den absoluten Wert. Bei einem Request für 150 darf der Adapter keine weiteren 150 addieren. `cd_hps_lba_sim` dient dem Simulationspfad.

| Schritt | Berechnung | Beispiel A = 150 |
|---|---|---:|
| Byteposition im Image | `P = 4096 + 2352 × A` | 356.896 |
| Erster Dateiblock | `floor(P / 512)` | 697 |
| Vorsprung im ersten Block | `P mod 512` | 32 Byte |
| Benötigte Blöcke | `ceil((Vorsprung + 2352) / 512)` | 5 |

Ein Frame schneidet fünf oder sechs Blöcke. Nach 32 Frames wiederholt sich die Ausrichtung, da **32 × 2.352 = 147 × 512**. Zusammenhängend lesen und übrig gebliebene Bytes weiterverwenden. Bei A = 150 beginnt der 32er-Lauf mit 32 Byte Versatz und berührt 148 Blöcke. Den letzten Teilblock nur bis zum Dateiende nutzen. Dateiblocknummern über die FAT32-Clusterkette auf physische SD-Blöcke abbilden.

### Unterstützter Umfang des PC-Konverters

`pack` akzeptiert UTF-8-CUE mit einer oder mehreren BINARY-Dateien, zunächst einen Daten-Track, `MODE1/2352`, `MODE2/2352` und `AUDIO`. INDEX 00 im BIN bleibt erhalten, ein deklarierter virtueller PREGAP wird mit Nullen gefüllt. Beide Angaben gleichzeitig sind unzulässig. Der erste Track startet bei Dateiframe 0. CHD vorher am PC in ein passendes CUE/BIN überführen. 2.048-Byte-ISO, zusätzliche Indizes, rohe Subkanäle und spezielle Disc-Metadaten gehören nicht zu v1.

```bash
python3 tools/p65.py pack "disc.cue" "disc.p65" --region eu
python3 tools/p65.py check "disc.p65"
```

Für M6 zusätzlich `check "disc.p65" --boot-layout` verwenden. Geprüft werden eine einzelne Mode-2-Spur, Sektor-Header bei 150 und 166 und die [ISO-Kennung](https://psx-spx.consoledev.net/cdromformat/) bei 166. Der [2.048-Byte-Pfad](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/cd_top.vhd#L2815-L2825) verwirft Mode 1. Die Bootfähigkeit bleibt gesondert zu prüfen.

[Play](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/cd_top.vhd#L1022-L1037) und die [Sub-Q-Erzeugung](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/cd_top.vhd#L2695-L2713) setzen 150 Frames voraus. Bei Flag 1 muss der erste Loader die Disc ablehnen. Für die Erweiterung INDEX 01 in einem 19-Bit-Feld je Track speichern, Play und Indexwechsel daran ausrichten sowie Vorlauf-Countdown, relative Zeit und [Track-1-Sonderfall](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/cd_top.vhd#L2580-L2591) gegen Testdiscs prüfen. Das Lesen von INDEX-00-Audio darf erhalten bleiben.

**CDDA** · 588 Stereo-Samplepaare aus signiertem 16-Bit-PCM, links vor rechts, Little Endian, ergeben 2.352 Byte. 75 Sektoren/s liefern 44.100 Paare/s. Die Eingabe muss bereits diese Bytefolge haben. [Main_MiSTer](https://github.com/MiSTer-devel/Main_MiSTer/blob/d15d1b62918e266276cce354813200d3d3459f3e/support/psx/psx.cpp#L503-L538) tauscht für CHD-Audio Bytes. Beim vorbereiteten BIN diesen Tausch nicht wiederholen. XA-ADPCM bleibt als Rohsektor erhalten.

<!-- page 15 -->

## 3.4  SD-Datenpfad ohne Linux

Der [QNICE-Anschluss](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/QNICE/qnice.vhd#L394-L409) läuft mit 50 MHz. [`sdcard.vhd`](https://github.com/sy2002/QNICE-FPGA/blob/2eb27dd58967dd95ffdce15304eb5b7143f14d4d/vhdl/sdcard.vhd#L6-L24) bietet ein 512-Byte-Fenster mit byteweisem MMIO. Der Wrapper [halbiert den Takt](https://github.com/sy2002/QNICE-FPGA/blob/2eb27dd58967dd95ffdce15304eb5b7143f14d4d/vhdl/sdcard.vhd#L601-L610) und [deaktiviert Mehrfachblöcke](https://github.com/sy2002/QNICE-FPGA/blob/2eb27dd58967dd95ffdce15304eb5b7143f14d4d/vhdl/sdcard.vhd#L219-L251). Der [SPI-Controller](https://github.com/sy2002/QNICE-FPGA/blob/2eb27dd58967dd95ffdce15304eb5b7143f14d4d/vhdl/sd_spi.vhd#L186-L193) nutzt zwei Takte je SPI-Bit. 12,5 Mbit/s ergeben höchstens 1,5625 MB/s vor Kommando-, Karten- und CPU-Verlusten.

| Betrieb | Rohdaten | Zeit je Sektor | 32 Sektoren Vorrat | Rest bei 16 |
|---|---:|---:|---:|---:|
| 1× und CDDA | 176.400 B/s | 13,33 ms | 426,7 ms | 213,3 ms |
| 2× Daten | 352.800 B/s | 6,67 ms | 213,3 ms | 106,7 ms |

### Vorgeschlagene Implementierung

1. Beim **Mount** prüft die Shell Dateilänge, Header-CRC, Flags und TOC-Grenzen. Die Nutzdaten-CRC vollständig am PC oder in einem separaten Prüfmodus kontrollieren. Für den Wechsel Deckel öffnen, Anforderungen abschließen oder den Core definiert zurücksetzen, Disc-Generation erhöhen, alte Puffereinträge verwerfen. Bei offenem Deckel unterdrückt der Core den TOC-Reset. TOC bei freigegebenem Reset hochladen. Nach der Vorfüllung `hasCD` setzen und Deckel schließen. Bei Kaltstart den Core dann erneut zurücksetzen (Abschnitt 3.5).
2. Zum **Nachladen** liefert QNICE Blockbereiche. Ein DMA-Leser am vorhandenen SD-Multiplexer übernimmt die 512-Byte-Blöcke über zwei Wechselpuffer. Nur ein Besitzer steuert jeweils die SD-Karte. Zunächst einzelne Befehle mit Hardwarekopie messen, bei Bedarf Mehrblockzugriff ergänzen. Das Rohdatenziel für den Prototyp beträgt mindestens 0,7 MB/s bei 2× mit aktiver Bedienoberfläche.
3. Der **Ringpuffer** umfasst 32 Slots zu 1.176 Halbwörtern, insgesamt 75.264 Byte. Tags enthalten Disc-Generation, A und Gültigkeit. Freie und fertig geschriebene Slots per asynchroner FIFO übergeben. Ab 16 gültigen Folgesektoren oder weniger nachfüllen. Bei Sprung angeforderten Frame zuerst laden, veraltete DMA-Antworten verwerfen. Ein Sprung außerhalb des Rings hat keinen Zeitvorrat.
4. Zur **Sektorübergabe** `cd_hps_req` mit stabiler Adresse erfassen. Bei Treffer `ack` setzen, erst **im nächsten Takt** mit `write` beginnen. Nach [`SFETCH_HPSACK/HPSWORD/HPSDATA`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/cd_top.vhd#L2637-L2689) genau 1.176 gültige 16-Bit-Wörter liefern, je 32 Bit Low- vor High-Hälfte. Danach `ack` senken. Ohne vollständigen Sektor keine Quittung.

Der [RTL-Versuch](experiments/local_buffers.v) belegt die Ausgabe aus vorgefüllten Slots in rund 34,7 µs bei 1×-Core-Takt. FAT32, SD-DMA und Slot-Übergabe sind noch zu entwickeln. Bei Unterlauf [`pauseOnCDSlow`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/cd_top.vhd#L2475-L2496) verwenden, Ton ausblenden und Fehler zählen. Bei Kartenfehlern Wiederholungen begrenzen und einen kontrollierten Abbruch im Menü anbieten.

<!-- page 15a -->

## 3.5  Disc-Schnittstelle im RTL-Test

### Was der Loader beim Start beachten muss

Ein erster Test schrieb die 400 TOC-Wörter bei aktivem Reset. Die Regionsprüfung schlug fehl. Der [Track-Prozess in `cd_top.vhd`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/cd_top.vhd#L3079-L3183) nimmt den Upload nur im Zweig mit `reset = 0` an. Die Schreiblogik liegt außerhalb der Freigabe mit `ce`. Der folgende Ablauf funktionierte im [GHDL-Test](experiments/cd_probe.vhd).

1. Das Modul mit `SS_reset` und `reset` initialisieren. Für den Upload beide freigeben. Die Disc gilt als entfernt, der Deckel als geöffnet. Die Emulation mit `ce = 0` anhalten, den 1×-Takt laufen lassen.
2. Pro TOC-Wort die Adresse und die Daten setzen und `trackinfo_write` für einen Takt aktivieren. Im Test liegt ein Leertakt zwischen Schreibvorgängen. Nach Wort 399 die Region prüfen und den RAM-Schreibvorgang auslaufen lassen.
3. Disc einlegen, Deckel schließen, bei Kaltstart einen getrennten Reset auslösen und dann fortsetzen. Für die Systemintegration muss der Wrapper das mit [`reset_intern` und `ce`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/psx_top.vhd#L1397-L1448) koordinieren. Ein Wechsel bei laufendem Spiel ist ein eigener Testfall.

### Zwei Prüfungen mit demselben Image

Der [Vektorgenerator](experiments/make_cd_vector.py) erzeugt acht Mode-2-Sektoren, 150 Frames Stille und acht Audiosektoren. Zusammen mit dem ersten Vorlauf ergibt das 316 gespeicherte Frames. Die Testbench verwendet die vom PC-Konverter erzeugte TOC und die Sektordaten aus den errechneten SD-Blockfenstern.

| Test | Befehl und Ergebnis |
|---|---|
| 2×-Datenlesung | `Setmode 0x80`, `Setloc 00:02:00` und `ReadN`. Anforderungen für A = 150, 151 und 152. Zwei Sektoren über das Datenregister gelesen. **4.096 von 4.096 Bytes stimmen.** Zwischen Anforderung 151 und 152 liegen 225.792 Takte, entsprechend 150 Sektoren/s. |
| CDDA | `Play` mit Track-Parameter 02. Angefordert wurden A = 308, 309 und 310. **1.176 Stereo-Samplepaare** aus zwei Sektoren stimmen einschließlich Vorzeichen, Kanalreihenfolge und 768 Takten Abstand. |

[Protokoll](results/cd-probe.log) und [Build](experiments/build_cd.sh) betreffen `cd_top` und `cd_xa` mit simuliertem Sektorlieferanten und aktiviertem `INSTANTSEEK`. Die erste Anforderung nach einem Sprung hat andere Abstände als die folgenden. Die Testsektoren enthalten keine gültige Fehlerkorrektur. Die Prüfung umfasst weder SPU und SD-Karte noch einen BIOS-Start.

**Portierungshinweis** · [`positionInIndex`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/cd_top.vhd#L305) kann negativ sein. Für den [State-Export](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/cd_top.vhd#L2444-L2447) verwendet der Test `to_signed`, passend zum [Restore](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/cd_top.vhd#L2517). Simulationsspezifische Zweige für Dateiausgaben und abweichende Pregap-Offsets sind entfernt.

<!-- page 16 -->

## 3.6  Memory Cards und Savestates

### Zwei verschiedene Arten der Persistenz

[`joypad_mem.vhd`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/joypad_mem.vhd#L177-L237) bedient die Konsole mit 10-Bit-Blockadressen, 128 Nutzbytes je Block und XOR-Prüfsumme. Eine virtuelle Karte enthält 1.024 solcher Blöcke, also **131.072 Byte**. Beim [Schreiben](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/joypad_mem.vhd#L215-L232) startet die Übertragung in die SDRAM-Kopie direkt nach Byte 128. Die zurückgemeldete Prüfsumme bestätigt keine dauerhafte Speicherung. Die SD-Karte darf keine Antwortzeit für das serielle Protokoll vorgeben.

[`memcard.vhd`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/memcard.vhd#L116-L244) behandelt die Hintergrundkopie anders. Das Modul fordert eine Pause an und überträgt 128 Host-Blöcke à 1.024 Byte, pro Block 512 × 16 Bit. Für den Adapter gelten folgende Schritte.

1. Beim Mount Datei öffnen und exakt 128 KiB prüfen. Eine neue Karte mit definiertem Blankoformat initialisieren oder im BIOS formatieren. `mounted` und `available` entsprechend [`PSX.sv`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L610-L653) voneinander trennen. Die Karte erst nach vollständig geladener Kopie freigeben.
2. `rd` bzw. `wr` und die 7-Bit-LBA übernehmen. `ack` während des Transfers aktiv halten, die Pufferadressen 0…511 bedienen und nach Abschluss absenken. Im SD-Backend entsprechen einem Hostblock zwei 512-Byte-Blöcke. Schreib- und Leserichtung am Core beachten.
3. Bei [`memcard_changed`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/psx_top.vhd#L1997-L2017) ein eigenes Statusbit setzen. Das Original [löscht den internen Merker](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/memcard.vhd#L116-L129) bereits bei Beginn des Speicherns. Den Adapter erst nach bestätigtem Schreiben aller Blöcke und der Prüfsumme auf „gesichert“ setzen. Bei Fehlern den Merker erhalten, einen neuen Export durch Anpassung von `anyChangeBuf` ermöglichen und den Fehler anzeigen. Zwei Kopien mit Generation und Prüfsumme schützen die letzte gültige Fassung.

**[Gemeinsamer RTL-Test](experiments/card_probe.vhd)** · Die beiden Originalmodule laden 128 Host-Blöcke in ein RAM-Modell. Über `0x81` mit `0x52` und `0x57` werden die PSX-Blöcke 0 und 1.023 gelesen, geändert und erneut gelesen. Beim Export stimmen [alle 131.072 Byte](results/card-probe.log). Das Löschen des Merkers vor dem ersten Hostblock wurde im Test bestätigt. Den Dateizugriff ersetzt ein Testmodell.

### Snapshots erst nach stabilem Spielbetrieb

Die [Konfiguration](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L198-L203) nennt `0x3E000000` und `0x400000` Byte. Der [State-Manager](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/statemanager.vhd#L37-L40) verwendet 1.048.576 DWORDs je Slot. [`psx_top`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/psx_top.vhd#L2160-L2168) setzt die Basen für vier Host-Slots und acht Rewind-Slots auf logisch `0x3E000000` bzw. `0x38000000`. [Main_MiSTer](https://github.com/MiSTer-devel/Main_MiSTer/blob/d15d1b62918e266276cce354813200d3d3459f3e/user_io.cpp#L1898-L1947) verbindet Slots mit Dateien. [`savestates`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/savestates.vhd#L94-L122) erfasst unter anderem RAM, VRAM, SPU, CD-ROM und interne Register. Eine Memory Card bleibt separat persistent.

**Erstziel** · State- und Rewind-Auslöser sperren. Den [Resetpfad](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/savestates.vhd#L206-L224) erhalten. [`hps_ext`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/hps_ext.v#L34-L56) erzeugt aus Kommando 0x34 ein Lebenszeichen. [`hps_busy`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L868-L879) beeinflusst die [Wartephase](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/savestates.vhd#L513-L531). Bei späterer Aktivierung einen lokalen Abschluss mit Fehler und Timeout verwenden.

**Ausbaustufe** · CPU, DMA, GPU und CD an einem konsistenten Punkt anhalten, Schreibpuffer leeren, zunächst einen 4-MiB-Slot sichern. Datei mit Formatversion, Core-Build, BIOS- und Disc-Kennung sowie CRC versehen. Beim Laden alte CD-Tags und Audio-FIFO verwerfen, neu vorfüllen und erst danach fortsetzen. Kompatibilität mit alten MiSTer-Dateien gesondert nachweisen.

<!-- page 17 -->

<a id="s17"></a>

## 4.1  Bildausgabe über HDMI und VGA

Der [PSX-Ausgang](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/psx_mister.vhd#L158-L174) liefert RGB888, Synchronisation, Austastung, `video_ce` und Feldinformationen. Die [Pixeltakte](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu_videoout_async.vhd#L619-L647) entstehen mit Teilern 10/8/7/5/4 für 256/320/368/512/640 Pixel. Typische aktive Höhen sind 240 bzw. 256 Zeilen oder 480i bzw. 512i. Die [programmierbaren Anzeigefenster](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu_videoout_async.vhd#L465-L495) können davon abweichen. M2M [bildet DE aus den Austastsignalen](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/av_pipeline/digital_pipeline.vhd#L320-L327). Die [positiven HS-/VS-Impulse](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu_videoout_async.vhd#L872-L904) müssen vollständig darin liegen.

Ein VRAM-Wort enthält RGB555 und ein Maskenbit. Für gepacktes 24-Bit-Material liest die [Zeilenlogik](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu_videoout.vhd#L326-L349) die 1,5-fache Datenmenge. Diese Ausgabe funktioniert auch bei abgeschaltetem `render24`.

Für **HDMI** führt der [R6-Top](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/top_mega65-r6.vhd#L40-L54) TMDS aus dem FPGA zu U10, einem PTN3363BSMP wie auf R4/R5. [R3](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/top_mega65-r3.vhd#L40-L56) nennt TPD12S016PWR. [`vga_to_hdmi`](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/av_pipeline/digital_pipeline.vhd#L490-L531) übernimmt die HDMI-Aufbereitung. Der angenommene ADV7511 entfällt. Der [ADV7125 an U3](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/top_mega65-r6.vhd#L29-L36) ist der analoge RGB-DAC.

### Welche Anpassungen erforderlich sind

| Thema | Befund und vorgeschlagene Lösung |
|---|---|
| HDMI-Scaler | [ASCal](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/av_pipeline/digital_pipeline.vhd#L293-L327) ist auf `INTER=false`, `i_fl=0` und `DOWNSCALE=false` gesetzt. IHRES 1024 und OHRES 2048 genügen horizontal. [Automatische Messung](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/av_pipeline/digital_pipeline.vhd#L366-L378) beibehalten, auf 720p50 bzw. 720p60 mit [960 × 720 im 4:3-Fenster](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/av_pipeline/digital_pipeline.vhd#L201-L223) skalieren. |
| Interlace | [Asynchroner](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu_videoout_async.vhd#L593-L604) und [synchroner](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/gpu_videoout_sync.vhd#L271-L279) Ausgang liefern Feldinformation. Modusbits und Feldfolge gemeinsam erfassen. Zuerst jedes Halbbild vertikal skalieren (Bob). Das erhält Bewegung, kann aber flimmern. |
| Moduswechsel | Breite, Feldmodus, Farbtiefe und Region bei VBlank übernehmen. Unvollständige Zeilen verwerfen. Nach zwei stabilen Feldern Scaler und Overlay freigeben. Solange die Ausgabefrequenz gleich bleibt, den HDMI-Takt beibehalten. |
| VGA | Der [Analogpfad](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/av_pipeline/analog_pipeline.vhd#L125-L187) hat einen separaten Scandoubler. RGB, HS/VS, Blank und Overlay-CE taktrichtig zuführen. 15 kHz nur für geeignete Monitore, sonst auf etwa 31 kHz verdoppeln. Für 640 Pixel ist die [Vier-Takte-Bedingung](https://github.com/sy2002/MiSTer2MEGA65/wiki/Video-Pipeline) mit Teiler 4 gerade erfüllt. |

### Takt des Mixers und des Overlays

Im [Original](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L1363-L1395) ist `CLK_VIDEO = clk_vid`. Im [M2M-Wrapper](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/CORE/vhdl/mega65.vhd#L315-L326) `video_clk_o` und den Video-Reset auf diese Domäne legen, `video_ce_o` mit dem nativen Pixelimpuls treiben. Das [derzeit offene CE_PIXEL](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/av_pipeline/analog_pipeline.vhd#L134-L157) des Mixers gibt den [tatsächlichen Ausgabetakt](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/controllers/MiSTer/video_mixer.sv#L174-L222) frei. Für das Overlay passend zu den registrierten RGB-Daten verzögern. Das vermeidet einen starren Halbteiler bei 5 oder 7 Takten pro Pixel.

Im [Spaltentest](experiments/vga_tb.sv) mit dem M2M-Mixer bestanden [alle fünf Breiten](results/vga-probe.csv) jeweils 11 direkte und 22 verdoppelte Zeilen fehlerfrei. Gemessen wurde nach einem verkürzten Vorlauf mit synthetischen Signalen. Vor dem [768-Pixel-Zeilenpuffer](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/controllers/MiSTer/video_mixer.sv#L13-L32) die Breite begrenzen. Änderungen im laufenden Bild und die reale OSD-Phase bleiben zu testen.

<!-- page 18 -->

## 4.2  Bildpuffer und Audiointegration

### Speicher für den Scaler begrenzen

Der [M2M-Scaler](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/av_pipeline/digital_pipeline.vhd#L293-L315) dimensioniert eine Seite statisch auf die nächste Zweierpotenz von `G_VGA_DX × G_VGA_DY × 3`. Die effektive Zeilenlänge wird auf 128 Byte gerundet. Die tatsächlich gewählten Maximalwerte sind maßgeblich. Automatische Bildmessung ändert die kompilierte Speichergrenze nicht.

| Maximales Eingabebild | RGB888 je Seite | Gerundete Seite | Drei Seiten |
|---|---:|---:|---:|
| 640 × 256 | 491.520 B | 512 KiB | 1,5 MiB |
| 640 × 512 | 983.040 B | 1 MiB | 3 MiB |
| 720 × 576, M2M-Vorgabe | 1.244.160 B | 2 MiB | **6 MiB** |

Für das Erstziel 640 × 512 als logische VGA-Fläche und ein kleineres Feld als digitale Quelle prüfen. Die Parameter für OSD, Crop und Scaler gegebenenfalls entkoppeln. Drei Seiten sind nur innerhalb der reservierten Region zulässig. Ein Assert muss den **gepaddeten** Zeilenbedarf und die Anzahl der Seiten prüfen. [AExp](https://github.com/sy2002/AExp/blob/1bd608c3cc0d80d8f215b7948b7fdb05f7e4f71f/CORE/vhdl/globals.vhd#L121-L128) schaltet Triple Buffering aus.

Die Simulation ergibt rund 59,82 progressive Bilder bzw. 60,05 Halbbilder pro Sekunde. Eine feste [720p60-Ausgabe](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/av_pipeline/video_modes_pkg.vhd#L147-L164) benötigt daher gelegentlich ein wiederholtes oder ausgelassenes vollständiges Bild. Die [59,94-Hz-Option](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/av_pipeline/video_modes_pkg.vhd#L191-L197) bezeichnet 720 × 480. Später Weave nur mit korrekter Feldreihenfolge und Bewegungsprüfung freigeben. Zwei gelesene Felder je Ausgabe statt eines erhöhen den 640er Scaler-Ansatz von 55,30 auf 82,94 MB/s.

### SPU mit 44,1 kHz an den 48-kHz-Pfad anbinden

[`spu.vhd`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/spu.vhd#L1458-L1501) erzeugt nominal alle 768 Takte ein Stereo-Sample. 33.868.800 / 768 = 44.100 Hz. [CDDA und XA](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/cd_top.vhd#L2986-L3059) laufen über [`cd_xa`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/cd_xa.vhd#L422-L444) und werden [in der SPU gemischt](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/spu.vhd#L1969-L1980). Ein zusätzlicher CD-Kanal im Framework würde das Signal verdoppeln.

1. Nach den [Ausgabeschritten 2 und 3](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/spu.vhd#L2344-L2371) im Folgetakt ein gültiges Paar markieren, L/R gemeinsam als signed 16 Bit übernehmen. Sample-Strobes auch bei identischen Werten erzeugen. SPU-Timeouts gesondert zählen.
2. Anstelle der reinen [Stabilitätsübertragung](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/framework.vhd#L761-L775) eine Stereo-FIFO zur 12,288-MHz-Domäne einsetzen. Polyphasen-Tiefpass mit nominal 160/147, Phasenschritt nach tatsächlichem Eingangstakt und langsamer Füllstandsregelung. Bei Pause ausblenden und vor Neustart vorfüllen.
3. Vor [Mute und Filter](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/av_pipeline/av_pipeline.vhd#L312-L357) einspeisen. [HDMI](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/av_pipeline/digital_pipeline.vhd#L490-L519) erwartet 48 kHz, ebenso der [R6-DAC](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/top_mega65-r6.vhd#L83-L92). [R3](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/top_mega65-r3.vhd#L400-L412) nutzt PDM für die Klinke. Mit Links-/Rechts-Impulsen, 1-kHz-Ton und 30 Minuten CDDA auf Kanalversatz, Drift und Aussetzer prüfen.

<!-- page 18a -->

## 4.3  Prototyp der Abtastratenwandlung

Die M2M-Vorlage erwartet [zwei vorzeichenbehaftete 16-Bit-Kanäle](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/CORE/vhdl/main.vhd#L41-L43). Der [Verilog-Versuch](experiments/audio_fir.v) berechnet für das exakte Verhältnis 44.100 zu 48.000 Hz jedes Ausgabepaar aus vergangenen Eingangswerten. Beide Kanäle teilen sich einen Multiplizierer. Bei 12,288 MHz stehen **256 Takte je Stereo-Ausgabepaar** bereit.

### Berechnung und Ressourcen

Für Ausgangspaar m ist `n = floor(147 × m / 160)` der neueste Eingangsindex. Der Rest `p = (147 × m) mod 160` bestimmt die Filterphase. Der [Generator](experiments/audio_vectors.py) normalisiert jede der 160 Phasen auf Verstärkung eins für Gleichspannung. Die Koeffizienten sind 18 Bit breit und mit 2¹⁷ skaliert. Pro Kanal werden die Produkte mit 40 Bit summiert, gerundet und auf signed 16 Bit begrenzt.

| Merkmal | [Kurze Variante](results/audio-fir-64.json) | [Lange Variante](results/audio-fir-112.json) |
|---|---:|---:|
| Koeffizienten pro Phase | 64 | 112 |
| Grenzfrequenz des idealen Tiefpasses vor Fensterung | 20.286 Hz | 20.900 Hz |
| Filterverzögerung | 32 Samples ≈ 0,73 ms | 56 Samples ≈ 1,27 ms |
| Rechenlatenz / verbleibende Takte | 130 / 126 | 226 / 30 |
| Pegel bei 20 kHz über alle Phasen | ca. −3,49 dB | ca. −0,03 dB |
| LUT1…6 / FF / DSP48E1 | 272 / 201 / 1 | 330 / 174 / 1 |
| RAMB36 + RAMB18 | 5 + 0 | 9 + 1 |

**Empfehlung** · Die lange Variante nutzt die freie Rechenzeit für eine geringere Dämpfung am oberen Ende des Hörbereichs. Der angegebene Pegel ist aus den quantisierten Koeffizienten der einzelnen Phasen berechnet. Für die gesamte Abtastratenwandlung bleiben Spiegelfrequenzen und Verzerrungen separat zu messen.

### Was im Test enthalten ist

Die [Testbench](experiments/audio_fir_tb.sv) prüft fehlenden Eingang, Kanalimpulse, Vollaussteuerung, positive und negative Sättigung sowie Testtöne mit 1 und 11 kHz. In [beiden](results/audio-64.log) [Läufen](results/audio-112.log) stimmen **4.800 Ausgabepaare aus 4.410 Eingangspaaren** bitgenau mit der Python-Referenz überein. Das sind 100 ms Testsignal. Die Anzahl der Takte ist simuliert. Die Taktfrequenz wurde noch nicht nach Routing geprüft.

Der Baustein erwartet einen externen FIFO, dessen erstes Wort vor dem Lesepuls bereitsteht. Die Eingangsseite, das Stummschalten und die Nachregelung bei Frequenzabweichung sind offen. Bei der einfachen MMCM-Variante aus Abschnitt 1.3 wären nach 30 Minuten etwa 10.914 zusätzliche Eingangspaare aufgelaufen. Dafür braucht der Phasenakkumulator einen feineren, nachführbaren Schritt.

<!-- page 19 -->

<a id="s19"></a>

## 5  Controller und Eingabegeräte

[`joypad.vhd`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/joypad.vhd#L398-L514) verbindet ein Pad-Protokoll und zwei Karteninstanzen. [`joypad_pad`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/joypad_pad.vhd#L486-L548) beantwortet unter anderem den Poll-Befehl 0x42 mit der passenden Kennung für Digital (0x41), Analog (0x73) und Konfigurationsmodus (0xF3). DualShock hat eigene Zustände für Analogmodus, Modussperre und [Rumble-Konfiguration](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/joypad_pad.vhd#L1282-L1304). Die Karte antwortet über [`joypad_mem`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/joypad_mem.vhd#L177-L237) am jeweiligen Port.

### Vorgeschlagene Tastenbelegung

M2M reicht [Tastennummern 0…79 und aktive Low-Signale](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/CORE/vhdl/mega65.vhd#L128-L162) durch. Die 80-Bit-Matrix je Scan aktualisieren und invertiert weitergeben an [`Key*`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/psx_mister.vhd#L174-L230). Die Nummern folgen der [M2M-Tabelle](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/CORE/vhdl/keyboard.vhd#L42-L115).

| PS1-Funktion | MEGA65-Tasten und Scan-Nummern | Alternative |
|---|---|---|
| Hoch / links / runter / rechts | W 9 / A 10 / S 13 / D 18 | Joystick-Richtungen |
| Dreieck / Quadrat / Kreuz / Kreis | I 33 / J 34 / K 37 / L 42 | Feuer auf Kreuz |
| L1 / R1 · L2 / R2 | Q 62 / E 14 · 1 56 / 3 8 | Adapter mit mehreren Tasten |
| Start / Select | Return 1 / Leertaste 60 | Optional per Adapter |
| L3 / R3 · Analogmodus | N 39 / M 36 · T 22 als Flanke | Nur im DualShock-Profil |

Für **digitale Pads** `PadPortEnable1/2` und `PadPortDigital1/2` setzen. Gegenrichtungen neutralisieren, bei geöffnetem Menü die PSX-Tasten als losgelassen melden und die übrigen Padtasten auf null legen. Port 2 erhält dieselbe Joystick-Logik. Wegen der Kopplung von Joystick 2 und Cartridge-Port auf R5/R6 [`cart_en_o` aktiviert lassen](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/CORE/vhdl/mega65.vhd#L269-L281) und unbenutzte Treiber hochohmig halten.

Für **DualShock** im zweiten Profil `PadPortDS1/2` wählen und [`ToggleDS`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L813-L819) als Impuls liefern. Beide Sticks mit Totzone und Zentrum 0 auf signed 8 Bit normieren. [Die Pad-Logik](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/joypad_pad.vhd#L247-L264) erhöht den Ausschlag bereits um ein Achtel. Den Offset 128 erst dort addieren. Rumble nur an unterstützte Geräte senden.

Der [RTL-Test](experiments/pad_probe.vhd) bestätigt [beide digitalen Ports](results/pad-probe.log), Analogwechsel, Sperre und Rumble. Die Achsen kommen als RX, RY, LX, LY zurück. Aus −128, 127, −64 und 32 wird `00 FF 38 A4`.

Ein **DB9-Adapter** kann Richtungen und Feuer als Kontakte emulieren. Für alle Tasten und vier Achsen bietet sich ein externer Mikrocontroller als USB-Host mit SPI-Berichten über Pmod an. Alternativ die [SNAC-Signale](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L1654-L1666) für originale Pads herausführen. [Pmod ist ab Werk im Top deaktiviert](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/top_mega65-r6.vhd#L548-L555). Richtung, Pegelanpassung, Pull-ups und getrennte Motorversorgung am Schaltplan prüfen. Für virtuelle Karten bei echtem Pad den [0x81-Pfad](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/joypad.vhd#L564-L572) getrennt testen.

**Vorschlag für Pmod** · Das FPGA fragt den Adapter beispielsweise mit 1 MHz SPI alle 1 ms ab. Ein Bericht von zehn Byte dauert 80 µs. Er enthält Kennung, Sequenznummer, 16 Tastenbits nach [MiSTer-Reihenfolge](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/PSX.sv#L1088-L1103), LX, LY, RX, RY, Status und CRC-8. Port 1 belegt jeweils Bit 0 des Zielvektors, Port 2 Bit 1. Nach 20 ms ohne gültigen Bericht alle Tasten und Achsen neutral melden. Die [Rumble-Ausgänge](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/psx_mister.vhd#L240-L243) im Rückkanal übertragen.

<!-- page 20 -->

<a id="s20"></a>

## 6.1  Die drei größten technischen Risiken

### 1 · Speicherantworten kommen zu spät

**Auswirkung** · GPU-Stillstände, verpasste Bildzeilen, CPU-/DMA-Blockaden oder abweichende Spielgeschwindigkeit trotz ausreichender durchschnittlicher Datenrate. Im direkten Texturtest genügen 16 zusätzliche Takte, um rund 4,54 ms zu verlieren.

**Gegenmaßnahme** · R6 mit getrennter Belegung aufbauen. Die echten Cache- und DMA-Signale nachbilden, Texturantworten priorisieren, Schreibzugriffe bündeln, Kollisionen prüfen und Refresh zentral planen. Wenn die Latenz nicht genügt, zuerst den 8-Byte-Texturpfad mit einem kleinen kohärenten Cache oder begrenztem Vorladen beschleunigen.

**Entscheidungstest** · Auf dem Board Requests je Klasse, Bytes, Wartezeiten als Median/99. Perzentil/Maximum, Refresh-Verzug und verpasste Zeilen zählen. Den gemischten Fall mit aktivem Scanout und konkurrierender CPU mindestens 30 Minuten ohne Überlauf, Datenfehler oder Bildverlust im Eingabepfad ausführen. Für die Texturprobe 4,54 ms anstreben. Das Zeitmodell erreicht 4,69 ms. Über 6,80 ms den Speicherpfad vor weiteren Features überarbeiten. Diese Zeiten sind Projektziele aus der Sensitivitätsmessung.

### 2 · Abweichende RAM-Semantik und Timing nach dem FPGA-Wechsel

**Auswirkung** · Ein Takt zusätzlicher Leselatenz, fehlerhaftes Byte-Enable oder eine ungesicherte Taktgrenze kann seltene CPU-, GPU- und SPU-Fehler verursachen. Die isolierten Synthesen lassen die Gesamtplatzierung und den Taktabschluss offen.

**Gegenmaßnahme** · Einheiten für verteiltes RAM, gemischtbreite Speicher und FIFO-Fallthrough separat prüfen. Dieselben Grenzfälle mit Referenzmodell und Vivado-Simulation einschließlich Reset, Schreibdurchgriff und gesperrtem Port ausführen. Bildmoduswechsel, ungerade Halbbilder und Audio-Handshakes gezielt belasten.

**Entscheidungstest** · Nach Routing WNS und WHS mindestens 0 ns, TNS und THS gleich null, alle relevanten Takte und I/O-Pfade erfasst und keine ungeklärten kritischen CDC-Meldungen. Zusätzlich Speicher-Stresstest auf der realen Platine, BIOS-Kaltstarts und deterministische CPU-/GPU-Vergleiche.

### 3 · SD-Latenz, Disc-Semantik und Persistenz

**Auswirkung** · Ein falscher Adressversatz verhindert den Boot. Langsame Karten oder gleichzeitige Schreibvorgänge verursachen CDDA-Aussetzer. Fehler beim Kartenwechsel können Spielstände gefährden.

**Gegenmaßnahme** · Vorberechnete TOC, geprüfte Dateibereiche, DMA, 32-Sektoren-Ring und Versionskennung je Mount. Schreibvorgänge mit dem Leser koordinieren und zwei gesicherte Kartenkopien halten.

**Entscheidungstest** · Bei 2× und halbvollem Ring muss der erste neue gültige Sektor innerhalb der verbleibenden 106,7 ms eintreffen. Als Ziel unter 80 ms wählen. Drei SD-Karten mit langen sequentiellen Läufen, Sprüngen, Trackwechsel, künstlichen Verzögerungen und abgebrochenem Speichern prüfen. Fehler müssen sichtbar sein, die letzte gültige Karte muss lesbar bleiben.

<!-- page 21 -->

## 6.2  Vom Testaufbau zum ersten Spiel

**Planungsannahme** · Eine erfahrene FPGA-Entwicklungskraft in Vollzeit mit Zugriff auf Vivado, mindestens ein R6-Board, Messmittel und bekannte Testmedien. Die Zeitspannen sind Aufwandsschätzungen in Personenwochen (PW) für einen Prototyp. Sie setzen wiederverwendbare M2M-Builds voraus.

| Schritt | PW | Lieferobjekt und überprüfbares Ende |
|---|---:|---|
| M0 · Referenz | 1–2 | M2M-Demo auf R6 bauen. VGA/HDMI, SD und Tasten prüfen. Referenz-ROM, BIOS-Prüfsumme, GP0-Testvektoren und Messzähler festlegen. |
| M1 · RTL und Takte | 3–5 | `psx_mister` als Vivado-Subsystem, Intel-RAMs und PLLs ersetzt. RAM-/FIFO-Tests bestehen. Vollständiger Ressourcenbericht und erste Timing-Analyse mit Framework. |
| M2 · Speicher | 5–8 | SDRAM zunächst 100 MHz, danach CL3 und höhere Taktraten. Datenmuster, Adressgrenzen, DQM, Refresh und Mischung aus CPU, GPU und DMA bestehen. SPU-BRAM an die bestehende Schnittstelle anbinden. |
| M3 · BIOS | 2–4 | Ein 512-KiB-BIOS von SD laden, lesen und prüfen. [Resetvektor `0xBFC00000`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/cpu.vhd#L2747-L2757) beobachten. Ohne Disc und Fastboot mit einfachem VGA-Pfad und Tastatur bis ins BIOS-Menü starten. 20 Kaltstarts ohne Bus-Timeout. |
| M4 · Bild, Ton und Pad | 3–5 | Digitales Pad, stereo abgetastete SPU, 240p/480i-Wechsel mit stabiler Ausgabe. Kleines selbst erstelltes EXE kann DMA, GTE und GPU unabhängig vom CD-Pfad testen. |
| M5 · Disc-Pfad | 4–6 | QNICE-Mount, TOC-Upload, Block-DMA, Sektor-Ring und Kartenkopie. Sektor 150, Daten ab ISO-Volume-Descriptor bei 166, Dateiende und Zufallssprünge bytegleich zum PC. |
| M6 · Erstes Spiel | 2–4 | Vorbereitetes, zum BIOS passendes Einzeltrack-Spiel im Mode-2-Format von SD über den normalen BIOS-CD-Boot laden. Titelbild, steuerbare Spielszene, Nachladen, Audio und erneuter Start mit gespeichertem Spielstand. |

**Gesamt bis M6** · 20–34 PW, also grob fünf bis acht Vollzeitmonate. Ein erster BIOS-Boot liegt nach etwa 11–19 PW. Die größte Unsicherheit ist M2. Ein grundlegender Umbau des Speicherpfads kann die Spanne überschreiten. Bei fehlender Hardware lässt sich kein Board-Meilenstein abnehmen.

### Was nach dem ersten Spiel folgt

Für eine breitere Freigabe weitere 6–12 PW als erste Planungsreserve vorsehen. PAL und NTSC, 24-Bit-FMV, Mixed Mode, CDDA, XA, zweiter Spieler, DualShock, fragmentierte Images und R4/R5 getrennt prüfen. R3-Experimente, Rewind und Kompatibilität mit fremden Savestates getrennt schätzen.

Die [Fehleranzeigen des Originals](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/README.md#L122-L135) im M2M-Diagnosemenü sichtbar machen. Besonders aussagekräftig sind E9 für GPU-FIFO-Überlauf, EA für SPU-Timeout, EB für DMA-/CPU-Blockade und ED für ausbleibende Busantwort oder fehlendes BIOS.

<!-- page 22 -->

<a id="s22"></a>

## Anhang · Quellen und Reproduzierbarkeit

### Fixierte Quellstände

Die verlinkten Codezeilen beziehen sich auf die folgenden Commit-Stände. Die Kurzkennungen verweisen jeweils auf den vollständigen Git-Stand.

| Quelle | Commit und Datum | Funktion in der Untersuchung |
|---|---|---|
| PSX_MiSTer | [94c0dec6 · 06.12.2026](https://github.com/MiSTer-devel/PSX_MiSTer/tree/94c0dec69e6c062b0790851d1ea0e68974f80726) | Ausgangs-RTL, Quartus-Projekt, Simulations-RAMs |
| Main_MiSTer | [d15d1b62 · 15.12.2026](https://github.com/MiSTer-devel/Main_MiSTer/tree/d15d1b62918e266276cce354813200d3d3459f3e) | ARM-Seite für CD, TOC und Speicherung |
| MiSTer2MEGA65 | [7096eea2 · 22.09.2026](https://github.com/sy2002/MiSTer2MEGA65/tree/7096eea23c72f0538783e0c6087b0ca4a0f607bd) | Framework, Board-Top-Levels, AV und HyperRAM |
| QNICE-FPGA | [2eb27dd5 · 03.02.2024](https://github.com/sy2002/QNICE-FPGA/tree/2eb27dd58967dd95ffdce15304eb5b7143f14d4d) | Vom Framework festgelegtes Submodul |
| MEGA65-Core | [6c7cae53 · 11.12.2026](https://github.com/MEGA65/mega65-core/tree/6c7cae53a41e229df7ab3e75b0313debf3ebc6ee) | R6-Board-Anbindung und SDRAM-Referenz |
| AExp | [1bd608c3 · 14.11.2026](https://github.com/sy2002/AExp/tree/1bd608c3cc0d80d8f215b7948b7fdb05f7e4f71f) | Amiga-Port, HyperRAM- und Scaler-Layout |

### Was die Experimente nachweisen

- **Quartus** · Originales Top `sys_top`, Cyclone V, Version 17.0.2 Lite. Seed 1, zwei parallele Prozessoren und unverändertes RTL. [Synthese](results/quartus-map.txt) und [Fitter](results/quartus-fit.txt) zählen DSPs unterschiedlich. Maßgeblich sind die 112 platzierten Blöcke. Der Lauf verfehlt zwei Zeitvorgaben (Abschnitt 1.1).
- **XC7** · [OSS CAD Suite vom 15.12.2026](https://github.com/YosysHQ/oss-cad-suite-build/releases/tag/2026-12-15) mit GHDL und Yosys 0.72+2. Der Import passt unter anderem Integergrenzen, Divisions-Records, Simulationsexporte und die Auswahl der Rumble-Bytes an. 23 Dual-Port-RAM-Varianten werden durch inferierbare Modelle ersetzt. Die resultierenden Netze bestehen die Strukturprüfung. Logische Äquivalenz und physikalisches Timing sind damit offen.
- **GPU** · Separater GHDL-Lauf mit Upstream-Simulations-RAMs. Debugdateien ausgeschaltet, Wertebereiche explizit gemacht, zwei 9-Bit-Überläufe im Blanking modulo 512 definiert. Ein passiver Beobachter misst die Dauer der Zeilenabrufe. Die 40 Protokolle unter `results/gpu-traces/` lassen sich ohne FPGA-Werkzeuge mit [run_gpu.py](experiments/run_gpu.py) und [run_sdr.py](experiments/run_sdr.py) neu auswerten. Die Versuche sind kein freigegebener Port.
- **HyperRAM und lokale Puffer** · Der originale Controller läuft mit modellierten Empfangsdaten. Die neuen Speicher wurden einzeln simuliert und zusätzlich mit dem reduzierten Profil synthetisiert. Ein Systemtest der gemeinsamen Schaltung fehlt.

Die lokalen Verweise führen in der PDF hierher. Im Markdown öffnen sie die jeweilige Datei. Die [Begleitdatei README.md](README.md) beschreibt Werkzeuge, Aufrufe und Grenzen. Unter `results/` liegen Rohwerte und Rechenmodelle, unter `experiments/` die Testaufbauten und unter `tools/` Konverter und Bandbreitenrechnung. Die [PSX-Spezifikation zur GPU](https://psx-spx.consoledev.net/graphicsprocessingunitgpu/) und die [Speicherbelegung der Konsole](https://psx-spx.consoledev.net/memorymap/) dienen als unabhängige Gegenprobe für Sollverhalten und Adressen.

