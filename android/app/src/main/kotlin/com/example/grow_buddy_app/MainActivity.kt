package com.example.grow_buddy_app

import android.content.ContentValues
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

/**
 * Hosts the "growbuddy/downloads" platform channel, which drops a file straight
 * into the device's public Downloads folder.
 *
 * On Android 10+ (API 29) this goes through MediaStore, so it needs no storage
 * permission and the file lands in Downloads itself rather than an app-private
 * directory. The attendance report uses it to write one workbook per class
 * without putting the teacher through a save dialog each time. The class
 * archive still uses the system save dialog on purpose — a different act with a
 * different need.
 */
class MainActivity : FlutterActivity() {
    private val channelName = "growbuddy/downloads"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveToDownloads" -> {
                        val fileName = call.argument<String>("fileName")
                        val bytes = call.argument<ByteArray>("bytes")
                        val mimeType = call.argument<String>("mimeType")
                            ?: "application/octet-stream"
                        if (fileName.isNullOrEmpty() || bytes == null) {
                            result.error(
                                "bad_args",
                                "fileName and bytes are required.",
                                null,
                            )
                            return@setMethodCallHandler
                        }
                        try {
                            result.success(saveToDownloads(fileName, bytes, mimeType))
                        } catch (error: Exception) {
                            result.error("save_failed", error.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun saveToDownloads(
        fileName: String,
        bytes: ByteArray,
        mimeType: String,
    ): String {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            saveViaMediaStore(fileName, bytes, mimeType)
        } else {
            saveToPublicDownloadsLegacy(fileName, bytes)
        }
    }

    /** API 29+. No permission needed; MediaStore de-duplicates the name. */
    private fun saveViaMediaStore(
        fileName: String,
        bytes: ByteArray,
        mimeType: String,
    ): String {
        val resolver = applicationContext.contentResolver
        val collection =
            MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val pending = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, fileName)
            put(MediaStore.Downloads.MIME_TYPE, mimeType)
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = resolver.insert(collection, pending)
            ?: throw IllegalStateException("Could not create \"$fileName\" in Downloads.")

        try {
            resolver.openOutputStream(uri).use { out ->
                out ?: throw IllegalStateException("Could not open \"$fileName\" for writing.")
                out.write(bytes)
            }
        } catch (error: Exception) {
            // Leave no half-written, still-pending row behind.
            resolver.delete(uri, null, null)
            throw error
        }

        resolver.update(
            uri,
            ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) },
            null,
            null,
        )
        return queryDisplayName(uri) ?: fileName
    }

    private fun queryDisplayName(uri: Uri): String? {
        applicationContext.contentResolver.query(
            uri,
            arrayOf(MediaStore.Downloads.DISPLAY_NAME),
            null,
            null,
            null,
        )?.use { cursor ->
            if (cursor.moveToFirst()) return cursor.getString(0)
        }
        return null
    }

    /**
     * API 28 and below. Writes to the public Downloads directory directly,
     * which needs WRITE_EXTERNAL_STORAGE (declared with maxSdkVersion="28" in
     * the manifest). Appends " (n)" rather than clobbering an existing file.
     */
    @Suppress("DEPRECATION")
    private fun saveToPublicDownloadsLegacy(fileName: String, bytes: ByteArray): String {
        val dir = Environment.getExternalStoragePublicDirectory(
            Environment.DIRECTORY_DOWNLOADS,
        )
        if (!dir.exists()) dir.mkdirs()

        var target = File(dir, fileName)
        if (target.exists()) {
            val dot = fileName.lastIndexOf('.')
            val base = if (dot == -1) fileName else fileName.substring(0, dot)
            val ext = if (dot == -1) "" else fileName.substring(dot)
            var n = 1
            while (target.exists()) {
                target = File(dir, "$base ($n)$ext")
                n++
            }
        }
        FileOutputStream(target).use { it.write(bytes) }
        return target.name
    }
}
