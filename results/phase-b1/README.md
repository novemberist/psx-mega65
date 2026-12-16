# Phase B1 · Zwischenstand am 16. Dezember 2026

**Pausiert um 22:14 Uhr MEZ.** Die GPU lässt sich für den XC7A200T synthetisieren. Die abschließende Prüfung der RAM-Zugriffe und das Timing der überarbeiteten GPU stehen aus. Phase A bleibt abgeschlossen. B2 hat noch nicht begonnen. Sämtliche B1-Arbeiten liefen auf dem Rechner ohne Zugriff auf den R6.

[Arbeitsplan](../../work-plan.md#stage-b) · [Bauanleitung und Tests](../../phase-b1/README.md) · [PSX_MiSTer 94c0dec](https://github.com/MiSTer-devel/PSX_MiSTer/tree/94c0dec69e6c062b0790851d1ea0e68974f80726) · Vivado 2026.2 · `xc7a200tfbg484-2`

## Was belegt ist

| Teilentwurf | LUT | FF | DSP | BRAM36-Äquivalente |
|---|---:|---:|---:|---:|
| [Erster GPU-Stand nach Routing](baseline/summary.json) | 9.229 | 7.255 | 45 | 15 |
| [Reduzierter Kern nach Synthese](profile/summary.json) | 38.737 | 25.124 | 100 | 89,5 |
| [Reduzierter Kern mit SPU- und CD-Puffern](buffers/summary.json) | 39.146 | 25.313 | 101 | 220,5 |

Die Zeilen sind getrennte Versuche. Beide Kernvarianten enthalten die GPU bereits. Der Pufferaufbau misst den Speicherbedarf. Die Integration in das Boardprojekt und der Betrieb eines Spiels sind offen.

- Die [RAM-Proben](checkpoint/probes.json) und [19 FIFO-Konfigurationen](checkpoint/fifo.csv) bestanden den Vergleich mit den Referenzmodellen. Die [synthetisierte Speicherbibliothek](checkpoint/storage.log) bestand den XSim-Test.
- Bei [14 synthetischen GPU-Lastfällen](checkpoint/transactions.json) stimmten 692 VRAM-Zugriffe einschließlich 510 Schreibzugriffen mit der Referenz überein. Das prüft die Anfragen am GPU-Port. Ein speichernder SDRAM-Pfad folgt in B2.
- [NTSC](checkpoint/clocks-ntsc.log) und [PAL](checkpoint/clocks-pal.log) bestanden die Takt- und Reset-Tests. Der [isolierte GP1-Test](settings/summary.json) prüfte die Übernahme von 49.152 Einstellungsdatensätzen. Der [Grenzwerttest](checkpoint/clipping.log) fand nach der Vorzeichenkorrektur bei 4.194.304 Vergleichen keine Abweichung.
- Die erste GPU verfehlte nach Routing die Zeitvorgaben mit −7,637 ns Setup und −3,429 ns Hold. Ein früher Versuch mit Registern an den Schnittstellen (`fix01`) erreichte +1,193 ns und +0,018 ns. Spätere Änderungen an Taktübergängen und RAM-Freigaben sind darin noch unberücksichtigt. Für den reduzierten Kern liegt eine erste Ressourcenschätzung mit −5,127 ns Setup nach Synthese vor.

## Letzter Befund

XSim meldete beim Rücklesen aus dem Zeilenpuffer zwei kollidierende Block-RAMs desselben 64-Bit-Wortes. In der [separaten GHDL-Kontrolle](checkpoint/overlaps.log) entfielen 256 gleichzeitige Zugriffe auf den Texturcache, 18 auf den GPU-Zeilenpuffer und vier auf einen gleichnamigen Puffer im optionalen Ausgabedither. Die [erste Korrektur](checkpoint/first-guard.log) ließ den letzten Fall offen.

Der [vorbereitete Kandidat](checkpoint/candidate.json) `gpu06` sperrt spekulative Lesezugriffe beim Befüllen und hält den im B1-Profil ungenutzten 24-Bit-Ausgabedither an. Das Dithering der PS1-Zeichenbefehle bleibt aktiv. Die [Änderung](../../phase-b1/port_guard.py) ist noch zu verifizieren. Die Daten in `checkpoint/` stammen aus einzelnen Zwischenversuchen und belegen keine Abnahme dieses Kandidaten.

## Wiedereinstieg

1. **Zuerst `hazards02` prüfen.** Bei 14 Lastfällen und 64 GPUREAD-Fällen dürfen die geschützten Speicher keine Kollision melden. Daten und Antwortzeiten müssen zur Referenz passen. Der ältere Lauf `graphics02-scan` dient zur Gegenprobe.
2. **Abschließenden Entwurf prüfen.** `gpu06`, `fix03` und `pal02` sind die vorgesehenen Läufe für die GPU und die registrierten NTSC- und PAL-Aufbauten. Anschließend Netzlistensimulation, Setup und Hold, Taktübergänge und Leitungslaufzeiten der Datenbündel auswerten. `gpu02`, `fix02` und `pal01` sind Vorstufen.
3. **Simulation abschließen.** Für den letzten Stand `replay07` mit `gpu06` verwenden. GPUREAD, Zeilenabrufe und Speicherfrequenzen erneut vergleichen. Danach Ergebnisbericht, Ressourcenbudget und Tests abschließen und den Status im Arbeitsplan aktualisieren.

Lokal sind unter `build/phase-b1/pause-20261216/` der Prozessstand, die Startbefehle und die unvollständigen Entwürfe gesichert. Alle 17 Aufträge sind angehalten, auch die wartenden Folgeläufe. Es gibt keine automatische Wiederaufnahme. Nach einem Rechnerneustart die offenen Läufe in frischen Verzeichnissen gemäß [Bauanleitung](../../phase-b1/README.md) neu starten. Die Dateien unter `results/phase-b1/` bleiben erhalten.
