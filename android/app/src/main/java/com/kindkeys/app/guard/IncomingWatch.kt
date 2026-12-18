package com.kindkeys.app.guard

import android.app.Notification
import android.os.Bundle
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import com.kindkeys.app.data.AlertQueue
import com.kindkeys.app.data.Prefs
import com.kindkeys.app.data.Usage
import com.kindkeys.app.ml.ToxicityClassifier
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
        for ((sender, text, time) in messages(n, sbn.packageName)) {
            if (text.isBlank()) continue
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

    /** The messages in a notification, as (who sent it, what it says, when): chat apps list them; others have one. */
    private fun messages(n: Notification, pkg: String): List<Triple<String?, String, Long>> {
        val extras = n.extras ?: return emptyList()
        val group = extras.getCharSequence(Notification.EXTRA_CONVERSATION_TITLE)?.toString()
        @Suppress("DEPRECATION")
        val list = extras.getParcelableArray(Notification.EXTRA_MESSAGES)
        if (list != null && list.isNotEmpty()) {
            return list.filterIsInstance<Bundle>().takeLast(5).mapNotNull { b ->
                val text = b.getCharSequence("text")?.toString() ?: return@mapNotNull null
                @Suppress("DEPRECATION")
                val person = runCatching { b.getParcelable<android.app.Person>("sender_person")?.name?.toString() }.getOrNull()
                val sender = person ?: b.getCharSequence("sender")?.toString()
                Triple(listOfNotNull(sender, group?.takeIf { it != sender }).joinToString(" in ").ifEmpty { null }, text, b.getLong("time"))
            }
        }
        // One message: from a chat app, or a notification that says it's a message or a conversation.
        val chat = n.category == Notification.CATEGORY_MESSAGE || pkg in CHAT_APPS ||
            extras.getString(Notification.EXTRA_TEMPLATE)?.endsWith("MessagingStyle") == true
        if (!chat) return emptyList()
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()
        val text = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT) ?: extras.getCharSequence(Notification.EXTRA_TEXT))?.toString() ?: return emptyList()
        return listOf(Triple(title, text, n.`when`))
    }

    companion object {
        /** Chat apps whose notifications are messages even when they don't say so. */
        val CHAT_APPS = setOf(
            "com.whatsapp", "com.whatsapp.w4b", "com.instagram.android", "com.snapchat.android", "com.facebook.orca", "com.discord",
            "org.telegram.messenger", "org.thoughtcrime.securesms", "com.google.android.apps.messaging", "com.samsung.android.messaging",
            "com.zhiliaoapp.musically", "com.twitter.android", "com.reddit.frontpage", "com.viber.voip", "jp.naver.line.android", "kik.android",
        )
    }

    private fun hash(s: String): String =
        MessageDigest.getInstance("SHA-256").digest(s.toByteArray()).take(12).joinToString("") { "%02x".format(it) }
}
