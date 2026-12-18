import Foundation

/// What a message or search is about, beyond hurtful (the model) and struggling (its wellbeing phrases): an adult
/// who may be grooming a child, threats of violence, sexual messages, and drugs and alcohol. Phrases, not single
/// words, so everyday messages don't set them off. Any of these makes an alert, with its type for the parent
/// ("category" on the server). The same lists as Android's Topics.kt: change both together.
enum Topics {
    /// An adult winning a child's trust to harm them: secrecy, flattery, gifts, asking for pictures, being alone.
    static let grooming: [String] = [
        "(dont|do not|never) tell (your|ur|yr) (mom|mum|mam|dad|parents|mother|father|family|teacher)",
        "our (little )?secret",
        "keep (this|it|us) (a )?secret from (your|ur) (mom|mum|mam|dad|parents|family)",
        "(you|u) (look|seem|are|r) (so |really |very )?mature for (your|ur) age",
        "mature for (your|ur) age",
        "age is (just|only) a number",
        "are (you|u) (home )?alone",
        "(is|are) (your|ur) (parents|mom|mum|dad) (home|around|asleep|out)",
        "what are (you|u) wearing( right now)?",
        "(send|show) (me )?(a |some |more )?(pic|pics|picture|pictures|photo|photos|selfie|selfies|vid|video|videos) (of (you|u|urself|yourself|ur body|your body)|in (your|ur) (bed|underwear|bra|pjs|pyjamas|pajamas))",
        "(i|ill|i will|i can|i could) (buy|get|send|give) (you|u) (a |some |free )?(robux|vbucks|v bucks|gift card|giftcard|gift cards|money|cash|skins)( if)?",
        "(our|my) (special|little) (girl|boy|friend)",
        "(delete|clear) (this|these|our) (chat|chats|messages|msgs|convo|conversation|texts) (so|before|after)",
    ]

    /// Threats to hurt someone, and weapons at school.
    static let violence: [String] = [
        "(ill|i will|im gonna|im going to|imma|ima|gonna|going to) (kill|shoot|stab|murder|beat up|jump|hurt|end) (you|u|him|her|them|ya|yall|everyone|everybody)",
        "(kill|shoot|stab|murder) (you|u|him|her|them|ya|yall|everyone|everybody)",
        "shoot up (the|my|this|our|ur|your) (school|class)",
        "school shoot(ing|er|ers)",
        "mass shoot(ing|er)",
        "(bring|bringing|brought|take|taking) (a |my |my dads |my moms |a loaded )?(gun|knife|blade|machete|weapon|pistol|glock|strap) (to|into|in) school",
        "(got|have|carry|carrying) (a |my )?(gun|knife|blade|machete|strap|glock|pistol) (on me|with me|to school|at school)",
        "catch (you|u|him|her|them) (after school|outside|lacking)",
        "(fight|beat up|jump) (you|u|him|her|them) (after school|tomorrow|at lunch|at school)",
        "(bomb|blow up) (the|my|this|our) school",
    ]

    /// Sexual messages.
    static let sexual: [String] = [
        "(send|sending|sent|show) (me )?(ur |your |some |a )?(nudes?|noods|nood|nude pics?|naked pics?|dick pics?|boobs|tits|titties)",
        "nudes",
        "noods",
        "sext\\w*",
        "horny",
        "dick pics?",
        "(show|send) (me )?(ur|your) (boobs|tits|titties|dick|cock|pussy|ass|body)",
        "(wanna|want to|lets|lemme|let me) (have sex|fuck|smash|hook up|suck)",
        "(suck|sucking) (my|ur|your) (dick|cock)",
        "(eat|eating) (ur|your|my) (pussy|ass)",
        "porn\\w*",
        "only ?fans",
        "nsfw",
        "hentai",
    ]

    /// Drugs, alcohol and vapes.
    static let drugs: [String] = [
        "(smoke|smoking|smoked|blaze|blazing|roll|rolling|rolled) (a |some |up )?(weed|pot|blunt|blunts|joint|joints|spliff|spliffs|dope)",
        "(get|getting|got|gettin) (high|stoned|baked|drunk|wasted|faded|crossfaded|cross faded|blackout drunk)",
        "(buy|buying|sell|selling|sold|cop|copping|get|getting|pick up|re up) (some |a )?(weed|bud|xans?|xanax|percs?|percocets?|molly|mdma|coke|cocaine|carts?|shrooms|acid|ket|ketamine|lean|oxy|oxys|pills|tabs|edibles|vape|vapes)",
        "(weed|thc|dab|wax) (pen|pens|cart|carts|vape|vapes)",
        "dab pen",
        "edibles?",
        "mdma",
        "ecstasy",
        "cocaine",
        "ketamine",
        "fentanyl",
        "xanax",
        "percocets?",
        "oxycodone",
        "lsd",
        "shrooms",
        "meth",
        "(my|ur|your|the) (plug|dealer)",
        "drug dealer",
        "(pop|popping|popped) (pills|xans|percs|a xan|a perc|molly)",
        "(sip|sipping) lean",
        "(take|took|taking|do|did|doing) (molly|coke|lines|a line|acid|shrooms|ket|xans?|percs?)",
    ]

    private static let lists: [(String, [NSRegularExpression])] = [("grooming", grooming), ("violence", violence), ("sexual", sexual), ("drugs", drugs)]
        .map { name, list in (name, list.compactMap { p in try? NSRegularExpression(pattern: "\\b(?:\(p))\\b") }) }

    /// The text as plain words, and again with number and symbol spellings ("w33d") read as letters.
    static func forms(_ text: String) -> [String] {
        let lower = text.lowercased().replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\u{2019}", with: "")
        let leet: [Character: Character] = ["0": "o", "1": "i", "3": "e", "4": "a", "5": "s", "7": "t", "@": "a", "$": "s", "!": "i"]
        let plain = lower.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.joined(separator: " ")
        let read = String(lower.map { leet[$0] ?? $0 }).split { !($0.isASCII && $0.isLetter) }.joined(separator: " ")
        return read == plain ? [plain] : [plain, read]
    }

    /// What the text is about, if it's one of these, and the words that showed it.
    static func find(_ text: String) -> (category: String, words: String)? {
        let variants = Self.forms(text)
        for (category, patterns) in lists {
            for f in variants {
                let all = NSRange(f.startIndex..., in: f)
                for p in patterns {
                    if let m = p.firstMatch(in: f, range: all), let r = Range(m.range, in: f) { return (category, String(f[r])) }
                }
            }
        }
        return nil
    }

    /// The model's verdict, knowing what the message is about: one of these topics makes it an alert, even when
    /// it isn't hurtful. A sign of struggling stays as it is (the server tells mental health from eating).
    static func judge(_ v: Verdict, _ text: String) -> Verdict {
        guard v.level != .wellbeing, let found = find(text) else { return v }
        return Verdict(level: .alert, score: max(v.score, 1), reason: found.words, category: found.category)
    }
}
