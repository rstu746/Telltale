package com.example.advice_log

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.speech.SpeechRecognizer
import androidx.activity.result.contract.ActivityResultContracts
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.IOException

// Health Connect permission requests need a ComponentActivity.
class MainActivity : FlutterFragmentActivity() {
    private var pendingPick: MethodChannel.Result? = null

    // Automatic backup: the user picks a folder once (Google Drive, or any
    // other place the phone offers) and the app keeps permission to write
    // its encrypted copies there.
    private val folderPicker =
        registerForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
            val result = pendingPick ?: return@registerForActivityResult
            pendingPick = null
            if (uri == null) {
                result.success(null)
                return@registerForActivityResult
            }
            try {
                contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                )
                result.success(mapOf("id" to uri.toString(), "name" to folderName(uri)))
            } catch (e: Exception) {
                result.error("access_lost", e.message, null)
            }
        }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Whether this phone has an on-device speech recognizer (Android 12
        // and later). The app offers the microphone only then: the speech
        // plugin would otherwise fall back to an online recognizer.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "healthlog/speech")
            .setMethodCallHandler { call, result ->
                if (call.method == "onDeviceSupported") {
                    result.success(
                        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                            SpeechRecognizer.isOnDeviceRecognitionAvailable(this)
                    )
                } else {
                    result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "healthlog/backup_folder")
            .setMethodCallHandler { call, result ->
                if (call.method == "pickFolder") {
                    if (pendingPick != null) {
                        result.error("busy", null, null)
                    } else {
                        pendingPick = result
                        try {
                            folderPicker.launch(null)
                        } catch (e: Exception) {
                            pendingPick = null
                            result.error("unavailable", e.message, null)
                        }
                    }
                    return@setMethodCallHandler
                }
                val folder = call.argument<String>("folder")
                if (folder == null) {
                    result.error("bad_args", null, null)
                    return@setMethodCallHandler
                }
                // Files in Google Drive can be slow: off the main thread.
                Thread {
                    try {
                        val tree = Uri.parse(folder)
                        // Only plain file names inside the chosen folder.
                        call.argument<String>("name")?.let {
                            if (it.isEmpty() || it.contains('/') || it == "." || it == "..") {
                                throw IllegalArgumentException()
                            }
                        }
                        val answer: Any? = when (call.method) {
                            "listFiles" -> children(tree).keys.toList()
                            "writeFile" -> {
                                val name = call.argument<String>("name")
                                val bytes = call.argument<ByteArray>("bytes")
                                if (name == null || bytes == null) throw IllegalArgumentException()
                                writeFile(tree, name, bytes)
                                null
                            }
                            "deleteFile" -> {
                                val name = call.argument<String>("name")
                                    ?: throw IllegalArgumentException()
                                children(tree)[name]?.let {
                                    DocumentsContract.deleteDocument(contentResolver, it)
                                }
                                null
                            }
                            else -> {
                                runOnUiThread { result.notImplemented() }
                                return@Thread
                            }
                        }
                        runOnUiThread { result.success(answer) }
                    } catch (e: SecurityException) {
                        runOnUiThread { result.error("access_lost", e.message, null) }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("write_failed", e.message, null) }
                    }
                }.start()
            }
    }

    private fun hasAccess(tree: Uri): Boolean =
        contentResolver.persistedUriPermissions.any {
            it.uri == tree && it.isWritePermission
        }

    private fun folderName(tree: Uri): String {
        val doc = DocumentsContract.buildDocumentUriUsingTree(
            tree,
            DocumentsContract.getTreeDocumentId(tree)
        )
        contentResolver.query(
            doc,
            arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
            null,
            null,
            null
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                cursor.getString(0)?.let { return it }
            }
        }
        return tree.lastPathSegment ?: ""
    }

    /// File name to document URI, for the files directly in the folder.
    private fun children(tree: Uri): Map<String, Uri> {
        if (!hasAccess(tree)) throw SecurityException("no access")
        val parentId = DocumentsContract.getTreeDocumentId(tree)
        val list = DocumentsContract.buildChildDocumentsUriUsingTree(tree, parentId)
        val found = mutableMapOf<String, Uri>()
        contentResolver.query(
            list,
            arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME
            ),
            null,
            null,
            null
        )?.use { cursor ->
            while (cursor.moveToNext()) {
                val id = cursor.getString(0) ?: continue
                val name = cursor.getString(1) ?: continue
                found[name] = DocumentsContract.buildDocumentUriUsingTree(tree, id)
            }
        }
        return found
    }

    /// Writes [name], replacing a file of that name (a second copy on the
    /// same day) instead of adding "name (1)".
    private fun writeFile(tree: Uri, name: String, bytes: ByteArray) {
        val target = children(tree)[name] ?: DocumentsContract.createDocument(
            contentResolver,
            DocumentsContract.buildDocumentUriUsingTree(
                tree,
                DocumentsContract.getTreeDocumentId(tree)
            ),
            "application/octet-stream",
            name
        ) ?: throw IOException("could not create $name")
        val out = contentResolver.openOutputStream(target, "wt")
            ?: throw IOException("could not open $name")
        out.use { it.write(bytes) }
    }
}
