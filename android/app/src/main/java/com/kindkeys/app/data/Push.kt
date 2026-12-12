package com.kindkeys.app.data

import android.content.Context
import android.os.PowerManager
import android.os.SystemClock
import com.google.android.gms.tasks.Tasks
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Wake-ups from the server, with Firebase Cloud Messaging: a parent locked this phone, asked it to play a sound,
 * changed its rules or opened the live map, so it checks in now rather than at its next check. A wake-up says only
 * "check in"; what changed comes from the server as always. Without Firebase set up (no google-services.json when
 * the app was built), there are no wake-ups and the phone checks in by itself every 30 seconds while it's in use.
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
}

class PushService : FirebaseMessagingService() {
    /** Runs on Firebase's own background thread, with a little time to check in (it's sent high priority). */
    override fun onMessageReceived(message: RemoteMessage) {
        if (!Prefs(this).isLinkedChild) return
        runCatching { Sync.run(applicationContext) }
    }

    @Deprecated("Firebase's newer registration isn't used: the server sends to this address")
    override fun onNewToken(token: String) {
        Prefs(this).pushToken = token
        Sync.soon(applicationContext)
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
