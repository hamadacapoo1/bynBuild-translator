package com.example.video_translator

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.provider.Settings
import android.view.WindowManager

/** خدمة أمامية ترسم الفقاعة العايمة فوق كل التطبيقات (تحتاج صلاحية العرض فوق التطبيقات الأخرى). */
class BubbleService : Service() {
    companion object {
        @Volatile var running = false
        const val ID = 4203
        private const val CH = "bubble"
        const val ACTION_STOP = "stop_bubble"

        fun start(ctx: Context) {
            val i = Intent(ctx, BubbleService::class.java)
            if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i) else ctx.startService(i)
        }

        fun stop(ctx: Context) {
            ctx.stopService(Intent(ctx, BubbleService::class.java))
        }
    }

    private var bubble: OverlayCore.Bubble? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        running = true
    }

    private fun notification(): Notification {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val b: Notification.Builder = if (Build.VERSION.SDK_INT >= 26) {
            if (nm.getNotificationChannel(CH) == null) {
                nm.createNotificationChannel(NotificationChannel(CH, "\u0627\u0644\u0641\u0642\u0627\u0639\u0629 \u0627\u0644\u0639\u0627\u064A\u0645\u0629", NotificationManager.IMPORTANCE_MIN))
            }
            Notification.Builder(this, CH)
        } else {
            @Suppress("DEPRECATION") Notification.Builder(this)
        }
        b.setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle("\u0645\u062A\u0631\u062C\u0645 \u0627\u0644\u0641\u064A\u062F\u064A\u0648")
            .setContentText("\u0627\u0644\u0641\u0642\u0627\u0639\u0629 \u0627\u0644\u0639\u0627\u064A\u0645\u0629 \u0634\u063A\u0651\u0627\u0644\u0629 \u2013 \u0627\u0636\u063A\u0637 \u0644\u0625\u064A\u0642\u0627\u0641\u0647\u0627")
            .setOngoing(true)
        val stop = Intent(this, BubbleService::class.java).setAction(ACTION_STOP)
        val pi = PendingIntent.getService(this, 2, stop, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        b.setContentIntent(pi)
        return b.build()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopSelf()
            return START_NOT_STICKY
        }
        val n = notification()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(ID, n)
        }
        if (Build.VERSION.SDK_INT >= 23 && !Settings.canDrawOverlays(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (bubble == null) {
            val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
            val type = if (Build.VERSION.SDK_INT >= 26) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            else @Suppress("DEPRECATION") WindowManager.LayoutParams.TYPE_PHONE
            bubble = OverlayCore.Bubble(this, wm, type, { act -> OverlayCore.dispatch(this, act, null, null) }, { stopSelf() })
        }
        bubble?.show()
        VtAccessibilityService.instance?.setBubbleSuppressed(true)
        return START_STICKY
    }

    override fun onDestroy() {
        bubble?.hide()
        bubble = null
        running = false
        VtAccessibilityService.instance?.setBubbleSuppressed(false)
        super.onDestroy()
    }
}
