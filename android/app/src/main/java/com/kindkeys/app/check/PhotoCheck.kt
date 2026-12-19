package com.kindkeys.app.check

import android.Manifest
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import android.util.Size
import com.kindkeys.app.data.AlertQueue
import com.kindkeys.app.data.Usage
import org.json.JSONObject
import org.tensorflow.lite.Interpreter
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel
import java.util.concurrent.Executors

/**
 * Photo Checks: new pictures on the child's phone are checked for nudity here, on the phone, with an open model
 * (GantMan's nsfw_model, MIT; made small by checks/photo/convert.py). If one may show nudity, the parent gets an alert
 * saying only that, and the app that saved it. The picture is never sent anywhere, and nothing about the others is kept.
 * Only while the parent has Photo Checks on and the child has allowed ReThink to see pictures.
 */
object PhotoCheck {
    private const val TAG = "PhotoCheck"
    private const val MODEL = "model/photo_check.tflite"
    private const val SIZE = 224
    private const val FILE = "rethink_photo_check"
    /** The model's chances that a picture is a pornographic photo or drawing, together, from which the parent is told. */
    const val NUDITY = 0.8f
    /** Pictures checked each time, newest last; the rest wait for the next time. */
    private const val BATCH = 40

    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var observer: ContentObserver? = null
    private var app: Context? = null
    private val check = Runnable { app?.let { c -> worker.execute { runCatching { checkNew(c) }.onFailure { Log.w(TAG, "check failed", it) } } } }

    /** Whether ReThink may see all the phone's pictures (only some chosen ones isn't enough to check new photos). */
    fun allowed(c: Context): Boolean = c.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    val permission: String get() = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_IMAGES else Manifest.permission.READ_EXTERNAL_STORAGE

    /** Starts watching for new pictures when [on] (and allowed), or stops. Call from the main thread. */
    fun follow(c: Context, on: Boolean) {
        val ctx = c.applicationContext
        if (!on || !allowed(ctx)) {
            observer?.let { runCatching { ctx.contentResolver.unregisterContentObserver(it) } }
            observer = null
            // Turned off: next time it's turned on, only pictures from then are checked.
            if (!on) ctx.getSharedPreferences(FILE, 0).edit().remove("after").apply()
            return
        }
        app = ctx
        val prefs = ctx.getSharedPreferences(FILE, 0)
        if (!prefs.contains("after")) prefs.edit().putLong("after", System.currentTimeMillis() / 1000).apply()
        if (observer == null) {
            observer = object : ContentObserver(main) {
                override fun onChange(selfChange: Boolean) = soon()
            }.also { ctx.contentResolver.registerContentObserver(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, true, it) }
        }
        soon()
    }

    /** Stops watching (ReThink Protection was turned off), keeping where it got to. */
    fun stop(c: Context) {
        main.removeCallbacks(check)
        observer?.let { runCatching { c.applicationContext.contentResolver.unregisterContentObserver(it) } }
        observer = null
    }

    /** A camera or a chat app saves a picture in steps: checks a few seconds after the last change. */
    private fun soon() {
        main.removeCallbacks(check)
        main.postDelayed(check, 4000)
    }

    private fun checkNew(c: Context) {
        val prefs = c.getSharedPreferences(FILE, 0)
        var after = prefs.getLong("after", System.currentTimeMillis() / 1000)
        val found = ArrayList<Triple<Long, Long, String?>>() // id, when it was added (seconds), the app that saved it
        val cols = arrayOf(MediaStore.Images.Media._ID, MediaStore.Images.Media.DATE_ADDED) +
            (if (Build.VERSION.SDK_INT >= 30) arrayOf(MediaStore.Images.Media.OWNER_PACKAGE_NAME) else emptyArray())
        c.contentResolver.query(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, cols,
            "${MediaStore.Images.Media.DATE_ADDED} > ?", arrayOf(after.toString()),
            "${MediaStore.Images.Media.DATE_ADDED} ASC")?.use { cur ->
            while (cur.moveToNext() && found.size < BATCH) {
                found += Triple(cur.getLong(0), cur.getLong(1), if (cols.size > 2) cur.getString(2) else null)
            }
        }
        if (found.isEmpty()) return
        val model = load(c) ?: return
        val debuggable = (c.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0
        try {
            val input = ByteBuffer.allocateDirect(4 * SIZE * SIZE * 3).order(ByteOrder.nativeOrder())
            val out = Array(1) { FloatArray(5) }
            val pixels = IntArray(SIZE * SIZE)
            for ((id, added, owner) in found) {
                val uri = ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)
                val chances = picture(c, uri)?.let { b ->
                    b.getPixels(pixels, 0, SIZE, 0, 0, SIZE, SIZE)
                    b.recycle()
                    input.rewind()
                    for (p in pixels) {
                        input.putFloat(((p shr 16) and 0xFF) / 255f)
                        input.putFloat(((p shr 8) and 0xFF) / 255f)
                        input.putFloat((p and 0xFF) / 255f)
                    }
                    input.rewind()
                    model.run(input, out)
                    out[0]
                }
                // drawings, hentai, neutral, porn, sexy
                val nudity = chances?.let { it[1] + it[3] } ?: 0f
                if (debuggable) Log.d(TAG, "picture $id: ${chances?.joinToString { "%.2f".format(it) } ?: "unreadable"}")
                if (nudity >= NUDITY) {
                    val pkg = owner?.takeIf { it.isNotBlank() && it != "com.android.providers.media" }
                    AlertQueue.add(c, JSONObject()
                        .put("clientId", "ph-$id-$added")
                        .put("kind", "photo")
                        .put("level", "alert")
                        .put("score", nudity.toDouble().coerceIn(0.0, 1.0))
                        .put("reason", "nudity")
                        .put("message", "A picture that may show nudity")
                        .put("appPackage", pkg)
                        .put("appName", pkg?.let { Usage.label(c, it) })
                        .put("occurredAt", added * 1000))
                }
                after = maxOf(after, added)
                prefs.edit().putLong("after", after).apply()
            }
        } finally {
            model.close() // kept only while checking, so the guard stays light
        }
        if (found.size == BATCH) main.post { soon() }
    }

    /** The picture, 224 by 224 (squashed to fit, as the model was trained), or null if it can't be read. */
    private fun picture(c: Context, uri: Uri): Bitmap? = runCatching {
        val small = if (Build.VERSION.SDK_INT >= 29) c.contentResolver.loadThumbnail(uri, Size(SIZE * 2, SIZE * 2), null)
        else {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            c.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
            var sample = 1
            while (bounds.outWidth / (sample * 2) >= SIZE * 2 && bounds.outHeight / (sample * 2) >= SIZE * 2) sample *= 2
            c.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = sample }) }
        } ?: return null
        val soft = if (Build.VERSION.SDK_INT >= 26 && small.config == Bitmap.Config.HARDWARE) small.copy(Bitmap.Config.ARGB_8888, false) else small
        val scaled = Bitmap.createScaledBitmap(soft, SIZE, SIZE, true)
        if (soft !== scaled) soft.recycle()
        if (small !== soft && small !== scaled) small.recycle()
        scaled
    }.getOrNull()

    private fun load(c: Context): Interpreter? = runCatching {
        c.assets.openFd(MODEL).use { fd ->
            FileInputStream(fd.fileDescriptor).channel.use { ch ->
                Interpreter(ch.map(FileChannel.MapMode.READ_ONLY, fd.startOffset, fd.declaredLength), Interpreter.Options().setNumThreads(2))
            }
        }
    }.onFailure { Log.w(TAG, "model didn't load", it) }.getOrNull()
}
