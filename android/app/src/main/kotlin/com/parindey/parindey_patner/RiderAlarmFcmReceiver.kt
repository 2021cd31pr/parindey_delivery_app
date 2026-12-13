package com.parindey.parindey_patner

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class RiderAlarmFcmReceiver : BroadcastReceiver() {

    companion object {
        private val RESOLUTION_STATUSES = setOf(
            "RIDER_ACCEPTED",
            "OUT_FOR_PICKUP",
            "REACHED_RESTAURANT",
            "OUT_FOR_DELIVERY",
            "ARRIVED_AT_CUSTOMER",
            "DELIVERED",
            "CANCELLED",
            "OFFER_EXPIRED",
            "RIDER_DECLINED"
        )
    }

    override fun onReceive(context: Context, intent: Intent?) {
        val extras = intent?.extras ?: return

        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val loggedInPhone = prefs.getString("flutter.partner_phone", null)
        if (loggedInPhone.isNullOrBlank()) return

        val recipientType = extras.getString("recipientType")?.trim()?.uppercase()
        if (!recipientType.isNullOrBlank() && recipientType != "DELIVERY_PARTNER") {
            return
        }

        val status = (extras.getString("status") ?: extras.getString("type") ?: "")
            .trim()
            .uppercase()
        if (status.isEmpty()) return

        val orderId = extras.getString("orderId")?.trim().orEmpty()

        if (status == "RIDER_ASSIGNED") {
            val rawExpiryStr = extras.getString("offerExpiresAtEpochMs")?.trim()
            val expiresAtMs = rawExpiryStr?.toLongOrNull() ?: extras.getLong("offerExpiresAtEpochMs", 0L)

            // Ignore stale FCM if already past expiration
            if (expiresAtMs > 0L && expiresAtMs <= System.currentTimeMillis()) {
                return
            }

            val title = extras.getString("title") ?: "New Delivery Task Assigned!"
            val body = extras.getString("body") ?: extras.getString("message") ?: "Accept within 60 seconds!"

            RiderAlarmService.startAlarm(
                context = context,
                orderId = orderId,
                title = title,
                body = body,
                offerExpiresAtEpochMs = expiresAtMs
            )
        } else if (status in RESOLUTION_STATUSES) {
            RiderAlarmService.resolveOrder(context, orderId)
        }
    }
}
