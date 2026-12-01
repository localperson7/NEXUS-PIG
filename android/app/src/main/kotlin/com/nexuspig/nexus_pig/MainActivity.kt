package com.nexuspig.nexus_pig

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.IOException

class MainActivity : FlutterActivity() {
    private var pendingExportResult: MethodChannel.Result? = null
    private var pendingJsonContent: String? = null
    private var pendingSuggestedName: String = "nexus-pig-export.json"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            EXPORT_CHANNEL,
        ).setMethodCallHandler { call, result ->
            if (call.method == METHOD_SAVE_JSON_DOCUMENT) {
                handleSaveJsonDocument(
                    suggestedName = call.argument<String>("suggestedName"),
                    jsonContent = call.argument<String>("jsonContent"),
                    result = result,
                )
            } else {
                result.notImplemented()
            }
        }
    }

    private fun handleSaveJsonDocument(
        suggestedName: String?,
        jsonContent: String?,
        result: MethodChannel.Result,
    ) {
        if (pendingExportResult != null) {
            result.error("IN_PROGRESS", "Export is already in progress", null)
            return
        }
        if (jsonContent == null) {
            result.error("INVALID_ARGS", "Missing JSON content", null)
            return
        }

        val resolvedName = suggestedName?.trim().takeUnless { it.isNullOrEmpty() }
            ?: "nexus-pig-export.json"

        pendingExportResult = result
        pendingJsonContent = jsonContent
        pendingSuggestedName = resolvedName

        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/json"
            putExtra(Intent.EXTRA_TITLE, resolvedName)
        }
        @Suppress("DEPRECATION")
        startActivityForResult(intent, REQUEST_CREATE_DOCUMENT)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQUEST_CREATE_DOCUMENT) {
            val result = pendingExportResult
            val content = pendingJsonContent
            val fallbackName = pendingSuggestedName
            pendingExportResult = null
            pendingJsonContent = null

            if (result == null) {
                super.onActivityResult(requestCode, resultCode, data)
                return
            }

            if (resultCode != Activity.RESULT_OK || data?.data == null || content == null) {
                result.success(null)
                return
            }

            val uri: Uri = data.data!!
            try {
                contentResolver.openOutputStream(uri, "wt")?.use { stream ->
                    stream.write(content.toByteArray(Charsets.UTF_8))
                    stream.flush()
                } ?: throw IOException("Unable to open output stream for selected document")

                val displayName = resolveDisplayName(uri) ?: fallbackName
                result.success(displayName)
            } catch (e: IOException) {
                result.error("WRITE_FAILED", e.message ?: "Export write failed", null)
            } catch (e: SecurityException) {
                result.error("WRITE_FAILED", e.message ?: "Export permission denied", null)
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun resolveDisplayName(uri: Uri): String? {
        return try {
            contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) cursor.getString(idx) else null
                } else {
                    null
                }
            }
        } catch (_: Exception) {
            null
        }
    }

    companion object {
        private const val EXPORT_CHANNEL = "com.nexuspig.nexus_pig/export"
        private const val METHOD_SAVE_JSON_DOCUMENT = "saveJsonDocument"
        private const val REQUEST_CREATE_DOCUMENT = 9402
    }
}
