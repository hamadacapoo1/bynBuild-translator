package com.example.video_translator

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView

/** أدوات مشتركة بين الفقاعة العايمة وخدمة إمكانية الوصول. */
object OverlayCore {
    private val URL_RE = Regex("https?://[^\\s\"'<>]+", RegexOption.IGNORE_CASE)

    fun firstUrl(text: String?): String? {
        if (text.isNullOrBlank()) return null
        val m = URL_RE.find(text) ?: return null
        return m.value.trimEnd(')', ']', '}', '>', '.', ',', ';', '!', '"', '\'')
    }

    /**
     * يفتح نشاطًا شفافًا قصيرًا يقرأ الحافظة (أندرويد 10+ يسمح بقراءتها فقط لنافذة عليها التركيز)
     * ثم يرسل الرابط والأمر إلى التطبيق. strong = رابط موثوق من شريط المتصفح، weak = أي رابط ظاهر على الشاشة.
     */
    fun dispatch(ctx: Context, action: String, strong: String?, weak: String?) {
        val i = Intent(ctx, ClipActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION or Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS)
            putExtra("action", action)
            if (strong != null) putExtra("strong", strong)
            if (weak != null) putExtra("weak", weak)
        }
        try {
            ctx.startActivity(i)
        } catch (_: Throwable) {
        }
    }

    /** فقاعة قابلة للسحب؛ الضغط عليها يفتح لوحة أزرار: تحميل، ترجمة، للقايمة، إخفاء. */
    class Bubble(
        private val ctx: Context,
        private val wm: WindowManager,
        winType: Int,
        private val onAction: (String) -> Unit,
        private val onHide: () -> Unit,
    ) {
        private val root = LinearLayout(ctx)
        private val panel = LinearLayout(ctx)
        private val dot = TextView(ctx)
        private var attached = false
        private var expanded = false
        private val size: Int
        private val lp: WindowManager.LayoutParams

        private fun dp(v: Int): Int = (v * ctx.resources.displayMetrics.density).toInt()

        init {
            size = dp(52)
            lp = WindowManager.LayoutParams(
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.WRAP_CONTENT,
                winType,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
                PixelFormat.TRANSLUCENT,
            )
            lp.gravity = Gravity.TOP or Gravity.LEFT
            lp.x = dp(6)
            lp.y = dp(220)
            build()
        }

        private fun pill(text: String, color: Int, onClick: () -> Unit): TextView {
            val t = TextView(ctx)
            t.text = text
            t.setTextColor(Color.WHITE)
            t.textSize = 14f
            t.gravity = Gravity.CENTER
            t.setPadding(dp(14), dp(9), dp(14), dp(9))
            val bg = GradientDrawable()
            bg.setColor(color)
            bg.cornerRadius = dp(22).toFloat()
            t.background = bg
            val p = LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT)
            p.topMargin = dp(6)
            t.layoutParams = p
            t.setOnClickListener { onClick() }
            return t
        }

        private fun build() {
            root.orientation = LinearLayout.VERTICAL
            root.layoutDirection = View.LAYOUT_DIRECTION_LTR

            dot.text = "\uD83C\uDF10"
            dot.textSize = 22f
            dot.gravity = Gravity.CENTER
            val bg = GradientDrawable()
            bg.shape = GradientDrawable.OVAL
            bg.setColor(Color.parseColor("#E6006D77"))
            bg.setStroke(dp(2), Color.WHITE)
            dot.background = bg
            dot.layoutParams = LinearLayout.LayoutParams(size, size)

            panel.orientation = LinearLayout.VERTICAL
            panel.visibility = View.GONE
            panel.addView(pill("\u2B07  \u062A\u062D\u0645\u064A\u0644", Color.parseColor("#2E7D32")) { collapse(); onAction("save") })
            panel.addView(pill("\uD83C\uDF10  \u062A\u0631\u062C\u0645\u0629", Color.parseColor("#6750A4")) { collapse(); onAction("translate") })
            panel.addView(pill("\u2795  \u0644\u0644\u0642\u0627\u064A\u0645\u0629", Color.parseColor("#00796B")) { collapse(); onAction("list") })
            panel.addView(pill("\u2715  \u0625\u062E\u0641\u0627\u0621", Color.parseColor("#616161")) { collapse(); onHide() })

            root.addView(dot)
            root.addView(panel)

            val slop = ViewConfiguration.get(ctx).scaledTouchSlop
            dot.setOnTouchListener(object : View.OnTouchListener {
                var sx = 0f
                var sy = 0f
                var ox = 0
                var oy = 0
                var moved = false
                override fun onTouch(v: View, e: MotionEvent): Boolean {
                    when (e.action) {
                        MotionEvent.ACTION_DOWN -> {
                            sx = e.rawX; sy = e.rawY; ox = lp.x; oy = lp.y; moved = false
                            return true
                        }
                        MotionEvent.ACTION_MOVE -> {
                            val dx = (e.rawX - sx).toInt()
                            val dy = (e.rawY - sy).toInt()
                            if (Math.abs(dx) > slop || Math.abs(dy) > slop) moved = true
                            if (moved) {
                                val dm = ctx.resources.displayMetrics
                                lp.x = (ox + dx).coerceIn(0, Math.max(0, dm.widthPixels - size))
                                lp.y = (oy + dy).coerceIn(0, Math.max(0, dm.heightPixels - size))
                                update()
                            }
                            return true
                        }
                        MotionEvent.ACTION_UP -> {
                            if (!moved) toggle()
                            return true
                        }
                    }
                    return false
                }
            })
        }

        private fun toggle() {
            expanded = !expanded
            panel.visibility = if (expanded) View.VISIBLE else View.GONE
            update()
        }

        private fun collapse() {
            expanded = false
            panel.visibility = View.GONE
            update()
        }

        private fun update() {
            if (!attached) return
            try {
                wm.updateViewLayout(root, lp)
            } catch (_: Throwable) {
            }
        }

        fun show() {
            if (attached) return
            try {
                wm.addView(root, lp)
                attached = true
            } catch (_: Throwable) {
            }
        }

        fun hide() {
            if (!attached) return
            try {
                wm.removeView(root)
            } catch (_: Throwable) {
            }
            attached = false
            expanded = false
            panel.visibility = View.GONE
        }
    }
}
