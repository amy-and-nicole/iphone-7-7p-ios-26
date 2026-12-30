"""mark_hardlinks.py <Apple mounts dir> <patch set dir>: a path that is a hard link to an earlier patched path (same inode in
Apple's image) becomes op H (nothing to apply: patching the first name already changed it; its bytes are still checked).
Run once after make_patchset.py (also called from it)."""
import os, sys
A, OUT = sys.argv[1:3]
rows = [l.rstrip('\n').split('\t') for l in open(OUT + '/manifest.tsv')]
seen = {}; n = 0
for r in rows:
    if r[1] != 'P': continue
    st = os.lstat(A + '/' + r[0] + r[2])
    if st.st_nlink < 2: continue
    k = (r[0], st.st_ino)
    if k in seen:
        first = seen[k]
        assert first[5] == r[5] and first[6] == r[6], ('hard links with different targets', first[2], r[2])
        if os.path.exists(OUT + '/payload/' + r[7]): os.remove(OUT + '/payload/' + r[7])
        r[1], r[7] = 'H', '-'; n += 1
    else: seen[k] = r
with open(OUT + '/manifest.tsv', 'w') as f:
    for r in rows: f.write('\t'.join(r) + '\n')
print('hard links marked', n)
