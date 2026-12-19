package com.kindkeys.app.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import com.kindkeys.app.R
import org.json.JSONArray
import org.json.JSONObject
import java.security.KeyStore
import java.util.concurrent.ConcurrentHashMap
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Secrets kept in this app's storage (sign-ins and the passcode's hash), encrypted with a key that Android's keystore
 * holds and never lets out of this phone: a copy of the app's files is no use anywhere else.
 */
private object Sealed {
    private const val ALIAS = "rethink_secrets"
    const val PREFIX = "k1:"
    private val opened = ConcurrentHashMap<String, String>()

    @Synchronized
    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build())
        return gen.generateKey()
    }

    fun seal(plain: String): String {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, key())
        return PREFIX + Base64.encodeToString(c.iv + c.doFinal(plain.toByteArray()), Base64.NO_WRAP)
    }

    fun open(stored: String): String {
        opened[stored]?.let { return it }
        val b = Base64.decode(stored.substring(PREFIX.length), Base64.NO_WRAP)
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, b, 0, 12))
        return String(c.doFinal(b, 12, b.size - 12)).also { opened[stored] = it }
    }
}

/** Settings shared by the app screens, the protection service and the background workers (one process). */
class Prefs(context: Context) {
    private val ctx = context.applicationContext
    private val sp = ctx.getSharedPreferences("rethink", Context.MODE_PRIVATE)

    private fun str(k: String) = sp.getString(k, null)
    private fun put(k: String, v: String?) = sp.edit().putString(k, v).apply()

    /** A secret, decrypted (see Sealed). One kept before secrets were encrypted is encrypted now. */
    private fun secret(k: String): String? {
        val v = str(k) ?: return null
        if (!v.startsWith(Sealed.PREFIX)) {
            runCatching { put(k, Sealed.seal(v)) }
            return v
        }
        return runCatching { Sealed.open(v) }.getOrNull()
    }
    private fun putSecret(k: String, v: String?) = put(k, v?.let { runCatching { Sealed.seal(it) }.getOrDefault(it) })

    /** A Sign in with Google on its way through the browser: its state and secret (JSON), until it comes back. */
    var googleSignIn: String?
        get() = secret("google_sign_in")
        set(v) = putSecret("google_sign_in", v)

    /** "parent", "child" or null (not set up yet). */
    var role: String?
        get() = str("role")
        set(v) = put("role", v)

    /** The app's theme, chosen in Settings: "system" to follow the phone (the default), "light" or "dark". */
    var theme: String
        get() = str("theme") ?: "system"
        set(v) = put("theme", v)

    /**
     * ReThink's server. Always the built-in one, except in a debuggable (test) build, where
     * `adb shell am start -n com.kindkeys.app/.ui.MainActivity --es server <url>` can point it at a test server.
     */
    var serverUrl: String
        get() = (if (testBuild) str("server") else null) ?: ctx.getString(R.string.default_server)
        set(v) { if (testBuild) put("server", v) }

    val testBuild get() = (ctx.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0

    val api get() = Api(serverUrl)

    // ---- parent's phone --------------------------------------------------------------------------
    var parentToken: String?
        get() = secret("parent_token")
        set(v) = putSecret("parent_token", v)
    var parentNotifications: Boolean
        get() = sp.getBoolean("parent_notifications", false)
        set(v) = sp.edit().putBoolean("parent_notifications", v).apply()
    /** Notifications were turned on once by themselves (when the parent first opened the app), so it's their choice now. */
    var parentNotificationsSet: Boolean
        get() = sp.getBoolean("parent_notifications_set", false)
        set(v) = sp.edit().putBoolean("parent_notifications_set", v).apply()
    /** Android has asked once, on the map, whether the parent may see themselves on it (not asked again by itself). */
    var mapLocationAsked: Boolean
        get() = sp.getBoolean("map_location_asked", false)
        set(v) = sp.edit().putBoolean("map_location_asked", v).apply()
    /** Newest alert or request time (ms) the parent has been notified about. */
    var lastFeedAt: Long
        get() = sp.getLong("last_feed_at", 0)
        set(v) = sp.edit().putLong("last_feed_at", v).apply()

    /** The parent's own name and profile picture (its id), for the greeting when ReThink is opened. */
    var myName: String?
        get() = str("my_name")
        set(v) = put("my_name", v)
    var myPhoto: String?
        get() = str("my_photo")
        set(v) = put("my_photo", v)

    // ---- child's phone ---------------------------------------------------------------------------
    var deviceToken: String?
        get() = secret("device_token")
        set(v) = putSecret("device_token", v)
    var deviceName: String?
        get() = str("device_name")
        set(v) = put("device_name", v)
    var childName: String?
        get() = str("child_name")
        set(v) = put("child_name", v)
    /** The child's profile picture: its id on the server. */
    var childPhoto: String?
        get() = str("child_photo")
        set(v) = put("child_photo", v)
    var familyName: String?
        get() = str("family_name")
        set(v) = put("family_name", v)
    var setupDone: Boolean
        get() = sp.getBoolean("setup_done", false)
        set(v) = sp.edit().putBoolean("setup_done", v).apply()

    /** The family's rules for this child, as the server last sent them. */
    var policy: JSONObject
        get() = str("policy")?.let { runCatching { JSONObject(it) }.getOrNull() } ?: JSONObject()
        set(v) = put("policy", v.toString())
    var policyVersion: Int
        get() = sp.getInt("policy_version", -1)
        set(v) = sp.edit().putInt("policy_version", v).apply()
    var locked: Boolean
        get() = sp.getBoolean("locked", false)
        set(v) = sp.edit().putBoolean("locked", v).apply()
    /** Whether the server has Sign in with Google set up, as it said last time. */
    var googleOn: Boolean
        get() = sp.getBoolean("google_on", false)
        set(v) = sp.edit().putBoolean("google_on", v).apply()
    /** Until when the extra time a parent last gave runs (ms): till then it works through downtime and routines too. */
    var bonusUntil: Long
        get() = sp.getLong("bonus_until", 0)
        set(v) = sp.edit().putLong("bonus_until", v).apply()
    /** Extra time a parent gave today: "yyyy-mm-dd|minutes". */
    var bonus: String?
        get() = str("bonus")
        set(v) = put("bonus", v)
    var pendingApps: Set<String>
        get() = str("pending_apps")?.let { s -> JSONArray(s).let { a -> (0 until a.length()).map { a.getString(it) }.toSet() } } ?: emptySet()
        set(v) = put("pending_apps", JSONArray(v.toList()).toString())
    var lastCheckin: Long
        get() = sp.getLong("last_checkin", 0)
        set(v) = sp.edit().putLong("last_checkin", v).apply()
    /** Every app the phone has had since it was linked (an app not among them is new, and may need a parent's OK). */
    var knownApps: Set<String>
        get() = sp.getStringSet("known_apps", emptySet())?.toSet() ?: emptySet()
        set(v) = sp.edit().putStringSet("known_apps", HashSet(v)).apply()
    /** The apps last sent to the server: sent again when they change. */
    var uploadedApps: Set<String>
        get() = sp.getStringSet("uploaded_apps", null)?.toSet() ?: knownApps
        set(v) = sp.edit().putStringSet("uploaded_apps", HashSet(v)).apply()
    /** Has the server said which app icons it needs yet? */
    var iconsAsked: Boolean
        get() = sp.getBoolean("icons_asked", false)
        set(v) = sp.edit().putBoolean("icons_asked", v).apply()
    /** Apps whose icon the server doesn't have yet. */
    var needIcons: Set<String>
        get() = sp.getStringSet("need_icons", emptySet())?.toSet() ?: emptySet()
        set(v) = sp.edit().putStringSet("need_icons", HashSet(v)).apply()
    var lastAppsUpload: Long
        get() = sp.getLong("last_apps_upload", 0)
        set(v) = sp.edit().putLong("last_apps_upload", v).apply()
    var lastUsageUpload: Long
        get() = sp.getLong("last_usage_upload", 0)
        set(v) = sp.edit().putLong("last_usage_upload", v).apply()
    /** Firebase's address for waking this phone, and whether the server has it. */
    var pushToken: String?
        get() = str("push_token")
        set(v) = put("push_token", v)
    var pushTokenSent: String?
        get() = str("push_token_sent")
        set(v) = put("push_token_sent", v)
    /** A parent has the live map open: where the phone is goes up every 15 seconds. */
    var live: Boolean
        get() = sp.getBoolean("live", false)
        set(v) = sp.edit().putBoolean("live", v).apply()
    /** Location sharing: the newest point sent (ms). */
    var lastLocationAt: Long
        get() = sp.getLong("last_location_at", 0)
        set(v) = sp.edit().putLong("last_location_at", v).apply()

    /** The child this phone belongs to: its id on the server, to check that a parent helping here is theirs. */
    var childId: String?
        get() = str("child_id")
        set(v) = put("child_id", v)

    // ---- this phone's passcode for opening ReThink ----------------------------------------------------
    // Only a salted hash is kept, encrypted, in this app's private storage, and it never leaves the phone.
    var passcodeHash: String?
        get() = secret("passcode_hash")
        set(v) = putSecret("passcode_hash", v)
    var passcodeSalt: String?
        get() = str("passcode_salt")
        set(v) = put("passcode_salt", v)
    /**
     * A parent's passcode also goes to the server (kept there only as a keyed hash), so it carries over to each phone
     * they sign in on: which version the one kept here is (0: not sent), and the newest the server has (0: none yet).
     */
    var passcodeVersion: Int
        get() = sp.getInt("passcode_version", 0)
        set(v) = sp.edit().putInt("passcode_version", v).apply()
    var serverPasscodeVersion: Int
        get() = sp.getInt("server_passcode_version", 0)
        set(v) = sp.edit().putInt("server_passcode_version", v).apply()
    /** Wrong passcodes in a row, and when the next try is allowed after too many. */
    var passcodeFails: Int
        get() = sp.getInt("passcode_fails", 0)
        set(v) = sp.edit().putInt("passcode_fails", v).apply()
    var passcodeWaitUntil: Long
        get() = sp.getLong("passcode_wait_until", 0)
        set(v) = sp.edit().putLong("passcode_wait_until", v).apply()
    /** Fingerprint or face instead of typing the passcode. */
    var biometricUnlock: Boolean
        get() = sp.getBoolean("biometric_unlock", false)
        set(v) = sp.edit().putBoolean("biometric_unlock", v).apply()

    /** Someone is signed in here (a parent) or this is a linked child's phone: either way it needs a passcode. */
    val needsPasscode get() = (role == ROLE_PARENT && parentToken != null) || isLinkedChild

    val isLinkedChild get() = role == ROLE_CHILD && deviceToken != null
    val rules get() = Rules(policy)

    fun bonusMinutes(today: String): Int {
        val b = bonus ?: return 0
        val (day, m) = b.split('|').let { (it.getOrNull(0) ?: "") to (it.getOrNull(1)?.toIntOrNull() ?: 0) }
        return if (day == today) m else 0
    }

    /** A value another part of ReThink keeps under its own [key]. */
    fun raw(key: String): String? = str(key)
    fun raw(key: String, v: String?) = put(key, v)

    /** Forget everything except a test build's server and the theme. */
    fun clear() {
        val server = str("server")
        val theme = str("theme")
        val quiet = str("quiet_saved") // the phone's own Do Not Disturb settings, until they're put back
        val push = str("push_token") // this copy of the app's, not the account's: sent again once linked again
        sp.edit().clear().apply()
        if (server != null) put("server", server)
        if (push != null) put("push_token", push)
        if (theme != null) put("theme", theme) // the phone's choice, not the account's
        if (quiet != null) put("quiet_saved", quiet)
    }

    companion object {
        const val ROLE_CHILD = "child"
        const val ROLE_PARENT = "parent"
    }
}
