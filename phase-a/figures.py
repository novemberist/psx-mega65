#!/usr/bin/env python3
"""Regenerate the Phase A figures from the controller and R6 records."""
import argparse
import csv
from html import escape
from pathlib import Path
import struct

from campaign import ROOT, RESULTS, collect
from measure import GPU_HZ, decode
from plot import number
from status import archived

INK = "#14334A"
BLUE = "#375F88"
TEAL = "#006E63"
RUST = "#994219"
GRID = "#C5D6DE"


class Figure:
    def __init__(self, height, title, alt):
        self.items = [
            f'<svg xmlns="http://www.w3.org/2000/svg" width="1040" height="{height}" '
            f'viewBox="0 0 1040 {height}" role="img">',
            f'<title>{escape(title)}</title><desc>{escape(alt)}</desc>',
            f'<rect width="1040" height="{height}" rx="14" fill="#F2F6F8"/>',
            '<g font-family="DejaVu Sans, sans-serif">',
        ]
        self.text(26, 34, title, 18, bold=True)
        self.line(26, 52, 1014, 52)

    def text(self, x, y, value, size=15, color=INK, bold=False, anchor="start"):
        self.items.append(f'<text x="{x:.2f}" y="{y:.2f}" text-anchor="{anchor}" fill="{color}" '
                          f'font-size="{size}" font-weight="{700 if bold else 400}">{escape(value)}</text>')

    def line(self, x, y, xx, yy, color=GRID, width=1.4, dashed=False):
        pattern = ' stroke-dasharray="4 4"' if dashed else ""
        self.items.append(f'<path d="M{x:.2f} {y:.2f} L{xx:.2f} {yy:.2f}" fill="none" stroke="{color}" '
                          f'stroke-width="{width}"{pattern}/>')

    def box(self, x, y, width, height, color, radius=4):
        self.items.append(f'<rect x="{x:.2f}" y="{y}" width="{width:.2f}" height="{height}" '
                          f'rx="{radius}" fill="{color}"/>')

    def dot(self, x, y, color, r=6):
        self.items.append(f'<circle cx="{x:.2f}" cy="{y}" r="{r}" fill="{color}"/>')

    def svg(self):
        return "\n".join(self.items + ["</g>", "</svg>"]) + "\n"


def alignment():
    failed, = (RESULTS / "vivado/100-alignment").glob("*/00-initial.frame")
    words, _ = decode(failed.read_bytes())
    original, measured = (struct.unpack("<4H", struct.pack("<Q", w)) for w in words[8:10])
    if original[1:] != measured[:3]:
        raise ValueError("Unexpected first error")
    fig = Figure(340, "Erster READ bei 100 MHz    /    Wie ein Halbwort verloren ging",
                 "Im Modell liegen D0 bis D3 bei n+4 bis n+7 an. Der alte Pfad begann bei n+5.")
    x = lambda t: 206 + (t-20)*14.3
    fig.text(26, 87, "Speichertakt CK", 15, bold=True)
    for k in range(2, 8):
        col = x(k*10)
        fig.line(col, 97, col, 265)
        fig.text(col, 85, f"+{k*10} ns", 14, INK, False, "middle")
    fig.text(26, 130, "DQ am Speicher", 15, bold=True)
    for i, word in enumerate(original):
        left = x(25.4+i*10)
        fig.box(left, 106, 7.1*14.3, 37, "#D5EBE6")
        fig.text(left+50.8, 130, f"D{i}  {word:04X}", 15, TEAL, True, "middle")
    fig.text(x(68.9), 130, "frei", 15, BLUE, False, "middle")
    for start, ypos, label, color in [(4,185,"Korrigiert",TEAL),(5,247,"Erster Versuch",RUST)]:
        fig.text(26, ypos+6, label, 15, color, True)
        for i in range(4):
            t = (start+i)*10-7.031-3.0
            col = x(t)
            fig.line(col, 144, col, ypos, color, 1.6, True)
            fig.dot(col, ypos, color)
            fig.text(col-12, ypos+5, f"n+{start+i}", 14, color, True, "end")
            word = (original if start == 4 else measured)[i]
            fig.text(col+12, ypos+5, f"{word:04X}", 14, color)
    fig.line(26, 277, 1014, 277)
    fig.text(26, 301, "Zeitmodell ab READ am SDRAM. Die grünen Felder zeigen die garantierten Gültigkeitsintervalle.", 14)
    fig.text(26, 323, "Abtastpunkte mit 7,031 ns CK-Versatz und 3 ns Beispielverzögerung. Letztes 0123 unten am R6 beobachtet.", 14)
    return fig.svg()


def board():
    root = RESULTS / "vivado"
    rows = collect(root)
    points = {}
    for row in rows:
        mode = row["profile"]
        if row["frame"].startswith("100/") and mode in "MSD" and mode not in points:
            path = root / row["frame"]
            points[mode] = (archived(path)[0], path)
    mixed = points["M"][0]
    stress = points["S"][0]
    long, file = points["D"]
    if not long["long_run_candidate"] or mixed["missed_targets"] or long["clipped"]:
        raise ValueError("Check qualification and histogram before plotting")
    bins = decode(file.read_bytes())[0][64:]
    if sum(bins) != long["short_reads"]:
        raise ValueError("Bad sample count")
    fig = Figure(368, "Messung am R6    /    100 MHz    /    CPU und VRAM teilen sich U44",
                 "Verteilung kurzer Lesezeiten im Dauerlauf und Bedienraten je Klasse in zwei 10-ms-Fenstern.")
    fig.text(26, 83, "Kurze Lesezugriffe  ·  30 Minuten M", 17, bold=True)
    fig.text(548, 83, "Anteil der Nutzbytes im Zeitfenster", 17, bold=True)
    fig.text(26, 107, "Häufigkeit je 10-ns-Klasse, in Prozent", 14)
    fig.text(548, 107, "Je 10 ms    •    Ziel für M je Klasse mindestens 99 %", 14)
    fig.line(521, 70, 521, 345)
    dy = 158.0
    ymax = (int(100*max(bins)/sum(bins)/5)+1)*5
    scale = 414/450
    x = lambda ns: 82+scale*ns
    y = lambda frequency: 289-dy*frequency/ymax
    for v in range(0,ymax+1, 5 if ymax<=20 else 10):
        fig.line(73, y(v), 501, y(v))
        fig.text(64, y(v)+5, str(v), 13, anchor="end")
    for v in range(0,451,100):
        fig.text(x(v), 312, str(v), 13, anchor="middle")
    for k, count in enumerate(bins):
        if count:
            height = max(1.0,dy*100*count/(sum(bins)*ymax))
            fig.box(x(k*10)-3.5, 289-height, 7, height, TEAL if k*10<=16e9/GPU_HZ else BLUE, 1)
    target = x(16e9/GPU_HZ)
    fig.line(target, 127, target, 290, RUST, 1.8, True)
    fig.text(target+9, 139, "236 ns  ·  Mittelziel", 13, RUST, True)
    fig.text(26, 345, f"Ø {number(long['mean_ns'],2)} ns     Median {long['median_ns']:.0f} ns     p99 {long['p99_ns']:.0f} ns", 15, INK, True)
    fig.text(490, 312, "ns", 13, anchor="end")
    for col, label in ((796,"Mischlast M"),(937,"Stress S")):
        fig.text(col, 139, label, 15, INK, True, "middle")
    for i, (kind, label) in enumerate(zip(mixed["classes"],("CPU", "VRAM 8 B lesen", "VRAM 64 B lesen", "VRAM 64 B schreiben"))):
        cy = 167+i*39
        fig.text(548, cy+5, label, 14)
        for col, data in ((796,mixed),(937,stress)):
            val = data["classes"][kind]["served_percent"]
            good = val >= 99
            fig.box(col-61, cy-15,122,31,"#D5EBE6" if good else "#F5E0D2")
            fig.text(col, cy+5, number(val, 0 if val == 100 else 1)+" %", 15,
                     TEAL if good else RUST, True, "middle")
    fig.text(548, 332, f"M  {number(mixed['useful_MBps'],3)} MB/s     S  {number(stress['useful_MBps'],3)} MB/s", 15, INK, True)
    fig.text(548, 352, "Nachlauf separat erfasst", 13)
    return fig.svg()


def service():
    def read(name):
        with (RESULTS / "service" / name).open() as stream:
            return [r for r in csv.DictReader(stream)
                    if r["mhz"] == "100" and r["operation"] == "READ"]

    limit, = read("limits.csv")
    commands = [(int(r["edge"]), r["command"]) for r in read("commands.csv") if r["command"] != "NOP"]
    if ([op for _,op in commands] != ["PRE","ACT","PRE","REF","ACT","READ"]
            or commands[-1][0] != int(limit["accepted_by_ck"])
            or limit["upper_bound"] != "UNSAT" or limit["from_reset"] != "PASS"):
        raise ValueError("Check controller service proof and simulation")
    end = int(limit["done_by_ck"])
    points = [(0,"Angebot"), *commands, (end, "Daten")]
    fig = Figure(274, "Ein einzelner BL4-Leseauftrag    /    längster nachgewiesener Ablauf bei 100 MHz",
                 "Der aktuelle Zeilenwechsel wird durch einen Refresh unterbrochen. "
                 "Die zweite Zeilenöffnung führt zum READ und zur Rückgabe des 64-Bit-Worts.")
    x = lambda edge: 82 + 876*edge/end
    fig.line(x(0),144,x(end),144,GRID,5)
    colors = [INK,BLUE,BLUE,RUST,RUST,TEAL,TEAL,INK]
    for i, (edge,name) in enumerate(points):
        above = i in (0,1,3,5,7)
        color = colors[i]
        x0 = x(edge)
        if i == 3:
            name = "PRE ALL"
        fig.line(x0,144,x0,112 if above else 176,color,1.8)
        fig.dot(x0,144,color,6)
        fig.text(x0,84 if above else 198,name,17,color,True,"middle")
        fig.text(x0,104 if above else 218,"Takt "+str(edge),14,color,False,"middle")
    fig.line(26,230,1014,230)
    fig.text(26,256,"PRE schließt eine Zeile. ACT öffnet die Zielzeile. Vor dem Refresh (REF) schließen alle Bänke.",15)
    return fig.svg()


def budget():
    with (RESULTS / "budget.csv").open() as stream:
        rows = {(r["mhz"],r["profile"]):r for r in csv.DictReader(stream)
                if r["percent"] == "100"}
    fig = Figure(338, "Wie viele Takte die volle Last mindestens braucht    /    Fenster von 10 ms",
                 "Bei 100 MHz erfordert die Mischlast mindestens 66,49 Prozent des Zeitbudgets. "
                 "Die Untergrenze der Stresslast überschreitet bei 100 und 110 MHz das verfügbare Budget.")
    parts = [("data_ck",BLUE,"BL4-Daten"),("cpu_turn_ck",TEAL,"Lesen → Schreiben"),
             ("row_extra_ck","#B45F22","Zeilenwechsel"),("refresh_ck","#73578B","Refresh")]
    for (field,color,label),x0 in zip(parts, (26,232,525,807)):
        fig.box(x0,70,20,16,color,2)
        fig.text(x0+30,84,label,15)
    left = 173
    scale = 6.42
    for pct in (0,25,50,75,100):
        x = left+pct*scale
        fig.line(x,113,x,275,GRID,1.3)
        fig.text(x,108,f"{pct} %",13,INK,False,"middle")
    for key,cy in zip((("100","M"),("100","S"),("110","S")), (140,194,248)):
        row = rows[key]
        fig.text(26,cy+6,f"{key[0]} MHz   ·   {key[1]}",16,INK,True)
        at = left
        for field,color,_ in parts:
            width = scale*100*int(row[field])/int(row["available_ck"])
            fig.box(at,cy-15,width,30,color,0)
            at += width
        percent = float(row["minimum_percent"])
        if abs(at-left-scale*percent) > 0.001:
            raise ValueError("Inconsistent budget")
        fig.text(1013,cy+6,number(percent,2)+" %",17,TEAL if percent<=100 else RUST,True,"end")
    edge = left+100*scale
    fig.line(edge,112,edge,276,INK,1.8,True)
    fig.line(26,284,1014,284)
    fig.text(26,315,"100 % entsprechen allen verfügbaren Takten. Die Balken zeigen Untergrenzen, die reale Auslastung kann höher sein.",15)
    return fig.svg()


def priority():
    """Best minimum service over all start offsets at each CPU quota."""
    with (RESULTS/"interlace/priority/summary.csv").open() as stream:
        rows = {(int(r["mhz"]),int(r["quota"])):float(r["weakest_max_percent"])
                for r in csv.DictReader(stream)}
    if len(rows) != 32 or min(rows.values()) < 50 or max(rows.values()) > 100:
        raise ValueError("Check priority plot scale or missing data")
    fig = Figure(360,"CPU-Priorität im Zeitmodell    /    Beste Versorgung der schwächsten Klasse",
                 "Alle 16 Einstellungen legen jeweils eine andere Priorität der CPU-Aufträge fest. "
                 "Jeder Punkt berücksichtigt die günstigste anfängliche Refresh-Lage.")
    x = lambda q: 104 + q*57.8
    y = lambda pct: 286-(pct-50)*3.58
    for label,offset,color in (("100 MHz",30,BLUE),("110 MHz",201,TEAL),("Ziel je Klasse",383,RUST)):
        fig.line(offset,77,offset+37,77,color,2.4,color==RUST)
        if color != RUST:
            fig.dot(offset+18.5,77,color,4.2)
        fig.text(offset+49,82,label,15,color,True)
    fig.text(1014,82,"10 ms   ·   CPU 48 MB/s   ·   VRAM in einer Bank",15,INK,False,"end")
    for pct in range(50,101,10):
        fig.line(100,y(pct),981,y(pct))
        fig.text(85,y(pct)+5,f"{pct} %",14,INK,False,"end")
    fig.line(97,y(99),983,y(99),RUST,2,True)
    for q in range(16):
        fig.text(x(q),307,str(q),15,INK,True,"middle")
    for mhz,color in ((100,BLUE),(110,TEAL)):
        for q in range(16):
            height = y(rows[mhz,q])
            if q>=2:
                fig.line(x(q-1),y(rows[mhz,q-1]),x(q),height,color,2.2)
            fig.dot(x(q),height,color,5)
    fig.text(26,340,"0 steht für Rotation. Bei 1 bis 15 konkurrieren entsprechend viele CPU-Aufträge mit einem langen VRAM-Auftrag.",15)
    return fig.svg()


def banks():
    """Plot the two first measured cumulative short-read histograms without interpolation."""
    data=RESULTS/"interlace"
    records=collect(data,load11=True)
    if [r["profile"] for r in records[:5]] != list("IFISM"):
        raise ValueError("Check original bank comparison")
    pair=records[3:5]
    if (len({r["bitstream_sha256"] for r in pair})!=1 or
            [r["layout"] for r in pair]!=["single","stripes"] or
            any(r["faults"] or r["clipped"] or r["mhz"]!=110 or r["window_ms"]!=100
                or r["target_MBps"]!=132.168 or r["short_reads"]!=129700 for r in pair)):
        raise ValueError("Unexpected measurement conditions")
    fig = Figure(362,"Messung am R6    /    Anteil der bis zum jeweiligen Zeitpunkt abgeschlossenen kurzen Lesezugriffe",
                 "Erste zwei 100-ms-Fenster bei 110 MHz mit identischer Last. Die Verteilung der Zeilen auf zwei "
                 "Bänke verkürzt die meisten Lesezeiten. Das 99. Perzentil bleibt gleich.")
    for pos,color,label in ((28,BLUE,"Eine VRAM-Bank"),(247,TEAL,"Zeilen abwechselnd")):
        fig.line(pos,78,pos+38,78,color,3,color==BLUE)
        fig.text(pos+49,83,label,16,color,True)
    fig.text(1014,83,"110 MHz   ·   2 × 100 ms   ·   je 129.700 Zugriffe",15,INK,False,"end")
    x=lambda ns: 92+ns*2.235
    y=lambda percent: 280-1.68*percent
    for level in range(0,101,25):
        fig.line(x(0),y(level),x(400),y(level))
        fig.text(79,y(level)+5,f"{level} %",14,INK,False,"end")
    for ns in range(0,401,50):
        fig.line(x(ns),y(0),x(ns),y(100))
        fig.text(x(ns),304,f"{ns} ns",14,INK,False,"middle")
    limit=16e9/GPU_HZ
    fig.line(x(limit),104,x(limit),282,RUST,1.8,True)
    fig.text(x(limit)+14,y(34),"16 GPU-Takte",16,RUST,True)
    fig.text(x(limit)+14,y(21),number(limit,1)+" ns",15,RUST)
    by_limit=[]
    for n,row in enumerate(pair):
        bins=decode((data/row["frame"]).read_bytes())[0][64:]
        count=sum(bins)
        assert count==row["short_reads"]
        done=0
        path=f'M{x(0):.2f} {y(0):.2f}'
        for i,k in enumerate(bins):
            if k:
                done+=k
                path+=f' H{x(i*1000/110):.2f} V{y(100*done/count):.2f}'
        path+=f' H{x(400):.2f}'
        dash=' stroke-dasharray="8 4"' if n==0 else ""
        color=(BLUE,TEAL)[n]
        fig.items.append(f'<path d="{path}" fill="none" stroke="{color}" stroke-width="3.3"{dash}/>')
        by_limit.append(number(100*sum(bins[:1+int(limit*0.11)])/count,2))
    fig.line(26,318,1014,318)
    fig.text(26,344,f"Nach 16 GPU-Takten waren mit einer Bank {by_limit[0]} % und mit zwei Bänken {by_limit[1]} % der Lesezugriffe abgeschlossen.",15)
    return fig.svg()


def stride():
    """Illustrate why every other 2 KiB row can land in just one VRAM bank."""
    fig = Figure(338, "Auswahl der VRAM-Bank    /    Acht aufeinanderfolgende Zeilenanfänge",
                 "Jedes Kästchen zeigt die physische Bank. Bei Schrittweite zwei bleibt Bit 11 "
                 "konstant, bei Schrittweite vier sind die Bits 11 und 12 konstant.")
    fig.text(27,86,"Logische Zeilen",16,INK,True)
    colors=("#CCE0EE","#B7E2D9")
    for pos,label in enumerate(("Bank 1","Bank 2")):
        fig.box(805+pos*110,66,21,21,colors[pos],3)
        fig.text(833+pos*110,82,label,15,INK,True)
    for col,(step,label) in enumerate(((1,"Jede"),(2,"Jede zweite"),(4,"Jede vierte"))):
        x=200+col*273
        fig.text(x+123,113,label,16,INK,True,"middle")
        for i in range(8):
            fig.text(x+i*31+14,139,str(step*i),14,INK,False,"middle")
    fig.line(26,151,1014,151)
    for r,(mask,label) in enumerate(((1,"Bit 11"),(2,"Bit 12"),(3,"Bit 11 XOR 12"))):
        y=164+43*r
        fig.text(26,y+22,label,16,INK,True)
        for col,step in enumerate((1,2,4)):
            for i in range(8):
                slot=((step*i)&mask).bit_count()%2
                x=200+col*273+i*31
                fig.box(x,y,28,33,colors[slot],3)
                fig.text(x+14,y+22,str(slot+1),16,INK,True,"middle")
    fig.line(26,294,1014,294)
    fig.text(26,320,"Eine Zeile umfasst 2.048 Byte. Alle Beispiele beginnen bei Zeile 0 und verwenden denselben x16-Datenbus.",15)
    return fig.svg()


def margin():
    """Plot only estimates from independent place-and-route results at the same frequency."""
    from margin import collect as compare_phases
    data = [r for r in compare_phases() if r["folder"] in ("100-p11","100","100-p15")]
    if [r["steps"] for r in data] != [11,13,15]:
        raise ValueError("Need three routed 100 MHz phases")
    fig = Figure(334, "Zeitreserven der Speicheranschlüsse    /    100 MHz nach dem Routing",
                 "Die Punkte zeigen drei geroutete CK-Flanken. Die Balken zeigen den rechnerischen "
                 "Spielraum bei fester Platzierung, getrennt für frühere und spätere Flanken.")
    x = lambda ns: 219 + (ns-6.40)*584
    fig.text(26,83,"MMCM-Schritte",15,bold=True)
    fig.text(600,82,"Steigende CK-Flanke nach der Logikflanke",15,INK,True,"middle")
    for t in (6.5,6.75,7,7.25,7.5):
        fig.text(x(t),109,number(t,2)+" ns",14,INK,False,"middle")
        fig.line(x(t),117,x(t),259,GRID,1)
    for r, cy in zip(data,(143,190,237)):
        middle = x(r["ck_ns"])
        early = x(r["ck_ns"] - r["earlier_ps"]/1000)
        late = x(r["ck_ns"] + r["later_ps"]/1000)
        if early < 219 or late > 1010 or min(middle-early,late-middle) < 70:
            raise ValueError("Revisit the timing figure scale")
        fig.text(26,cy+6,f'+{r["steps"]}   ·   {number(r["phase_deg"],3)}°',17,INK,True)
        fig.box(early,cy-15,middle-early,30,"#D3E5F2",0)
        fig.box(middle,cy-15,late-middle,30,"#C5E7E1",0)
        fig.line(middle,cy-17,middle,cy+17,INK,2)
        fig.dot(middle,cy,INK,5)
        fig.text((early+middle)/2,cy+5,f'{r["earlier_ps"]} ps',15,BLUE,True,"middle")
        fig.text((late+middle)/2,cy+5,f'{r["later_ps"]} ps',15,TEAL,True,"middle")
    fig.line(26,273,1014,273)
    fig.dot(37,303,INK,6)
    fig.text(53,309,"Geroutete Phasenlage",16)
    fig.box(322,295,23,17,"#D3E5F2",0)
    fig.text(358,309,"Reserve bei früherer Flanke",16,BLUE)
    fig.box(677,295,23,17,"#C5E7E1",0)
    fig.text(713,309,"Reserve bei späterer Flanke",16,TEAL)
    return fig.svg()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    figures = {"alignment": alignment, "board": board, "service": service, "budget": budget,
               "margin": margin, "priority": priority, "stride": stride, "banks": banks}
    parser.add_argument("figure", choices=tuple(figures))
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    target = args.out or ROOT / "assets" / f"phase-a-{args.figure}.svg"
    target.write_text(figures[args.figure]())
