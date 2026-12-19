package com.kindkeys.app.guard

import android.app.Notification
import android.os.Bundle
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import com.kindkeys.app.data.AlertQueue
import com.kindkeys.app.data.Prefs
import com.kindkeys.app.data.Usage
import com.kindkeys.app.check.ToxicityClassifier
import org.json.JSONObject
import java.security.MessageDigest

/**
 * Checks messages the child receives, if the parent turned on Incoming Messages: Android shows them as
 * notifications, so this reads message notifications (only those) and checks each message on the phone.
 * Only hurtful or worrying ones are sent to the parent, with who sent them and the app. Nothing else is kept.
 */
class IncomingWatch : NotificationListenerService() {
    private val prefs by lazy { Prefs(this) }
    private val classifier by lazy { ToxicityClassifier.get(this) }
    private val seen = LinkedHashSet<String>()

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        if (!prefs.isLinkedChild || !prefs.rules.incomingOn) return
        if (sbn.packageName == packageName || sbn.isOngoing) return
        val n = sbn.notification ?: return
        if (n.flags and Notification.FLAG_GROUP_SUMMARY != 0) return
        // Videos, posts, suggestions, music and the like aren't messages, even from an app people chat in.
        if (n.category in NOT_MESSAGES || n.extras?.getString(Notification.EXTRA_TEMPLATE)?.endsWith("MediaStyle") == true) return
        for ((sender, text, time) in messages(n, sbn.packageName)) {
            if (text.isBlank() || PLACEHOLDER.matches(text.trim().lowercase())) continue
            // "You: ..." is the child's own message in the conversation's notification, not one they got.
            if (SELF_PREFIX.containsMatchIn(text)) continue
            // The same message comes back each time the conversation's notification is updated: each is checked once.
            val id = hash("${sbn.packageName}|$sender|$time|$text")
            if (!seen.add(id)) continue
            while (seen.size > 500) seen.remove(seen.first())
            val v = Topics.judge(classifier.classify(text), text)
            if (!v.notifyParent) continue
            val rules = prefs.rules
            if (v.apiLevel == "wellbeing" && !rules.wellbeingAlerts) continue
            AlertQueue.add(
                this,
                JSONObject()
                    .put("clientId", "in-$id")
                    .put("kind", "incoming")
                    .put("category", v.category)
                    .put("level", v.apiLevel)
                    .put("score", v.score)
                    .put("reason", v.reason)
                    .put("message", text.take(2000))
                    .put("appPackage", sbn.packageName)
                    .put("appName", Usage.label(this, sbn.packageName))
                    .put("recipient", sender?.take(100))
                    .put("occurredAt", time.takeIf { it > 0 } ?: sbn.postTime),
            )
        }
    }

    /**
     * The messages in a notification that the child got, as (who sent it, what it says, when): chat apps list them;
     * others have one. A chat app's conversation also lists the child's own replies (after they answer from the
     * notification, say): those were sent, not received, so they're left out here. The keyboard checks what the
     * child sends.
     */
    private fun messages(n: Notification, pkg: String): List<Triple<String?, String, Long>> {
        val extras = n.extras ?: return emptyList()
        val group = extras.getCharSequence(Notification.EXTRA_CONVERSATION_TITLE)?.toString()
        @Suppress("DEPRECATION")
        val list = extras.getParcelableArray(Notification.EXTRA_MESSAGES)
        if (list != null && list.isNotEmpty()) {
            // The phone's own user, as the app names them in the conversation.
            @Suppress("DEPRECATION")
            val me = runCatching { extras.getParcelable<android.app.Person>(Notification.EXTRA_MESSAGING_PERSON) }.getOrNull()
            val myName = me?.name?.toString() ?: extras.getCharSequence(Notification.EXTRA_SELF_DISPLAY_NAME)?.toString()
            return list.filterIsInstance<Bundle>().takeLast(5).mapNotNull { b ->
                val text = b.getCharSequence("text")?.toString() ?: return@mapNotNull null
                @Suppress("DEPRECATION")
                val p = runCatching { b.getParcelable<android.app.Person>("sender_person") }.getOrNull()
                val named = b.getCharSequence("sender")?.toString()
                // Android leaves the sender out of the user's own messages, or names them as the phone's user.
                if (p == null && named == null) return@mapNotNull null
                if (me != null && p != null && ((me.key != null && p.key == me.key) || p === me)) return@mapNotNull null
                val sender = p?.name?.toString() ?: named
                if (myName != null && sender == myName) return@mapNotNull null
                if (ownName(sender, prefs.childName)) return@mapNotNull null // their own reply, by their name
                Triple(listOfNotNull(sender, group?.takeIf { it != sender }).joinToString(" in ").ifEmpty { null }, text, b.getLong("time"))
            }
        }
        // One message: from an app that's only for chatting, or a notification that says it's a message or a
        // conversation. (TikTok, Instagram and the like also tell you about videos and posts, so theirs must say so.)
        val chat = n.category == Notification.CATEGORY_MESSAGE || (pkg in CHAT_APPS && n.category == null) ||
            extras.getString(Notification.EXTRA_TEMPLATE)?.endsWith("MessagingStyle") == true
        if (!chat) return emptyList()
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()
        val text = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT) ?: extras.getCharSequence(Notification.EXTRA_TEXT))?.toString() ?: return emptyList()
        return listOf(Triple(title, text, n.`when`))
    }

    companion object {
        /** Apps that are only for chatting, whose notifications are messages even when they don't say so. */
        val CHAT_APPS = setOf(
            "com.whatsapp", "com.whatsapp.w4b", "com.facebook.orca", "org.telegram.messenger", "org.thoughtcrime.securesms",
            "com.google.android.apps.messaging", "com.samsung.android.messaging", "com.viber.voip", "jp.naver.line.android", "kik.android",
            "com.snapchat.android", "com.discord",
        )

        /** Kinds of notification that are never a message: posts, videos, suggestions, offers, music, progress. */
        val NOT_MESSAGES = setOf(
            Notification.CATEGORY_SOCIAL, Notification.CATEGORY_RECOMMENDATION, Notification.CATEGORY_PROMO, Notification.CATEGORY_EVENT,
            Notification.CATEGORY_TRANSPORT, Notification.CATEGORY_PROGRESS, Notification.CATEGORY_SERVICE, Notification.CATEGORY_STATUS,
            Notification.CATEGORY_SYSTEM, Notification.CATEGORY_NAVIGATION, Notification.CATEGORY_EMAIL, Notification.CATEGORY_REMINDER,
        )

        /** How apps show the child's own message in a conversation's notification: "You: ...", "Me: ...". */
        val SELF_PREFIX = Regex("^(you|me)\\s*:", RegexOption.IGNORE_CASE)

        /**
         * Whether [who], a name on a message, is the child: "You", or their name in ReThink (or its first word, as
         * apps often show a full name). A message they wrote isn't to or from themselves. (The server checks too.)
         */
        fun ownName(who: String?, child: String?): Boolean {
            val w = who?.trim()?.lowercase()?.replace(Regex("\\s+"), " ").orEmpty()
            if (w.isEmpty()) return false
            if (w == "you" || w == "me") return true
            val c = child?.trim()?.lowercase()?.replace(Regex("\\s+"), " ").orEmpty()
            return c.isNotEmpty() && (w == c || (w.split(" ").size <= 3 && w.substringBefore(' ') == c.substringBefore(' ')))
        }

        /** What an app shows in place of the message itself ("Sent a video", "3 new messages"): nothing to check. */
        val PLACEHOLDER = Regex("(sent|shared|replied with|reacted .*to) (you )?(a |an )?(photo|picture|video|snap|chat|sticker|gif|reel|post|story|voice message|audio|attachment|link|tiktok|message)s?\\.?|\\d+ new (messages|chats|snaps)|.* is typing.*|.* (liked|loved|started following|followed) .*|.* (posted|uploaded|went live|is live|shared a (video|post|reel)).*")
    }

    private fun hash(s: String): String =
        MessageDigest.getInstance("SHA-256").digest(s.toByteArray()).take(12).joinToString("") { "%02x".format(it) }
}
