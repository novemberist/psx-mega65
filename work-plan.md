<!-- page overview -->

# Arbeitsplan für den PSX-Port

**MEGA65 R6 · XC7A200T · Vom Speichertest bis zum ersten Spiel · 16. Dezember 2026**

## Zuerst den Speicherpfad auf dem R6 messen

> **Für den Einstieg 5–10 Personentage einplanen.** Spätestens am zehnten Arbeitstag die Messwerte bewerten oder die technische Hürde und den nächsten Versuch festhalten. Über die Portierung des Gesamtsystems entscheiden wir nach B.

| Stufe und Ergebnis | Zusätzlich | Ab Start | Vollzeit ab Start |
|---|---:|---:|---:|
| [A · SDRAM auf dem Board](#stage-a) | 5–10 PT | 5–10 PT | 1–2 Wochen |
| [B · PSX-GPU mit Bildausgabe](#stage-b) | 15–20 PT | 20–30 PT | 4–6 Wochen |
| [C · Interaktives BIOS-Menü](#stage-c) | 35–65 PT | 55–95 PT | 11–19 Wochen |
| [D · Erstes Spiel von SD](#stage-d) | 45–75 PT | 100–170 PT | 20–34 Wochen |

Ein Personentag (PT) entspricht acht Stunden. Die Schätzung gilt für eine erfahrene FPGA-Fachkraft mit fünf PT pro Woche und verfügbarer Hardware. Lieferzeiten, Wartezeiten auf externe Tests und grundlegende Neuentwicklungen sind separat zu bewerten. Die Aufwände für A und B sind im Gesamtplan der [Machbarkeitsstudie, Abschnitt 6.2](feasibility-study.md#s20) enthalten.

### Welche Entscheidung ermöglicht jede Stufe?

- **A** prüft am echten Speicher, ob kurze Zugriffe und längere Datenübertragungen gleichzeitig funktionieren. Bleibt die Datenintegrität ungeklärt, hat die Fehlersuche Vorrang.
- **B** verbindet die originale GPU mit diesem Speicherpfad. Erst hier zeigt sich, ob Zeichnen und Bildausgabe bei konkurrierender Last ihre Zeitvorgaben einhalten.
- **C** ersetzt den Lastgenerator durch CPU und DMA. Ein reproduzierbarer Kaltstart bis ins BIOS weist das Zusammenspiel der Teilsysteme nach.
- **D** schließt den Weg von der SD-Karte bis zum steuerbaren Spiel einschließlich Ton und dauerhaft gespeichertem Spielstand.

### Vereinbarter Umfang

R6 zuerst. Hauptspeicher und VRAM teilen sich das SDRAM. Der HDMI-Scaler nutzt HyperRAM, SPU und CD-Puffer nutzen Block-RAM. Für die Bedienung genügt zunächst die MEGA65-Tastatur. Die Schnittstelle für einen späteren Community-Adapter bleibt offen.

**Stand zu Beginn** · Die vorhandenen RTL-Versuche und Synthesen liefern Referenzwerte. Alle Hardwareabnahmen sind offen. Die [Arbeitsmappe](work-plan.xlsx) enthält die Arbeitspakete, die Messblätter für A und B sowie ein Entscheidungsprotokoll.

<!-- page stage-a -->

<a id="stage-a"></a>

## A · SDRAM auf dem R6 in Betrieb nehmen

**5–10 PT · 40–80 Stunden · Erste Entscheidung über den Speicherpfad**

**Start mit A1** · Benötigt werden ein R6 mit dokumentierter Boardrevision, Vivado für den XC7A200T, ein Weg zum Laden des Test-Bitstreams und ein Messkanal über UART oder den integrierten Logikanalysator (ILA). Die [lokalen Tests und Quellstände](README.md) liefern den Ausgangspunkt. BIOS und Spielmedien können bis C bzw. D warten.

| ID | Arbeitspaket und prüfbares Ergebnis | PT |
|---|---|---:|
| A1 | **Referenzaufbau.** Die lokalen Tests ausführen. Unveränderte M2M-Demo für R6 bauen und laden. Bild und Diagnosekanal prüfen. Quellstände, Vivado-Version, Board-ID und reproduzierbaren Build-Aufruf festhalten. | 1–2 |
| A2 | **SDRAM-Anbindung.** Ruhende U44-Signale der Vorlage ersetzen. Initialisierung, Takterzeugung, Lesephase, Refresh und BL4-Transfers aus der MEGA65-Referenz ableiten. Bei 100 MHz ein bekanntes Muster schreiben und zurücklesen. | 1–2 |
| A3 | **Datenintegrität.** Alle vier Bänke mit Adressmustern, invertierten Werten und reproduzierbaren Zufallsdaten prüfen. Übergänge an 2-KiB-Zeilen und Bankgrenzen sowie alle 256 Schreibmasken eines 64-Bit-Worts testen. Erste Fehleradresse samt Soll- und Istwert sichern. | 1–2 |
| A4 | **Konkurrierende Zugriffe.** Zwei synthetische Quellen für CPU und VRAM an einen einfachen Arbiter anschließen. Wartezeiten, Nutzbytes, Warteschlangen, Schreibmasken und Refresh messen. Einen absichtlich falschen Vergleichswert als Gegenprobe erkennen. | 1–2 |
| A5 | **Messreihe und Entscheidung.** Nach 100 MHz auch 133 und nach Möglichkeit 162 MHz mit CL3 prüfen. Für jeden Takt die Zeitvorgaben neu berechnen. Geeigneten Arbeitspunkt im Dauertest bestätigen und den [Entscheid für B](#test-a) begründen. | 1–2 |

### Was wir übernehmen können

Die [R6-Vorlage](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/vhdl/top_mega65-r6.vhd#L557-L567) und die [R6-Pinbelegung](https://github.com/sy2002/MiSTer2MEGA65/blob/7096eea23c72f0538783e0c6087b0ca4a0f607bd/M2M/MEGA65-R6.xdc#L321-L364) sind der Einstieg. Im MEGA65-Core sind [Takterzeugung und Board-Anschluss](https://github.com/MEGA65/mega65-core/blob/6c7cae53a41e229df7ab3e75b0313debf3ebc6ee/src/vhdl/mega65r6.vhdl#L890-L952) sowie [CL3 und BL4](https://github.com/MEGA65/mega65-core/blob/6c7cae53a41e229df7ab3e75b0313debf3ebc6ee/src/vhdl/sdram_controller.vhdl#L460-L475) wiederverwendbare Vorlagen. Für die Messung den Byte-Cache umgehen und die physischen Transfers direkt beobachten.

**Zwischenstand an Tag 5** · Sind die 100-MHz-Zugriffe fehlerfrei und die Zähler plausibel, folgt die Mischlast. Andernfalls zuerst Datenrichtung, Abtastphase und DQM isolieren. Fehlende Hardware als offenen Nachweis ausweisen. Falls die Referenz einen vollständigen Neubau erfordert, Aufwand vor B neu schätzen.

**Ergebnisordner** · Je Lauf unter `runs/<build-id>/<run-id>/` den Build-Aufruf, Bitstream-Prüfsumme, Taktparameter, XDC, Timing- und CDC-Berichte, Rohzähler und das Testmuster mit Startwert ablegen. Simulation und R6-Messung getrennt kennzeichnen.

<!-- page test-a -->

<a id="test-a"></a>

## A · Messprogramm und Freigabe für B

Für die erste Messreihe genügen zwei Lastgeneratoren. Bank 0 bedient die CPU, Bank 1 den VRAM. Die Adressfolge folgt dem [Adressmodell](tools/memory_map.py). Die folgenden synthetischen Profile nähern die Lasten der [Bandbreitenrechnung](results/bandwidth.csv) an. Die bisherige [SDRAM-Simulation](experiments/sdr_service.vhd) liefert nur die zeitliche Referenz.

### Reproduzierbare Last je Millisekunde

| Anforderung | M · Gemischt | S · Stress |
|---|---:|---:|
| CPU-Gruppen zu je 32 Byte | 1.000 | 1.500 |
| VRAM-Lesen, 8 Byte je Zugriff | 1.440 | 2.592 |
| VRAM-Lesen, 64 Byte je Abschnitt | 288 | 864 |
| VRAM-Schreiben, 64 Byte je Abschnitt | 578 | 720 |
| CPU + VRAM in MB/s | 32 + 66,944 | 48 + 122,112 |
| **Gesamte Nutzlast** | **98,944 MB/s** | **170,112 MB/s** |

Eine CPU-Gruppe liest einmal 16 und zweimal 4 Byte, danach schreibt sie zweimal 4 Byte. Die CPU wechselt nach acht Aufträgen die Zeile. Im VRAM liegen kurze Lesezugriffe und längere Schreibfolgen zunächst in getrennten Bereichen. Lesezugriffe direkt nach überlappenden Schreibvorgängen separat in A3 testen.

**Zählweise** · Aufträge jeder Klasse gleichmäßig über die Millisekunde verteilen. Bei Rückstau weiterzählen. Für den Durchsatz ausschließlich abgeschlossene Nutzbytes werten. Physische Füllbytes getrennt erfassen. Für die 8-Byte-Lesezeit vom ersten Angebot bis zum vollständigen Datenwort alle Wartezeiten einschließen. Mittelwert, Median, 99. Perzentil und Maximum protokollieren.

### So fällt die Entscheidung

1. **Grundprüfung** · Für jeden Takt zuerst A3 und je einen kurzen M- und S-Lauf durchführen. Nur mit fehlerfreiem Speicher und gültigen Zeitvorgaben auf einen höheren Takt wechseln. Bei 100 MHz mit CL3 beginnen. Auch 133 MHz können genügen.
2. **Dauerlauf** · M am ausgewählten Arbeitspunkt 30 Minuten kontinuierlich anbieten. Je Klasse mindestens 99 % der Sollrate abschließen, keine Aufträge verwerfen, keinen wachsenden Rückstau zulassen und nach Testende binnen 1 ms vollständig leeren. Für Zähler mit langer Laufzeit 64 Bit vorsehen.
3. **Weiter zu B** · Keine Daten-, FIFO- oder Refreshfehler. Nach Routing WNS und WHS ≥ 0 ns, TNS und THS = 0, I/O-Zeiten vollständig erfasst und keine ungeklärten kritischen Taktübergänge. Ziel für kurze Lesezugriffe im Mittel höchstens 16 GPU-Takte bei 67,7376 MHz, rund 236 ns.

**Bei Abweichung** · Fehler reproduzieren. Bei hoher Latenz Zeilentreffer, Richtungswechsel und Schreibbündelung einzeln variieren. S dient zur Diagnose. Die Grenzwerte sind Projektziele. Entscheidend bleibt der Lasttest in B.

<!-- page stage-b -->

<a id="stage-b"></a>

## B · Originale GPU unter Last prüfen

**Weitere 15–20 PT · Ab Start 4–6 Wochen · Entscheidung über den vollständigen Port**

Nach erfolgreichem A-Test ersetzt die originale PSX-GPU den VRAM-Lastgenerator. Die synthetische CPU-Last bleibt aktiv. Der Scaler verwendet HyperRAM.

| ID | Arbeitspaket und prüfbares Ergebnis | PT |
|---|---|---:|
| B1 | **GPU in Vivado.** Intel-RAMs und FIFOs im GPU-Pfad ersetzen, Takte und Reset einrichten. Portverhalten mit der [RAM-Testbench](experiments/ram_probe.vhd) vergleichen. Ressourcen und kritische Pfade der GPU sowie eine erste Synthese des reduzierten PSX-Kerns dokumentieren. | 4–6 |
| B2 | **GPU mit SDRAM verbinden.** 64-Bit-Wörter, Bytefreigaben, Bursts und Rückstau abbilden. Einen synthetisierbaren GP0/GP1-Sequenzer aus den [Testkommandos](experiments/gpu_probe.vhd) ableiten. VRAM mit bekannten Daten initialisieren und Ergebnis gegen ein speicherndes Referenzmodell prüfen. | 5–6 |
| B3 | **Bild ausgeben.** Erst den nativen RGB-Pfad prüfen, dann mit M2M über HyperRAM auf HDMI ausgeben. Bildwechsel, Zeilenabrufe, Unterläufe und Feldfolge messen. Für den Vergleich die Bilddaten vor der Skalierung abgreifen. | 3–4 |
| B4 | **Nachweis auf dem Board.** Dieselben vier Kommandofolgen wie in der Studie ausführen. Speicherzähler, Bildprüfsummen, Zeichenzeiten, Ressourcen und Timing nach Routing auswerten. Entscheidung über C festhalten. | 3–4 |

### Referenz und Abnahme

| Versuch | CPU | Modell bei 162 MHz | Ziel auf R6 |
|---|---:|---:|---|
| 7 · Textur, ohne Scanout | 32 MB/s | 4,69 ms | 4,54 ms anstreben, über 6,80 ms untersuchen |
| 10 · Gemischt | 32 MB/s | 9,90 ms | unter 12 ms bei ca. 16,72 ms Zeitbudget |
| 11 · Interlace mit Zeilenauswahl | 48 MB/s | 11,14 ms | unter 14 ms bei ca. 16,65 ms Zeitbudget |
| 13 · Stress, alle Zeilen | 48 MB/s | 19,79 ms | Engpass quantifizieren |

Die [Modellwerte](results/sdr-probe.csv) gelten für `split` und konstante Lesedaten. Für die Bildprüfung eine eigene Referenz mit echtem VRAM-Inhalt erzeugen. Ab dem zweiten VBlank vom ersten Kommando bis zur Leerlaufkontrolle mit geleertem Schreibpuffer messen. Fall 7 läuft ohne VBlank-Bezug.

**Weiter zu C** · Fälle 10 und 11 je 30 Minuten mit mindestens 99 % der CPU-Sollrate prüfen. Jede Kommandofolge muss im jeweiligen Feld fertig werden. Keine verpasste Zeile, falsche Prüfsumme oder Timing-Verletzung. Ab 12 bzw. 14 ms maximaler Zeichenzeit zuerst optimieren und wiederholen. Fall 13 allein entscheidet nicht über den Port.

<!-- page stage-c -->

<a id="stage-c"></a>

## C · Vom Resetvektor bis zum BIOS-Menü

**Weitere 35–65 PT · Ab Start 11–19 Wochen · Erster Systemnachweis**

Die Ergebnisse von B müssen einen stabilen GPU- und Speicherpfad zeigen. Ziel ist eine feste Region mit einem dazu passenden, separat bereitgestellten 512-KiB-BIOS. Der erste Start erfolgt ohne Disc, Fastboot, Savestates oder Rewind. Ein digitales Pad wird über die Tastatur bedient.

| ID | Arbeitspaket und prüfbares Ergebnis | PT |
|---|---|---:|
| C1 | **Kern integrieren.** [`psx_mister`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/psx_mister.vhd) mit CPU, GTE, DMA, GPU und Peripherie in M2M einbetten. Restliche Intel-Abhängigkeiten ablösen. Taktbeziehungen von 1×, 2× und 3× sowie Reset und Pause prüfen. Bericht für das integrierte Design nach Routing ablegen. | 8–15 |
| C2 | **CPU und DMA anschließen.** Den Lastgenerator durch die echten Clients ersetzen. 2 MiB RAM, 1 MiB VRAM und BIOS-Fenster trennen. Cache-Füllungen, DMA-Quittungen, Lesezugriffe nach Schreibvorgängen und VRAM-Transfers gegen Referenzdaten prüfen. | 10–18 |
| C3 | **Bootpfad vervollständigen.** Den [lokalen SPU-Speicher](experiments/local_buffers.v) anschließen. BIOS über QNICE von SD laden, Größe und Prüfsumme nach dem Rücklesen bestätigen. Disc als entfernt melden. Tasten für Richtung, Start und Aktion zuordnen. | 7–12 |
| C4 | **Kaltstart und Fehlersuche.** [Resetvektor `0xBFC00000`](https://github.com/MiSTer-devel/PSX_MiSTer/blob/94c0dec69e6c062b0790851d1ea0e68974f80726/rtl/cpu.vhd#L2747-L2757), erste Instruktionen, DMA und GPU-Verkehr beobachten. Menü erreichen und bedienen. Bei Stillstand letzten Programmzähler, letzte Busanforderung, Fehlercode und Wartedauer sichern. | 10–20 |

### Fehler systematisch eingrenzen

| Beobachtung | Erster Vergleich |
|---|---|
| Kein erster BIOS-Zugriff | PLL-Lock, Resetfreigabe, Startadresse und ausgewählter BIOS-Slot |
| CPU läuft, das Bild bleibt leer | Erste GP0/GP1-Kommandos, VRAM-Rücklesen, Display-Freigabe und RGB-Signal vor dem Scaler |
| Start hängt sporadisch | DMA-Quittungen, Cache-Nachladen, letzte nicht beantwortete Anfrage und Refresh-Zeitpunkt |

**Weiter zu D** · 20 von 20 Kaltstarts bis ins bedienbare BIOS-Menü, keine Bus-Timeouts, keine Speicherfehler und gültiges Timing des Gesamtdesigns. Für jeden Lauf die Bootdauer und die Build-ID festhalten. Bei einem Fehler den Auslöser isolieren und nach der Korrektur die Serie neu beginnen.

**Abgleich zur Studie** · A und B ziehen Teile von M0 bis M2 vor. C schließt die Integration dieser Bausteine und M3 ab. Ein erfolgreicher BIOS-Start lässt CD-Nachladen und Spielgeschwindigkeit weiterhin offen.

<!-- page stage-d -->

<a id="stage-d"></a>

## D · Erstes Spiel von der SD-Karte

**Weitere 45–75 PT · Ab Start 20–34 Wochen · Nachweis für einen Referenztitel**

Voraussetzung ist der reproduzierbare BIOS-Start aus C. Den Referenztitel so wählen, dass sich eine steuerbare Szene, Nachladen und ein Spielstand prüfen lassen. Der Datenträger enthält zunächst eine einzelne, zur BIOS-Region passende Mode-2-Datenspur. Auf der Testkarte eine zusammenhängende Datei verwenden.

| ID | Arbeitspaket und prüfbares Ergebnis | PT |
|---|---|---:|
| D1 | **Bild, Ton und Eingabe.** 240p/480i-Wechsel testen. SPU über Stereo-FIFO und [Abtastratenwandler](experiments/audio_fir.v) in den 48-kHz-Pfad einbinden. Drift und Unterläufe 30 Minuten beobachten. Digitales Pad über Tastatur vollständig belegen und im Menü sperren. | 15–25 |
| D2 | **Disc laden.** Die Testdatei mit [P65CD](tools/p65.py) erstellen und mit `check disc.p65 --boot-layout` prüfen. QNICE liest den Header und prüft die Clusterfolge. 400 TOC-Wörter bei freigegebenem Reset und `ce = 0` übertragen. Block-DMA und den Ring mit 32 Sektoren anbinden. Frames 150, 166, Sprünge und Dateiende mit dem PC vergleichen. | 12–18 |
| D3 | **Streaming und Karte.** 2×-Datenlesung unter Bedienlast prüfen. Eine 128-KiB-Karte mit eigenem Speicherstatus integrieren. Zwei Kopien mit Generation und Prüfsumme vorhalten. Bei abgebrochenem Schreiben muss die letzte gültige Fassung erhalten bleiben. | 8–12 |
| D4 | **Spieltest.** Über den normalen BIOS-CD-Start bis zur steuerbaren Szene gelangen, nachladen, Ton prüfen und speichern. Nach Kaltstart denselben Spielstand laden. Testsequenz, Laufzeiten, Bildfehler, Audiounterläufe und Disc-Wartezeiten protokollieren. | 10–20 |

### Was als Erfolg zählt

Bei 2× braucht der Disc-Pfad 352.800 Byte/s. Ziel sind mindestens 0,7 MB/s bei sequenzieller Übertragung mit Reserve. Bei 16 verbleibenden Folgesektoren sollte der erste neue Sektor in unter 80 ms eintreffen. Der Vorrat reicht rund 106,7 ms. Sprünge außerhalb des Rings separat messen.

**Abnahme D** · Die beschriebene Spielsequenz ist wiederholbar. Auch nach dem Neustart stimmen die gespeicherten Daten. Das Ergebnis gilt für den dokumentierten Titel, die Region und den getesteten R6. Für weitere Spiele eine eigene Testmatrix führen.

### Was bewusst später folgt

Die Community kann den physischen Adapter unabhängig entwickeln. Dafür je Port 16 Tastenbits, vier Achsen, Moduswechsel und einen Rumble-Rückkanal vorsehen. Protokoll und Hardware bleiben offen. Weitere Regionen, Mixed Mode, CDDA im Gesamtsystem, R4/R5 und Zusatzfunktionen erhalten nach D eine eigene Planung.
