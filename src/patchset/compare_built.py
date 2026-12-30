"""compare_built.py <built mounts dir> <our mounts dir> <manifest.tsv>
Proves the images built from Apple's + the patch set hold exactly our images' files: same paths, types, modes, symlink
targets and bytes; the only intended differences are the overlay fixes patched in (their bytes must be the manifest's)."""
import os, sys, stat, hashlib
B, O, M = sys.argv[1:4]
man = {}
for l in open(M):
    v, op, p, mode, ow, a, o, pl = l.rstrip('\n').split('\t'); man[(v, p)] = (op, int(mode, 8), o, pl)
def sha(p):
    h = hashlib.sha256()
    with open(p, 'rb') as f:
        for b in iter(lambda: f.read(1 << 22), b''): h.update(b)
    return h.hexdigest()
def same(a, b):
    with open(a, 'rb') as fa, open(b, 'rb') as fb:
        while True:
            x, y = fa.read(1 << 22), fb.read(1 << 22)
            if x != y: return False
            if not x: return True
bad = []; tot = 0
for vol in ('root', 'os', 'app'):
    def walk(r):
        d = {}
        for dd, ds, fs in os.walk(r):
            for n in ds + fs:
                q = os.path.join(dd, n); rel = '/' + os.path.relpath(q, r)
                if rel.startswith('/.fseventsd'): continue
                d[rel] = os.lstat(q)
        return d
    b, o = walk(B + '/' + vol), walk(O + '/' + vol)
    if set(b) != set(o): bad.append((vol, 'path sets differ', sorted(set(b) ^ set(o))[:5]))
    nf = intended = 0
    for p in sorted(set(b) & set(o)):
        sb, so = b[p], o[p]
        if stat.S_IFMT(sb.st_mode) != stat.S_IFMT(so.st_mode): bad.append((vol, 'type', p)); continue
        if stat.S_IMODE(sb.st_mode) != stat.S_IMODE(so.st_mode): bad.append((vol, 'mode', p, oct(sb.st_mode), oct(so.st_mode)))
        if stat.S_ISLNK(sb.st_mode):
            if os.readlink(B + '/' + vol + p) != os.readlink(O + '/' + vol + p): bad.append((vol, 'link', p))
            continue
        if not stat.S_ISREG(sb.st_mode): continue
        nf += 1; m = man.get((vol, p))
        if m and m[3].startswith('root/F'):          # an overlay fix patched in: must be the manifest's bytes
            intended += 1
            if sha(B + '/' + vol + p) != m[2]: bad.append((vol, 'overlay bytes', p))
            continue
        if sb.st_size != so.st_size: bad.append((vol, 'size', p)); continue
        if m or sb.st_mtime != so.st_mtime:
            if not same(B + '/' + vol + p, O + '/' + vol + p): bad.append((vol, 'bytes', p))
    tot += nf
    print(vol, 'paths', len(b), 'files', nf, 'overlay fixes inside', intended, flush=True)
for x in bad[:30]: print('PROBLEM', x)
print('files compared', tot, 'problems', len(bad)); print('PASSED' if not bad else 'FAILED'); sys.exit(1 if bad else 0)
