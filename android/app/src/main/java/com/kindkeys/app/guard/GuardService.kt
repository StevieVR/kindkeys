package com.kindkeys.app.guard

import android.accessibilityservice.AccessibilityService
import android.content.Intent
import android.graphics.Rect
import android.os.Bundle
import android.os.SystemClock
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.inputmethod.InputMethodManager
import com.kindkeys.app.data.AlertQueue
import com.kindkeys.app.data.HeartbeatWorker
import com.kindkeys.app.data.Notifier
import com.kindkeys.app.data.Prefs
import com.kindkeys.app.ml.ToxicityClassifier
import com.kindkeys.app.ml.Verdict
import org.json.JSONObject
import java.time.Instant
import java.time.temporal.ChronoUnit
import java.util.UUID
import kotlin.math.abs

/**
 * KindKeys protection. Works with the phone's own keyboard:
 *  1. Reads the text box being typed in (never password fields) and scores it on the phone.
 *  2. Shows a warning card above the text box when the message looks hurtful.
 *  3. If it can find the app's Send button, covers it so tapping Send asks "Are you sure?".
 *  4. If a flagged message is sent anyway, queues an alert for the parent with the message,
 *     the app and the chat name.
 */
class GuardService : AccessibilityService(), WarningOverlay.Listener {
    private lateinit var classifier: ToxicityClassifier
    private lateinit var overlay: WarningOverlay
    private val ignored = HashSet<String>()

    // The text box currently being typed in.
    private var fieldKey: String? = null
    private var fieldPkg: String? = null
    private var fieldNode: AccessibilityNodeInfo? = null
    private var sendNode: AccessibilityNodeInfo? = null
    private var lastText = ""
    private var lastVerdict = Verdict.OK
    private var chatTitle: String? = null
    private var reportedText: String? = null
    private var dismissedLevel: Int = -1
    private var ownClearAt = 0L

    override fun onServiceConnected() {
        classifier = ToxicityClassifier.get(this)
        overlay = WarningOverlay(this, this)
        ignored += "com.android.systemui"
        getSystemService(InputMethodManager::class.java).inputMethodList.forEach { ignored += it.packageName }
        Notifier.showProtectionOn(this)
        HeartbeatWorker.now(this)
    }

    override fun onUnbind(intent: Intent?): Boolean {
        if (::overlay.isInitialized) overlay.hide()
        Notifier.hideProtectionOn(this)
        HeartbeatWorker.now(this)
        return super.onUnbind(intent)
    }

    override fun onInterrupt() = Unit

    override fun onAccessibilityEvent(e: AccessibilityEvent) {
        val pkg = e.packageName?.toString() ?: return
        if (pkg in ignored) return
        when (e.eventType) {
            AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED -> onTextChanged(e, pkg)
            AccessibilityEvent.TYPE_VIEW_CLICKED -> if (pkg != packageName) onClicked(e, pkg)
            AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED -> if (pkg != packageName) {
                if (pkg == fieldPkg) refreshOverlay() else overlay.hide()
            }
            AccessibilityEvent.TYPE_WINDOWS_CHANGED -> refreshOverlay()
        }
    }

    private fun onTextChanged(e: AccessibilityEvent, pkg: String) {
        val node = e.source ?: return
        if (e.isPassword || node.isPassword) {
            resetField(null, null)
            overlay.hide()
            return
        }
        if (!node.isEditable) return
        val text = if (node.isShowingHintText) "" else node.text?.toString() ?: e.text.joinToString("")
        val key = pkg + "|" + (node.viewIdResourceName ?: "") + "|" + e.windowId
        if (key != fieldKey) resetField(key, pkg)
        fieldNode = node

        // The app emptied the box in one go after the text had several characters: it was sent.
        // (Deleting with backspace empties it one character at a time, so that's not counted.)
        val clearedAtOnce = text.isBlank() && lastText.trim().length >= 2 && (e.removedCount < 0 || e.removedCount >= 2)
        if (clearedAtOnce && SystemClock.uptimeMillis() - ownClearAt > 1500) report(lastText, lastVerdict)
        if (text.isBlank()) reportedText = null // the same message sent again later is reported again

        if (text != lastText) {
            lastText = text
            val before = lastVerdict
            lastVerdict = classifier.classify(text)
            if (lastVerdict.notifyParent && !before.notifyParent && chatTitle == null) {
                chatTitle = node.window?.root?.let { ChatTitle.find(it, pkg, this) }
            }
            if (lastVerdict.level.ordinal > dismissedLevel) dismissedLevel = -1
        }
        refreshOverlay()
    }

    private fun onClicked(e: AccessibilityEvent, pkg: String) {
        if (pkg != fieldPkg || lastText.isBlank()) return
        val n = e.source ?: return
        if (looksLikeSend(n)) report(lastText, lastVerdict)
    }

    private fun resetField(key: String?, pkg: String?) {
        fieldKey = key
        fieldPkg = pkg
        fieldNode = null
        sendNode = null
        lastText = ""
        lastVerdict = Verdict.OK
        chatTitle = null
        reportedText = null
        dismissedLevel = -1
    }

    private fun refreshOverlay() {
        val node = fieldNode
        if (node == null || !lastVerdict.showWarning || !node.refresh()) {
            overlay.hide()
            return
        }
        val fieldBounds = Rect().also { node.getBoundsInScreen(it) }
        sendNode = findSendButton(node)
        val sendBounds = sendNode?.let { s -> Rect().also { s.getBoundsInScreen(it) } }
        overlay.show(
            verdict = lastVerdict,
            fieldBounds = fieldBounds,
            sendBounds = sendBounds,
            parentWillKnow = lastVerdict.notifyParent && Prefs(this).isLinkedChild,
            minimized = dismissedLevel >= lastVerdict.level.ordinal,
        )
    }

    private fun report(text: String, v: Verdict) {
        if (!v.notifyParent || text.isBlank() || text == reportedText) return
        reportedText = text
        val prefs = Prefs(this)
        if (!prefs.isLinkedChild) return
        val pkg = fieldPkg
        AlertQueue.add(
            this,
            JSONObject()
                .put("client_id", UUID.randomUUID().toString())
                .put("level", v.apiLevel)
                .put("score", v.score)
                .put("reason", v.reason)
                .put("message", text.take(2000))
                .put("app_package", pkg)
                .put("app_name", appLabel(pkg))
                .put("recipient", chatTitle ?: fieldNode?.window?.root?.let { ChatTitle.find(it, pkg ?: "", this) })
                .put("occurred_at", Instant.now().truncatedTo(ChronoUnit.SECONDS).toString()),
        )
    }

    private fun appLabel(pkg: String?): String? = pkg?.let {
        try {
            packageManager.getApplicationLabel(packageManager.getApplicationInfo(it, 0)).toString()
        } catch (e: Exception) {
            null
        }
    }

    // ---- WarningOverlay.Listener --------------------------------------------------------------

    override fun onDeleteMessage() {
        val node = fieldNode ?: return
        ownClearAt = SystemClock.uptimeMillis()
        node.refresh()
        node.performAction(
            AccessibilityNodeInfo.ACTION_SET_TEXT,
            Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, "") },
        )
    }

    override fun onSendAnyway() {
        report(lastText, lastVerdict)
        val send = sendNode
        overlay.hide()
        if (send != null && send.refresh()) send.performAction(AccessibilityNodeInfo.ACTION_CLICK)
    }

    override fun onDismiss() {
        dismissedLevel = lastVerdict.level.ordinal
        refreshOverlay()
    }

    // ---- Finding the Send button ----------------------------------------------------------------

    private fun looksLikeSend(n: AccessibilityNodeInfo): Boolean {
        val label = listOfNotNull(n.contentDescription, n.text, n.viewIdResourceName?.substringAfter(":id/"))
            .joinToString(" ")
        return SEND.containsMatchIn(label)
    }

    private fun findSendButton(field: AccessibilityNodeInfo): AccessibilityNodeInfo? {
        val root = field.window?.root ?: return null
        val fb = Rect().also { field.getBoundsInScreen(it) }
        val maxSize = (140 * resources.displayMetrics.density).toInt()
        val maxDy = (160 * resources.displayMetrics.density).toInt()
        var best: AccessibilityNodeInfo? = null
        var bestDist = Int.MAX_VALUE
        val queue = ArrayDeque<AccessibilityNodeInfo>().apply { add(root) }
        var visited = 0
        while (queue.isNotEmpty() && visited++ < 800) {
            val n = queue.removeFirst()
            for (i in 0 until n.childCount) n.getChild(i)?.let { queue.add(it) }
            if (n.isEditable || !n.isVisibleToUser || !looksLikeSend(n)) continue
            var target: AccessibilityNodeInfo? = n
            var up = 0
            while (target != null && !target.isClickable && up++ < 3) target = target.parent
            if (target == null || !target.isClickable || !target.isEnabled) continue
            val r = Rect().also { target.getBoundsInScreen(it) }
            if (r.width() !in 1..maxSize || r.height() !in 1..maxSize) continue
            val dy = abs(r.centerY() - fb.centerY())
            if (dy > maxDy) continue
            val dist = dy + abs(r.centerX() - fb.right)
            if (dist < bestDist) {
                best = target
                bestDist = dist
            }
        }
        return best
    }

    companion object {
        private val SEND = Regex("(?i)(^|[^a-z])send([^a-z]|$)|send_?button|btn_?send|send_?message|send_?btn")
    }
}

/** Reads the conversation name at the top of a chat screen (best effort, works in most messaging apps). */
object ChatTitle {
    private val KNOWN_IDS = mapOf(
        "com.whatsapp" to "com.whatsapp:id/conversation_contact_name",
        "com.whatsapp.w4b" to "com.whatsapp.w4b:id/conversation_contact_name",
    )
    private val STATUS_TEXT = Regex(
        "(?i)^(online|offline|typing.*|last seen.*|active.*|tap here.*|\\d{1,2}:\\d{2}.*|chats?|messages?|search.*|back|more options)$",
    )

    fun find(root: AccessibilityNodeInfo, pkg: String, service: AccessibilityService): String? {
        KNOWN_IDS[pkg]?.let { id ->
            root.findAccessibilityNodeInfosByViewId(id)?.firstOrNull()?.text?.toString()?.trim()
                ?.takeIf { it.isNotEmpty() }?.let { return it }
        }
        val topLimit = (service.resources.displayMetrics.heightPixels * 0.16).toInt()
        val appLabel = try {
            service.packageManager.getApplicationLabel(service.packageManager.getApplicationInfo(pkg, 0)).toString()
        } catch (e: Exception) {
            ""
        }
        var best: Pair<Rect, String>? = null
        val queue = ArrayDeque<AccessibilityNodeInfo>().apply { add(root) }
        var visited = 0
        while (queue.isNotEmpty() && visited++ < 500) {
            val n = queue.removeFirst()
            val r = Rect().also { n.getBoundsInScreen(it) }
            if (r.top > topLimit) continue
            for (i in 0 until n.childCount) n.getChild(i)?.let { queue.add(it) }
            val t = n.text?.toString()?.trim()
            if (t.isNullOrEmpty() || t.length > 50 || n.isEditable || !n.isVisibleToUser || r.height() <= 0) continue
            if (STATUS_TEXT.matches(t) || t.equals(appLabel, ignoreCase = true)) continue
            val b = best
            if (b == null || r.top < b.first.top || (r.top == b.first.top && r.left < b.first.left)) best = r to t
        }
        return best?.second
    }
}
