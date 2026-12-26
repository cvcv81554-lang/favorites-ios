import collections, glob, re, subprocess
looks = collections.defaultdict(list)
for f in glob.glob("/tmp/favstack-*.txt"):
    v, k = re.match(r".*favstack-(\w+)-(\d+)", f).groups()
    fr = []
    for l in open(f, errors="replace"):
        m = re.match(r"\d+\s+(.+?)\s+0x\w+ (.*?) \+ \d+$", l)
        if m: fr.append((m[1].strip(), m[2]))
    looks[v].append((int(k), fr[2:]))
syms = sorted({s for l in looks.values() for _, fr in l for _, s in fr if s.startswith("$s")})
out = subprocess.run(["xcrun", "swift-demangle", "-simplified", "-compact"], input="\n".join(syms), text=True, capture_output=True).stdout.split("\n")
name = dict(zip(syms, out))
def n(s): return name.get(s, s)[:150]
for v, l in sorted(looks.items()):
    print("==== STACKS", v, len(l))
    c = collections.Counter()
    for _, fr in l: c.update({(a, n(s)) for a, s in fr})
    for (a, s), k in c.most_common(45): print(f"{k:4} {a} {s}")
    print("-- app frames")
    for (a, s), k in collections.Counter((a, n(s)) for _, fr in l for a, s in fr if a == "Favorites").most_common(40): print(f"{k:4} {s}")
l = sorted(looks.get("base", []))
for i in sorted({0, len(l) // 2, len(l) - 1}) if l else []:
    print("==== ONE LOOK", l[i][0])
    for a, s in l[i][1]:
        if a != "AttributeGraph": print("  ", a[:14], n(s))
