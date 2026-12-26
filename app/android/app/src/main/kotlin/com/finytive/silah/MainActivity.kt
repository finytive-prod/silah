package com.finytive.silah

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.GeomagneticField
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Bundle
import android.telephony.SubscriptionManager
import android.telephony.TelephonyManager
import android.view.Display
import android.view.Surface
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.google.android.gms.auth.api.phone.SmsRetriever
import com.google.android.gms.common.api.CommonStatusCodes
import com.google.android.gms.common.api.Status
import com.google.android.play.core.appupdate.AppUpdateManager
import com.google.android.play.core.appupdate.AppUpdateManagerFactory
import com.google.android.play.core.appupdate.AppUpdateOptions
import com.google.android.play.core.install.model.AppUpdateType
import com.google.android.play.core.install.model.UpdateAvailability

class MainActivity : FlutterActivity() {
    companion object {
        private const val SIM_PERMISSION_REQUEST_CODE = 4102
        private const val SMS_CONSENT_REQUEST_CODE = 4103
        private const val IMMEDIATE_UPDATE_REQUEST_CODE = 4104
    }

    private var pendingSimResult: MethodChannel.Result? = null
    private var pendingSimSingleMode: Boolean = false
    private var smsChannel: MethodChannel? = null
    private var deviceChannel: MethodChannel? = null
    private var smsReceiver: BroadcastReceiver? = null
    private var compassStreamHandler: NativeCompassStreamHandler? = null
    private var initialNotificationPayload: String? = null
    private var appUpdateManager: AppUpdateManager? = null
    private var isUpdateFlowActive: Boolean = false
    private var upiPaymentHandler: UpiPaymentHandler? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        captureNotificationPayload(intent)
        appUpdateManager = AppUpdateManagerFactory.create(this)
    }

    override fun onResume() {
        super.onResume()
        resumeInProgressUpdateIfNeeded()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val payload = intent.getStringExtra(SilahFirebaseMessagingService.EXTRA_NOTIFICATION_PAYLOAD)
        if (!payload.isNullOrBlank()) {
            initialNotificationPayload = null
            deviceChannel?.invokeMethod("onNotificationOpened", payload)
        }
    }

    private fun captureNotificationPayload(intent: Intent?) {
        val payload = intent?.getStringExtra(SilahFirebaseMessagingService.EXTRA_NOTIFICATION_PAYLOAD)
        if (!payload.isNullOrBlank()) {
            initialNotificationPayload = payload
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val compassHandler = NativeCompassStreamHandler(applicationContext)
        compassStreamHandler = compassHandler
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "silah/compass_events")
            .setStreamHandler(compassHandler)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "silah/compass")
            .setMethodCallHandler { call, result ->
                if (call.method == "magneticDeclination") {
                    val latitude = call.argument<Double>("latitude")
                    val longitude = call.argument<Double>("longitude")
                    if (latitude == null || longitude == null) {
                        result.error("invalid_location", "Latitude and longitude are required", null)
                    } else {
                        val field = GeomagneticField(
                            latitude.toFloat(),
                            longitude.toFloat(),
                            0f,
                            System.currentTimeMillis(),
                        )
                        result.success(field.declination.toDouble())
                    }
                } else {
                    result.notImplemented()
                }
            }
        deviceChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "silah/device").also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "takeInitialNotificationPayload" -> {
                        val payload = initialNotificationPayload
                        initialNotificationPayload = null
                        result.success(payload)
                    }
                    "localTimeZone" -> {
                        val tzId = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            try {
                                java.time.ZoneId.systemDefault().id
                            } catch (_: Exception) {
                                java.util.TimeZone.getDefault().id
                            }
                        } else {
                            java.util.TimeZone.getDefault().id
                        }
                        result.success(tzId)
                    }
                    "getSimPhoneNumbers" -> {
                        val requestPermission = call.argument<Boolean>("requestPermission") ?: true
                        handleSimPhoneNumbersRequest(result, requestPermission, singleMode = false)
                    }
                    "simPhoneNumber" -> {
                        handleSimPhoneNumbersRequest(result, requestPermission = false, singleMode = true)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "silah/tts")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "speak" -> {
                        val title = call.argument<String>("title")
                        val body = call.argument<String>("body")
                        val text = call.argument<String>("text")
                        if (!title.isNullOrBlank() || !body.isNullOrBlank()) {
                            TtsManager.speakAnnouncement(context, title = title, body = body)
                        } else {
                            TtsManager.speak(context, text ?: "")
                        }
                        result.success(true)
                    }
                    "stop" -> {
                        TtsManager.stop()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        smsChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "silah/sms").also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "startSmsListener" -> {
                        handleStartSmsListener(result)
                    }
                    "stopSmsListener" -> {
                        unregisterSmsReceiver()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "silah/in_app_update")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "checkForImmediateUpdate" -> checkForImmediateUpdate(result)
                    else -> result.notImplemented()
                }
            }
        val upiHandler = UpiPaymentHandler(this)
        upiPaymentHandler = upiHandler
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UpiPaymentHandler.CHANNEL_NAME)
            .setMethodCallHandler(upiHandler)
    }

    private fun checkForImmediateUpdate(result: MethodChannel.Result) {
        val manager = appUpdateManager ?: AppUpdateManagerFactory.create(this).also {
            appUpdateManager = it
        }
        manager.appUpdateInfo
            .addOnSuccessListener { appUpdateInfo ->
                val availability = appUpdateInfo.updateAvailability()
                val canImmediate = appUpdateInfo.isUpdateTypeAllowed(AppUpdateType.IMMEDIATE)
                val shouldStart =
                    (availability == UpdateAvailability.UPDATE_AVAILABLE ||
                        availability == UpdateAvailability.DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS) &&
                        canImmediate

                if (shouldStart) {
                    if (isUpdateFlowActive) {
                        result.success(
                            mapOf(
                                "status" to "in_progress",
                                "availableVersionCode" to appUpdateInfo.availableVersionCode(),
                            ),
                        )
                        return@addOnSuccessListener
                    }
                    try {
                        isUpdateFlowActive = true
                        val options = AppUpdateOptions.newBuilder(AppUpdateType.IMMEDIATE).build()
                        manager.startUpdateFlowForResult(
                            appUpdateInfo,
                            this,
                            options,
                            IMMEDIATE_UPDATE_REQUEST_CODE,
                        )
                        result.success(
                            mapOf(
                                "status" to "started",
                                "availableVersionCode" to appUpdateInfo.availableVersionCode(),
                            ),
                        )
                    } catch (_: Exception) {
                        isUpdateFlowActive = false
                        result.success(mapOf("status" to "unavailable"))
                    }
                } else if (availability == UpdateAvailability.UPDATE_AVAILABLE) {
                    result.success(
                        mapOf(
                            "status" to "not_allowed",
                            "availableVersionCode" to appUpdateInfo.availableVersionCode(),
                        ),
                    )
                } else {
                    result.success(mapOf("status" to "up_to_date"))
                }
            }
            .addOnFailureListener {
                result.success(mapOf("status" to "unavailable"))
            }
    }

    private fun resumeInProgressUpdateIfNeeded() {
        val manager = appUpdateManager ?: return
        if (isUpdateFlowActive) return
        manager.appUpdateInfo.addOnSuccessListener { appUpdateInfo ->
            if (appUpdateInfo.updateAvailability() ==
                UpdateAvailability.DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS
            ) {
                try {
                    isUpdateFlowActive = true
                    val options = AppUpdateOptions.newBuilder(AppUpdateType.IMMEDIATE).build()
                    manager.startUpdateFlowForResult(
                        appUpdateInfo,
                        this,
                        options,
                        IMMEDIATE_UPDATE_REQUEST_CODE,
                    )
                } catch (_: Exception) {
                    isUpdateFlowActive = false
                }
            }
        }
    }

    override fun onDestroy() {
        unregisterSmsReceiver()
        compassStreamHandler?.stop()
        upiPaymentHandler?.dispose()
        super.onDestroy()
    }

    private fun requiredSimPermissions(): Array<String> {
        val permissions = mutableListOf(Manifest.permission.READ_PHONE_STATE)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            permissions.add(Manifest.permission.READ_PHONE_NUMBERS)
        }
        return permissions.toTypedArray()
    }

    private fun missingSimPermissions(): List<String> {
        return requiredSimPermissions().filter {
            ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED
        }
    }

    private fun handleSimPhoneNumbersRequest(
        result: MethodChannel.Result,
        requestPermission: Boolean,
        singleMode: Boolean,
    ) {
        val missing = missingSimPermissions()
        if (missing.isEmpty()) {
            val numbers = readSimPhoneNumbers()
            if (singleMode) {
                result.success(numbers.firstOrNull()?.get("phone") as? String ?: "")
            } else {
                result.success(mapOf("permissionGranted" to true, "numbers" to numbers))
            }
            return
        }

        if (!requestPermission) {
            if (singleMode) {
                result.success("")
            } else {
                result.success(mapOf("permissionGranted" to false, "numbers" to emptyList<Map<String, Any?>>()))
            }
            return
        }

        pendingSimResult?.let { previous ->
            if (pendingSimSingleMode) {
                previous.success("")
            } else {
                previous.success(mapOf("permissionGranted" to false, "numbers" to emptyList<Map<String, Any?>>()))
            }
        }
        pendingSimResult = result
        pendingSimSingleMode = singleMode
        ActivityCompat.requestPermissions(this, missing.toTypedArray(), SIM_PERMISSION_REQUEST_CODE)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != SIM_PERMISSION_REQUEST_CODE) return

        val callback = pendingSimResult ?: return
        val singleMode = pendingSimSingleMode
        pendingSimResult = null
        pendingSimSingleMode = false

        val anyGranted = missingSimPermissions().isEmpty() ||
            grantResults.any { it == PackageManager.PERMISSION_GRANTED }
        val numbers = if (anyGranted) readSimPhoneNumbers() else emptyList()

        if (singleMode) {
            callback.success(numbers.firstOrNull()?.get("phone") as? String ?: "")
        } else {
            callback.success(
                mapOf(
                    "permissionGranted" to anyGranted,
                    "numbers" to numbers,
                )
            )
        }
    }

    private fun normalizeSimPhone(raw: String?): String? {
        if (raw.isNullOrBlank()) return null
        var cleaned = raw.trim().replace(Regex("[\\s\\-().]"), "")
        if (cleaned.startsWith("00")) {
            cleaned = "+${cleaned.substring(2)}"
        }
        val hasPlus = cleaned.startsWith("+")
        val digitsOnly = cleaned.replace(Regex("[^\\d]"), "")
        if (digitsOnly.length < 10 || digitsOnly.all { it == '0' }) return null
        if (digitsOnly.startsWith("91") && digitsOnly.length == 12) {
            return digitsOnly.substring(2)
        }
        if (digitsOnly.startsWith("0") && digitsOnly.length == 11) {
            return digitsOnly.substring(1)
        }
        if (digitsOnly.length == 10) {
            return digitsOnly
        }
        return if (hasPlus) "+$digitsOnly" else digitsOnly
    }

    private fun readSimPhoneNumbers(): List<Map<String, Any?>> {
        val results = mutableListOf<Map<String, Any?>>()
        val seenPhones = mutableSetOf<String>()
        val telephonyManager = getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP_MR1) {
            val subscriptionManager =
                getSystemService(Context.TELEPHONY_SUBSCRIPTION_SERVICE) as? SubscriptionManager
            if (subscriptionManager != null) {
                val subscriptions = try {
                    @Suppress("MissingPermission")
                    subscriptionManager.activeSubscriptionInfoList ?: emptyList()
                } catch (_: SecurityException) {
                    emptyList()
                }
                for (info in subscriptions.sortedBy { it.simSlotIndex }) {
                    var rawNumber: String? = null
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        rawNumber = try {
                            @Suppress("MissingPermission")
                            subscriptionManager.getPhoneNumber(info.subscriptionId)
                        } catch (_: SecurityException) {
                            null
                        }
                    }
                    if (rawNumber.isNullOrBlank()) {
                        @Suppress("DEPRECATION")
                        rawNumber = info.number
                    }
                    if (rawNumber.isNullOrBlank() && telephonyManager != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                        rawNumber = try {
                            @Suppress("DEPRECATION", "MissingPermission")
                            telephonyManager.createForSubscriptionId(info.subscriptionId).line1Number
                        } catch (_: SecurityException) {
                            null
                        }
                    }
                    val normalized = normalizeSimPhone(rawNumber)
                    if (normalized != null && seenPhones.add(normalized)) {
                        val carrier = info.carrierName?.toString()?.trim()?.takeIf { it.isNotEmpty() }
                            ?: info.displayName?.toString()?.trim()?.takeIf { it.isNotEmpty() }
                        results.add(
                            mapOf(
                                "phone" to normalized,
                                "slotIndex" to (info.simSlotIndex + 1),
                                "carrier" to carrier,
                            )
                        )
                    }
                }
            }
        }

        if (telephonyManager != null) {
            val fallbackRaw = try {
                @Suppress("DEPRECATION", "MissingPermission")
                telephonyManager.line1Number
            } catch (_: SecurityException) {
                null
            }
            val normalized = normalizeSimPhone(fallbackRaw)
            if (normalized != null && seenPhones.add(normalized)) {
                val carrier = telephonyManager.simOperatorName?.trim()?.takeIf { it.isNotEmpty() }
                results.add(
                    mapOf(
                        "phone" to normalized,
                        "slotIndex" to 1,
                        "carrier" to carrier,
                    )
                )
            }
        }

        return results
    }

    private fun handleStartSmsListener(result: MethodChannel.Result) {
        registerSmsReceiver()
        try {
            SmsRetriever.getClient(this).startSmsUserConsent(null)
                .addOnSuccessListener { result.success(true) }
                .addOnFailureListener {
                    unregisterSmsReceiver()
                    result.success(false)
                }
        } catch (_: Exception) {
            unregisterSmsReceiver()
            result.success(false)
        }
    }

    private fun registerSmsReceiver() {
        if (smsReceiver != null) return
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action != SmsRetriever.SMS_RETRIEVED_ACTION) return
                val extras = intent.extras ?: return
                @Suppress("DEPRECATION")
                val status = extras.get(SmsRetriever.EXTRA_STATUS) as? Status ?: return
                if (status.statusCode == CommonStatusCodes.SUCCESS) {
                    @Suppress("DEPRECATION")
                    val consentIntent =
                        extras.getParcelable<Intent>(SmsRetriever.EXTRA_CONSENT_INTENT) ?: return
                    try {
                        @Suppress("DEPRECATION")
                        startActivityForResult(consentIntent, SMS_CONSENT_REQUEST_CODE)
                    } catch (_: ActivityNotFoundException) {
                        // User device cannot launch SMS consent sheet.
                    }
                }
            }
        }
        val filter = IntentFilter(SmsRetriever.SMS_RETRIEVED_ACTION)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(
                receiver,
                filter,
                SmsRetriever.SEND_PERMISSION,
                null,
                Context.RECEIVER_EXPORTED,
            )
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(receiver, filter, SmsRetriever.SEND_PERMISSION, null)
        }
        smsReceiver = receiver
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (upiPaymentHandler?.handleActivityResult(requestCode, resultCode, data) == true) {
            return
        }
        if (requestCode == IMMEDIATE_UPDATE_REQUEST_CODE) {
            isUpdateFlowActive = false
            return
        }
        if (requestCode == SMS_CONSENT_REQUEST_CODE && resultCode == Activity.RESULT_OK) {
            val message = data?.getStringExtra(SmsRetriever.EXTRA_SMS_MESSAGE) ?: return
            val otp = extractOtpFromSms(message) ?: return
            runOnUiThread {
                smsChannel?.invokeMethod("onOtpReceived", mapOf("otp" to otp))
            }
        }
    }

    private fun unregisterSmsReceiver() {
        val receiver = smsReceiver ?: return
        smsReceiver = null
        try {
            unregisterReceiver(receiver)
        } catch (_: IllegalArgumentException) {
            // Receiver already unregistered.
        }
    }

    private fun extractOtpFromSms(message: String): String? {
        if (message.isBlank()) return null
        val templateMatch = Regex(
            """(?:Use\s+(\d{6})\s+as\s+your\s+Silah\s+login\s+code|(?:sila\s+app|auction\s+portal)\s+(\d{6}))""",
            RegexOption.IGNORE_CASE,
        ).find(message)
        if (templateMatch != null) {
            return templateMatch.groupValues.drop(1).firstOrNull { it.isNotEmpty() }
        }
        if (message.contains("otp", ignoreCase = true) ||
            message.contains("silah", ignoreCase = true) ||
            message.contains("sila", ignoreCase = true)
        ) {
            return Regex("""\b(\d{6})\b""").find(message)?.groupValues?.get(1)
        }
        return null
    }
}

private class NativeCompassStreamHandler(
    private val appContext: Context,
) : EventChannel.StreamHandler, SensorEventListener {
    companion object {
        private const val SENSOR_DELAY_MICROS = 30 * 1000
        private const val LOW_PASS_ALPHA = 0.25f
    }

    private var sensorManager: SensorManager? = null
    private var displayManager: DisplayManager? = null
    private var rotationSensor: Sensor? = null
    private var accelerometerSensor: Sensor? = null
    private var magneticSensor: Sensor? = null
    private var eventSink: EventChannel.EventSink? = null

    private val rotationMatrix = FloatArray(9)
    private val remappedRotationMatrix = FloatArray(9)
    private val inclinationMatrix = FloatArray(9)
    private val orientationAngles = FloatArray(3)
    private val truncatedRotationVector = FloatArray(4)
    private var accelerometerReading: FloatArray? = null
    private var magneticReading: FloatArray? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        stop()
        if (events == null) return
        eventSink = events
        val manager = appContext.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        if (manager == null) {
            events.error("NO_SENSOR", "Sensor service unavailable", null)
            return
        }
        sensorManager = manager
        displayManager = appContext.getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager
        rotationSensor = manager.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
        if (rotationSensor != null) {
            manager.registerListener(this, rotationSensor, SENSOR_DELAY_MICROS)
            return
        }
        accelerometerSensor = manager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        magneticSensor = manager.getDefaultSensor(Sensor.TYPE_MAGNETIC_FIELD)
        if (accelerometerSensor != null && magneticSensor != null) {
            manager.registerListener(this, accelerometerSensor, SENSOR_DELAY_MICROS)
            manager.registerListener(this, magneticSensor, SENSOR_DELAY_MICROS)
        } else {
            events.error("NO_COMPASS", "Compass sensors unavailable on this device", null)
        }
    }

    override fun onCancel(arguments: Any?) {
        stop()
    }

    fun stop() {
        sensorManager?.unregisterListener(this)
        eventSink = null
        sensorManager = null
        displayManager = null
        rotationSensor = null
        accelerometerSensor = null
        magneticSensor = null
        accelerometerReading = null
        magneticReading = null
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {
        // Intentionally silent to avoid noisy calibration logcat spam.
    }

    override fun onSensorChanged(event: SensorEvent) {
        val sink = eventSink ?: return
        when (event.sensor.type) {
            Sensor.TYPE_ROTATION_VECTOR -> {
                val vector = if (event.values.size > 4) {
                    System.arraycopy(event.values, 0, truncatedRotationVector, 0, 4)
                    truncatedRotationVector
                } else {
                    event.values
                }
                SensorManager.getRotationMatrixFromVector(rotationMatrix, vector)
                emitAzimuth(rotationMatrix, sink)
            }
            Sensor.TYPE_ACCELEROMETER -> {
                accelerometerReading = lowPassFilter(event.values, accelerometerReading)
                computeFallbackHeading(sink)
            }
            Sensor.TYPE_MAGNETIC_FIELD -> {
                magneticReading = lowPassFilter(event.values, magneticReading)
                computeFallbackHeading(sink)
            }
        }
    }

    private fun computeFallbackHeading(sink: EventChannel.EventSink) {
        val accel = accelerometerReading ?: return
        val mag = magneticReading ?: return
        if (!SensorManager.getRotationMatrix(rotationMatrix, inclinationMatrix, accel, mag)) {
            return
        }
        emitAzimuth(rotationMatrix, sink)
    }

    private fun emitAzimuth(matrix: FloatArray, sink: EventChannel.EventSink) {
        val displayRotation = displayManager?.getDisplay(Display.DEFAULT_DISPLAY)?.rotation
            ?: Surface.ROTATION_0
        val (axisX, axisY) = when (displayRotation) {
            Surface.ROTATION_90 -> SensorManager.AXIS_Y to SensorManager.AXIS_MINUS_X
            Surface.ROTATION_180 -> SensorManager.AXIS_MINUS_X to SensorManager.AXIS_MINUS_Y
            Surface.ROTATION_270 -> SensorManager.AXIS_MINUS_Y to SensorManager.AXIS_X
            else -> SensorManager.AXIS_X to SensorManager.AXIS_Y
        }
        if (!SensorManager.remapCoordinateSystem(matrix, axisX, axisY, remappedRotationMatrix)) {
            return
        }
        SensorManager.getOrientation(remappedRotationMatrix, orientationAngles)
        val degrees = (Math.toDegrees(orientationAngles[0].toDouble()) + 360.0) % 360.0
        if (!degrees.isNaN() && degrees.isFinite()) {
            sink.success(degrees)
        }
    }

    private fun lowPassFilter(input: FloatArray, previous: FloatArray?): FloatArray {
        val output = previous ?: FloatArray(input.size) { input[it] }
        for (i in input.indices) {
            output[i] = output[i] + LOW_PASS_ALPHA * (input[i] - output[i])
        }
        return output
    }
}
