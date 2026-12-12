package com.parindey.parindey_patner

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.parindey.parindey_patner/rider_alarm"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "startSiren" -> {
                    val orderId = call.argument<String>("orderId") ?: ""
                    val title = call.argument<String>("title")
                    val body = call.argument<String>("body")
                    val rawExpiry = call.argument<Number>("offerExpiresAtEpochMs")?.toLong() ?: 0L
                    RiderAlarmService.startAlarm(
                        context = applicationContext,
                        orderId = orderId,
                        title = title,
                        body = body,
                        offerExpiresAtEpochMs = rawExpiry
                    )
                    result.success(true)
                }

                "resolveOffer" -> {
                    val orderId = call.argument<String>("orderId")
                    RiderAlarmService.resolveOrder(applicationContext, orderId)
                    result.success(true)
                }

                "syncPendingOffers" -> {
                    val orderIds = call.argument<List<String>>("orderIds") ?: emptyList()
                    RiderAlarmService.syncPendingOffers(applicationContext, ArrayList(orderIds))
                    result.success(true)
                }

                "stopSiren" -> {
                    RiderAlarmService.stopAlarm(applicationContext)
                    result.success(true)
                }

                "isSirenRunning" -> {
                    result.success(RiderAlarmService.isRunning)
                }

                else -> result.notImplemented()
            }
        }
    }
}