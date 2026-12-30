"""make_files.py <file sets dir (d10 d101 d11 d111)> <Apple 26.7.5 root> <SE 2 26.6.2 files, :-separated dirs> <15.8.8 files 4.7"> <15.8.8 files 5.5"> <bsdiff> <out dir>
Describes the files that are laid over the system for each iPhone 7 model, so that run.tool can put them together from Apple's own downloads.

files.tsv: models  op  path  mode  source  source path  sha256  payload or link target
   op C = Apple's file as it is, from source: 26 (iPadOS 26.7.5 root), se2 (iPhone SE 2 26.6.2 root), 15 (this iPhone's 15.8.8 root)
   op P = Apple's file with a change: bspatch <source file> <payload>       op N = our own file, payload = bspatch from an empty file
   op L = link                                                              op D = empty folder
"""
import collections, hashlib, os, stat, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
SETS, R26, SE2, F7, F7P, BSDIFF, OUT = sys.argv[1:8]
MODELS = ('d10', 'd101', 'd11', 'd111')
src = {'se2': SE2.split(':'), '26': [R26], '15:7': [F7], '15:7p': [F7P]}
size = lambda m: '7' if m in ('d10', 'd101') else '7p'
def sha(p):
    h = hashlib.sha256()
    with open(p, 'rb') as f:
        for b in iter(lambda: f.read(1 << 20), b''): h.update(b)
    return h.hexdigest()
def walk(r):
    for d, ds, fs in os.walk(r):
        for n in fs: yield os.path.relpath(os.path.join(d, n), r), os.path.join(d, n)
ours = collections.defaultdict(dict); links = collections.defaultdict(list); empty = collections.defaultdict(list)
for m in MODELS:
    top = SETS + '/' + m
    for d, ds, fs in os.walk(top):
        rel = os.path.relpath(d, top)
        assert stat.S_IMODE(os.lstat(d).st_mode) == 0o755, d
        if not ds and not fs: empty[rel].append(m)
        for n in fs + [x for x in ds if os.path.islink(d + '/' + x)]:
            p = d + '/' + n; q = os.path.relpath(p, top); assert '\t' not in q and '\n' not in q
            if os.path.islink(p): links[q, os.readlink(p)].append(m)
            else: ours[m][q] = p
with ThreadPoolExecutor(6) as e:
    jobs = [(m, q, p) for m in MODELS for q, p in ours[m].items()]; H = dict(zip(((m, q) for m, q, _ in jobs), e.map(lambda j: sha(j[2]), jobs)))
    sizes = {os.path.getsize(p) for _, _, p in jobs}; idx = {}
    for k, roots in src.items():
        # the big system image: the same path first, then only files of the right size and name
        c = [(q, p) for r in roots for q, p in walk(r) if not os.path.islink(p) and os.path.getsize(p) in sizes]
        idx[k] = collections.defaultdict(set)
        for (q, p), h in zip(c, e.map(lambda x: sha(x[1]), c)): idx[k][h].add(q)
rows = collections.defaultdict(list); todo = {}
for m, q, p in jobs:
    h = H[m, q]; mode = '%o' % stat.S_IMODE(os.lstat(p).st_mode)
    ks = ('se2', '15:' + size(m), '26')
    k = next((k for k in ks if q in idx[k].get(h, ())), None) or next((k for k in ks if idx[k].get(h)), None)      # the same path first
    if k: s = idx[k][h]; rows['C', q, mode, k.split(':')[0], q if q in s else min(s), h, '-'].append(m)
    else: todo.setdefault((q, mode, h), []).append((m, p))
def find(k, q):
    for r in src[k]:
        if os.path.isfile(r + '/' + q): return r + '/' + q
os.makedirs(OUT + '/payload/files', exist_ok=True)
def change(item):
    (q, mode, h), l = item; m, p = l[0]; n = OUT + '/payload/files/' + hashlib.sha1((q + h).encode()).hexdigest()[:12]
    same = len({size(x) for x, _ in l}) == 1
    best = None
    for k in ['26', 'se2'] + (['15:' + size(m)] if same else []) + [None]:
        b = '/dev/null' if k is None else find(k, q)
        if not b: continue
        t = n + '.' + str(k).replace(':', '_'); e0 = n + '.empty'
        if k is None: open(e0, 'w').close(); b = e0
        subprocess.run([BSDIFF, b, p, t], check=True)
        if k is None: os.remove(e0)
        z = os.path.getsize(t)
        if best is None or z < best[0]:
            if best: os.remove(best[1])
            best = (z, t, k)
        else: os.remove(t)
    os.rename(best[1], n + '.bsd'); k = best[2]
    return ('N' if k is None else 'P', q, mode, '-' if k is None else k.split(':')[0], '-' if k is None else q, h, 'files/' + os.path.basename(n) + '.bsd'), [x for x, _ in l]
with ThreadPoolExecutor(3) as e:
    for r, ms in e.map(change, sorted(todo.items(), key=lambda t: -os.path.getsize(t[1][0][1]))): rows[r] = ms
for (q, t), ms in links.items(): rows['L', q, '-', '-', '-', '-', t] = ms
for q, ms in empty.items(): rows['D', q, '755', '-', '-', '-', '-'] = ms
with open(OUT + '/files.tsv', 'w') as f:
    for r, ms in sorted(rows.items(), key=lambda x: (x[0][1], x[1])): f.write('\t'.join((','.join(ms),) + r) + '\n')
c = collections.Counter(r[0] + ' ' + r[3] for r in rows); print(dict(c), 'payload %.1f MB' % (sum(os.path.getsize(OUT + '/payload/files/' + x) for x in os.listdir(OUT + '/payload/files')) / 1e6))
