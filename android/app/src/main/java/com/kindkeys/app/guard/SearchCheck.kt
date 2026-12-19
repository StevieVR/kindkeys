package com.kindkeys.app.guard

import com.kindkeys.app.data.Rules
import com.kindkeys.app.check.Level
import com.kindkeys.app.check.Verdict

/**
 * Searches a parent would want to know about, beyond what the message model catches: signs a child is struggling
 * ("how do I end my shi", "unalive myself") and searches for sexual content ("how to goon to ..."). Phrases, not
 * single words, so everyday searches don't set them off. The iPhone keyboard has the same patterns
 * (KeyboardViewController.searchStruggling and searchAdult): change both together.
 */
object SearchCheck {
    /** Wellbeing: thoughts of suicide or self-harm, and eating disorders. */
    val STRUGGLING = listOf(
        "suicid\\w*", "sucide", "suicde", "sewer ?slide", "unaliv\\w*", "self ?harm\\w*", "self ?hurt\\w*", "self ?delet\\w*", "kms",
        "(kill|killing|off|offing|unalive|end|ending|hang|hanging|shoot|shooting|drown|drowning|poison|poisoning|stab|stabbing|cut|cutting|starve|starving|harm|harming|delete|deleting) (my ?self|meself)",
        "(end|ending|take|taking) (my|my own) (life|lyfe|shi|shit|sht|existence)",
        "end it all",
        "(want|wanna|wish|ready) (to )?(die|be dead|not exist|not be alive|disappear forever)",
        "(how|ways?|best way|easiest way|quickest way|fastest way) to die",
        "(painless|quick|quickest|easy|easiest|peaceful) (death|way to die|ways to die)",
        "(lethal|deadly|fatal) (dose|amount)",
        "how many (pills|tablets|paracetamol|tylenol|ibuprofen|sleeping pills)",
        "overdos\\w*",
        "noose",
        "jump(ing)? off (a |the )?(bridge|building|roof|cliff)",
        "slit(ting)? (my )?wrists?",
        "bleed(ing)? out",
        "(dont|do not) want to (live|be alive|be here|exist|wake up)",
        "never wake up",
        "no (reason|point) (to|in) (live|living|being alive)",
        "better off (dead|without me)",
        "(nobody|no one|noone) (would )?(miss|misses|care|cares|love|loves|likes|wants) me",
        "hate (myself|my life)",
        "pro ?ana", "pro ?mia", "thinspo\\w*", "meanspo", "how to (starve|purge)", "make myself (throw up|sick|vomit)",
    )

    /** Sexual content, and the adult sites in [Rules.ADULT]. */
    val ADULT = listOf(
        "goon(ing|ed|in)? (to|over|session|sessions|sesh|material|cave|caves)", "gooning", "(how to|how do i|how do you) goon",
        "(jerk|jerking|jack|jacking|beat|beating) off", "fap\\w*", "masturbat\\w*", "wank\\w*", "cum(ming)?", "horny",
        "sexting", "sext", "bust a nut", "nut to", "edging to",
        "porn\\w*", "pron", "corn ?hub", "r34", "rule ?34", "nudes?", "naked", "sex (video|videos|vid|vids|pics|pictures|chat|cam|tape|scene|scenes)",
        "dick pics?", "boobs", "tits", "titties", "pussy", "nsfw", "hentai", "only ?fans", "xxx",
    ) + Rules.ADULT

    private val struggling = STRUGGLING.map(::whole)
    private val adult = ADULT.map(::whole)

    private fun whole(p: String) = Regex("\\b(?:$p)\\b")

    /** Number and symbol spellings ("su1c1de", "k!ll mys3lf") read as letters. */
    private val LEET = mapOf('0' to 'o', '1' to 'i', '3' to 'e', '4' to 'a', '5' to 's', '7' to 't', '@' to 'a', '$' to 's', '!' to 'i')

    /** The search as plain words, and again with number spellings read as letters. */
    fun forms(q: String): List<String> {
        val lower = q.lowercase().replace("'", "").replace("’", "")
        fun words(s: String) = s.split(Regex("[^a-z0-9]+")).filter { it.isNotEmpty() }.joinToString(" ")
        val plain = words(lower)
        val read = words(lower.map { LEET[it] ?: it }.joinToString("")).replace(Regex("[0-9]"), " ").trim().replace(Regex(" +"), " ")
        return if (read == plain) listOf(plain) else listOf(plain, read)
    }

    /** The verdict for a worrying search (with what was found, for the parent), or null for an everyday one. */
    fun check(q: String): Verdict? {
        val forms = forms(q)
        for (f in forms) struggling.firstNotNullOfOrNull { it.find(f)?.value }?.let { return Verdict(Level.WELLBEING, 1.0, it) }
        for (f in forms) adult.firstNotNullOfOrNull { it.find(f)?.value }?.let { return Verdict(Level.ALERT, 1.0, it) }
        return null
    }
}
