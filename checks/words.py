"""
Makes the iPhone keyboard's word list: how common each word is, and which words follow which. Swipe typing uses it
to tell words with a similar path apart, and the keys to tell which letters are likely next (their touch areas grow).

    python checks/words.py          (after the data for checks/train.py is in checks/data/raw)

Only counts leave this script: no message or comment is kept. Counted from the same text the message check is trained
on: Wikipedia talk-page comments (CC0), tweets, and ReThink's own chat examples. Swear words, slurs and sexual words
are left out, so swiping never offers one to a child (typing them letter by letter still works, and is still checked).

Writes ios/KindKeysKeyboard/words.txt, UTF-8, two parts with an empty line between them:
    word<TAB>score          most common first; score = round(100 * log2(times per billion words))
    word<TAB>next=score next=score ...      the words most often found after it
"""
import csv
import html
import math
import os
import re
import subprocess
import sys
import tempfile
from collections import Counter, defaultdict
from multiprocessing import Pool

HERE = os.path.dirname(os.path.abspath(__file__))
RAW = os.path.join(HERE, "data", "raw")
OUT = os.path.join(os.path.dirname(HERE), "ios", "KindKeysKeyboard", "words.txt")
WORDS, FOLLOWERS, PER_WORD = 24000, 15000, 24

TOKEN = re.compile(r"[A-Za-z]+(?:['\u2019][A-Za-z]+)*|[.!?\n]|[0-9_@#/\\<>\[\]{}|=*]+")

# Whole words, and pieces of words, never offered.
BAD_WORDS = set("""ass asses arse arses anal anus ballsack bastard bastards bitch biatch blowjob bollocks boner boob boobs boobies bra
breast breasts bugger bum bukkake butt butthole butts clit clitoris cock cocks coon coons crap crappy cum cums cumming cunt cunts damn damned
dammit dick dicks dickhead dildo douche dyke dykes ejaculate erection erotic fag fags faggot faggots fap feck fetish foreskin gangbang
genital genitals gook gooks goddamn handjob heil hell hentai hoe hoes hoez homo homos hooker horny incest jap japs jerkoff jizz kike kikes
kinky kkk kys lesbo masturbate masturbating masturbation milf molest molested molester naked nazi nazis negro negroes nig nigs nipple
nipples nude nudes nudity orgasm orgy orgies paedo paedophile paki pakis pantyhose pecker pedo pedophile pedophiles pedophilia penis
penises piss pissed pissing poon poop porn porno pornography prick pricks prostitute prostitutes pube pubes pubic pussies pussy
queer queers rape raped rapes raping rapist rapists rectum retard retarded retards scrotum semen sex sexed sexes sexual sexually sexy shemale
skank skanks slut sluts slutty smut sodomy sperm spic spics strapon suck sucked sucker suckers sucking sucks testicle testicles threesome
tit tits titties titty tosser towelhead tranny trannies turd twat twats vagina vaginal vibrator vulva wank wanker wankers wetback wetbacks
whore whores wop wops xxx thot thots simp phallus phallic bong meth cocaine heroin crackhead coochie dykes cooch gash hos ho hoe spaz spastic
suicide suicidal lynch lynched gtfo stfu wtf lmfao lmao omfg fml af smh tf bloodclaat
dumbass dumbasses badass badasses jackass jackasses smartass fatass asshat asshats niglet niglets dicked dicking dickface dickweed
stripper strippers pimp pimps pimping condom condoms viagra panties panty thong thongs lingerie sexiest sexier feminazi feminazis scumbag
scumbags pisses cocked puta puto assed arsed pervert perverts perverted escort escorts poof poofs poofter fagot buggers gayest gayer
transvestite pooper stoned dope lust lusty bisexuals seduce seduced seduction undress undressed moron morons moronic""".split())
BAD_PARTS = ("fuck", "fuk", "fck", "shit", "nigg", "cunt", "bitch", "faggot", "whore", "slut", "pussy", "wank", "cocksuck", "dickhead",
             "asshole", "arsehole", "motherf", "porn", "masturbat", "retard", "jizz", "dildo", "blowjob", "tranny", "niger-", "penis", "vagina", "bullsh")

# Everyday words for children and families that Wikipedia and Twitter say less often than chats do (times per million, at least).
EVERYDAY = {
    300: """hello hi hey mum mom dad yes no ok okay please thanks thank love you're i'm don't can't it's that's what's home school
            tonight tomorrow today later soon dinner food phone game bed sorry good night morning""",
    120: """homework bus train car park shop lunch breakfast tea pizza friend friends brother sister nan grandma grandad grandpa
            granny auntie uncle teacher class maths english science football practice birthday party cinema movie film music song
            minutes minute hour hours weekend monday tuesday wednesday thursday friday saturday sunday where when who how why
            coming going leaving waiting walking finished playing watching sleeping eating hungry tired bored happy sad sick
            cold hot funny cool nice great awesome brilliant pick call text message pic picture photo video wait miss hug""",
    50: """swimming dance dancing drawing painting reading piano guitar gymnastics netball basketball tennis rugby cricket goal team
           match score won lost playground sleepover trampoline bike scooter skateboard beach holiday holidays christmas easter halloween
           sweets chocolate crisps biscuits cookies cake burger chips pasta chicken sandwich toast cereal juice milk water drink
           minecraft roblox fortnite xbox playstation nintendo switch youtube tiktok snapchat instagram whatsapp netflix laptop tablet
           charger battery wifi password uniform shoes trainers jacket coat hoodie jumper bag keys lunchbox pencil homework's
           doctor dentist hospital headache tummy poorly feeling better worse nervous excited scared worried proud lonely upset angry
           puppy kitten dog cat hamster rabbit fish horse bestie besties mate mates haha hahaha lol omg yay yeah yep nope nah aww wow""",
}

DAYS = set("monday tuesday wednesday thursday friday saturday sunday christmas easter halloween english".split())

# Words whose capital the writer may leave out: always written with one.
ALWAYS = {"i": "I", "i'm": "I'm", "i'll": "I'll", "i've": "I've", "i'd": "I'd"}
# Typed without the apostrophe, these are another word far less often than a slip: the right one is offered instead.
SLIPS = set("""dont didnt doesnt isnt wasnt arent werent havent hasnt hadnt couldnt shouldnt wouldnt youre youve youll theyre theyve
theyll thats whats wheres theres heres hes shes wouldve couldve shouldve aint hows itll thatll im ive cant wont ur u r n b c d e f g h j k l m
o p q s t v w x y z ll ve re isn didn doesn wasn couldn wouldn shouldn aren weren hasn hadn haven ain utc http https www com org wp talkpage
nbsp html php ip rfc afd npov wikipedia wikipedian wikipedians admins ref refs url pov""".split())


def tokens(text):
    return [t.replace("\u2019", "'") for t in TOKEN.findall(text)]


def count(texts):
    words, pairs, cased = Counter(), Counter(), Counter()
    for text in texts:
        prev, start = None, True
        for t in tokens(text):
            if not t[0].isalpha():
                prev, start = None, True
                continue
            low = t.lower()
            words[low] += 1
            if not start and not (t.isupper() and len(t) > 1):
                cased[t] += 1
            if prev is not None:
                pairs[prev, low] += 1
            prev, start = low, False
    return words, pairs, cased


def sources():
    csv.field_size_limit(10 ** 8)
    wiki, seen = [], set()
    for name in ("wiki_train.csv", "wiki_validation.csv", "wiki_test.csv"):
        with open(os.path.join(RAW, name), encoding="utf-8") as f:
            for r in csv.DictReader(f):
                t = r["comment_text"][:3000]
                if t[:200] not in seen:  # copied notices and spam count once
                    seen.add(t[:200])
                    wiki.append(t)
    import pyarrow.parquet as pq
    tweets = [r["tweet"] for r in pq.read_table(os.path.join(RAW, "davidson.parquet")).to_pylist()]
    for split in ("train", "validation", "test"):
        tweets += [r["text"] for r in pq.read_table(os.path.join(RAW, f"tweeteval_offensive_{split}.parquet")).to_pylist()]
    tweets = [re.sub(r"\b(RT|URL|USER)\b|@\w+|https?://\S+", "\n", html.unescape(t)) for t in tweets]
    with open(os.path.join(HERE, "data", "curated_chat.tsv"), encoding="utf-8") as f:
        chat = [r["text"] for r in csv.DictReader(f, delimiter="\t")]
    return wiki, tweets, chat


def bad(w):
    return w in BAD_WORDS or w.replace("'s", "") in BAD_WORDS or any(p in w.replace("'", "") for p in BAD_PARTS)


def known(words):
    """The words Windows' own spelling checker knows (as written: "London", not "london"), so no typos and no one's
    username. Needs Windows: elsewhere, the list would have to be checked another way before it's shipped."""
    with tempfile.TemporaryDirectory() as d:
        a, b = os.path.join(d, "in.txt"), os.path.join(d, "out.txt")
        with open(a, "w", encoding="utf-8", newline="\n") as f:
            f.write("\n".join(words))
        said = subprocess.run(["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", os.path.join(HERE, "spell.ps1"),
                               "-In", a, "-Out", b], check=True, capture_output=True, text=True).stdout.strip()
        print("spelling checker:", said, "of", len(words))
        with open(b, encoding="utf-8") as f:
            return set(f.read().split("\n"))


def main():
    wiki, tweets, chat = sources()
    n = max(2, min(8, (os.cpu_count() or 4) - 2))
    with Pool(n) as pool:
        counted = pool.map(count, [wiki[i::n] for i in range(n)])
        w_words, w_pairs, cased = (sum((c[i] for c in counted), Counter()) for i in range(3))
    t_words, t_pairs, t_cased = count(tweets)
    c_words, c_pairs, _ = count(chat)
    totals = [sum(c.values()) for c in (w_words, t_words, c_words)]
    # A chat is more like a tweet than a talk page, but there are far fewer tweets: a rare word relies on the comments.
    share = (0.55, 0.37, 0.08)
    freq = defaultdict(float)
    for words, total, s in zip((w_words, t_words, c_words), totals, share):
        for w, k in words.items():
            freq[w] += s * k / total
    for per_million, listed in EVERYDAY.items():
        for w in listed.split():
            freq[w] = max(freq[w], per_million / 1e6)
    seen = Counter(w_words) + t_words + c_words
    everyday = {w for listed in EVERYDAY.values() for w in listed.split()}
    keep = [w for w in freq if w not in SLIPS and not bad(w) and len(w) <= 20 and (seen[w] >= 6 or w in everyday)
            and not re.search(r"(.)\1\1", w) and (len(w) > 1 or w in ("a", "i"))
            and (len(w) > 2 or freq[w] > 2e-5) and re.fullmatch(r"[a-z]+(?:'[a-z]+)?", w)]
    # As it's usually written in the middle of a sentence: "Monday", "London", "I'm", but "the".
    forms = defaultdict(Counter)
    for t, k in cased.items():
        forms[t.lower()][t] += k
    for t, k in t_cased.items():
        forms[t.lower()][t] += k

    def written(w):
        if w in ALWAYS:
            return ALWAYS[w]
        f = forms.get(w)
        if not f:
            return w
        best, k = f.most_common(1)[0]
        if w in everyday and w not in DAYS:
            return w
        return best if k >= 0.75 * sum(f.values()) and best[1:] == best[1:].lower() else w

    keep = sorted(keep, key=lambda w: -freq[w])[:2 * WORDS]
    # Slang and names of apps that the spelling checker doesn't know but children do ("haha", "tiktok") stay.
    right = known(sorted({form for w in keep for form in (w, written(w), w.capitalize())}))
    keep = [w for w in keep if w in everyday or w in right or written(w) in right or w.capitalize() in right]
    keep = sorted(keep, key=lambda w: -freq[w])[:WORDS]
    kept = set(keep)

    def score(p):
        return round(100 * math.log2(max(p, 1e-9) * 1e9))

    after = defaultdict(list)
    left = Counter()
    joined = defaultdict(float)
    for (words, pairs, total, s) in ((w_words, w_pairs, totals[0], share[0]), (t_words, t_pairs, totals[1], share[1]), (c_words, c_pairs, totals[2], share[2])):
        for (a, b), k in pairs.items():
            if a in kept and b in kept:
                joined[a, b] += s * k / total
                left[a, b] += k
    for (a, b), p in joined.items():
        if left[a, b] >= 4:
            after[a].append((p / freq[a], b))
    lines, room = [], FOLLOWERS
    for a in keep:
        best = sorted(after.get(a, []), reverse=True)[:PER_WORD]
        best = [(p, b) for p, b in best if p > 4 * freq[b] and p > 0.002]  # only where it says more than the word itself
        if best and room > 0:
            room -= len(best)
            lines.append(a + "\t" + " ".join(f"{b}={score(min(p, 1))}" for p, b in best))
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.writelines(f"{written(w)}\t{score(freq[w])}\n" for w in keep)
        f.write("\n")
        f.writelines(line + "\n" for line in lines)
    print(f"{len(keep)} words, {FOLLOWERS - room} pairs after {len(lines)} words, {os.path.getsize(OUT) // 1024} KB")
    print("first:", " ".join(written(w) for w in keep[:60]))
    print("last:", " ".join(keep[-30:]))
    for a in ("i", "see", "how", "thank", "good", "what", "can"):
        print(a, "->", " ".join(b for _, b in sorted(after[a], reverse=True)[:8]))


if __name__ == "__main__":
    sys.exit(main())
