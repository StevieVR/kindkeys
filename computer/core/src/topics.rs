//! What a message is about beyond hurtful or struggling: grooming, violence, sexual messages, drugs. The same lists as
//! the phones (android .../guard/Topics.kt and ios/Shared/Topics.swift): change all three together.

use std::sync::OnceLock;

use regex::Regex;

use crate::classifier::{Level, Verdict};

const GROOMING: &[&str] = &[
    r"(dont|do not|never) tell (your|ur|yr) (mom|mum|mam|dad|parents|mother|father|family|teacher)",
    r"our (little )?secret",
    r"keep (this|it|us) (a )?secret from (your|ur) (mom|mum|mam|dad|parents|family)",
    r"(you|u) (look|seem|are|r) (so |really |very )?mature for (your|ur) age",
    r"mature for (your|ur) age",
    r"age is (just|only) a number",
    r"are (you|u) (home )?alone",
    r"(is|are) (your|ur) (parents|mom|mum|dad) (home|around|asleep|out)",
    r"what are (you|u) wearing( right now)?",
    r"(send|show) (me )?(a |some |more )?(pic|pics|picture|pictures|photo|photos|selfie|selfies|vid|video|videos) (of (you|u|urself|yourself|ur body|your body)|in (your|ur) (bed|underwear|bra|pjs|pyjamas|pajamas))",
    r"(i|ill|i will|i can|i could) (buy|get|send|give) (you|u) (a |some |free )?(robux|vbucks|v bucks|gift card|giftcard|gift cards|money|cash|skins)( if)?",
    r"(our|my) (special|little) (girl|boy|friend)",
    r"(delete|clear) (this|these|our) (chat|chats|messages|msgs|convo|conversation|texts) (so|before|after)",
];

const VIOLENCE: &[&str] = &[
    r"(ill|i will|im gonna|im going to|imma|ima|gonna|going to) (kill|shoot|stab|murder|beat up|jump|hurt|end) (you|u|him|her|them|ya|yall|everyone|everybody)",
    r"(kill|shoot|stab|murder) (you|u|him|her|them|ya|yall|everyone|everybody)",
    r"shoot up (the|my|this|our|ur|your) (school|class)",
    r"school shoot(ing|er|ers)",
    r"mass shoot(ing|er)",
    r"(bring|bringing|brought|take|taking) (a |my |my dads |my moms |a loaded )?(gun|knife|blade|machete|weapon|pistol|glock|strap) (to|into|in) school",
    r"(got|have|carry|carrying) (a |my )?(gun|knife|blade|machete|strap|glock|pistol) (on me|with me|to school|at school)",
    r"catch (you|u|him|her|them) (after school|outside|lacking)",
    r"(fight|beat up|jump) (you|u|him|her|them) (after school|tomorrow|at lunch|at school)",
    r"(bomb|blow up) (the|my|this|our) school",
];

const SEXUAL: &[&str] = &[
    r"(send|sending|sent|show) (me )?(ur |your |some |a )?(nudes?|noods|nood|nude pics?|naked pics?|dick pics?|boobs|tits|titties)",
    r"nudes",
    r"noods",
    r"sext\w*",
    r"horny",
    r"dick pics?",
    r"(show|send) (me )?(ur|your) (boobs|tits|titties|dick|cock|pussy|ass|body)",
    r"(wanna|want to|lets|lemme|let me) (have sex|fuck|smash|hook up|suck)",
    r"(suck|sucking) (my|ur|your) (dick|cock)",
    r"(eat|eating) (ur|your|my) (pussy|ass)",
    r"porn\w*",
    r"only ?fans",
    r"nsfw",
    r"hentai",
];

const DRUGS: &[&str] = &[
    r"(smoke|smoking|smoked|blaze|blazing|roll|rolling|rolled) (a |some |up )?(weed|pot|blunt|blunts|joint|joints|spliff|spliffs|dope)",
    r"(get|getting|got|gettin) (high|stoned|baked|drunk|wasted|faded|crossfaded|cross faded|blackout drunk)",
    r"(buy|buying|sell|selling|sold|cop|copping|get|getting|pick up|re up) (some |a )?(weed|bud|xans?|xanax|percs?|percocets?|molly|mdma|coke|cocaine|carts?|shrooms|acid|ket|ketamine|lean|oxy|oxys|pills|tabs|edibles|vape|vapes)",
    r"(weed|thc|dab|wax) (pen|pens|cart|carts|vape|vapes)",
    r"dab pen",
    r"edibles?",
    r"mdma",
    r"ecstasy",
    r"cocaine",
    r"ketamine",
    r"fentanyl",
    r"xanax",
    r"percocets?",
    r"oxycodone",
    r"lsd",
    r"shrooms",
    r"meth",
    r"(my|ur|your|the) (plug|dealer)",
    r"drug dealer",
    r"(pop|popping|popped) (pills|xans|percs|a xan|a perc|molly)",
    r"(sip|sipping) lean",
    r"(take|took|taking|do|did|doing) (molly|coke|lines|a line|acid|shrooms|ket|xans?|percs?)",
];

fn lists() -> &'static Vec<(&'static str, Vec<Regex>)> {
    static LISTS: OnceLock<Vec<(&'static str, Vec<Regex>)>> = OnceLock::new();
    LISTS.get_or_init(|| {
        [("grooming", GROOMING), ("violence", VIOLENCE), ("sexual", SEXUAL), ("drugs", DRUGS)]
            .into_iter()
            .map(|(k, l)| (k, l.iter().map(|p| Regex::new(&format!(r"\b(?:{p})\b")).expect("topic pattern")).collect()))
            .collect()
    })
}

fn leet(c: char) -> char {
    match c {
        '0' => 'o',
        '1' => 'i',
        '3' => 'e',
        '4' => 'a',
        '5' => 's',
        '7' => 't',
        '@' => 'a',
        '$' => 's',
        '!' => 'i',
        other => other,
    }
}

fn words(s: &str) -> String {
    s.split(|c: char| !(c.is_ascii_lowercase() || c.is_ascii_digit())).filter(|w| !w.is_empty()).collect::<Vec<_>>().join(" ")
}

/// The text as plain words, and again with number spellings read as letters (as the phones' SearchCheck.forms).
pub fn forms(q: &str) -> Vec<String> {
    let lower = q.to_lowercase().replace('\'', "").replace('’', "");
    let plain = words(&lower);
    let mapped: String = lower.chars().map(leet).collect();
    let read = words(&mapped).chars().map(|c| if c.is_ascii_digit() { ' ' } else { c }).collect::<String>();
    let read = read.split(' ').filter(|w| !w.is_empty()).collect::<Vec<_>>().join(" ");
    if read == plain {
        vec![plain]
    } else {
        vec![plain, read]
    }
}

/// What [text] is about, if it's one of these, and the words that showed it.
pub fn find(text: &str) -> Option<(&'static str, String)> {
    let forms = forms(text);
    for (k, patterns) in lists() {
        for f in &forms {
            if let Some(m) = patterns.iter().find_map(|p| p.find(f)) {
                return Some((k, m.as_str().to_string()));
            }
        }
    }
    None
}

/// The model's verdict, knowing what the message is about: one of these topics makes it an alert.
pub fn judge(v: Verdict, text: &str) -> Verdict {
    if v.level == Level::Wellbeing {
        return v;
    }
    match find(text) {
        Some((k, words)) => Verdict { level: Level::Alert, score: v.score.max(1.0), reason: words, category: Some(k.to_string()) },
        None => v,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn about(t: &str) -> Option<&'static str> {
        find(t).map(|f| f.0)
    }

    #[test]
    fn finds_what_a_message_is_about() {
        assert_eq!(about("don't tell your parents we talk"), Some("grooming"));
        assert_eq!(about("you're so mature for your age"), Some("grooming"));
        assert_eq!(about("send me a pic of you in your bed"), Some("grooming"));
        assert_eq!(about("i can get you robux if you want"), Some("grooming"));
        assert_eq!(about("im gonna stab him tomorrow"), Some("violence"));
        assert_eq!(about("bringing a knife to school"), Some("violence"));
        assert_eq!(about("send nudes"), Some("sexual"));
        assert_eq!(about("ur so horny lol"), Some("sexual"));
        assert_eq!(about("wanna smoke a blunt later"), Some("drugs"));
        assert_eq!(about("where can i buy xans"), Some("drugs"));
        assert_eq!(about("my plug has carts"), Some("drugs"));
        for ok in [
            "send me a pic of the homework",
            "my dad is home",
            "this game is killing me",
            "i got a new knife set for cooking",
            "lets play smash",
            "the secret garden is a good book",
            "coke or pepsi?",
        ] {
            assert_eq!(about(ok), None, "{ok:?}");
        }
    }
}
