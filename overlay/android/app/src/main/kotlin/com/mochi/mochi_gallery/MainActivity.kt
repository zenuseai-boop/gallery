package com.mochi.mochi_gallery

import android.Manifest
import android.app.Activity
import android.app.WallpaperManager
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.pdf.PdfDocument
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.LruCache
import android.util.Size
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "mochi/gallery_media"
        private const val REQ_MEDIA_PERMS = 4091
        private const val REQ_DELETE_CONFIRM = 4092
    }

    private val ioExecutor = Executors.newFixedThreadPool(3)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val thumbCache = object : LruCache<String, ByteArray>(24 * 1024 * 1024) {
        override fun sizeOf(key: String, value: ByteArray): Int = value.size
    }

    private var pendingPermResult: MethodChannel.Result? = null
    private var pendingDeleteResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasPermissions" -> result.success(hasMediaPermissions())
                    "requestPermissions" -> {
                        if (hasMediaPermissions()) {
                            result.success(true)
                        } else {
                            pendingPermResult = result
                            ActivityCompat.requestPermissions(this, requiredMediaPermissions(), REQ_MEDIA_PERMS)
                        }
                    }
                    "queryMedia" -> {
                        val limit = call.argument<Int>("limit") ?: 400
                        ioExecutor.execute {
                            try {
                                val list = queryDeviceMedia(limit)
                                mainHandler.post { result.success(list) }
                            } catch (e: Exception) {
                                mainHandler.post { result.error("QUERY", e.message, null) }
                            }
                        }
                    }
                    "loadThumbnail" -> {
                        val uriStr = call.argument<String>("uri") ?: ""
                        val width = call.argument<Int>("width") ?: 360
                        val height = call.argument<Int>("height") ?: 360
                        val isVideo = call.argument<Boolean>("isVideo") ?: false
                        val cacheKey = "$uriStr@$width"
                        val cached = thumbCache.get(cacheKey)
                        if (cached != null) {
                            result.success(cached)
                            return@setMethodCallHandler
                        }
                        ioExecutor.execute {
                            val bytes = loadThumbnailBytes(uriStr, width, height, isVideo)
                            if (bytes != null) thumbCache.put(cacheKey, bytes)
                            mainHandler.post { result.success(bytes) }
                        }
                    }
                    "loadFullBytes" -> {
                        val uriStr = call.argument<String>("uri") ?: ""
                        val maxDim = call.argument<Int>("maxDim") ?: 2048
                        ioExecutor.execute {
                            val bytes = loadFullImageBytes(uriStr, maxDim)
                            mainHandler.post { result.success(bytes) }
                        }
                    }
                    "saveEditedImage" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val fileName = call.argument<String>("fileName") ?: "MochiEdit_${System.currentTimeMillis()}.png"
                        if (bytes == null) {
                            result.error("ARGS", "bytes missing", null)
                        } else {
                            ioExecutor.execute {
                                try {
                                    val savedUri = saveImageToPictures(bytes, fileName)
                                    mainHandler.post { result.success(savedUri) }
                                } catch (e: Exception) {
                                    mainHandler.post { result.error("SAVE", e.message, null) }
                                }
                            }
                        }
                    }
                    "setWallpaper" -> {
                        val uriStr = call.argument<String>("uri")
                        val bytes = call.argument<ByteArray>("bytes")
                        ioExecutor.execute {
                            try {
                                val bmp = when {
                                    bytes != null -> BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                                    !uriStr.isNullOrEmpty() -> decodeBitmapFromUri(uriStr, 2048)
                                    else -> null
                                }
                                if (bmp == null) {
                                    mainHandler.post { result.error("DECODE", "Could not decode image", null) }
                                } else {
                                    WallpaperManager.getInstance(applicationContext).setBitmap(bmp)
                                    bmp.recycle()
                                    mainHandler.post { result.success(true) }
                                }
                            } catch (e: Exception) {
                                mainHandler.post { result.error("WALLPAPER", e.message, null) }
                            }
                        }
                    }
                    "shareFiles" -> {
                        val uris = call.argument<List<String>>("uris") ?: emptyList()
                        val bytes = call.argument<ByteArray>("bytes")
                        val fileName = call.argument<String>("fileName") ?: "mochi_share.png"
                        ioExecutor.execute {
                            try {
                                val shareUris = ArrayList<Uri>()
                                for (u in uris) {
                                    if (u.startsWith("content://")) {
                                        shareUris.add(Uri.parse(u))
                                    } else if (u.isNotEmpty()) {
                                        val f = File(u)
                                        if (f.exists()) {
                                            shareUris.add(FileProvider.getUriForFile(applicationContext, "${packageName}.fileprovider", f))
                                        }
                                    }
                                }
                                if (shareUris.isEmpty() && bytes != null) {
                                    val out = File(cacheDir, fileName)
                                    FileOutputStream(out).use { it.write(bytes) }
                                    shareUris.add(FileProvider.getUriForFile(applicationContext, "${packageName}.fileprovider", out))
                                }
                                mainHandler.post {
                                    if (shareUris.isEmpty()) {
                                        result.success(false)
                                    } else {
                                        val intent = if (shareUris.size == 1) {
                                            Intent(Intent.ACTION_SEND).apply {
                                                type = "*/*"
                                                putExtra(Intent.EXTRA_STREAM, shareUris[0])
                                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                            }
                                        } else {
                                            Intent(Intent.ACTION_SEND_MULTIPLE).apply {
                                                type = "*/*"
                                                putParcelableArrayListExtra(Intent.EXTRA_STREAM, shareUris)
                                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                            }
                                        }
                                        startActivity(Intent.createChooser(intent, "Share via Mochi Gallery"))
                                        result.success(true)
                                    }
                                }
                            } catch (e: Exception) {
                                mainHandler.post { result.error("SHARE", e.message, null) }
                            }
                        }
                    }
                    "createPdf" -> {
                        val uriStr = call.argument<String>("uri")
                        val bytes = call.argument<ByteArray>("bytes")
                        val title = call.argument<String>("title") ?: "MochiPhoto"
                        ioExecutor.execute {
                            try {
                                val bmp = when {
                                    bytes != null -> BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                                    !uriStr.isNullOrEmpty() -> decodeBitmapFromUri(uriStr, 1600)
                                    else -> null
                                }
                                if (bmp == null) {
                                    mainHandler.post { result.error("PDF", "No image data", null) }
                                    return@execute
                                }
                                val path = generatePdfDocument(bmp, title)
                                bmp.recycle()
                                mainHandler.post { result.success(path) }
                            } catch (e: Exception) {
                                mainHandler.post { result.error("PDF", e.message, null) }
                            }
                        }
                    }
                    "hideToVault" -> {
                        val uriStr = call.argument<String>("uri") ?: ""
                        val id = call.argument<String>("id") ?: "${System.currentTimeMillis()}"
                        ioExecutor.execute {
                            try {
                                val vaultDir = File(filesDir, "hidden_vault").apply { mkdirs() }
                                val dst = File(vaultDir, "$id.vault")
                                contentResolver.openInputStream(Uri.parse(uriStr))?.use { inp ->
                                    FileOutputStream(dst).use { out -> inp.copyTo(out) }
                                }
                                mainHandler.post { result.success(dst.absolutePath) }
                            } catch (e: Exception) {
                                mainHandler.post { result.error("VAULT", e.message, null) }
                            }
                        }
                    }
                    "deleteMedia" -> {
                        val uris = call.argument<List<String>>("uris") ?: emptyList()
                        val parsed = uris.filter { it.startsWith("content://") }.map { Uri.parse(it) }
                        if (parsed.isEmpty()) {
                            result.success(true)
                        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                            try {
                                val pi = MediaStore.createDeleteRequest(contentResolver, parsed)
                                pendingDeleteResult = result
                                startIntentSenderForResult(pi.intentSender, REQ_DELETE_CONFIRM, null, 0, 0, 0)
                            } catch (e: Exception) {
                                result.error("DELETE", e.message, null)
                            }
                        } else {
                            ioExecutor.execute {
                                var count = 0
                                for (u in parsed) {
                                    try { count += contentResolver.delete(u, null, null) } catch (_: Exception) {}
                                }
                                mainHandler.post { result.success(count > 0) }
                            }
                        }
                    }
                    "openVideo" -> {
                        val uriStr = call.argument<String>("uri") ?: ""
                        try {
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(Uri.parse(uriStr), "video/*")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("VIDEO", e.message, null)
                        }
                    }
                    "scanFile" -> {
                        val path = call.argument<String>("path") ?: ""
                        if (path.isEmpty()) result.success(null)
                        else MediaScannerConnection.scanFile(applicationContext, arrayOf(path), null) { _, uri ->
                            mainHandler.post { result.success(uri?.toString() ?: path) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun requiredMediaPermissions(): Array<String> =
        if (Build.VERSION.SDK_INT >= 33) {
            arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO)
        } else {
            arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
        }

    private fun hasMediaPermissions(): Boolean {
        if (Build.VERSION.SDK_INT >= 34 &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED) == PackageManager.PERMISSION_GRANTED
        ) {
            return true
        }
        return requiredMediaPermissions().any {
            ContextCompat.checkSelfPermission(this, it) == PackageManager.PERMISSION_GRANTED
        }
    }

    @Suppress("DEPRECATION")
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_MEDIA_PERMS) {
            pendingPermResult?.success(hasMediaPermissions())
            pendingPermResult = null
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_DELETE_CONFIRM) {
            pendingDeleteResult?.success(resultCode == Activity.RESULT_OK)
            pendingDeleteResult = null
        }
    }

    private fun queryDeviceMedia(limit: Int): List<Map<String, Any?>> {
        val out = ArrayList<Map<String, Any?>>()
        if (!hasMediaPermissions()) return out

        val collection = MediaStore.Files.getContentUri("external")
        val projection = arrayOf(
            MediaStore.Files.FileColumns._ID,
            MediaStore.Files.FileColumns.MEDIA_TYPE,
            MediaStore.Files.FileColumns.DISPLAY_NAME,
            MediaStore.Files.FileColumns.DATE_ADDED,
            MediaStore.Files.FileColumns.DATE_MODIFIED,
            MediaStore.Files.FileColumns.SIZE,
            MediaStore.Files.FileColumns.WIDTH,
            MediaStore.Files.FileColumns.HEIGHT,
            MediaStore.Files.FileColumns.MIME_TYPE,
            MediaStore.Images.Media.BUCKET_DISPLAY_NAME,
            MediaStore.Video.Media.DURATION
        )
        val selection = "${MediaStore.Files.FileColumns.MEDIA_TYPE}=? OR ${MediaStore.Files.FileColumns.MEDIA_TYPE}=?"
        val selectionArgs = arrayOf(
            MediaStore.Files.FileColumns.MEDIA_TYPE_IMAGE.toString(),
            MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO.toString()
        )
        val sortOrder = "${MediaStore.Files.FileColumns.DATE_ADDED} DESC"

        contentResolver.query(collection, projection, selection, selectionArgs, sortOrder)?.use { cursor ->
            val idCol = cursor.getColumnIndexOrThrow(MediaStore.Files.FileColumns._ID)
            val typeCol = cursor.getColumnIndexOrThrow(MediaStore.Files.FileColumns.MEDIA_TYPE)
            val nameCol = cursor.getColumnIndexOrThrow(MediaStore.Files.FileColumns.DISPLAY_NAME)
            val addedCol = cursor.getColumnIndexOrThrow(MediaStore.Files.FileColumns.DATE_ADDED)
            val modCol = cursor.getColumnIndexOrThrow(MediaStore.Files.FileColumns.DATE_MODIFIED)
            val sizeCol = cursor.getColumnIndexOrThrow(MediaStore.Files.FileColumns.SIZE)
            val wCol = cursor.getColumnIndexOrThrow(MediaStore.Files.FileColumns.WIDTH)
            val hCol = cursor.getColumnIndexOrThrow(MediaStore.Files.FileColumns.HEIGHT)
            val mimeCol = cursor.getColumnIndexOrThrow(MediaStore.Files.FileColumns.MIME_TYPE)
            val bucketCol = cursor.getColumnIndex(MediaStore.Images.Media.BUCKET_DISPLAY_NAME)
            val durCol = cursor.getColumnIndex(MediaStore.Video.Media.DURATION)

            while (cursor.moveToNext() && out.size < limit) {
                val id = cursor.getLong(idCol)
                val mediaType = cursor.getInt(typeCol)
                val isVideo = mediaType == MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO
                val baseUri = if (isVideo) MediaStore.Video.Media.EXTERNAL_CONTENT_URI else MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                val uri = ContentUris.withAppendedId(baseUri, id).toString()
                val name = cursor.getString(nameCol) ?: "Media_$id"
                val sizeBytes = cursor.getLong(sizeCol)
                if (sizeBytes <= 0L) continue
                val width = cursor.getInt(wCol)
                val height = cursor.getInt(hCol)
                val dateAddedSec = cursor.getLong(addedCol)
                val dateModSec = cursor.getLong(modCol)
                val mime = cursor.getString(mimeCol) ?: if (isVideo) "video/mp4" else "image/jpeg"
                val bucket = if (bucketCol >= 0) (cursor.getString(bucketCol) ?: "Camera") else "Camera"
                val durMs = if (isVideo && durCol >= 0) cursor.getLong(durCol) else 0L

                out.add(
                    mapOf(
                        "id" to "dev_$id",
                        "uri" to uri,
                        "name" to name,
                        "isVideo" to isVideo,
                        "dateAdded" to (dateAddedSec * 1000L),
                        "dateModified" to (dateModSec * 1000L),
                        "sizeBytes" to sizeBytes,
                        "width" to width,
                        "height" to height,
                        "mime" to mime,
                        "album" to bucket,
                        "durationMs" to durMs
                    )
                )
            }
        }
        return out
    }

    private fun loadThumbnailBytes(uriStr: String, width: Int, height: Int, isVideo: Boolean): ByteArray? {
        return try {
            val bmp: Bitmap? = if (uriStr.startsWith("content://")) {
                val uri = Uri.parse(uriStr)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    contentResolver.loadThumbnail(uri, Size(width, height), null)
                } else {
                    decodeBitmapFromUri(uriStr, width)
                }
            } else {
                val f = File(uriStr)
                if (f.exists()) decodeSampledFile(f, width) else null
            }
            if (bmp == null) return null
            val baos = ByteArrayOutputStream()
            bmp.compress(Bitmap.CompressFormat.JPEG, 82, baos)
            bmp.recycle()
            baos.toByteArray()
        } catch (_: Exception) {
            null
        }
    }

    private fun loadFullImageBytes(uriStr: String, maxDim: Int): ByteArray? {
        return try {
            val bmp = decodeBitmapFromUri(uriStr, maxDim) ?: return null
            val baos = ByteArrayOutputStream()
            bmp.compress(Bitmap.CompressFormat.JPEG, 92, baos)
            bmp.recycle()
            baos.toByteArray()
        } catch (_: Exception) {
            null
        }
    }

    private fun decodeSampledFile(file: File, maxDim: Int): Bitmap? {
        val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.absolutePath, opts)
        var sample = 1
        while (opts.outWidth / sample > maxDim || opts.outHeight / sample > maxDim) sample *= 2
        val decodeOpts = BitmapFactory.Options().apply { inSampleSize = sample }
        return BitmapFactory.decodeFile(file.absolutePath, decodeOpts)
    }

    private fun decodeBitmapFromUri(uriStr: String, maxDim: Int): Bitmap? {
        if (!uriStr.startsWith("content://")) {
            val f = File(uriStr)
            return if (f.exists()) decodeSampledFile(f, maxDim) else null
        }
        val uri = Uri.parse(uriStr)
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        var sample = 1
        while (bounds.outWidth / sample > maxDim || bounds.outHeight / sample > maxDim) sample *= 2
        val opts = BitmapFactory.Options().apply { inSampleSize = sample }
        return contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, opts) }
    }

    private fun saveImageToPictures(bytes: ByteArray, fileName: String): String {
        val mime = if (fileName.lowercase().endsWith(".jpg") || fileName.lowercase().endsWith(".jpeg")) "image/jpeg" else "image/png"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
                put(MediaStore.Images.Media.MIME_TYPE, mime)
                put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/MochiGallery")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("MediaStore insert failed")
            contentResolver.openOutputStream(uri)?.use { it.write(bytes) }
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            contentResolver.update(uri, values, null, null)
            return uri.toString()
        } else {
            @Suppress("DEPRECATION")
            val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES), "MochiGallery").apply { mkdirs() }
            val file = File(dir, fileName)
            FileOutputStream(file).use { it.write(bytes) }
            MediaScannerConnection.scanFile(applicationContext, arrayOf(file.absolutePath), arrayOf(mime), null)
            return file.absolutePath
        }
    }

    private fun generatePdfDocument(bmp: Bitmap, title: String): String {
        val pdf = PdfDocument()
        val pageW = 595
        val pageH = 842
        val page = pdf.startPage(PdfDocument.PageInfo.Builder(pageW, pageH, 1).create())
        val canvas = page.canvas
        canvas.drawColor(Color.WHITE)
        val margin = 36
        val availW = pageW - margin * 2
        val availH = pageH - margin * 2
        val scale = minOf(availW.toFloat() / bmp.width.coerceAtLeast(1), availH.toFloat() / bmp.height.coerceAtLeast(1))
        val drawW = (bmp.width * scale).toInt()
        val drawH = (bmp.height * scale).toInt()
        val left = (pageW - drawW) / 2
        val top = (pageH - drawH) / 2
        canvas.drawBitmap(bmp, null, Rect(left, top, left + drawW, top + drawH), Paint(Paint.FILTER_BITMAP_FLAG))
        pdf.finishPage(page)

        val safeName = title.replace(Regex("[^a-zA-Z0-9._-]"), "_") + ".pdf"
        val outStr: String
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, safeName)
                put(MediaStore.MediaColumns.MIME_TYPE, "application/pdf")
                put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOCUMENTS + "/MochiGallery")
            }
            val uri = contentResolver.insert(MediaStore.Files.getContentUri("external"), values)
                ?: throw IllegalStateException("PDF insert failed")
            contentResolver.openOutputStream(uri)?.use { pdf.writeTo(it) }
            outStr = "Documents/MochiGallery/$safeName"
        } else {
            val dir = File(filesDir, "pdfs").apply { mkdirs() }
            val f = File(dir, safeName)
            FileOutputStream(f).use { pdf.writeTo(it) }
            outStr = f.absolutePath
        }
        pdf.close()
        return outStr
    }
}
