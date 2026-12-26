#!/usr/bin/env python3
"""Fetch Alpine aarch64 (or x86_64) packages + dependencies from a fast mirror.

Usage: fetch-alpine.py <arch> <dest-dir> <pkg>...
Mirrors are tried in order; the first that serves APKINDEX wins.
Prints one absolute .apk path per line.
"""
import io, os, sys, tarfile, urllib.request, urllib.parse, re
from pathlib import Path

arch, dest, wanted = sys.argv[1], Path(sys.argv[2]), sys.argv[3:]
branch = os.environ.get("ALPINE_BRANCH", "edge")
MIRRORS = os.environ.get("ALPINE_MIRRORS", "https://mirrors.aliyun.com/alpine,https://mirrors.tuna.tsinghua.edu.cn/alpine,https://dl-cdn.alpinelinux.org/alpine").split(",")
repos = [f"{m}/{branch}/{r}/{arch}" for m in MIRRORS[:1] for r in ("main", "community")]
ROOT = os.environ.get("ALPINE_MIRRORS", "https://mirrors.aliyun.com/alpine,https://mirrors.tuna.tsinghua.edu.cn/alpine,https://dl-cdn.alpinelinux.org/alpine").split(",")[0]
repos = [f"{ROOT}/{branch}/{r}/{arch}" for r in ("main", "community")]
dest.mkdir(parents=True, exist_ok=True)
cache = dest / "APKINDEX"
cache.mkdir(exist_ok=True)

def fetch(url, timeout=90):
    last = None
    for m in MIRRORS:
        u = url.replace(ROOT, m, 1)
        try:
            req = urllib.request.Request(u, headers={"User-Agent": "curl/8.5"})
            with urllib.request.urlopen(req, timeout=timeout) as r:
                return r.read()
        except Exception as e:  # try next mirror
            last = e
            print(f"fetch-alpine: {u}: {e}", file=sys.stderr)
    raise last

pkgs, provides = {}, {}
for repo in repos:
    idx_path = cache / (repo.split("/")[-2] + ".tar.gz")
    if not idx_path.exists():
        idx_path.write_bytes(fetch(f"{repo}/APKINDEX.tar.gz"))
    with tarfile.open(fileobj=io.BytesIO(idx_path.read_bytes())) as t:
        text = t.extractfile("APKINDEX").read().decode()
    for block in text.strip().split("\n\n"):
        p = dict(l.split(":", 1) for l in block.splitlines() if ":" in l)
        p["repo"] = repo
        pkgs.setdefault(p["P"], p)
        for prov in p.get("p", "").split():
            provides.setdefault(prov.split("=")[0], p["P"])

todo, seen, out = [(w, "cmdline") for w in wanted], set(), []
while todo:
    name, why = todo.pop()
    name = provides.get(name, name)
    if name in seen:
        continue
    if name not in pkgs:
        sys.exit(f"no such package/provider: {name} (needed by {why})")
    seen.add(name); out.append(name)
    for dep in pkgs[name].get("D", "").split():
        if dep.startswith("!"):
            continue
        d = re.split(r"[<>=~]", dep, maxsplit=1)[0]
        if d.startswith("so:"):
            continue  # resolved through 'provides' of the package that ships the soname
        todo.append((d, name))

# resolve so: dependencies explicitly through provides
def resolve_sonames(names):
    extra = []
    for n in list(names):
        for dep in pkgs[n].get("D", "").split():
            if dep.startswith("so:"):
                p = provides.get(dep)
                if not p:
                    print("warning: no provider for", dep, "needed by", n, file=sys.stderr)
                elif p not in names and p not in extra:
                    extra.append(p)
    return extra
extra = resolve_sonames(seen)
while extra:
    n = extra.pop()
    if n in seen: continue
    seen.add(n); out.append(n)
    extra += resolve_sonames([n])

for name in sorted(out):
    p = pkgs[name]
    fn = f"{name}-{p['V']}.apk"
    path = dest / fn
    if not path.exists() or ("S" in p and path.stat().st_size != int(p["S"])):
        data = fetch(f"{p['repo']}/{fn}")
        if "S" in p and len(data) != int(p["S"]):
            sys.exit(f"size mismatch {fn}")
        path.write_bytes(data)
    print(path.resolve())
