"""
Puts train.py's phrase lists into the exported model without training it again: the weights stay as
they are, only model.json's phrase lists change. Then runs train.py's checks and writes the parity
vectors again (with a few more messages), so both apps' tests check the new phrases.

    python checks/rephrase.py

Use it after changing only WELLBEING_PHRASES, ALERT_PHRASES, WARN_PHRASES, MUST_BE_OK or MUST_FLAG.
"""
import json
import os
import sys
from array import array

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import train  # noqa: E402  (only its lists and helpers: training runs in train.main())
from features import classify, normalize_words, score  # noqa: E402


def main():
    src = train.EXPORT_DIRS[0]
    weights = array("f")
    with open(os.path.join(src, "model.bin"), "rb") as f:
        weights.frombytes(f.read())
    if sys.byteorder != "little":
        weights.byteswap()
    with open(os.path.join(src, "model.json"), encoding="utf-8") as f:
        meta = json.load(f)
    assert len(weights) == meta["dim"]

    old_phrases = {k: set(meta[k]) for k in ("wellbeing_phrases", "alert_phrases", "warn_phrases")}
    meta["wellbeing_phrases"] = train.norm_phrases(train.WELLBEING_PHRASES)
    old_phrases["wellbeing_except"] = set(meta.get("wellbeing_except", []))
    meta["wellbeing_except"] = train.norm_phrases(train.WELLBEING_EXCEPT)
    meta["alert_phrases"] = train.norm_phrases(train.ALERT_PHRASES)
    meta["warn_phrases"] = train.norm_phrases(train.WARN_PHRASES)
    for k, old in old_phrases.items():
        added, dropped = sorted(set(meta[k]) - old), sorted(old - set(meta[k]))
        if added or dropped:
            print(f"{k}: +{len(added)} -{len(dropped)}")

    failed = train.wrong_answers(weights, meta)
    if failed:
        sys.exit("not exported, these messages got the wrong answer:\n" + "\n".join(failed))

    # The same messages as before, so the apps are checked against what they were, plus the checked lists.
    with open(os.path.join(train.PARITY_DIRS[0], "parity_vectors.json"), encoding="utf-8") as f:
        before = {v["text"]: v for v in json.load(f)}
    texts = list(before) + [t for t in train.MUST_BE_OK + train.MUST_FLAG if t not in before]
    parity = []
    for t in texts:
        level, s, reason = classify(t, weights, meta)
        parity.append({"text": t, "words": normalize_words(t), "score": score(t, weights, meta["bias"]),
                       "level": level, "final_score": s, "reason": reason})
        was = before.get(t)
        if was is None:
            print(f"  new      {level.upper():<9} {t!r}" + (f"   [phrase: {reason}]" if reason else ""))
        elif (was["level"], was["reason"]) != (level, reason):
            print(f"  CHANGED  {was['level']} -> {level.upper():<9} {t!r}   [phrase: {reason}]")

    for d in train.EXPORT_DIRS + [train.OUT]:
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "model.json"), "w", encoding="utf-8", newline="\n") as f:
            json.dump(meta, f, indent=2)
        if d == train.OUT:
            weights.tofile(open(os.path.join(d, "model.bin"), "wb"))
    for d in train.PARITY_DIRS + [train.OUT]:
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "parity_vectors.json"), "w", encoding="utf-8", newline="\n") as f:
            json.dump(parity, f, indent=1, ensure_ascii=False)
    print(f"wrote model.json and {len(parity)} parity vectors")


if __name__ == "__main__":
    main()
