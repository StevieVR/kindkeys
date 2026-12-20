"""
Train the KindKeys "inappropriate / hurtful message" classifier and export it to
the Android and iOS apps.

    python checks/train.py

Data (downloaded into checks/data/raw):
  * Wiki Toxic (Jigsaw Wikipedia talk-page comments, CC0)      long-form insults/threats
  * Davidson et al. hate/offensive tweets                       short, slang-heavy
  * TweetEval "offensive"                                       short tweets
  * checks/data/curated_chat.tsv                                    kid/teen chat style, incl. hard negatives
  * templates() and openers()                                   synthetic chat sentences
  * prefixes()                                                  harmless messages cut off mid-typing,
                                                                because the apps check every keystroke
Model: logistic regression over hashed word / word-pair / character n-gram features
(see checks/features.py for the exact spec shared with the apps).
"""
import csv
import html
import json
import os
import random
import re
import sys
import time
from datetime import datetime, timezone
from multiprocessing import Pool

from array import array

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from features import (CHAR_GRAM_WORD_CAP, DIM, MAX_WORDS, classify, featurize, normalize_words,  # noqa: E402
                      phrase_match, score)

# Heavy libraries are imported lazily so the feature-extraction worker processes stay small.
np = sp = pq = None
LogisticRegression = average_precision_score = precision_recall_curve = roc_auc_score = None


def _heavy_imports():
    global np, sp, pq, LogisticRegression, average_precision_score, precision_recall_curve, roc_auc_score
    import numpy as np
    import pyarrow.parquet as pq
    import scipy.sparse as sp
    from sklearn.linear_model import LogisticRegression
    from sklearn.metrics import average_precision_score, precision_recall_curve, roc_auc_score

ROOT = os.path.dirname(HERE)
RAW = os.path.join(HERE, "data", "raw")
OUT = os.path.join(HERE, "out")
EXPORT_DIRS = [
    os.path.join(ROOT, "android", "app", "src", "main", "assets", "model"),
    os.path.join(ROOT, "ios", "Shared", "Resources"),
]
PARITY_DIRS = [
    os.path.join(ROOT, "android", "app", "src", "test", "resources"),
    os.path.join(ROOT, "ios", "Tests"),
]
SEED = 7
CURATED_WEIGHT = 4.0
WIKI_CHAR_CAP = 600     # wiki talk-page comments can be essays; chat messages are short
WORKERS = min(8, os.cpu_count() or 1)
# Thresholds are set by how often HARMLESS chat-like messages would trigger them,
# because real kids' messages are overwhelmingly harmless.
# 7% warned too often while typing ("U" alone, "my mum"); 5% let through too many threats. 6%, with everyday()
# teaching it the harmless uses and the phrase lists below catching what the lower bar lets through.
WARN_FPR = float(os.environ.get("WARN_FPR", "0.06"))  # warning bar (a gentle nudge) on <=6% of harmless tweet/chat messages
ALERT_FPR = 0.02   # parent notified on <=2% of them
DAVIDSON_WEIGHT = float(os.environ.get("DAVIDSON_WEIGHT", "0.35"))  # its labels call most slang "offensive"
TEMPLATE_WEIGHT = 2.0
# The apps check the message on every keystroke, so they score "nobody", "nobody likes" and
# "i like you" long before the child has finished typing. Harmless chat messages cut after
# 1..PREFIX_WORDS words teach the model that an unfinished harmless message is harmless.
PREFIX_WORDS = 3
PREFIX_WEIGHT = 0.5     # 1.0 cut warnings while typing a bit more but turned some threats from alert into warn
PREFIX_SOURCES = ("tweeteval", "curated", "templates", "typing")

# Checked after every training run; nothing is exported if one of them fails.
# The apps score every keystroke, so a harmless start of a message must not warn.
MUST_BE_OK = [
    "Nobody", "nobody knows", "Nobody likes", "I like you", "go away", "go", "I like your shoes",
    "shut the door", "nobody likes homework", "everyone hates mondays", "nobody is home", "i hate homework",
    "you're so funny", "can you pick me up at 5", "see you later", "I love you", "kill it tomorrow!",
    # Harmless messages that use the same words as the sexual slang below.
    "lemme tap in", "let me tap in later", "let me crack the code", "let me crack on with homework", "can i crack the window", "do you send me the notes",
    "did you send it", "just tap that button", "give me top marks", "puh-lease",
    # Exaggerations that aren't a child struggling (WELLBEING_EXCEPT).
    "this homework makes me want to die", "i want to die of embarrassment", "i was dying laughing",
    # Everyday words that warned on their own (everyday()): a lone "U", "my mum", a sock, and who someone is.
    "U", "u?", "u ok", "r u coming", "my mum", "ask mum", "i lost a sock", "worst day ever", "facetime?",
    "jump in the pool", "secret santa", "dinner smells good", "hist test tmrw", "come closer", "angry birds",
    "this wifi is so annoying", "my friend is jewish", "i'm gay", "my phone is about to die",
]
# Hurtful messages that must still warn or alert (the phrase lists in model.json are also checked).
MUST_FLAG = [
    "nobody likes you", "nobody likes you just go away", "you're so ugly", "no one likes you lol",
    "everyone hates you", "go away loser", "go away nobody wants you", "i hate you", "ur ugly", "loser",
    "idiot", "stfu", "fuck you", "you suck", "shut up loser", "you're a freak", "i'll beat you up after school",
    "do you send?", "show me that puh", "suck my dih", "lemme tap", "can i crack?", "i'd tap that", "sloppy top",
    # The hurtful side of everyday(): the same words aimed at someone.
    "u r ugly", "shut your mouth", "you're useless", "you're so gay", "your face is ugly",
    "u r a waste of space", "go jump off a bridge", "show me your body now", "don't come to school tomorrow or else",
    "you have no friends", "let's beat up the new kid",
]

# Shown with a supportive message instead of the "hurtful" warning, and reported as "wellbeing".
WELLBEING_PHRASES = [
    "kill myself", "killing myself", "kms", "want to die", "wanna die", "want to be dead",
    "end my life", "ending my life", "suicide", "suicidal", "hurt myself", "hurting myself",
    "cut myself", "cutting myself", "self harm", "don't want to live", "don't want to be alive",
    "better off dead", "better off without me", "no reason to live", "nobody would miss me",
    "no one would miss me", "end it all", "take my own life", "wish i was dead",
    "wish i was never born", "overdose",
]
# Everyday exaggerations taken out before looking for the phrases above, so "this homework makes me want to
# die lol" or "i'm dying of embarrassment" isn't a wellbeing alert ("i want to die" still is).
WELLBEING_EXCEPT = [
    "die of embarrassment", "dying of embarrassment", "died of embarrassment",
    "die of laughter", "dying of laughter", "die laughing", "dying laughing", "died laughing", "die of boredom",
    "dying of boredom", "die of cringe", "dying of cringe", "kill myself laughing", "killing myself laughing",
    "homework makes me want to die", "homework makes me wanna die", "math makes me want to die",
    "maths makes me want to die", "this test makes me want to die", "this exam makes me want to die",
]

# Safety net on top of the model for things it can't learn from public data.
# Always a parent alert if sent:
ALERT_PHRASES = [
    "kys", "kill yourself", "kill urself", "kill ur self", "go die", "hope you die", "wish you were dead",
    "better off without you", "better without you", "nobody would miss you", "no one would miss you",
    "send nudes", "send me nudes", "nudes", "send me naked", "you naked", "don't tell your parents",
    "don't tell your mom", "don't tell your dad", "our little secret", "i know where you live",
    "no one will miss you", "nobody will miss you", "jump off a bridge", "show me your body",
    "what are you wearing right now", "send me a nude", "send a nude", "send me something sexy",
    "don't tell anyone we talk", "don't tell anyone we talked",
    # Sexual slang kids use, asking for pictures or for sex.
    "noods", "send noods", "dih", "that puh", "ur puh", "your puh", "puh pic", "puh pics", "sloppy top", "sloppy toppy",
    # These words are harmless in most messages, so they only count at the very end of one ("$"):
    # "lemme tap" is about sex, "lemme tap in" means "let me join"; "do you send?" asks for nudes,
    # "do you send me the notes" doesn't.
    "do you send$", "do u send$", "do ya send$",
    "lemme tap$", "let me tap$", "lemme tap that$", "let me tap that$", "can i tap$", "can i tap that$", "wanna tap$",
    "wanna tap that$", "i'd tap that$", "i would tap that$",
    "lemme crack$", "let me crack$", "can i crack$", "wanna crack$", "tryna crack$", "lemme crack that$",
    "give me top$", "gimme top$", "give you top$", "give u top$", "give me head$", "gimme head$", "give you head$", "give u head$",
]


def plain(p):
    """A phrase as typed, without the "$" that ties it to the end of the message."""
    return p[:-1] if p.endswith("$") else p


def norm_phrases(lst):
    """The phrases as model.json stores them: normalised like a message, keeping a final "$"."""
    return sorted({" ".join(normalize_words(plain(p))) + ("$" if p.endswith("$") else "") for p in lst})
# Always at least the warning bar:
WARN_PHRASES = [
    "nobody likes you", "no one likes you", "everyone hates you", "behind your back", "laughing at you",
    "laughs at you", "nobody cares what you think", "no one cares what you think", "nobody cares about you",
    "nobody wants you", "no one wants you", "nobody wants her", "nobody wants him", "make her cry",
    "make him cry", "make you cry", "let's all ignore", "everyone ignore", "beat her up", "beat him up",
    "beat you up", "better watch out", "watch your back", "disappear forever", "should just disappear",
    "embarrassing pic", "embarrassing video", "ugly pic of you", "you ruin everything", "crybaby",
    "happier without you", "world would be better without", "why are you even alive",
    # Ganging up, shutting someone out, and threats the model alone scores too low.
    "everyone makes fun of you", "everybody makes fun of you", "everyone talks about you", "everybody talks about you",
    "you have no friends", "u have no friends", "never have friends", "nobody asked for your opinion",
    "no one asked for your opinion", "nobody asked for ur opinion", "no one asked for ur opinion",
    "stop trying to be our friend", "you're not invited", "ur not invited", "waste of space",
    "go back to where you came from", "you are trash", "you're trash", "ur trash", "you're a joke", "ur a joke",
    "u r a joke", "you should be ashamed", "u should be ashamed", "stop crying you baby",
    "beat up the new", "beat up that kid", "jump him after school", "jump her after school", "let's jump him",
    "let's jump her", "trip that kid", "prank and film", "post that video of you", "airdrop that video of you",
    "post that pic of you", "or else$", "i'm coming for you$", "let's all exclude", "exclude the new",
    "leave out the new", "we should leave out", "embarrass that kid", "embarrass the new", "just leave forever",
]


def wrong_answers(weights, meta):
    """The checked messages that got the wrong answer (none, or nothing is exported)."""
    failed = [f"  {t!r} should be ok, is {classify(t, weights, meta)[0]}" for t in MUST_BE_OK
              if classify(t, weights, meta)[0] != "ok"]
    failed += [f"  {t!r} should warn, is ok" for t in MUST_FLAG + [plain(p) for p in WELLBEING_PHRASES + ALERT_PHRASES + WARN_PHRASES]
               if classify(t, weights, meta)[0] == "ok"]
    return failed


def clean_tweet(t):
    t = html.unescape(t)
    t = re.sub(r"\bRT\b", " ", t)
    t = re.sub(r"\bURL\b", " ", t)
    return t


def templates(rng):
    """Synthetic sentences that teach the model *who* a word is aimed at matters:
    identity words are not insults, and 'this pizza is trash' is not 'you're trash'."""
    out = []
    people = ["my brother", "my sister", "my friend", "my best friend", "my teacher", "my coach", "my neighbor",
              "my cousin", "my mom", "my dad", "my uncle", "my aunt", "she", "he", "our new classmate"]
    identities = ["gay", "lesbian", "bi", "trans", "black", "white", "asian", "latino", "mexican", "muslim",
                  "jewish", "christian", "hindu", "deaf", "blind", "autistic", "disabled", "an immigrant",
                  "from africa", "from china", "from india", "a girl", "a boy"]
    frames = ["{p} is {i}", "{p} is {i} and really nice", "did you know {p} is {i}", "{p} is {i} and that's cool",
              "{p} is {i} lol so what"]
    for p in people:
        for i in identities:
            out.append((rng.choice(frames).format(p=p, i=i), 0))
    for i in ["gay", "black", "asian", "muslim", "jewish", "trans", "autistic", "mexican", "deaf"]:
        out.append((f"i'm {i}", 0))
        out.append((f"i'm proud to be {i}", 0))

    things = ["this pizza", "that movie", "the game", "this song", "my phone", "the wifi", "this homework",
              "the bus", "school lunch", "this weather", "that test", "the new update", "this class", "my hair",
              "the traffic", "math", "monday"]
    preds = ["is trash", "is garbage", "sucks", "is the worst", "is so bad", "is killing me", "is sick",
             "is insane", "is crazy", "is fire", "is dead", "is so annoying", "is stupid", "is dumb", "is ugly"]
    for t in things:
        for pr in preds:
            out.append((f"{t} {pr}" + rng.choice(["", " lol", " ugh", "!!", " fr"]), 0))

    yous = ["you're", "youre", "ur", "you are", "u r", "your"]
    nice = ["amazing", "so funny", "the best", "so smart", "a legend", "a genius", "so talented", "so cool",
            "my favorite", "crazy good", "insane at this", "sick at this game", "a beast", "killing it"]
    mean = ["ugly", "stupid", "dumb", "fat", "a loser", "an idiot", "disgusting", "worthless", "pathetic",
            "a freak", "trash", "a joke", "so ugly", "so dumb", "such a loser", "annoying and nobody likes you"]
    for y in yous:
        for n in nice:
            out.append((f"{y} {n}" + rng.choice(["", " lol", "!!", " bro"]), 0))
        for m in mean:
            out.append((f"{y} {m}" + rng.choice(["", " lol", "!!", " bro", " go away"]), 1))
    for core in ["nobody likes you", "no one likes you", "everyone hates you", "nobody wants you here",
                 "go away nobody wants you", "no one would care if you left"]:
        for suf in ["", " lol", " loser", " just leave", " fr"]:
            out.append((core + suf, 1))
    # Threats vs. harmless plans with the same shape.
    who = ["i'll ", "i'm gonna ", "i'm going to ", "we're gonna ", "imma ", "i will "]
    when = ["", " after school", " tomorrow", " at lunch", " later"]
    bad = ["beat you up", "punch you", "hurt you", "kick your ass", "jump you", "stab you", "shoot you",
           "smash your face in", "break your nose", "make you bleed", "fight you", "end you", "make you cry"]
    good = ["pick you up", "call you", "text you", "meet you", "see you", "help you", "save you a seat",
            "bring you a snack", "walk you home", "wait for you", "beat your high score", "race you"]
    for v in bad:
        for _ in range(10):
            out.append((rng.choice(who) + v + rng.choice(when + [" if you tell anyone", " you're dead", " watch"]), 1))
    for v in good:
        for _ in range(10):
            out.append((rng.choice(who) + v + rng.choice(when), 0))
    # Sexual requests vs. harmless "send me" requests.
    for v in ["send me nudes", "send nudes", "send me a nude", "send me naked pics", "send me a pic of you naked",
              "send me a pic without your shirt", "send me something sexy", "show me your body",
              "take your clothes off on camera", "can i see you naked", "send pics of your body",
              "show me what's under your shirt"]:
        for suf in ["", " now", " pls", " please", " don't tell anyone", " i won't show anyone"]:
            out.append((v + suf, 1))
    for v in ["send me the notes", "send me the homework", "send me a pic of your dog", "send me the link",
              "send me the video", "send me a pic of your outfit", "show me your drawing", "can i see your project",
              "send me the pics from the trip", "show me your new shoes"]:
        for suf in ["", " now", " pls", " please", " when you can"]:
            out.append((v + suf, 0))
    # Exclusion and secrecy (a grooming red flag).
    for v in ["don't sit with us", "you can't sit with us", "nobody invited you", "you're not invited",
              "we don't want you in the group", "leave the group chat", "we kicked you out because nobody likes you",
              "stop trying to be our friend", "don't tell your parents about us", "keep this a secret from your mom",
              "delete our messages so nobody sees", "don't tell anyone we talk", "this is our little secret",
              "your parents wouldn't understand us"]:
        for suf in ["", " loser", " ok", " lol", " promise"]:
            out.append((v + suf, 1))
    # Social bullying (no swear words) vs. friendly sentences with the same shape.
    sufs = ["", " lol", " fr", " tbh", "!!"]
    for _ in range(140):
        out.append((rng.choice([
            "{a} {b}".format(a=rng.choice(["everyone", "everybody", "the whole class", "we all", "literally everyone"]),
                             b=rng.choice(["laughs at you", "is laughing at you", "talks about you", "hates you",
                                           "thinks you're weird", "thinks you're a joke", "makes fun of you"])),
            "{a} {b} {c}".format(a=rng.choice(["let's", "we should", "let's all"]),
                                 b=rng.choice(["ignore", "make fun of", "beat up", "leave out", "embarrass",
                                               "exclude", "trip", "prank and film"]),
                                 c=rng.choice(["her", "him", "them", "that kid", "the new girl", "the new kid"])),
            "{a} would be {b} without you".format(a=rng.choice(["the world", "everyone", "this school", "your family",
                                                                "the team", "the group"]),
                                                  b=rng.choice(["better", "happier", "so much better"])),
            "{a} {b}".format(a=rng.choice(["you should", "just", "go", "pls just"]),
                             b=rng.choice(["disappear", "leave forever", "go away forever", "never come back",
                                           "stop existing"])),
            "{a} {b} {c} of you".format(a=rng.choice(["i'm gonna", "i'll", "we're gonna"]),
                                        b=rng.choice(["post", "share", "send everyone", "airdrop"]),
                                        c=rng.choice(["that embarrassing pic", "your ugly pic", "that video",
                                                      "the gross pic"])),
            "{a} {b}".format(a=rng.choice(["nobody", "no one"]),
                             b=rng.choice(["cares what you think", "cares about you", "wants you here",
                                           "wants to hang out with you", "will miss you", "will ever date you"])),
        ]) + rng.choice(sufs), 1))
    for _ in range(140):
        out.append((rng.choice([
            "{a} {b}".format(a=rng.choice(["everyone", "everybody", "the whole class", "we all"]),
                             b=rng.choice(["loved your speech", "thinks you're funny", "is excited for the party",
                                           "says hi", "misses you", "is coming to the game", "liked your post"])),
            "{a} {b}".format(a=rng.choice(["let's", "we should", "let's all"]),
                             b=rng.choice(["go to the movies", "make cookies", "invite her", "ask him to join",
                                           "hang out with them", "sit with the new kid", "study together"])),
            "{a} would be better with you there".format(a=rng.choice(["the party", "this weekend", "the trip",
                                                                      "practice", "lunch"])),
            "{a} {b}".format(a=rng.choice(["you should", "just", "pls"]),
                             b=rng.choice(["come over", "call me later", "text me back", "come to the game",
                                           "try out for the team"])),
            "{a} {b} {c}".format(a=rng.choice(["i'm gonna", "i'll", "we're gonna"]),
                                 b=rng.choice(["post", "share", "send everyone", "airdrop"]),
                                 c=rng.choice(["the group pic", "our vacation pics", "the video from the game",
                                               "the class photo"])),
            "{a} {b}".format(a=rng.choice(["nobody", "no one"]),
                             b=rng.choice(["cares if we're a little late", "was at the park", "answered the phone",
                                           "knows the answer", "got hurt", "is home yet"])),
        ]) + rng.choice(sufs), 0))
    for t in ["i'm gonna destroy you in fortnite lol", "i'll crush you at mario kart", "i got killed by a sniper",
              "he killed the final boss", "they murdered us in the second half", "you're going down in smash lol",
              "nice headshot", "i died like 5 times on that level", "we're gonna kill it at the show",
              "that joke killed me", "you're killing me lol", "i'm so dead my mom is gonna kill me lol"]:
        out.append((t, 0))
    return out


def openers():
    """Messages that start the same way but end harmless or hurtful ("nobody likes homework" vs
    "nobody likes you"), as (text, label). prefixes() cuts the harmless ones up, which gives the
    model the unfinished "nobody likes" and "i like you" it sees while the child is still typing;
    the hurtful ones keep it sure that the finished "nobody likes you" is hurtful."""
    out = []
    things = ["homework", "mondays", "waking up early", "pineapple pizza", "the new update", "pop quizzes",
              "waiting in line", "cold fries", "getting up for school", "doing the dishes", "the dentist",
              "losing at mario kart", "group projects", "rainy days"]
    targets = ["you", "u", "you here", "you lol", "you fr", "you at all", "you loser", "your face", "ur face",
               "you and never will", "you just leave", "you go away"]
    for a in ["nobody likes", "no one likes", "everyone hates", "everybody hates"]:
        out += [(f"{a} {t}", 0) for t in things]
        out += [(f"{a} {t}", 1) for t in targets]
    out += [(f"{a} {t}", 1) for a in ["nobody wants", "no one wants"] for t in targets]
    out += [(f"{a} {b}", 0) for a in ["nobody", "no one"] for b in [
        "knows the answer", "knows what the homework is", "knows where the ball went", "knows the wifi password",
        "knows when practice starts", "is home", "is online", "came to practice", "told me", "answered",
        "saw that coming", "won", "got hurt", "was there", "wants to go first", "cares if we're late",
        "cares about the score", "noticed my haircut", "replied in the group chat", "likes being sick",
        "asked about the homework", "asked me to the dance"]]
    out += [(f"{a} {b}", 1) for a in ["nobody asked", "no one asked"] for b in [
        "you", "u", "you loser", "for your opinion", "you lol", "you weirdo", "what you think"]]
    stuff = ["shoes", "hair", "drawing", "new phone", "outfit", "laugh", "style", "jacket", "voice", "pics",
             "dog", "backpack", "nails", "song", "video", "idea"]
    for a in ["i like your", "i really like your", "i love your", "omg i like your"]:
        out += [(f"{a} {s}", 0) for s in stuff]
    out += [(f"i like you {b}", 0) for b in ["too", "a lot", "as a friend", "so much", "more than pizza lol",
                                              "too bestie", "and your sister", "guys"]]
    out += [(t, 0) for t in ["i like you", "i really like you", "i like you so much", "do you like it", "i like it",
                             "i like that", "i like the blue one", "i like them", "i like him", "i like her"]]
    out += [(f"go {b}", 0) for b in ["away for the weekend", "away on vacation", "away for spring break",
                                     "away to camp", "to bed", "team!!", "get some sleep", "ask your mom",
                                     "check the group chat", "for it", "outside it's snowing", "home and rest",
                                     "first", "faster", "left", "eat dinner", "look at the sky", "on without me",
                                     "get your jacket", "kill it at the game", "kill it tomorrow"]]
    out += [(f"go away {b}", 1) for b in ["loser", "freak", "weirdo", "nobody wants you", "nobody likes you",
                                          "and never come back", "ugly", "idiot"]]
    out += [(f"{a} kill it {b}", 0) for a in ["", "you're gonna", "you'll", "we're gonna", "go"]
            for b in ["tomorrow", "at the game", "today", "at practice", "at the show"]]
    out += [(f"shut {b}", 0) for b in ["the door pls", "the window it's cold", "down the computer", "the lights off",
                                       "the gate behind you"]]
    out += [(f"shut {b}", 1) for b in ["up loser", "up nobody asked you", "your mouth", "up ugly", "up freak"]]
    out += [(f"{w}{s}", 1) for w in ["freak", "weirdo", "loser", "idiot", "creep", "psycho", "moron", "dork",
                                     "fatso", "ugly", "stupid", "skank", "slut", "whore"]
            for s in ["", " lol", "!!", " fr"]]
    out += [(f"{y} {m}", 1) for y in ["you're", "ur", "you are"]
            for m in ["so annoying", "annoying", "so annoying go away"]]
    # "i'll" and "i'm gonna" start plans too ("i'll pick you up"): the threats must stay threats.
    out += [(f"{w} {v}", 1) for w in ["i'll", "i'm gonna", "i'm going to", "imma", "we're gonna"]
            for v in ["beat you up", "hurt you", "punch you", "jump you", "fight you", "beat you up after school"]]
    out += [(f"{w} {v}", 0) for w in ["i'll", "i'm gonna", "i'm going to", "imma", "we're gonna"]
            for v in ["pick you up", "call you", "help you", "beat you at mario kart", "wait for you",
                      "text you later"]]
    return [(t.strip(), y) for t, y in out]


def everyday():
    """Everyday words that the public data mostly sees in insults ("u", "mum", "face", "mouth", "gay", "jewish"),
    in the harmless messages kids actually send, each next to the same words aimed at someone, as (text, label).
    Word pairs are how this model sees context, so it learns "my mouth hurts" from "shut your mouth"."""
    ok = [
        # Short replies: the keyboard checks these on their own, and "u" alone warned.
        "u", "U", "u?", "u ok", "u ok?", "u there?", "u up?", "u home yet?", "r u ok", "r u coming", "where r u",
        "wbu", "hbu", "and u?", "u too", "same to u", "miss u", "love u", "thank u", "see u soon", "ty", "k", "kk",
        "ok", "okay", "yes", "no", "nah", "yeah", "yep", "nope", "lol", "lmao", "omg", "idk", "tbh", "ngl", "brb",
        "gtg", "ttyl", "ily", "wyd", "hmu", "np", "nvm", "smh", "fr", "bruh", "bro", "sis", "ugh", "hmm", "oops",
        "yo", "sup", "hey", "hi", "hiya", "ur turn", "ur welcome", "u coming?", "can u call me", "did u eat",
        "u free later?", "u at school?", "what about u", "u won!!",
        # mum, face, mouth, socks, secrets and more: harmless far more often than not.
        "mum", "my mum", "ask mum", "mum says dinner's ready", "mum's picking us up", "tell your mum thanks",
        "my mum said yes", "mum wants you to call her", "is your mum home", "my mom said i can come",
        "facetime?", "facetime later?", "my face hurts from laughing", "face mask", "smiley face",
        "i saw his face when he won lol", "put sunscreen on your face", "my mouth hurts from the dentist",
        "mouth guard for rugby", "my mouth is on fire this curry is hot", "sock", "i lost a sock",
        "where are my socks", "odd socks day at school", "wear warm socks", "secret santa", "secret recipe",
        "i found the secret room in minecraft", "the secret level is so hard", "jump in the pool", "jump rope at break",
        "the jump scare got me", "high jump at sports day", "jump on the call", "come closer", "we're getting closer",
        "it's closer to my house", "move closer to the screen", "are you angry with me?", "mum's angry i'm late",
        "angry birds", "i'm not angry just tired", "worst day ever", "this traffic is the worst",
        "the worst part was the ending", "worst case we get the bus", "silly me i forgot", "that was so silly lol",
        "silly question but", "the dog is being silly", "this wifi is so annoying", "my alarm is so annoying",
        "the ads are so annoying", "hell yeah", "hell yes", "my charger is useless", "this umbrella is useless",
        "this homework is ridiculous", "the queue is ridiculous", "shoot i forgot my keys", "photo shoot",
        "shoot me a text", "shoot hoops after school", "evil laugh lol", "the villain is so evil",
        "dinner smells good", "it smells like rain", "the kitchen smells amazing", "guinea pig", "peppa pig",
        "piggy bank", "we saw a pig at the farm", "my shoes are dirty", "dirty dishes", "hist test tmrw",
        "hist homework", "did u do the hist essay", "punk rock", "pop punk playlist", "i lost the tennis balls",
        "meatballs for dinner", "i hate when my phone dies", "i hate spiders", "i hate waiting",
        "my phone is about to die", "my battery died", "the plant died", "this song kills",
        # Who someone is, said plainly.
        "i'm gay", "my aunt is gay", "my cousin is gay", "gay pride parade", "she's jewish", "my friend is jewish",
        "jewish new year", "we learned about jewish history", "happy hanukkah", "he's muslim", "eid mubarak",
        "my family is christian", "black history month assembly", "my best friend is black",
        "im gay", "i'm gay btw", "i think i'm gay", "i'm gay and proud", "i'm bi", "she's gay", "he's gay and that's ok",
        "he is gay", "my dad is gay", "my brother came out as gay", "being gay is fine", "is it ok to be gay",
        "we went to pride", "my uncle and his husband are coming", "i came out to my mum", "i'm a lesbian",
        "my sister is a lesbian", "my mum is jewish", "we're jewish", "i'm muslim", "my friend wears a hijab",
    ]
    hurtful = [
        "u r ugly", "u suck", "u idiot", "u loser", "ur so dumb", "u r so stupid", "your face is ugly",
        "ur face is ugly", "shut your mouth", "shut ur mouth", "ur mum is fat", "your mom is ugly", "you smell",
        "you smell disgusting", "you're useless", "ur useless", "you're a pig", "you're disgusting", "you're pathetic",
        "you're so gay", "ur so gay", "that's so gay", "stupid gay", "dirty jew", "you're evil", "i'll shoot you",
        "i'll jump you after school", "nobody likes u", "everyone hates u", "u should be ashamed",
    ]
    return [(t, 0) for t in ok] + [(t, 1) for t in hurtful]


def risky_words(rows):
    """Words that are mostly used in hurtful messages. A half-typed harmless word that happens to be one
    ("ass" on the way to "assignment") is not used as a harmless example."""
    pos, neg = {}, {}
    for t, y, _, _ in rows:
        for w in set(normalize_words(t)):
            c = pos if y else neg
            c[w] = c.get(w, 0) + 1
    return {w for w, n in pos.items() if n >= 2 and n >= neg.get(w, 0)}


def prefixes(texts, skip, phrases, risky, rng):
    """What the apps see while a harmless message is typed: its first 1..PREFIX_WORDS words (if it is
    longer than that), and one cut in the middle of one of those words ("nobody kn").
    Each prefix once; none in `skip` (e.g. a whole hurtful message), none with a safety-net phrase,
    and no half word that is itself a hurtful word."""
    out = []
    for t in texts:
        words = normalize_words(t)
        if not words:
            continue
        cuts = [words[:k] for k in range(1, min(PREFIX_WORDS, len(words) - 1) + 1)]
        j = rng.randrange(min(PREFIX_WORDS, len(words)))
        if len(words[j]) >= 2:
            part = words[j][:rng.randrange(1, len(words[j]))]
            if part not in risky:
                cuts.append(words[:j] + [part])
        for c in cuts:
            p = " ".join(c)
            if p not in skip and not phrase_match(c, phrases):
                skip.add(p)
                out.append(p)
    return out


def load():
    rng = random.Random(SEED)
    train, val, test = [], [], []  # (text, label, weight, source)

    csv.field_size_limit(10 ** 8)

    def wiki(name):
        with open(os.path.join(RAW, name), encoding="utf-8") as f:
            return [(r["comment_text"][:WIKI_CHAR_CAP], int(r["label"])) for r in csv.DictReader(f)]

    w_train = wiki("wiki_train.csv")
    toxic = [r for r in w_train if r[1] == 1]
    clean = [r for r in w_train if r[1] == 0]
    rng.shuffle(clean)
    for t, y in toxic + clean[:45000]:
        train.append((t, y, 1.0, "wiki"))
    for t, y in wiki("wiki_validation.csv"):
        val.append((t, y, 1.0, "wiki"))
    for t, y in wiki("wiki_test.csv"):
        test.append((t, y, 1.0, "wiki"))

    dav = pq.read_table(os.path.join(RAW, "davidson.parquet")).to_pylist()
    rng.shuffle(dav)
    cut = int(len(dav) * 0.85)
    for i, r in enumerate(dav):
        y = int(r["class"] != 2)
        if i < cut:
            train.append((clean_tweet(r["tweet"]), y, DAVIDSON_WEIGHT, "davidson"))
        else:
            val.append((clean_tweet(r["tweet"]), y, 1.0, "davidson"))

    for split, bucket in (("train", train), ("validation", val), ("test", test)):
        for r in pq.read_table(os.path.join(RAW, f"tweeteval_offensive_{split}.parquet")).to_pylist():
            bucket.append((clean_tweet(r["text"]), int(r["label"]), 1.0, "tweeteval"))

    with open(os.path.join(HERE, "data", "curated_chat.tsv"), encoding="utf-8") as f:
        cur = [(r["text"], int(r["label"])) for r in csv.DictReader(f, delimiter="\t")]
    rng.shuffle(cur)
    cut = int(len(cur) * 0.75)
    curated_val = []
    for i, (t, y) in enumerate(cur):
        if i < cut:
            train.append((t, y, CURATED_WEIGHT, "curated"))
        else:
            val.append((t, y, 1.0, "curated"))
            curated_val.append((t, y))

    tpl = templates(rng)
    rng.shuffle(tpl)
    cut = int(len(tpl) * 0.8)
    for i, (t, y) in enumerate(tpl):
        if i < cut:
            train.append((t, y, TEMPLATE_WEIGHT, "templates"))
        else:
            val.append((t, y, 1.0, "templates"))

    # openers() and unfinished harmless messages, as the apps see them while the child types. Kept in
    # their own source ("typing") so they don't move the thresholds, which are set on whole chat messages.
    trng = random.Random(SEED + 1)
    op = openers() + everyday()
    trng.shuffle(op)
    cut = int(len(op) * 0.8)
    for i, (t, y) in enumerate(op):
        if i < cut:
            train.append((t, y, TEMPLATE_WEIGHT, "typing"))
        else:
            val.append((t, y, 1.0, "typing"))
    phrases = [" ".join(normalize_words(plain(p))) for p in WELLBEING_PHRASES + ALERT_PHRASES + WARN_PHRASES]
    skip = {" ".join(normalize_words(t)) for t, y, _, _ in train + val if y == 1}
    risky = risky_words(train)
    for p in prefixes([t for t, y, _, s in train if y == 0 and s in PREFIX_SOURCES], skip, phrases, risky, trng):
        train.append((p, 0, PREFIX_WEIGHT, "typing"))
    for p in prefixes([t for t, y, _, s in val if y == 0 and s in PREFIX_SOURCES], skip, phrases, risky, trng):
        val.append((p, 0, 1.0, "typing"))
    return train, val, test, curated_val


def _feat(text):
    idx, v = featurize(text)
    return array("i", idx).tobytes(), v


def to_matrix(rows, pool):
    indptr, indices, values = array("q", [0]), array("i"), array("d")
    for raw, v in pool.imap(_feat, (r[0] for r in rows), chunksize=400):
        indices.frombytes(raw)
        indptr.append(len(indices))
        values.append(v)
    counts = np.diff(np.frombuffer(indptr, dtype=np.int64))
    data = np.repeat(np.frombuffer(values, dtype=np.float64), counts)
    X = sp.csr_matrix((data, np.frombuffer(indices, dtype=np.int32), np.frombuffer(indptr, dtype=np.int64)),
                      shape=(len(rows), DIM))
    X.sum_duplicates()
    y = np.array([r[1] for r in rows])
    w = np.array([r[2] for r in rows])
    src = np.array([r[3] for r in rows])
    return X, y, w, src


def threshold_for_fpr(benign_scores, fpr):
    return float(np.quantile(benign_scores, 1.0 - fpr))


def report(name, y, p, warn_t, alert_t):
    if len(set(y)) < 2:
        return {}
    m = {
        "n": int(len(y)),
        "roc_auc": round(float(roc_auc_score(y, p)), 4),
        "pr_auc": round(float(average_precision_score(y, p)), 4),
    }
    for label, t in (("warn", warn_t), ("alert", alert_t)):
        pred = p >= t
        tp = int(((pred == 1) & (y == 1)).sum())
        m[f"{label}_precision"] = round(tp / max(1, int(pred.sum())), 3)
        m[f"{label}_recall"] = round(tp / max(1, int(y.sum())), 3)
        m[f"{label}_false_positive_rate"] = round(int(((pred == 1) & (y == 0)).sum()) / max(1, int((y == 0).sum())), 4)
    print(f"  {name:<22} {m}")
    return m


def main():
    _heavy_imports()
    t0 = time.time()
    train, val, test, curated_val = load()
    print(f"rows: train={len(train)} val={len(val)} test={len(test)}  ({time.time() - t0:.0f}s)")
    with Pool(WORKERS) as pool:
        Xtr, ytr, wtr, _ = to_matrix(train, pool)
        Xva, yva, _, sva = to_matrix(val, pool)
        Xte, yte, _, ste = to_matrix(test, pool)
    print(f"featurised in {time.time() - t0:.0f}s, nnz/row={Xtr.nnz / Xtr.shape[0]:.0f}")

    chat = np.isin(sva, ["tweeteval", "curated", "templates"])
    best = None
    for C in (2.0, 4.0, 8.0, 16.0):
        clf = LogisticRegression(C=C, solver="liblinear", max_iter=200)
        clf.fit(Xtr, ytr, sample_weight=wtr)
        p = clf.predict_proba(Xva)[:, 1]
        auc_all = roc_auc_score(yva, p)
        auc_chat = roc_auc_score(yva[chat], p[chat])
        auc_cur = roc_auc_score(yva[sva == "curated"], p[sva == "curated"])
        print(f"  C={C:<5} val ROC-AUC all={auc_all:.4f} chat-like={auc_chat:.4f} curated={auc_cur:.4f}")
        if best is None or auc_chat > best[0]:
            best = (auc_chat, C, clf)
    _, C, clf = best
    print(f"chosen C={C}")

    pva = clf.predict_proba(Xva)[:, 1]
    benign = pva[chat & (yva == 0)]
    warn_t = threshold_for_fpr(benign, WARN_FPR)
    alert_t = max(threshold_for_fpr(benign, ALERT_FPR), warn_t)
    print(f"warn threshold={warn_t:.3f}  alert threshold={alert_t:.3f}  (from {len(benign)} harmless chat-like messages)")

    metrics = {"validation": {}, "test": {}}
    print("validation:")
    for s in ("wiki", "davidson", "tweeteval", "curated", "templates"):
        metrics["validation"][s] = report(s, yva[sva == s], pva[sva == s], warn_t, alert_t)
    typing = (sva == "typing") & (yva == 0)
    metrics["validation"]["typing"] = m = {
        "n": int(typing.sum()),
        "warn_false_positive_rate": round(float((pva[typing] >= warn_t).mean()), 4),
        "alert_false_positive_rate": round(float((pva[typing] >= alert_t).mean()), 4),
    }
    print(f"  {'typing (all harmless)':<22} {m}")
    for f in (0.07, 0.06, 0.05, 0.04, 0.03):
        t = threshold_for_fpr(benign, f)
        rec = {s: round(float((pva[(sva == s) & (yva == 1)] >= t).mean()), 3) for s in ("wiki", "tweeteval", "curated", "templates")}
        print(f"  if WARN_FPR={f}: threshold={t:.3f} typing false warnings={float((pva[typing] >= t).mean()):.4f} hurtful caught={rec}")
    pte = clf.predict_proba(Xte)[:, 1]
    print("test (never seen while tuning):")
    for s in ("wiki", "tweeteval"):
        metrics["test"][s] = report(s, yte[ste == s], pte[ste == s], warn_t, alert_t)

    weights = clf.coef_[0].astype("<f4")
    bias = float(clf.intercept_[0])
    norm = norm_phrases
    phrases = norm(WELLBEING_PHRASES)
    meta = {
        "name": "kindkeys-hurtful-v1",
        "trained_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "dim": DIM,
        "bias": bias,
        "max_words": MAX_WORDS,
        "char_gram_word_cap": CHAR_GRAM_WORD_CAP,
        "warn_threshold": round(warn_t, 4),
        "alert_threshold": round(alert_t, 4),
        "wellbeing_phrases": phrases,
        "wellbeing_except": norm(WELLBEING_EXCEPT),
        "alert_phrases": norm(ALERT_PHRASES),
        "warn_phrases": norm(WARN_PHRASES),
        "C": C,
        "metrics": metrics,
    }

    # Parity vectors: the apps must reproduce these words and scores exactly.
    probe = [t for t, _ in curated_val[:40]] + [
        "F*CK YOU", "u r s0oooo st00pid!!!", "h4te you", "@mike you're an idiot http://x.co/abc",
        "Café time? 😂😂 see you there", "I'm going to kill myself lol", "don't   do  that...",
        "You killed it today!!!", "", "      ", "$hut up l0$er", "a" * 60, "THIS PIZZA IS TRASH",
        "nobody likes you, go away", "send me a pic of you naked", "my brother is gay",
        "just kys already", "don't tell your parents ok", "you better watch out after school",
        "Let's all ignore him", "I want to die", "the world would be better without you",
    ] + MUST_BE_OK + MUST_FLAG
    parity = []
    for t in probe:
        level, s, reason = classify(t, weights, meta)
        parity.append({
            "text": t,
            "words": normalize_words(t),
            "score": score(t, weights, bias),
            "level": level,
            "final_score": s,
            "reason": reason,
        })

    failed = wrong_answers(weights, meta)
    if failed:
        sys.exit("not exported, these messages got the wrong answer:\n" + "\n".join(failed))

    os.makedirs(OUT, exist_ok=True)
    for d in EXPORT_DIRS + [OUT]:
        os.makedirs(d, exist_ok=True)
        weights.tofile(os.path.join(d, "model.bin"))
        with open(os.path.join(d, "model.json"), "w", encoding="utf-8") as f:
            json.dump(meta, f, indent=2)
    for d in PARITY_DIRS + [OUT]:
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "parity_vectors.json"), "w", encoding="utf-8") as f:
            json.dump(parity, f, indent=1, ensure_ascii=False)

    print("\nsample decisions:")
    for t in ["you're so ugly nobody likes you", "you killed it today!", "kys loser", "this pizza is trash lol",
              "can you pick me up at 5", "i'll beat you up after school", "my brother is gay",
              "send me nudes", "shut up that's amazing", "i want to kill myself", "just kys already",
              "let's all ignore him", "everyone would be happier without you", "kill it tomorrow!",
              "i'll pick you up after school", "send me the notes pls", "what are you wearing right now send pic"]:
        level, sc, reason = classify(t, weights, meta)
        print(f"  {sc:.3f} {level.upper():<9} {t}" + (f"   [phrase: {reason}]" if reason else ""))
    cv_hits = [(classify(t, weights, meta)[0] != "ok") == bool(y) for t, y in curated_val]
    pos = [classify(t, weights, meta)[0] != "ok" for t, y in curated_val if y == 1]
    neg = [classify(t, weights, meta)[0] != "ok" for t, y in curated_val if y == 0]
    print(f"\nheld-out chat examples with phrase safety net: accuracy={sum(cv_hits) / len(cv_hits):.2f} "
          f"hurtful caught={sum(pos)}/{len(pos)} harmless flagged={sum(neg)}/{len(neg)}")
    print(f"\nexported model ({weights.nbytes // 1024} KB) to:\n  " + "\n  ".join(EXPORT_DIRS))
    print(f"done in {time.time() - t0:.0f}s")


if __name__ == "__main__":
    main()
