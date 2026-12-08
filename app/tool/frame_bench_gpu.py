# Reads the Metal System Trace that frame_bench_gpu.sh exported and prints, for each frame_bench
# scenario, the GPU time per frame (time during which any of the app's GPU work was running) and how
# long the GPU spent at each clock state.
#   python3 tool/frame_bench_gpu.py <dir>                 one line per scenario
#   python3 tool/frame_bench_gpu.py <dir> "<scenario>"    that scenario's GPU time by render pass;
#                                                         passes overlap, so these add up to more
import re
import sys
import xml.etree.ElementTree as ET
from datetime import datetime


def rows(path):
    """Yields each row as a list of (text, fmt) per column, with id/ref references resolved."""
    ids = {}
    for _, el in ET.iterparse(path, events=('end',)):
        if 'id' in el.attrib:
            ids[el.attrib['id']] = (el.text, el.attrib.get('fmt'))
        if el.tag == 'row':
            out = []
            for c in el:
                if 'ref' in c.attrib:
                    out.append(ids.get(c.attrib['ref'], (None, None)))
                elif c.tag == 'sentinel':
                    out.append((None, None))
                else:
                    out.append((c.text, c.attrib.get('fmt')))
            yield out
            el.clear()


def union(spans):
    """Total length covered by (start, end) spans that may overlap."""
    total, reach = 0, None
    for s, e in sorted(spans):
        if reach is None or s > reach:
            total, reach = total + e - s, e
        elif e > reach:
            total, reach = total + e - reach, e
    return total


d = sys.argv[1]
start = re.search(r'<start-date>([^<]+)</start-date>', open(f'{d}/toc.xml').read())[1]
t0_us = int(datetime.fromisoformat(start).timestamp() * 1e6)
log = open(f'{d}/bench.log').read()
frames = {m[1].strip(): int(m[2]) for m in re.finditer(r'BENCH \| ([^|]+) \| (\d+) frames', log)}
windows = {}  # scenario: (start, end) in ns since the trace started
for m in re.finditer(r'BENCH-T (start|end) (\d+) (.+)', log):
    name, ns = m[3].strip(), (int(m[2]) - t0_us) * 1000
    a, b = windows.get(name, (0, 0))
    windows[name] = (ns, b) if m[1] == 'start' else (a, ns)

passes = []  # (start, end, channel, label) of the app's GPU work, in ns
for r in rows(f'{d}/gpu.xml'):
    if (r[10][1] or '').startswith('NoXray'):
        s = int(r[0][0])
        label = re.sub(r'Command Buffer \d+', 'CB', re.sub(r'\s*\(NoXray.*', '', r[6][1] or ''))
        passes.append((s, s + int(r[1][0]), r[2][1], label))

if len(sys.argv) > 2:
    name = sys.argv[2]
    if name not in windows:
        sys.exit('Scenarios: ' + ', '.join(windows))
    a, b = windows[name]
    n = frames.get(name) or 1
    total, count = {}, {}
    for s, e, channel, label in passes:
        if a <= s <= b:
            total[channel, label] = total.get((channel, label), 0) + e - s
            count[channel, label] = count.get((channel, label), 0) + 1
    for key, ns in sorted(total.items(), key=lambda kv: -kv[1])[:20]:
        print(f'{ns / 1e6 / n:7.3f} ms/frame {count[key] / n:6.2f}/frame  {key[0]:8} {key[1]}')
    sys.exit()

states = []
for r in rows(f'{d}/pstate.xml'):
    s = int(r[0][0])
    states.append((s, s + int(r[1][0]), r[2][1] or r[2][0]))

for name, (a, b) in windows.items():
    n = frames.get(name, 0)
    busy = union((max(s, a), min(e, b)) for s, e, _, _ in passes if s < b and e > a)
    clock = {}
    for s, e, state in states:
        if min(e, b) > max(s, a):
            clock[state] = clock.get(state, 0) + min(e, b) - max(s, a)
    spent = sum(clock.values()) or 1
    mix = ', '.join(f'{k} {v / spent:.0%}' for k, v in sorted(clock.items(), key=lambda kv: -kv[1]))
    per = f'{busy / 1e6 / n:.2f} ms/frame' if n else '-'
    print(f'GPU | {name} | {n} frames | {per} | busy {busy / max(b - a, 1):.0%} | clock {mix}')
