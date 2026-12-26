package com.finytive.silah

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.net.Uri
import android.os.Build
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

class UpiPaymentHandler(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL_NAME = "silah/upi"
        const val REQUEST_CODE = 4201
        private const val ICON_SIZE_PX = 96
    }

    private var pendingResult: MethodChannel.Result? = null
    private var pendingTxnRef: String? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getInstalledUpiApps" -> handleGetInstalledUpiApps(result)
            "startUpiTransaction" -> handleStartUpiTransaction(call, result)
            else -> result.notImplemented()
        }
    }

    private fun handleGetInstalledUpiApps(result: MethodChannel.Result) {
        try {
            val pm = activity.packageManager
            val probeIntent = Intent(Intent.ACTION_VIEW).apply {
                data = Uri.parse("upi://pay")
            }
            val resolveInfos = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.queryIntentActivities(probeIntent, PackageManager.ResolveInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                pm.queryIntentActivities(probeIntent, 0)
            }

            val seenPackages = mutableSetOf<String>()
            val apps = mutableListOf<Map<String, Any?>>()
            for (info in resolveInfos) {
                val packageName = info.activityInfo?.packageName ?: continue
                if (!seenPackages.add(packageName)) continue
                val appName = try {
                    info.loadLabel(pm).toString().trim().ifEmpty { packageName }
                } catch (_: Exception) {
                    packageName
                }
                val iconBytes = try {
                    drawableToPngBytes(info.loadIcon(pm))
                } catch (_: Exception) {
                    null
                }
                apps.add(
                    mapOf(
                        "packageName" to packageName,
                        "appName" to appName,
                        "iconBytes" to iconBytes,
                    ),
                )
            }
            apps.sortBy { (it["appName"] as? String ?: "").lowercase() }
            result.success(apps)
        } catch (e: Exception) {
            result.error("upi_query_failed", e.message ?: "Unable to query UPI apps.", null)
        }
    }

    private fun handleStartUpiTransaction(call: MethodCall, result: MethodChannel.Result) {
        if (pendingResult != null) {
            result.error("upi_busy", "A UPI payment is already in progress.", null)
            return
        }

        val upiId = call.argument<String>("upiId")?.trim().orEmpty()
        val payeeName = call.argument<String>("payeeName")?.trim().orEmpty()
        val amount = call.argument<String>("amount")?.trim().orEmpty()
        val currency = call.argument<String>("currency")?.trim().orEmpty().ifEmpty { "INR" }
        val transactionNote = call.argument<String>("transactionNote")?.trim().orEmpty()
        val transactionRef = call.argument<String>("transactionRef")?.trim().orEmpty()
        val packageName = call.argument<String>("packageName")?.trim()?.takeIf { it.isNotEmpty() }

        if (upiId.isEmpty() || amount.isEmpty()) {
            result.error("invalid_args", "UPI ID and amount are required.", null)
            return
        }

        val uriBuilder = Uri.Builder()
            .scheme("upi")
            .authority("pay")
            .appendQueryParameter("pa", upiId)
            .appendQueryParameter("pn", payeeName.ifEmpty { "Masjid Sandha" })
            .appendQueryParameter("am", amount)
            .appendQueryParameter("cu", currency)
        if (transactionNote.isNotEmpty()) {
            uriBuilder.appendQueryParameter("tn", transactionNote)
        }
        if (transactionRef.isNotEmpty()) {
            uriBuilder.appendQueryParameter("tr", transactionRef)
        }

        val intent = Intent(Intent.ACTION_VIEW, uriBuilder.build()).apply {
            if (packageName != null) {
                setPackage(packageName)
            }
        }

        val chooserOrIntent = if (packageName == null) {
            Intent.createChooser(intent, "Pay Sandha with UPI")
        } else {
            intent
        }

        pendingResult = result
        pendingTxnRef = transactionRef.ifEmpty { null }
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(chooserOrIntent, REQUEST_CODE)
        } catch (_: ActivityNotFoundException) {
            clearPending()
            result.error("upi_app_not_found", "Selected UPI app is not available on this device.", null)
        } catch (e: Exception) {
            clearPending()
            result.error("upi_launch_failed", e.message ?: "Could not launch the UPI app.", null)
        }
    }

    fun handleActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_CODE) return false
        val callback = pendingResult ?: return true
        val fallbackTxnRef = pendingTxnRef
        clearPending()

        val rawResponse = data?.getStringExtra("response")?.trim().orEmpty()
        if (rawResponse.isEmpty()) {
            val status = if (resultCode == Activity.RESULT_CANCELED) "CANCELLED" else "FAILURE"
            callback.success(
                mapOf(
                    "status" to status,
                    "txnId" to null,
                    "txnRef" to fallbackTxnRef,
                    "approvalRefNo" to null,
                    "responseCode" to null,
                    "rawResponse" to "",
                    "resultCode" to resultCode,
                ),
            )
            return true
        }

        val parsed = parseUpiResponse(rawResponse)
        val rawStatus = parsed["status"]?.uppercase().orEmpty()
        val normalizedStatus = when (rawStatus) {
            "SUCCESS", "COMPLETED" -> "SUCCESS"
            "SUBMITTED", "PENDING" -> "PENDING"
            "FAILURE", "FAILED" -> "FAILURE"
            else -> if (resultCode == Activity.RESULT_CANCELED) "CANCELLED" else "FAILURE"
        }

        callback.success(
            mapOf(
                "status" to normalizedStatus,
                "txnId" to parsed["txnid"]?.takeIf { it.isNotEmpty() },
                "txnRef" to (parsed["txnref"]?.takeIf { it.isNotEmpty() } ?: fallbackTxnRef),
                "approvalRefNo" to parsed["approvalrefno"]?.takeIf { it.isNotEmpty() },
                "responseCode" to parsed["responsecode"]?.takeIf { it.isNotEmpty() },
                "rawResponse" to rawResponse,
                "resultCode" to resultCode,
            ),
        )
        return true
    }

    fun dispose() {
        clearPending()
    }

    private fun clearPending() {
        pendingResult = null
        pendingTxnRef = null
    }

    private fun parseUpiResponse(raw: String): Map<String, String> {
        val map = mutableMapOf<String, String>()
        for (pair in raw.split("&")) {
            val idx = pair.indexOf('=')
            if (idx <= 0) continue
            val key = pair.substring(0, idx).trim().lowercase()
            val value = pair.substring(idx + 1).trim()
            map[key] = value
        }
        return map
    }

    private fun drawableToPngBytes(drawable: Drawable): ByteArray? {
        val bitmap = if (drawable is BitmapDrawable && drawable.bitmap != null) {
            Bitmap.createScaledBitmap(drawable.bitmap, ICON_SIZE_PX, ICON_SIZE_PX, true)
        } else {
            val bmp = Bitmap.createBitmap(ICON_SIZE_PX, ICON_SIZE_PX, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bmp)
            drawable.setBounds(0, 0, canvas.width, canvas.height)
            drawable.draw(canvas)
            bmp
        }
        val stream = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.PNG, 100, stream)
        return stream.toByteArray()
    }
}
