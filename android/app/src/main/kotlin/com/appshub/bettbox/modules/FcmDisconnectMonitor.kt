package com.appshub.bettbox.modules

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import androidx.core.content.getSystemService
import com.appshub.bettbox.BettboxApplication
import com.appshub.bettbox.GlobalState
import com.appshub.bettbox.R
import com.appshub.bettbox.RunState
import com.appshub.bettbox.core.Core
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

object FcmDisconnectMonitor {
    private const val TAG = "FcmDisconnectMonitor"
    private const val POLL_SCREEN_ON_MS = 2_000L
    private const val STARTUP_GRACE_MS = 15_000L
    private const val DISCONNECT_DEBOUNCE_MS = 5_000L
    private const val EXTRA_REQUEST_PROMOTED_ONGOING = "android.requestPromotedOngoing"

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val lock = Any()

    private var monitorJob: Job? = null
    private var startedAtElapsedMs = 0L
    private var disconnectSinceElapsedMs = 0L
    private var disconnectSinceWallMs = 0L
    private var isAlertShowing = false

    fun start() {
        synchronized(lock) {
            startedAtElapsedMs = SystemClock.elapsedRealtime()
            disconnectSinceElapsedMs = 0L
            disconnectSinceWallMs = 0L
            if (isAlertShowing) {
                isAlertShowing = false
                cancelNotification()
            }
            if (isInteractive()) {
                restartLoopLocked()
            } else {
                monitorJob?.cancel()
                monitorJob = null
            }
        }
    }

    fun stop() {
        synchronized(lock) {
            monitorJob?.cancel()
            monitorJob = null
            startedAtElapsedMs = 0L
            disconnectSinceElapsedMs = 0L
            disconnectSinceWallMs = 0L
            isAlertShowing = false
        }
        cancelNotification()
    }

    fun onScreenStateChanged(isOn: Boolean) {
        synchronized(lock) {
            if (GlobalState.currentRunState != RunState.START || GlobalState.isSmartStopped) {
                monitorJob?.cancel()
                monitorJob = null
                return
            }
            if (isOn) {
                restartLoopLocked()
            } else {
                monitorJob?.cancel()
                monitorJob = null
            }
        }
    }

    fun onNetworkChanged() {
        scope.launch {
            if (GlobalState.currentRunState != RunState.START || GlobalState.isSmartStopped) {
                return@launch
            }
            evaluate()
        }
    }

    private fun restartLoopLocked() {
        monitorJob?.cancel()
        monitorJob = scope.launch {
            while (isActive) {
                if (GlobalState.currentRunState != RunState.START || GlobalState.isSmartStopped) {
                    stop()
                    break
                }
                if (!isInteractive()) {
                    break
                }
                evaluate()
                delay(POLL_SCREEN_ON_MS)
            }
        }
    }

    private fun evaluate() {
        val fcmStart = Core.readFcmStart()
        val nowElapsed = SystemClock.elapsedRealtime()
        var showAtWallMs = 0L
        var shouldDismiss = false

        synchronized(lock) {
            if (GlobalState.currentRunState != RunState.START || GlobalState.isSmartStopped) {
                return
            }
            if (fcmStart > 0L) {
                disconnectSinceElapsedMs = 0L
                disconnectSinceWallMs = 0L
                if (isAlertShowing) {
                    isAlertShowing = false
                    shouldDismiss = true
                }
                return@synchronized
            }

            if (startedAtElapsedMs > 0L && nowElapsed - startedAtElapsedMs < STARTUP_GRACE_MS) {
                return@synchronized
            }

            if (disconnectSinceElapsedMs == 0L) {
                disconnectSinceElapsedMs = nowElapsed
                disconnectSinceWallMs = System.currentTimeMillis()
                return@synchronized
            }

            if (!isAlertShowing && nowElapsed - disconnectSinceElapsedMs >= DISCONNECT_DEBOUNCE_MS) {
                isAlertShowing = true
                showAtWallMs = disconnectSinceWallMs
            }
        }

        if (shouldDismiss) {
            cancelNotification()
        } else if (showAtWallMs > 0L) {
            showNotification(showAtWallMs)
        }
    }

    private fun isInteractive(): Boolean =
        BettboxApplication.getAppContext().getSystemService<PowerManager>()?.isInteractive != false

    private fun ensureChannel(context: Context, manager: NotificationManager) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        if (manager.getNotificationChannel(GlobalState.NOTIFICATION_CHANNEL_FCM_ALERT) != null) {
            return
        }
        val channel = NotificationChannel(
            GlobalState.NOTIFICATION_CHANNEL_FCM_ALERT,
            context.getString(R.string.fcm_alert_channel_name),
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            setShowBadge(false)
            setSound(null, null)
            enableVibration(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun createLaunchPendingIntent(context: Context): PendingIntent {
        val intent = (context.packageManager.getLaunchIntentForPackage(context.packageName) ?: Intent().apply {
            component = ComponentName(context.packageName, "com.appshub.bettbox.MainActivity")
            action = Intent.ACTION_MAIN
            addCategory(Intent.CATEGORY_LAUNCHER)
        }).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        return PendingIntent.getActivity(context, GlobalState.NOTIFICATION_ID_FCM_ALERT, intent, flags)
    }

    private fun showNotification(disconnectStartWallMs: Long) {
        runCatching {
            val context = BettboxApplication.getAppContext()
            val manager = context.getSystemService<NotificationManager>() ?: return
            ensureChannel(context, manager)

            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, GlobalState.NOTIFICATION_CHANNEL_FCM_ALERT)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }

            builder.apply {
                setSmallIcon(R.drawable.ic)
                setContentTitle(context.getString(R.string.fcm_disconnected_title))
                setContentText(context.getString(R.string.fcm_disconnected_content))
                setContentIntent(createLaunchPendingIntent(context))
                setCategory(Notification.CATEGORY_STATUS)
                setOngoing(true)
                setOnlyAlertOnce(true)
                setShowWhen(true)
                setWhen(disconnectStartWallMs)
                setUsesChronometer(true)
                setChronometerCountDown(false)
                if (Build.VERSION.SDK_INT >= 36) {
                    addExtras(Bundle().apply {
                        putBoolean(EXTRA_REQUEST_PROMOTED_ONGOING, true)
                    })
                }
            }

            manager.notify(GlobalState.NOTIFICATION_ID_FCM_ALERT, builder.build())
        }.onFailure {
            Log.w(TAG, "showNotification failed: ${it.message}")
            synchronized(lock) { isAlertShowing = false }
        }
    }

    private fun cancelNotification() {
        runCatching {
            BettboxApplication.getAppContext()
                .getSystemService<NotificationManager>()
                ?.cancel(GlobalState.NOTIFICATION_ID_FCM_ALERT)
        }.onFailure {
            Log.w(TAG, "cancelNotification failed: ${it.message}")
        }
    }
}
