"""CI: he is among the cards while results go on arriving. Two uiautomator dumps: the focused card and what is around it must be the same, in the same place."""
import sys
import xml.etree.ElementTree as ET


def words(n):
    return " ".join(t for x in n.iter() for t in (x.get("text"), x.get("content-desc")) if t)


def look(path):
    root = ET.parse(path).getroot()
    focused = [n for n in root.iter("node") if n.get("focused") == "true" and words(n)]
    cards = {(words(n), n.get("bounds")) for n in root.iter("node") if n.get("clickable") == "true" and "Light" in words(n) or "Garden House" in words(n) and n.get("clickable") == "true"}
    return (words(focused[-1]), focused[-1].get("bounds")) if focused else None, cards


was, cards = look(sys.argv[1])
now, later = look(sys.argv[2])
print("before:", was)
print("after: ", now)
print(f"cards on screen: {len(cards)}, still in their place: {len(cards & later)}")
sys.exit(0 if was and was == now and len(cards) >= 2 and cards <= later else 1)
