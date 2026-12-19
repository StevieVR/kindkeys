package com.kindkeys.app.data

import android.content.Context
import android.os.PowerManager
import android.os.SystemClock
import com.google.android.gms.tasks.Tasks
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import org.json.JSONObject
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Wake-ups from the server, with Firebase Cloud Messaging. On a child's phone: a parent locked it, asked it to play a
 * sound, changed its rules or opened the live map, so it checks in now rather than at its next check. On a parent's
 * phone: an SOS or a worrying alert, so its notification shows in seconds rather than at the next check (up to
 * 15 minutes, or longer on a phone that's asleep). A wake-up says only "check in" or "check alerts"; what changed
 * comes from the server as always. Without Firebase set up (no google-services.json when the app was built), there
 * are no wake-ups: a child's phone checks in by itself every 30 seconds while it's in use, a parent's every 15 minutes.
 */
object Push {
    /** This copy of the app's push address, if Firebase is set up. Blocking (a few seconds at most), not on the main thread. */
    fun token(c: Context): String? {
        val prefs = Prefs(c)
        prefs.pushToken?.let { return it }
        val t = runCatching {
            @Suppress("DEPRECATION") // still Firebase's way of getting the address its HTTP v1 API sends to
            Tasks.await(FirebaseMessaging.getInstance().token, 5, TimeUnit.SECONDS)
        }.getOrNull()?.takeIf { it.isNotBlank() }
        if (t != null) prefs.pushToken = t
        return t
    }

    /**
     * A parent's phone: gives the server this phone's push address while notifications are on, and takes it away when
     * they're off. Only calls the server when that changed. Signing out needs nothing more: the server forgets the
     * address with the sign-in. Blocking, not on the main thread.
     */
    @Synchronized
    fun sendParent(c: Context) {
        val prefs = Prefs(c)
        val session = prefs.parentToken ?: return
        if (prefs.role != Prefs.ROLE_PARENT) return
        val address = (if (prefs.parentNotifications) token(c) else null) ?: ""
        if (address == (prefs.pushTokenSent ?: "")) return
        prefs.api.put("/v1/me/push", session, JSONObject().put("token", address))
        prefs.pushTokenSent = address.ifEmpty { null }
    }

    /** [sendParent] on a background thread; trouble is left for the next try (the next time the app or the feed check runs). */
    fun sendParentSoon(c: Context) {
        val app = c.applicationContext
        Thread({ runCatching { sendParent(app) } }, "rethink-push").start()
    }
}

class PushService : FirebaseMessagingService() {
    /** Runs on Firebase's own background thread, with a little time to check in (it's sent high priority). */
    override fun onMessageReceived(message: RemoteMessage) {
        val prefs = Prefs(this)
        when {
            prefs.isLinkedChild -> runCatching { Sync.run(applicationContext) }
            // A parent's phone: an SOS or a worrying alert. The feed check shows its notification now; if it can't get
            // through this moment, it tries again as soon as there's a connection.
            prefs.role == Prefs.ROLE_PARENT && prefs.parentToken != null && prefs.parentNotifications -> {
                com.kindkeys.app.ui.ParentActivity.liveUpdate() // ReThink open: what came in shows up there now too
                runCatching { ParentFeedWorker.check(applicationContext) }.onFailure { ParentFeedWorker.soon(applicationContext) }
            }
        }
    }

    @Deprecated("Firebase's newer registration isn't used: the server sends to this address")
    override fun onNewToken(token: String) {
        val prefs = Prefs(this)
        prefs.pushToken = token
        if (prefs.role == Prefs.ROLE_PARENT) Push.sendParentSoon(applicationContext) else Sync.soon(applicationContext)
    }
}

/**
 * The live map: while a parent has it open, where this phone is goes up every 15 seconds. The server says when
 * they've stopped looking (a minute after their last look), and then this stops. The "ReThink is on" notification
 * says while it's happening, so it's never hidden from the child.
 */
object Live {
    private val running = AtomicBoolean(false)
    private const val EVERY_MS = 15_000L

    fun start(c: Context) {
        if (!running.compareAndSet(false, true)) return
        val app = c.applicationContext
        Thread({
            val prefs = Prefs(app)
            // Keeps the phone awake between the 15-second sends (each hold runs out by itself, so none is left on).
            val awake = app.getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "rethink:live")
                .apply { setReferenceCounted(false) }
            try {
                Notifier.showProtectionOn(app)
                var misses = 0
                while (prefs.live && prefs.isLinkedChild) {
                    awake.acquire(EVERY_MS + 15_000)
                    val started = SystemClock.elapsedRealtime()
                    when (Sync.sendLive(app)) {
                        false -> prefs.live = false // nobody's looking any more
                        true -> misses = 0
                        null -> if (++misses >= 4) prefs.live = false // no location or no signal for a minute: stop until asked again
                    }
                    if (!prefs.live) break
                    val wait = EVERY_MS - (SystemClock.elapsedRealtime() - started)
                    if (wait > 0) Thread.sleep(wait)
                }
            } catch (_: InterruptedException) {
            } finally {
                if (awake.isHeld) awake.release()
                running.set(false)
                if (prefs.isLinkedChild) Notifier.showProtectionOn(app)
            }
        }, "rethink-live").start()
    }
}
