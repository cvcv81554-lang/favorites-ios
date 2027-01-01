"""CI: he is among the cards while results go on arriving. Two uiautomator dumps: the focused card and what is around it must be the same, in the same place."""
import re
import sys
import xml.etree.ElementTree as ET


def words(n):
    """What a card says, without its site, quality and how many copies it has: a better copy may join a card that is on screen."""
    return re.sub(r"^(\d+p|4K) | (?:\d+p|4K)(?= )", " ", re.sub(r" (Eporner|RedTube|XVideos|HQporner)( \+\d+)?(?=\s|$)", "", " ".join(t for x in n.iter() for t in (x.get("text"), x.get("content-desc")) if t))).strip()


def look(path):
    root = ET.parse(path).getroot()
    focused = [n for n in root.iter("node") if n.get("focused") == "true" and words(n)]
    cards = {(words(n), n.get("bounds")) for n in root.iter("node") if n.get("clickable") == "true" and re.search("Light|Garden House|Blue Room|Golden Hour", words(n))}
    return (words(focused[-1]), focused[-1].get("bounds")) if focused else None, cards


was, cards = look(sys.argv[1])
now, later = look(sys.argv[2])
print("before:", was)
print("after: ", now)
print("moved: ", *sorted(cards - later), "now:", *sorted(later - cards), sep="\n  ")
print(f"cards on screen: {len(cards)}, still in their place: {len(cards & later)}")
# a long name runs while its card has the focus: at one moment it may be out of its frame
same = bool(was and now) and was[1] == now[1] and (set(was[0].split()) <= set(now[0].split()) or set(now[0].split()) <= set(was[0].split()))
sys.exit(0 if same and len(cards) >= 2 and cards <= later else 1)
