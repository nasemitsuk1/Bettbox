package com.appshub.bettbox.services

import android.annotation.SuppressLint
import android.app.Notification
import android.app.Notification.FOREGROUND_SERVICE_IMMEDIATE
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.core.app.NotificationCompat
import com.appshub.bettbox.GlobalState
import com.appshub.bettbox.R
import com.appshub.bettbox.TempActivity
import com.appshub.bettbox.extensions.wrapAction
import com.appshub.bettbox.models.VpnOptions
import com.appshub.bettbox.modules.ProxyOffAlert
import com.appshub.bettbox.plugins.ServicePlugin
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.withContext
import android.content.ComponentName
import android.content.Intent


private const val SMART_SUSPENDED_INITIAL_DISPLAY_OFFSET_MS = 1_000L
private const val SMART_SUSPENDED_ACCENT_COLOR = 0xFF3B82A6.toInt()
private const val EXTRA_REQUEST_PROMOTED_ONGOING = "android.requestPromotedOngoing"
private const val REQUEST_CODE_SMART_ENABLE_ACTION = GlobalState.NOTIFICATION_ID + 200

interface BaseServiceInterface {
    suspend fun start(options: VpnOptions): Int
    fun stop()
    suspend fun startForeground()
}

suspend fun Service.createBettboxNotificationBuilder(
    isSuspended: Boolean = GlobalState.isSmartStopped,
    isHighPriority: Boolean = GlobalState.isNotificationHighPriority
): NotificationCompat.Builder =
    withContext(Dispatchers.IO) {
        val intent = (packageManager.getLaunchIntentForPackage(packageName) ?: Intent().apply {
            component = ComponentName(packageName, "com.appshub.bettbox.MainActivity")
            action = Intent.ACTION_MAIN
            addCategory(Intent.CATEGORY_LAUNCHER)
        }).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }

        val flags = if (Build.VERSION.SDK_INT >= 31) {
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val (pendingIntent, enablePendingIntent) = withContext(Dispatchers.Main) {
            val launchPi = PendingIntent.getActivity(this@createBettboxNotificationBuilder, 0, intent, flags)
            val enablePi = if (isSuspended) {
                val enableIntent = Intent(this@createBettboxNotificationBuilder, TempActivity::class.java).apply {
                    action = wrapAction("START")
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_MULTIPLE_TASK)
                }
                PendingIntent.getActivity(
                    this@createBettboxNotificationBuilder,
                    REQUEST_CODE_SMART_ENABLE_ACTION,
                    enableIntent,
                    flags
                )
            } else {
                null
            }
            launchPi to enablePi
        }

        if (isSuspended) {
            val promoteCapsule = ProxyOffAlert.isEnabled()
            val suspendedStartWallMs = GlobalState.smartStoppedAtWallMs.takeIf { it > 0L }
                ?: (System.currentTimeMillis() - SMART_SUSPENDED_INITIAL_DISPLAY_OFFSET_MS).also {
                    GlobalState.smartStoppedAtWallMs = it
                }

            return@withContext NotificationCompat.Builder(
                this@createBettboxNotificationBuilder,
                GlobalState.NOTIFICATION_CHANNEL_SUSPENDED
            ).apply {
                setSmallIcon(R.drawable.ic_notification_smart_stop)
                setColor(SMART_SUSPENDED_ACCENT_COLOR)
                setContentTitle(getString(R.string.smart_suspended_title))
                setContentText(getString(R.string.smart_suspended_content))
                setContentIntent(pendingIntent)
                if (enablePendingIntent != null) {
                    addAction(
                        NotificationCompat.Action.Builder(
                            R.drawable.ic_notification_smart_stop,
                            getString(R.string.smart_suspended_action_enable),
                            enablePendingIntent
                        ).build()
                    )
                }
                setCategory(
                    if (promoteCapsule) NotificationCompat.CATEGORY_STATUS else NotificationCompat.CATEGORY_SERVICE
                )
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    foregroundServiceBehavior = FOREGROUND_SERVICE_IMMEDIATE
                }
                setOngoing(true)
                setShowWhen(true)
                setWhen(suspendedStartWallMs)
                setUsesChronometer(true)
                setChronometerCountDown(false)
                setOnlyAlertOnce(true)
                setPriority(NotificationCompat.PRIORITY_DEFAULT)
                if (promoteCapsule && Build.VERSION.SDK_INT >= 36) {
                    addExtras(Bundle().apply {
                        putBoolean(EXTRA_REQUEST_PROMOTED_ONGOING, true)
                    })
                }
            }
        }

        val channelId = if (isHighPriority) GlobalState.NOTIFICATION_CHANNEL_HIGH else GlobalState.NOTIFICATION_CHANNEL
        val priority = if (isHighPriority) NotificationCompat.PRIORITY_HIGH else NotificationCompat.PRIORITY_LOW

        NotificationCompat.Builder(this@createBettboxNotificationBuilder, channelId).apply {
            setSmallIcon(R.drawable.ic)
            setContentTitle("Bettbox")
            setContentIntent(pendingIntent)
            setCategory(NotificationCompat.CATEGORY_SERVICE)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                foregroundServiceBehavior = FOREGROUND_SERVICE_IMMEDIATE
            }
            setOngoing(true)
            setShowWhen(true)
            setOnlyAlertOnce(true)
            setPriority(priority)
        }
    }

fun Service.ensureNotificationChannel(
    isSuspended: Boolean = GlobalState.isSmartStopped,
    isHighPriority: Boolean = GlobalState.isNotificationHighPriority
) {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
    val manager = getSystemService(NotificationManager::class.java) ?: return
    val channelId = when {
        isSuspended -> GlobalState.NOTIFICATION_CHANNEL_SUSPENDED
        isHighPriority -> GlobalState.NOTIFICATION_CHANNEL_HIGH
        else -> GlobalState.NOTIFICATION_CHANNEL
    }
    val channel = manager.getNotificationChannel(channelId)
    if (channel == null) {
        val importance = when {
            isSuspended -> NotificationManager.IMPORTANCE_DEFAULT
            isHighPriority -> NotificationManager.IMPORTANCE_HIGH
            else -> NotificationManager.IMPORTANCE_LOW
        }
        val name = when {
            isSuspended -> "Bettbox Suspended Service"
            isHighPriority -> "Bettbox High Priority Service"
            else -> "Bettbox Service"
        }
        val newChannel = NotificationChannel(channelId, name, importance).apply {
            setShowBadge(false)
            if (isSuspended || isHighPriority) {
                setSound(null, null)
                enableVibration(false)
            }
        }
        manager.createNotificationChannel(newChannel)
    }
}

@SuppressLint("ForegroundServiceType")
fun Service.startForeground(notification: Notification, useSpecialType: Boolean = true) {
    ensureNotificationChannel(GlobalState.isSmartStopped, GlobalState.isNotificationHighPriority)

    val type = if (Build.VERSION.SDK_INT >= 34 && useSpecialType && !GlobalState.isSmartStopped) {
        android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
    } else {
        0
    }

    runCatching {
        if (Build.VERSION.SDK_INT >= 34 && type != 0) {
            startForeground(GlobalState.NOTIFICATION_ID, notification, type)
        } else {
            startForeground(GlobalState.NOTIFICATION_ID, notification)
        }
    }.onFailure {
        android.util.Log.e("BaseServiceInterface", "startForeground failed: ${it.message}")
        runCatching {
            startForeground(GlobalState.NOTIFICATION_ID, notification)
        }.onFailure { fallbackErr ->
            ServicePlugin.appError("BaseServiceInterface", "Start foreground failed: ${fallbackErr.message}")
        }
    }
}
