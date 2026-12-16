#!/usr/bin/env python3
"""Necessary clock budgets for the existing BL4 layout and ordered CPU stream."""

import argparse
from collections import Counter
import heapq
from pathlib import Path

import campaign
from measure import RATES

CLOCKS = (100,110,133,162)


def interval(mhz, previous, following, switch_row):
    """Minimum uncharged clocks separating adjacent CPU requests.

    Charge every column four clocks and every complete REF its recovery time
    outside this search. Give competing VRAM traffic unlimited row hits.
    Drop tRAS and allow an immediate free REF while CPU bank 0 is closed.
    These relaxations can only reduce the minimum. The costs left in the
    graph are NOPs and the PRE/ACT delays needed for the CPU row.
    """
    rp = (18*mhz+999)//1000  # equal to tRCD for this part
    # After the four already paid ticks, PRE must wait 3 more after a
    # read, 1 after a write. WRITE must wait 5 more after a read.
    old, closed, target = 0, 1, 2
    todo = [(0, old if switch_row else target, 3 if previous=="R" else 1,
             5 if previous=="R" else 0)]
    visited = set()
    while todo:
        cost,row,pre,write = heapq.heappop(todo)
        if (row,pre,write) in visited:
            continue
        visited.add((row,pre,write))
        if row == target and (following=="R" or write==0):
            return cost
        heapq.heappush(todo,(cost+1,row,max(0,pre-1),max(0,write-1)))
        heapq.heappush(todo,(cost,row,3,5))  # arbitrary VRAM READ
        if not write:
            heapq.heappush(todo,(cost,row,1,0))  # arbitrary VRAM WRITE
        if row == closed:
            heapq.heappush(todo,(cost,closed,0,0))
            heapq.heappush(todo,(cost+rp,target,0,max(0,write-rp)))
        elif not pre:
            heapq.heappush(todo,(cost+rp,closed,0,max(0,write-rp)))
    raise AssertionError("Unreachable adjacent CPU request")


def transitions(requests):
    # Every eighth CPU request ends a row, every fifth ends a group.
    # The transition k-1 -> k repeats every lcm(8,5) = 40 requests.
    ops = "RRRWW"
    result = Counter()
    for k in range(1,41):
        count = (requests-1-k)//40 + 1
        if count > 0:
            result[ops[(k-1)%5], ops[k%5], k%8==0] += count
    if sum(result.values()) != requests-1:
        raise ValueError("Missing or repeated CPU transition")
    return result


def estimate(mhz, profile, percent, ms=10):
    if (mhz not in CLOCKS or profile not in RATES or percent not in (99,100)
            or not isinstance(ms,int) or ms <= 0):
        raise ValueError("Unsupported operating point")
    cpu, short, read, write = RATES[profile]
    # The 99% and 100% CPU targets both end on whole groups of 32 bytes.
    groups, rem = divmod(cpu*ms*percent, 5*100)
    if rem:
        raise ValueError("Partial CPU group would need separate accounting")
    required = [(r*ms*percent+99)//100 for r in (short,read,write)]
    bursts = 6*groups+required[0]+8*sum(required[1:])
    costs = transitions(5*groups)
    overhead = sum(n*interval(mhz,*key) for key,n in costs.items())
    # One R->W per ordered CPU group. Row and direction penalties may
    # overlap. The interval calculation already accounts for both.
    turns = 5*groups
    if overhead < turns:
        raise AssertionError("Missing read-to-write switch")
    available = ms*mhz*1000
    # At most one REF recovery block can straddle the right boundary.
    refreshes = max(0, available//(mhz*1000//128)-1)
    refresh = refreshes*((60*mhz+999)//1000)
    total = bursts*4 + overhead + refresh
    return dict(mhz=mhz, profile=profile, percent=percent, window_ms=ms,
                cpu_groups=groups, short_reads=required[0], streams=required[1], draws=required[2],
                bl4=bursts, data_ck=4*bursts, cpu_turn_ck=turns,
                row_extra_ck=overhead-turns, min_complete_refreshes=refreshes,
                refresh_ck=refresh, minimum_ck=total, available_ck=available,
                minimum_percent=round(100*total/available,6),
                excluded_by_budget=total>available)


def table():
    return [estimate(mhz, mode, pct) for mhz in CLOCKS
            for mode in ("M","S") for pct in (99,100)]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out",type=Path)
    args = parser.parse_args()
    rows = table()
    for r in rows:
        print("{mhz} MHz {profile} at {percent}%: at least {minimum_ck} of {available_ck} clocks".format(**r))
    if args.out:
        campaign.write_csv(rows,args.out)
