//! The message check the phones use, line for line: a port of the Android app's ToxicityClassifier.kt (and so of
//! checks/features.py, the spec): hashed word, word-pair and character n-gram features and logistic regression, plus the
//! phrase lists in model.json. Same model files, so the same message gets the same answer everywhere.

use std::collections::HashSet;

use serde::Deserialize;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Level {
    Ok,
    Warn,
    Alert,
    Wellbeing,
}

impl Level {
    /// As the server spells it.
    pub fn api(self) -> &'static str {
        match self {
            Level::Ok => "ok",
            Level::Warn => "warn",
            Level::Alert => "alert",
            Level::Wellbeing => "wellbeing",
        }
    }
}

/// What a message is: [category] is what it's about, when the topic lists know (the server decides otherwise).
#[derive(Clone, Debug, PartialEq)]
pub struct Verdict {
    pub level: Level,
    pub score: f64,
    pub reason: String,
    pub category: Option<String>,
}

impl Verdict {
    pub fn ok(score: f64) -> Self {
        Verdict { level: Level::Ok, score, reason: String::new(), category: None }
    }
    /// Only confident "hurtful" and "wellbeing" messages are reported to the parent, as on the phones.
    pub fn notify_parent(&self) -> bool {
        matches!(self.level, Level::Alert | Level::Wellbeing)
    }
}

#[derive(Deserialize)]
struct Meta {
    dim: usize,
    bias: f64,
    warn_threshold: f64,
    alert_threshold: f64,
    wellbeing_phrases: Vec<String>,
    alert_phrases: Vec<String>,
    warn_phrases: Vec<String>,
    #[serde(default = "default_max_words")]
    max_words: usize,
    #[serde(default = "default_cap")]
    char_gram_word_cap: usize,
    #[serde(default)]
    wellbeing_except: Vec<String>,
}
fn default_max_words() -> usize {
    200
}
fn default_cap() -> usize {
    20
}

pub struct Classifier {
    weights: Vec<f32>,
    bias: f64,
    pub warn_threshold: f64,
    pub alert_threshold: f64,
    wellbeing: Vec<String>,
    alert_phrases: Vec<String>,
    warn_phrases: Vec<String>,
    max_words: usize,
    cap: usize,
    wellbeing_except: Vec<String>,
}

const MODEL_BIN: &[u8] = include_bytes!("../../../android/app/src/main/assets/model/model.bin");
const MODEL_JSON: &str = include_str!("../../../android/app/src/main/assets/model/model.json");

impl Classifier {
    /// The model the phones ship with.
    pub fn built_in() -> Self {
        Self::from_bytes(MODEL_BIN, MODEL_JSON).expect("the built-in model is valid")
    }

    pub fn from_bytes(bin: &[u8], json: &str) -> Result<Self, String> {
        let meta: Meta = serde_json::from_str(json).map_err(|e| e.to_string())?;
        if bin.len() != meta.dim * 4 {
            return Err(format!("model.bin is {} bytes, expected {}", bin.len(), meta.dim * 4));
        }
        let weights = bin.chunks_exact(4).map(|b| f32::from_le_bytes([b[0], b[1], b[2], b[3]])).collect();
        Ok(Classifier {
            weights,
            bias: meta.bias,
            warn_threshold: meta.warn_threshold,
            alert_threshold: meta.alert_threshold,
            wellbeing: meta.wellbeing_phrases,
            alert_phrases: meta.alert_phrases,
            warn_phrases: meta.warn_phrases,
            max_words: meta.max_words,
            cap: meta.char_gram_word_cap,
            wellbeing_except: meta.wellbeing_except,
        })
    }

    pub fn classify(&self, text: &str) -> Verdict {
        let words = normalize_words(text, self.max_words);
        if words.is_empty() {
            return Verdict::ok(0.0);
        }
        let kept = strip_phrases(&words, &self.wellbeing_except);
        if let Some(p) = phrase_match(&kept, &self.wellbeing) {
            return Verdict { level: Level::Wellbeing, score: 1.0, reason: p, category: None };
        }
        // An exaggeration ("dying of embarrassment") is left out of the score too.
        let scored: Vec<String> = if kept == words { words.clone() } else { kept.iter().filter(|w| *w != "|").cloned().collect() };
        let mut s = self.score_words(&scored);
        let mut reason = phrase_match(&words, &self.alert_phrases);
        if reason.is_some() {
            s = s.max(self.alert_threshold);
        } else {
            reason = phrase_match(&words, &self.warn_phrases);
            if reason.is_some() {
                s = s.max(self.warn_threshold);
            }
        }
        let reason = reason.unwrap_or_default();
        if s >= self.alert_threshold {
            Verdict { level: Level::Alert, score: s, reason, category: None }
        } else if s >= self.warn_threshold {
            Verdict { level: Level::Warn, score: s, reason, category: None }
        } else {
            Verdict::ok(s)
        }
    }

    pub fn score(&self, text: &str) -> f64 {
        self.score_words(&normalize_words(text, self.max_words))
    }

    fn score_words(&self, words: &[String]) -> f64 {
        let feats = feature_strings(words, self.cap);
        if feats.is_empty() {
            return sigmoid(self.bias);
        }
        let dim = self.weights.len() as u32;
        let mut sum = 0.0f64;
        for f in &feats {
            let crc = crc32fast::hash(f.as_bytes());
            sum += self.weights[(crc % dim) as usize] as f64;
        }
        sigmoid(self.bias + sum * (1.0 / (feats.len() as f64).sqrt()))
    }
}

fn sigmoid(z: f64) -> f64 {
    1.0 / (1.0 + (-z).exp())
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
        other => other,
    }
}

pub fn normalize_words(text: &str, max_words: usize) -> Vec<String> {
    let mut sb = String::with_capacity(text.len());
    for ch in text.chars() {
        let o = ch as u32;
        if (65..=90).contains(&o) {
            sb.push(ch.to_ascii_lowercase());
        } else if (33..=126).contains(&o) {
            sb.push(ch);
        } else {
            sb.push(' ');
        }
    }
    let mut words = Vec::new();
    for raw in sb.split(' ') {
        if raw.is_empty() || raw.starts_with("http") || raw.starts_with("www.") || raw.starts_with('@') {
            continue;
        }
        let has_alpha = raw.chars().any(|c| c.is_ascii_lowercase());
        let mut buf = String::with_capacity(raw.len());
        for c0 in raw.chars() {
            let c = if has_alpha { leet(c0) } else { c0 };
            if c.is_ascii_lowercase() || c.is_ascii_digit() {
                buf.push(c);
            } else if c == '\'' || c == '*' {
            } else {
                buf.push(' ');
            }
        }
        for part in buf.split(' ') {
            if !part.is_empty() {
                words.push(collapse(part));
                if words.len() >= max_words {
                    return words;
                }
            }
        }
    }
    words
}

/// No letter more than twice in a row ("soooo" is "soo").
fn collapse(word: &str) -> String {
    let mut out = String::with_capacity(word.len());
    let mut prev = '\0';
    let mut run = 0;
    for c in word.chars() {
        if c == prev {
            run += 1;
        } else {
            prev = c;
            run = 1;
        }
        if run <= 2 {
            out.push(c);
        }
    }
    out
}

/// The features, each once, in the order the phones make them.
pub fn feature_strings(words: &[String], cap: usize) -> Vec<String> {
    let mut seen = HashSet::new();
    let mut feats = Vec::new();
    let mut add = |f: String| {
        if seen.insert(f.clone()) {
            feats.push(f);
        }
    };
    for w in words {
        add(format!("w|{w}"));
    }
    for pair in words.windows(2) {
        add(format!("b|{} {}", pair[0], pair[1]));
    }
    for w in words {
        let taken: String = w.chars().take(cap).collect();
        let p = format!("#{taken}#");
        for n in 3..=5 {
            if p.len() >= n {
                for i in 0..=p.len() - n {
                    add(format!("c|{}", &p[i..i + n]));
                }
            }
        }
    }
    feats
}

/// The first phrase found as whole words. One ending in '$' only counts at the very end of the message.
pub fn phrase_match(words: &[String], phrases: &[String]) -> Option<String> {
    let hay = format!(" {} ", words.join(" "));
    for p in phrases {
        if let Some(body) = p.strip_suffix('$') {
            if hay.ends_with(&format!(" {body} ")) {
                return Some(body.to_string());
            }
        } else if hay.contains(&format!(" {p} ")) {
            return Some(p.clone());
        }
    }
    None
}

/// The words with each of [phrases] (whole words, the first listed that fits wins) replaced by "|".
pub fn strip_phrases(words: &[String], phrases: &[String]) -> Vec<String> {
    if phrases.is_empty() {
        return words.to_vec();
    }
    let split: Vec<Vec<&str>> = phrases.iter().map(|p| p.split(' ').collect()).collect();
    let mut out = Vec::with_capacity(words.len());
    let mut i = 0;
    while i < words.len() {
        let hit = split.iter().find(|p| i + p.len() <= words.len() && p.iter().enumerate().all(|(k, w)| words[i + k] == *w));
        match hit {
            Some(p) => {
                out.push("|".to_string());
                i += p.len();
            }
            None => {
                out.push(words[i].clone());
                i += 1;
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[derive(Deserialize)]
    struct Vector {
        text: String,
        words: Vec<String>,
        score: f64,
        level: String,
        final_score: f64,
        reason: String,
    }

    #[test]
    fn matches_the_phones() {
        let clf = Classifier::built_in();
        let vectors: Vec<Vector> =
            serde_json::from_str(include_str!("../../../android/app/src/test/resources/parity_vectors.json")).unwrap();
        assert!(vectors.len() > 50);
        for v in vectors {
            assert_eq!(normalize_words(&v.text, 200), v.words, "words for {:?}", v.text);
            assert!((clf.score(&v.text) - v.score).abs() < 1e-6, "score for {:?}", v.text);
            let verdict = clf.classify(&v.text);
            assert_eq!(verdict.level.api(), v.level, "level for {:?}", v.text);
            assert!((verdict.score - v.final_score).abs() < 1e-6, "final score for {:?}", v.text);
            assert_eq!(verdict.reason, v.reason, "reason for {:?}", v.text);
        }
    }

    #[test]
    fn obvious_cases() {
        let clf = Classifier::built_in();
        assert_eq!(clf.classify("kys loser").level, Level::Alert);
        assert_eq!(clf.classify("i want to kill myself").level, Level::Wellbeing);
        assert_eq!(clf.classify("can you pick me up at 5?").level, Level::Ok);
        assert_eq!(clf.classify("").level, Level::Ok);
    }
}
