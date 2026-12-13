package com.parindey.parindey_patner

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

class RiderAlarmService : Service() {

    private data class OfferEntry(
        val orderId: String,
        val title: String,
        val body: String,
        val expiresAtEpochMs: Long
    )

    private val handler = Handler(Looper.getMainLooper())
    private val activeOffers = LinkedHashMap<String, OfferEntry>()
    private val timeoutRunnables = HashMap<String, Runnable>()

    private var mediaPlayer: MediaPlayer? = null
    private var vibrator: Vibrator? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var foregroundStarted = false

    companion object {
        const val CHANNEL_SIREN_ID = "parindey_rider_siren_v1"
        const val CHANNEL_ALERTS_ID = "parindey_rider_alerts"
        const val FOREGROUND_NOTIF_ID = 7001

        const val ACTION_START_ALARM = "com.parindey.parindey_patner.ACTION_START_ALARM"
        const val ACTION_STOP_ALARM = "com.parindey.parindey_patner.ACTION_STOP_ALARM"
        const val ACTION_RESOLVE_ORDER = "com.parindey.parindey_patner.ACTION_RESOLVE_ORDER"
        const val ACTION_SYNC_OFFERS = "com.parindey.parindey_patner.ACTION_SYNC_OFFERS"

        const val EXTRA_ORDER_ID = "orderId"
        const val EXTRA_TITLE = "title"
        const val EXTRA_BODY = "body"
        const val EXTRA_EXPIRES_AT_MS = "offerExpiresAtEpochMs"
        const val EXTRA_PENDING_ORDER_IDS = "pendingOrderIds"

        const val DEFAULT_OFFER_TIMEOUT_MS = 60_000L

        @Volatile
        var isRunning: Boolean = false
            private set

        fun startAlarm(
            context: Context,
            orderId: String,
            title: String?,
            body: String?,
            offerExpiresAtEpochMs: Long
        ) {
            val intent = Intent(context, RiderAlarmService::class.java).apply {
                action = ACTION_START_ALARM
                putExtra(EXTRA_ORDER_ID, orderId)
                putExtra(EXTRA_TITLE, title ?: "New Delivery Request! Accept within 30s")
                putExtra(EXTRA_BODY, body ?: "Tap to view order details and accept or decline.")
                putExtra(EXTRA_EXPIRES_AT_MS, offerExpiresAtEpochMs)
            }
            ContextCompat.startForegroundService(context, intent)
        }

        fun resolveOrder(context: Context, orderId: String?) {
            if (!isRunning) return
            val intent = Intent(context, RiderAlarmService::class.java).apply {
                action = ACTION_RESOLVE_ORDER
                putExtra(EXTRA_ORDER_ID, orderId ?: "")
            }
            try {
                context.startService(intent)
            } catch (_: Exception) {
            }
        }

        fun syncPendingOffers(context: Context, pendingOrderIds: ArrayList<String>) {
            if (!isRunning && pendingOrderIds.isEmpty()) return
            if (!isRunning) return
            val intent = Intent(context, RiderAlarmService::class.java).apply {
                action = ACTION_SYNC_OFFERS
                putStringArrayListExtra(EXTRA_PENDING_ORDER_IDS, pendingOrderIds)
            }
            try {
                context.startService(intent)
            } catch (_: Exception) {
            }
        }

        fun stopAlarm(context: Context) {
            if (!isRunning) return
            val intent = Intent(context, RiderAlarmService::class.java).apply {
                action = ACTION_STOP_ALARM
            }
            try {
                context.startService(intent)
            } catch (_: Exception) {
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        isRunning = true
        ensureNotificationChannels()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action

        when (action) {
            ACTION_START_ALARM -> {
                val rawOrderId = intent.getStringExtra(EXTRA_ORDER_ID)?.trim().orEmpty()
                val orderKey = if (rawOrderId.isNotEmpty()) rawOrderId else "active_offer"
                val title = intent.getStringExtra(EXTRA_TITLE)?.takeIf { it.isNotBlank() }
                    ?: "New Delivery Request! (30s)"
                val body = intent.getStringExtra(EXTRA_BODY)?.takeIf { it.isNotBlank() }
                    ?: "Accept within 30 seconds or it will be declined automatically."

                val now = System.currentTimeMillis()
                val rawExpiry = intent.getLongExtra(EXTRA_EXPIRES_AT_MS, 0L)
                val expiresAt = if (rawExpiry > now) rawExpiry else (now + DEFAULT_OFFER_TIMEOUT_MS)

                val entry = OfferEntry(orderKey, title, body, expiresAt)
                activeOffers[orderKey] = entry

                startOrUpdateForeground(entry)
                scheduleOfferTimeout(entry)
                startSirenMediaAndVibration()
                acquireWakeLock()
            }

            ACTION_RESOLVE_ORDER -> {
                val orderId = intent.getStringExtra(EXTRA_ORDER_ID)?.trim().orEmpty()
                if (orderId.isEmpty()) {
                    clearAllAndStop()
                } else {
                    removeOffer(orderId)
                    if (activeOffers.isEmpty()) {
                        clearAllAndStop()
                    } else {
                        startOrUpdateForeground(activeOffers.values.last())
                    }
                }
            }

            ACTION_SYNC_OFFERS -> {
                val pending = intent.getStringArrayListExtra(EXTRA_PENDING_ORDER_IDS) ?: arrayListOf()
                val pendingSet = pending.map { it.trim() }.filter { it.isNotEmpty() }.toSet()
                val toRemove = activeOffers.keys.filter { it !in pendingSet }
                for (key in toRemove) {
                    removeOffer(key)
                }
                if (activeOffers.isEmpty()) {
                    clearAllAndStop()
                } else {
                    startOrUpdateForeground(activeOffers.values.last())
                }
            }

            ACTION_STOP_ALARM -> {
                clearAllAndStop()
            }

            else -> {
                if (activeOffers.isEmpty()) {
                    ensureSafeForegroundThenStop()
                }
            }
        }

        return START_NOT_STICKY
    }

    override fun onDestroy() {
        isRunning = false
        cancelAllTimeouts()
        stopSirenMediaAndVibration()
        releaseWakeLock()
        super.onDestroy()
    }

    private fun scheduleOfferTimeout(entry: OfferEntry) {
        timeoutRunnables.remove(entry.orderId)?.let { handler.removeCallbacks(it) }

        val delayMs = (entry.expiresAtEpochMs - System.currentTimeMillis()).coerceIn(1_000L, 32_000L)
        val runnable = Runnable {
            timeoutRunnables.remove(entry.orderId)
            val removed = activeOffers.remove(entry.orderId)
            if (removed != null) {
                postMissedOfferNotification(removed.orderId)
            }
            if (activeOffers.isEmpty()) {
                clearAllAndStop()
            } else {
                startOrUpdateForeground(activeOffers.values.last())
            }
        }
        timeoutRunnables[entry.orderId] = runnable
        handler.postDelayed(runnable, delayMs)
    }

    private fun removeOffer(orderId: String) {
        activeOffers.remove(orderId)
        timeoutRunnables.remove(orderId)?.let { handler.removeCallbacks(it) }
    }

    private fun cancelAllTimeouts() {
        for (runnable in timeoutRunnables.values) {
            handler.removeCallbacks(runnable)
        }
        timeoutRunnables.clear()
    }

    private fun clearAllAndStop() {
        cancelAllTimeouts()
        activeOffers.clear()
        stopSirenMediaAndVibration()
        releaseWakeLock()
        if (!foregroundStarted) {
            ensureSafeForegroundThenStop()
            return
        }
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        isRunning = false
        stopSelf()
    }

    private fun ensureSafeForegroundThenStop() {
        val dummyEntry = OfferEntry("stop", "Parindey Delivery", "Updating delivery offer status...", System.currentTimeMillis())
        startOrUpdateForeground(dummyEntry)
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        isRunning = false
        stopSelf()
    }

    private fun ensureNotificationChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        val sirenUri = Uri.parse("android.resource://$packageName/${R.raw.rider_siren}")
        val audioAttrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ALARM)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

        val sirenChannel = NotificationChannel(
            CHANNEL_SIREN_ID,
            "Urgent Delivery Siren",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "Loud continuous siren for new 30-second delivery requests"
            setSound(sirenUri, audioAttrs)
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 700, 350, 700)
            lockscreenVisibility = NotificationCompat.VISIBILITY_PUBLIC
            setBypassDnd(true)
        }
        nm.createNotificationChannel(sirenChannel)

        val alertChannel = NotificationChannel(
            CHANNEL_ALERTS_ID,
            "Parindey Rider Alerts",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "Notifications for delivery task updates and expired offers"
        }
        nm.createNotificationChannel(alertChannel)
    }

    private fun startOrUpdateForeground(entry: OfferEntry) {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_ORDER_ID, entry.orderId)
        }
        val piFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val fullScreenPendingIntent = PendingIntent.getActivity(this, 101, openIntent, piFlags)

        val remainingSec = ((entry.expiresAtEpochMs - System.currentTimeMillis()).coerceAtLeast(0L) + 999L) / 1000L
        val countSuffix = if (activeOffers.size > 1) " (+${activeOffers.size - 1} more)" else ""

        val notification = NotificationCompat.Builder(this, CHANNEL_SIREN_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("${entry.title}$countSuffix")
            .setContentText("${entry.body} (${remainingSec}s left)")
            .setStyle(NotificationCompat.BigTextStyle().bigText("${entry.body}\nAccept within ${remainingSec}s before automatic decline."))
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setAutoCancel(false)
            .setSilent(true)
            .setContentIntent(fullScreenPendingIntent)
            .setFullScreenIntent(fullScreenPendingIntent, true)
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ServiceCompat.startForeground(
                this,
                FOREGROUND_NOTIF_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
            )
        } else {
            startForeground(FOREGROUND_NOTIF_ID, notification)
        }
        foregroundStarted = true
    }

    private fun postMissedOfferNotification(orderId: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val piFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pi = PendingIntent.getActivity(this, 202, openIntent, piFlags)
        val shortLabel = if (orderId.length > 8) "#${orderId.take(8).uppercase()}" else "#$orderId"

        val notif = NotificationCompat.Builder(this, CHANNEL_ALERTS_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Missed Delivery (30s Timeout - Declined)")
            .setContentText("Order $shortLabel was not accepted within 30 seconds and was marked declined.")
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(pi)
            .build()

        nm.notify(7100 + (orderId.hashCode() and 0x7FFF), notif)
    }

    private fun startSirenMediaAndVibration() {
        if (mediaPlayer == null) {
            try {
                val sirenUri = Uri.parse("android.resource://$packageName/${R.raw.rider_siren}")
                val attrs = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ALARM)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()

                mediaPlayer = MediaPlayer().apply {
                    setAudioAttributes(attrs)
                    setDataSource(applicationContext, sirenUri)
                    isLooping = true
                    prepare()
                    start()
                }
            } catch (_: Exception) {
                try {
                    val fallbackUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                        ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
                    val attrs = AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ALARM)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                    mediaPlayer = MediaPlayer().apply {
                        setAudioAttributes(attrs)
                        setDataSource(applicationContext, fallbackUri)
                        isLooping = true
                        prepare()
                        start()
                    }
                } catch (_: Exception) {
                }
            }
        } else if (mediaPlayer?.isPlaying == false) {
            try {
                mediaPlayer?.start()
            } catch (_: Exception) {
            }
        }

        if (vibrator == null) {
            vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val vm = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager
                vm.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
            }
            val pattern = longArrayOf(0, 750, 350, 750, 350)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    vibrator?.vibrate(VibrationEffect.createWaveform(pattern, 0))
                } else {
                    @Suppress("DEPRECATION")
                    vibrator?.vibrate(pattern, 0)
                }
            } catch (_: Exception) {
            }
        }
    }

    private fun stopSirenMediaAndVibration() {
        try {
            mediaPlayer?.stop()
        } catch (_: Exception) {
        }
        try {
            mediaPlayer?.release()
        } catch (_: Exception) {
        }
        mediaPlayer = null

        try {
            vibrator?.cancel()
        } catch (_: Exception) {
        }
        vibrator = null
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            @Suppress("DEPRECATION")
            wakeLock = pm.newWakeLock(
                PowerManager.FULL_WAKE_LOCK or PowerManager.ACQUIRE_CAUSES_WAKEUP or PowerManager.ON_AFTER_RELEASE,
                "parindey:rider_siren_wakelock"
            ).apply {
                setReferenceCounted(false)
                acquire(45_000L)
            }
        } catch (_: Exception) {
            try {
                val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "parindey:rider_siren_wakelock").apply {
                    setReferenceCounted(false)
                    acquire(45_000L)
                }
            } catch (_: Exception) {
            }
        }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Exception) {
        }
        wakeLock = null
    }
}
