"""
Builds ios/Shared/Resources/emoji.json for the keyboard's emoji panel from the official
Unicode emoji list (ios/tools/unicode/emoji-test.txt, downloaded from unicode.org).

Categories and their order follow the iPhone emoji keyboard, including Apple's known
regrouping of Unicode's groups (hearts under Symbols, clothing under Smileys & People,
weather under Animals & Nature, sports people and instruments under Activity).

    python ios/tools/make_emoji.py
"""
import json
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "unicode", "emoji-test.txt")
OUT = os.path.join(os.path.dirname(HERE), "Shared", "Resources", "emoji.json")

CATEGORIES = [  # (id, title shown in the panel, SF Symbol for the bottom bar)
    ("people", "Smileys & People", "face.smiling"),
    ("nature", "Animals & Nature", "pawprint"),
    ("food", "Food & Drink", "fork.knife"),
    ("activity", "Activity", "basketball"),
    ("travel", "Travel & Places", "car"),
    ("objects", "Objects", "lightbulb"),
    ("symbols", "Symbols", "heart"),
    ("flags", "Flags", "flag"),
]
GROUP_TO_CAT = {
    "Smileys & Emotion": "people", "People & Body": "people", "Animals & Nature": "nature",
    "Food & Drink": "food", "Activities": "activity", "Travel & Places": "travel", "Objects": "objects",
    "Symbols": "symbols", "Flags": "flags",
}
SUBGROUP_TO_CAT = {  # Apple's regrouping
    "heart": "symbols", "emotion": "symbols",
    "clothing": "people",
    "sky & weather": "nature",
    "person-sport": "activity", "person-resting": "activity", "musical-instrument": "activity",
}
# Order of Unicode subgroups inside a category, where Apple's differs from Unicode's.
SUBGROUP_ORDER = {
    "activity": ["sport", "person-sport", "person-resting", "award-medal", "event", "arts & crafts",
                 "musical-instrument", "game"],
    "symbols": ["heart", "emotion"],
}
# The iPhone opens Symbols with the plain coloured hearts, then the other hearts.
HEARTS_FIRST = ["❤️", "🩷", "🧡", "💛", "💚", "💙", "🩵", "💜", "🖤", "🩶", "🤍", "🤎", "💔", "❤️‍🔥", "❤️‍🩹",
                "❣️", "💕", "💞", "💓", "💗", "💖", "💘", "💝", "💟"]
MOVE = {"💌": "objects"}  # love letter lives in Objects on iPhone
TONES = ["light skin tone", "medium-light skin tone", "medium skin tone", "medium-dark skin tone", "dark skin tone"]
LINE = re.compile(r"^(?P<cps>[0-9A-F ]+?)\s*;\s*(?P<status>[\w-]+)\s*#\s*(?P<emoji>\S+)\s+E(?P<ver>[\d.]+)\s+(?P<name>.+)$")


def main():
    group = subgroup = None
    items = []  # (cat, subgroup, emoji, version, name)
    by_name = {}
    variants = {}  # base name -> [variant emoji]
    for raw in open(SRC, encoding="utf-8"):
        raw = raw.rstrip("\n")
        if raw.startswith("# group:"):
            group = raw.split(":", 1)[1].strip()
            continue
        if raw.startswith("# subgroup:"):
            subgroup = raw.split(":", 1)[1].strip()
            continue
        m = LINE.match(raw)
        if not m or m["status"] != "fully-qualified" or group == "Component":
            continue
        name, emoji, ver = m["name"], m["emoji"], m["ver"]
        if ":" in name and any(t in name.split(":", 1)[1] for t in TONES):
            base, tones = name.split(":", 1)
            tones = [t.strip() for t in tones.split(",")]
            if all(t in TONES for t in tones) and len(set(tones)) == 1:  # one tone (or the same tone for both people)
                variants.setdefault(base.strip(), []).append(emoji)
            continue
        cat = MOVE.get(emoji) or SUBGROUP_TO_CAT.get(subgroup, GROUP_TO_CAT[group])
        items.append((cat, subgroup, emoji, ver, name))
        by_name[name] = emoji

    out = []
    for cid, title, icon in CATEGORIES:
        rows = [it for it in items if it[0] == cid]
        order = SUBGROUP_ORDER.get(cid, [])
        rows.sort(key=lambda it: order.index(it[1]) if it[1] in order else len(order))  # stable sort
        if cid == "symbols":
            rows.sort(key=lambda it: HEARTS_FIRST.index(it[2]) if it[2] in HEARTS_FIRST else len(HEARTS_FIRST))
        emoji = []
        for _, _, e, ver, name in rows:
            entry = {"e": e, "v": ver}
            if name in variants:
                entry["t"] = variants[name][:5]
            emoji.append(entry)
        out.append({"id": cid, "title": title, "icon": icon, "emoji": emoji})

    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, separators=(",", ":"))
    total = sum(len(c["emoji"]) for c in out)
    toned = sum(1 for c in out for e in c["emoji"] if "t" in e)
    print(f"{total} emoji ({toned} with skin tones) in {len(out)} categories -> {OUT} ({os.path.getsize(OUT) // 1024} KB)")
    for c in out:
        print(f"  {c['title']:<18} {len(c['emoji']):>4}  {''.join(x['e'] for x in c['emoji'][:12])}")


if __name__ == "__main__":
    main()
