package com.example.video_translator

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo

/**
 * الطريقة الاحتياطية: لو الفقاعة العايمة ما اشتغلتش، هذه الخدمة ترسم نفس الأزرار
 * (نافذة إمكانية الوصول لا تحتاج صلاحية العرض فوق التطبيقات) وتحاول قراءة رابط الصفحة من شريط المتصفح.
 */
class VtAccessibilityService : AccessibilityService() {
    companion object {
        @Volatile var instance: VtAccessibilityService? = null
    }

    private var bubble: OverlayCore.Bubble? = null
    private var suppressed = false
    private val ui = Handler(Looper.getMainLooper())

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        suppressed = BubbleService.running
        ui.post { if (!suppressed) showBubble() }
    }

    private fun showBubble() {
        if (bubble == null) {
            val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
            bubble = OverlayCore.Bubble(
                this, wm, WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                { act -> onBubbleAction(act) },
                { bubble?.hide() },
            )
        }
        bubble?.show()
    }

    /** تُستدعى من BubbleService: لو الفقاعة الأساسية شغّالة نخفي هذه لتجنب التكرار. */
    fun setBubbleSuppressed(v: Boolean) {
        suppressed = v
        ui.post { if (v) bubble?.hide() else showBubble() }
    }

    private fun onBubbleAction(act: String) {
        var strong: String? = null
        var weak: String? = null
        try {
            val root = rootInActiveWindow
            if (root != null) {
                val r = scan(root)
                strong = r.first
                weak = r.second
            }
        } catch (_: Throwable) {
        }
        OverlayCore.dispatch(this, act, strong, weak)
    }

    private fun normalizeBarUrl(t: String): String? {
        val s = t.trim()
        if (s.isEmpty() || s.contains(' ')) return null
        val full = if (s.startsWith("http", true)) s else "https://$s"
        val u = OverlayCore.firstUrl(full) ?: return null
        val rest = u.substringAfter("://")
        return if (rest.contains('/') && rest.substringAfter('/').isNotEmpty()) u else null
    }

    private fun scan(root: AccessibilityNodeInfo): Pair<String?, String?> {
        var strong: String? = null
        var weak: String? = null
        val q = java.util.ArrayDeque<AccessibilityNodeInfo>()
        q.add(root)
        var n = 0
        while (q.isNotEmpty() && n < 1500) {
            val node = q.poll() ?: break
            n++
            val id = node.viewIdResourceName ?: ""
            val txt = node.text?.toString()
            val desc = node.contentDescription?.toString()
            if (strong == null && txt != null &&
                (id.contains("url_bar") || id.contains("urlbar") || id.contains("url_field") ||
                    id.contains("toolbar_url") || id.contains("mozac_browser_toolbar_url_view"))
            ) {
                strong = normalizeBarUrl(txt)
            }
            if (weak == null) weak = OverlayCore.firstUrl(txt) ?: OverlayCore.firstUrl(desc)
            for (i in 0 until node.childCount) {
                val c = node.getChild(i)
                if (c != null) q.add(c)
            }
        }
        return Pair(strong, weak)
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {}

    override fun onInterrupt() {}

    override fun onUnbind(intent: Intent?): Boolean {
        bubble?.hide()
        bubble = null
        instance = null
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        bubble?.hide()
        bubble = null
        instance = null
        super.onDestroy()
    }
}
