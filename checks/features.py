"""
Text normalisation + feature hashing for the KindKeys message classifier.

THIS FILE IS THE SPEC. The exact same steps are re-implemented in
  android/app/src/main/java/com/kindkeys/app/check/ToxicityClassifier.kt
  ios/Shared/ToxicityClassifier.swift
and checked against checks/out/parity_vectors.json by unit tests on both platforms.
If you change anything here, change it there too and retrain.

Steps
1. Character pass: A-Z -> a-z; other printable ASCII (33..126) kept as is;
   everything else (whitespace, control chars, emoji, non-ASCII) -> ' '.
2. Split on ' ' into raw tokens. Skip tokens starting with "http", "www." or "@".
3. Per token: if it contains a letter a-z, apply the leet map (0->o 1->i 3->e
   4->a 5->s 7->t @->a $->s). Then keep a-z/0-9, drop ' and *
   ("don't"->"dont", "f*ck"->"fck"), and turn any other char into a split.
4. Collapse runs of the same character longer than 2 down to 2 ("sooooo"->"soo").
5. Keep at most MAX_WORDS words.

Features (a set of strings, so each counts once)
  "w|<word>"                     every word
  "b|<word> <next word>"         every adjacent pair
  "c|<gram>"                     3,4,5-char grams of "#" + word[:20] + "#"
Index = CRC32(feature as ASCII bytes) mod DIM. Value = 1/sqrt(#features).
Score = sigmoid(bias + sum(weight[index] * value)).
"""
import math
import zlib

DIM = 1 << 18
MAX_WORDS = 200
CHAR_GRAM_WORD_CAP = 20
LEET = {"0": "o", "1": "i", "3": "e", "4": "a", "5": "s", "7": "t", "@": "a", "$": "s"}


def _collapse(word: str) -> str:
    out = []
    run_char, run_len = "", 0
    for ch in word:
        if ch == run_char:
            run_len += 1
        else:
            run_char, run_len = ch, 1
        if run_len <= 2:
            out.append(ch)
    return "".join(out)


def normalize_words(text: str) -> list:
    chars = []
    for ch in text:
        o = ord(ch)
        if 65 <= o <= 90:
            chars.append(chr(o + 32))
        elif 33 <= o <= 126:
            chars.append(ch)
        else:
            chars.append(" ")
    words = []
    for raw in "".join(chars).split(" "):
        if not raw or raw.startswith("http") or raw.startswith("www.") or raw.startswith("@"):
            continue
        has_alpha = any("a" <= c <= "z" for c in raw)
        buf = []
        for c in raw:
            if has_alpha and c in LEET:
                c = LEET[c]
            if ("a" <= c <= "z") or ("0" <= c <= "9"):
                buf.append(c)
            elif c == "'" or c == "*":
                continue
            else:
                buf.append(" ")
        for part in "".join(buf).split(" "):
            if part:
                words.append(_collapse(part))
                if len(words) >= MAX_WORDS:
                    return words
    return words


def feature_strings(words: list) -> set:
    feats = set()
    for w in words:
        feats.add("w|" + w)
    for i in range(len(words) - 1):
        feats.add("b|" + words[i] + " " + words[i + 1])
    for w in words:
        p = "#" + w[:CHAR_GRAM_WORD_CAP] + "#"
        for n in (3, 4, 5):
            for i in range(len(p) - n + 1):
                feats.add("c|" + p[i:i + n])
    return feats


def featurize(text: str):
    """Returns (indices, value). Indices may repeat (hash collisions); they are summed."""
    feats = feature_strings(normalize_words(text))
    if not feats:
        return [], 0.0
    idx = [zlib.crc32(f.encode("ascii")) % DIM for f in feats]
    return idx, 1.0 / math.sqrt(len(feats))


def score(text: str, weights, bias: float) -> float:
    return score_words(normalize_words(text), weights, bias)


def score_words(words: list, weights, bias: float) -> float:
    feats = feature_strings(words)
    if not feats:
        idx, val = [], 0.0
    else:
        idx, val = [zlib.crc32(f.encode("ascii")) % DIM for f in feats], 1.0 / math.sqrt(len(feats))
    z = bias + sum(float(weights[i]) for i in idx) * val
    return 1.0 / (1.0 + math.exp(-z))


def phrase_match(words: list, phrases: list) -> str:
    """Returns the first phrase (already normalised) found as whole words, else "".
    A phrase ending in "$" only counts at the very end of the message, and is returned without the "$":
    "lemme tap$" catches "lemme tap" but not "lemme tap in" ("let me join")."""
    hay = " " + " ".join(words) + " "
    for p in phrases:
        if p.endswith("$"):
            if hay.endswith(" " + p[:-1] + " "):
                return p[:-1]
        elif " " + p + " " in hay:
            return p
    return ""


def strip_phrases(words: list, phrases: list) -> list:
    """The words with each phrase from `phrases` (whole words, the first listed that fits wins) replaced by "|".
    Used to take exaggerations out before looking for wellbeing phrases: "want to die of embarrassment" -> "| embarrassment"."""
    if not phrases:
        return words
    split = [p.split(" ") for p in phrases]
    out, i = [], 0
    while i < len(words):
        for p in split:
            if words[i:i + len(p)] == p:
                out.append("|")
                i += len(p)
                break
        else:
            out.append(words[i])
            i += 1
    return out


def classify(text: str, weights, meta: dict):
    """The decision the apps make. Returns (level, score, reason).
    level: "ok" | "warn" (show warning) | "alert" (show warning + tell parent if sent)
           | "wellbeing" (show supportive message + tell parent if sent)."""
    words = normalize_words(text)
    if not words:
        return "ok", 0.0, ""
    kept = strip_phrases(words, meta.get("wellbeing_except", []))
    wb = phrase_match(kept, meta["wellbeing_phrases"])
    if wb:
        return "wellbeing", 1.0, wb
    # An exaggeration ("dying of embarrassment") is left out of the score too, so the model's "die" doesn't warn.
    s = score_words(words if kept == words else [w for w in kept if w != "|"], weights, meta["bias"])
    reason = phrase_match(words, meta["alert_phrases"])
    if reason:
        s = max(s, meta["alert_threshold"])
    else:
        reason = phrase_match(words, meta["warn_phrases"])
        if reason:
            s = max(s, meta["warn_threshold"])
    if s >= meta["alert_threshold"]:
        return "alert", s, reason
    if s >= meta["warn_threshold"]:
        return "warn", s, reason
    return "ok", s, ""
