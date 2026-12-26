package com.appshub.bettbox.modules

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Bundle
import android.util.Log
import androidx.core.content.getSystemService
import com.appshub.bettbox.BettboxApplication
import com.appshub.bettbox.ColdStart
import com.appshub.bettbox.GlobalState
import com.appshub.bettbox.R
import com.appshub.bettbox.RunState
import com.appshub.bettbox.TempActivity
import com.appshub.bettbox.extensions.wrapAction
import com.appshub.bettbox.plugins.VpnPlugin

object ProxyOffAlert {
    private const val TAG = "ProxyOffAlert"
    private const val PREFS_NAME = "vpn_state"
    private const val KEY_PROXY_OFF_NOTIFICATION = "proxy_off_notification"
    private const val INITIAL_DISPLAY_OFFSET_MS = 1_000L
    private const val EXTRA_REQUEST_PROMOTED_ONGOING = "android.requestPromotedOngoing"
    private const val ACCENT_COLOR = 0xFFD9534F.toInt()
    private const val REQUEST_CODE_ENABLE_ACTION = GlobalState.NOTIFICATION_ID_PROXY_OFF_ALERT + 100

    private val lock = Any()

    @Volatile
    private var isAlertShowing = false

    @Volatile
    private var hasSyncedWithSystem = false

    private fun prefs(context: Context = BettboxApplication.getAppContext()) =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    fun isEnabled(): Boolean = runCatching {
        val sp = prefs()
        if (sp.contains(KEY_PROXY_OFF_NOTIFICATION)) {
            sp.getBoolean(KEY_PROXY_OFF_NOTIFICATION, true)
        } else {
            ColdStart.snapshot()?.proxyOffNotification ?: true
        }
    }.getOrDefault(true)

    fun persistEnabled(enabled: Boolean) {
        runCatching {
            prefs().edit().putBoolean(KEY_PROXY_OFF_NOTIFICATION, enabled).apply()
        }.onFailure {
            Log.w(TAG, "persistEnabled failed: ${it.message}")
        }
    }

    fun setEnabled(enabled: Boolean) {
        persistEnabled(enabled)
        syncWithCurrentState()
    }

    fun isShowing(): Boolean = synchronized(lock) {
        if (isAlertShowing) return@synchronized true
        if (!hasSyncedWithSystem) {
            val manager = BettboxApplication.getAppContext().getSystemService<NotificationManager>()
            if (manager != null && isNotificationPosted(manager)) {
                isAlertShowing = true
            }
            hasSyncedWithSystem = true
        }
        isAlertShowing
    }

    fun show() {
        if (!isEnabled()) return
        FcmDisconnectMonitor.stop()

        val context = BettboxApplication.getAppContext()
        val manager = context.getSystemService<NotificationManager>() ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && !manager.areNotificationsEnabled()) {
            return
        }

        synchronized(lock) {
            if (!isEnabled()) return
            if (GlobalState.currentRunState != RunState.STOP || GlobalState.isSmartStopped) return
            if (isAlertShowing) return
            if (!hasSyncedWithSystem && isNotificationPosted(manager)) {
                hasSyncedWithSystem = true
                isAlertShowing = true
                return
            }

            runCatching {
                ensureChannel(context, manager)
                val notification = buildNotification(context)
                manager.notify(GlobalState.NOTIFICATION_ID_PROXY_OFF_ALERT, notification)
                hasSyncedWithSystem = true
                isAlertShowing = true
            }.onFailure {
                Log.w(TAG, "show failed: ${it.message}")
                isAlertShowing = false
            }
        }
    }

    fun dismiss() {
        synchronized(lock) {
            hasSyncedWithSystem = true
            isAlertShowing = false
            runCatching {
                BettboxApplication.getAppContext()
                    .getSystemService<NotificationManager>()
                    ?.cancel(GlobalState.NOTIFICATION_ID_PROXY_OFF_ALERT)
            }.onFailure {
                Log.w(TAG, "dismiss failed: ${it.message}")
            }
        }
    }

    fun syncWithCurrentState() {
        if (GlobalState.isSmartStopped) {
            dismiss()
            VpnPlugin.refreshSuspendedNotification()
            return
        }
        if (!isEnabled()) {
            dismiss()
            return
        }
        if (GlobalState.currentRunState == RunState.STOP) {
            show()
        } else {
            dismiss()
        }
    }

    fun onBootNotStarted() {
        syncWithCurrentState()
    }

    private fun isNotificationPosted(manager: NotificationManager): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false
        return runCatching {
            manager.activeNotifications.any { it.id == GlobalState.NOTIFICATION_ID_PROXY_OFF_ALERT }
        }.getOrDefault(false)
    }

    private fun ensureChannel(context: Context, manager: NotificationManager) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        if (manager.getNotificationChannel(GlobalState.NOTIFICATION_CHANNEL_PROXY_OFF_ALERT) != null) {
            return
        }
        val channel = NotificationChannel(
            GlobalState.NOTIFICATION_CHANNEL_PROXY_OFF_ALERT,
            context.getString(R.string.proxy_off_alert_channel_name),
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            setShowBadge(false)
            setSound(null, null)
            enableVibration(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun pendingIntentFlags(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }

    private fun createLaunchPendingIntent(context: Context): PendingIntent {
        val intent = (context.packageManager.getLaunchIntentForPackage(context.packageName) ?: Intent().apply {
            component = ComponentName(context.packageName, "com.appshub.bettbox.MainActivity")
            action = Intent.ACTION_MAIN
            addCategory(Intent.CATEGORY_LAUNCHER)
        }).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(
            context,
            GlobalState.NOTIFICATION_ID_PROXY_OFF_ALERT,
            intent,
            pendingIntentFlags(),
        )
    }

    private fun createEnableAction(context: Context): Notification.Action {
        val intent = Intent(context, TempActivity::class.java).apply {
            action = context.wrapAction("START")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_MULTIPLE_TASK)
        }
        val pendingIntent = PendingIntent.getActivity(
            context,
            REQUEST_CODE_ENABLE_ACTION,
            intent,
            pendingIntentFlags(),
        )
        return Notification.Action.Builder(
            Icon.createWithResource(context, R.drawable.ic_notification_proxy_off),
            context.getString(R.string.proxy_off_action_enable),
            pendingIntent,
        ).build()
    }

    private fun buildNotification(context: Context): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, GlobalState.NOTIFICATION_CHANNEL_PROXY_OFF_ALERT)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }

        val displayStartWallMs = System.currentTimeMillis() - INITIAL_DISPLAY_OFFSET_MS

        builder.apply {
            setSmallIcon(R.drawable.ic_notification_proxy_off)
            setColor(ACCENT_COLOR)
            setContentTitle(context.getString(R.string.proxy_off_title))
            setContentText(context.getString(R.string.proxy_off_content))
            setContentIntent(createLaunchPendingIntent(context))
            addAction(createEnableAction(context))
            setCategory(Notification.CATEGORY_STATUS)
            setOngoing(true)
            setOnlyAlertOnce(true)
            setShowWhen(true)
            setWhen(displayStartWallMs)
            setUsesChronometer(true)
            setChronometerCountDown(false)
            if (Build.VERSION.SDK_INT >= 36) {
                addExtras(Bundle().apply {
                    putBoolean(EXTRA_REQUEST_PROMOTED_ONGOING, true)
                })
            }
        }

        return builder.build()
    }
}
