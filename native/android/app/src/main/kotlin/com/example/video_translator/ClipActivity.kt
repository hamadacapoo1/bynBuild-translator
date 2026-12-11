package com.example.video_translator

import android.app.Activity
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.widget.Toast

/**
 * نشاط شفاف يظهر لحظة واحدة: أندرويد 10+ لا يسمح بقراءة الحافظة إلا لنافذة عليها التركيز،
 * فنقرأ الرابط هنا ثم نرسله لتطبيقنا مع الأمر المطلوب (حفظ / ترجمة / للقايمة).
 */
class ClipActivity : Activity() {
    private var done = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        overridePendingTransition(0, 0)
    }

    private fun readClip(): String? {
        return try {
            val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
            val c = cm.primaryClip
            if (c == null || c.itemCount == 0) null
            else OverlayCore.firstUrl(c.getItemAt(0).coerceToText(this)?.toString())
        } catch (_: Throwable) {
            null
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || done) return
        done = true
        val action = intent.getStringExtra("action") ?: "save"
        val url = intent.getStringExtra("strong") ?: readClip() ?: intent.getStringExtra("weak")
        if (url == null) {
            Toast.makeText(applicationContext, "\u0627\u0646\u0633\u062E \u0631\u0627\u0628\u0637 \u0627\u0644\u0641\u064A\u062F\u064A\u0648 \u0623\u0648\u0644\u064B\u0627 \u062B\u0645 \u0627\u0636\u063A\u0637 \u0627\u0644\u0632\u0631 \u0645\u0646 \u062C\u062F\u064A\u062F", Toast.LENGTH_LONG).show()
            finish()
            overridePendingTransition(0, 0)
            return
        }
        try {
            val i = Intent(this, MainActivity::class.java)
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            i.putExtra("vt_action", action)
            i.putExtra("vt_url", url)
            startActivity(i)
        } catch (_: Throwable) {
        }
        finish()
        overridePendingTransition(0, 0)
    }
}
