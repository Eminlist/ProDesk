package com.carriez.flutter_hbb

import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import android.util.Log
import ffi.FFI
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.UUID
import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/**
 * ProDesk: logs are written straight into the app's own media folder
 * (Android/media/<package>/ProDesk/Logs), which needs no permission and no folder picker.
 */
internal class DocumentLogs(private val context: Context) {
    private val resolver = context.contentResolver
    private val directory: File by lazy {
        val base = context.externalMediaDirs.firstOrNull { it != null } ?: context.filesDir
        File(base, "ProDesk/Logs").also { it.mkdirs() }
    }
    private var output: FileOutputStream? = null
    private var written = 0L
    private var openedDay = 0L
    private val lock = ReentrantLock()

    init {
        FFI.setDocumentLogsEnabled(true)
    }

    fun hasPermission(): Boolean = true

    @Suppress("UNUSED_PARAMETER")
    fun select(uri: Uri, flags: Int) {
    }

    fun ensureReady(): Boolean = lock.withLock {
        FFI.setDocumentLogsEnabled(true)
        directory.mkdirs()
        true
    }

    fun write(message: String): Boolean {
        if (!lock.tryLock()) return false
        return try {
            writeLocked(message)
        } catch (error: Exception) {
            Log.e("DocumentLogs", "File logging failed", error)
            false
        } finally {
            lock.unlock()
        }
    }

    private fun writeLocked(message: String): Boolean {
        if (output == null || written >= MAX_LOG_BYTES || openedDay != currentDay()) {
            openNext()
        }
        val bytes = message.toByteArray(Charsets.UTF_8)
        val stream = output ?: throw IOException("The log file is not open")
        stream.write(bytes)
        stream.flush()
        written += bytes.size
        return true
    }

    private fun openNext() {
        output?.close()
        output = null
        directory.mkdirs()
        val file = File(directory, "prodesk-${System.currentTimeMillis()}-${UUID.randomUUID()}.txt")
        output = FileOutputStream(file, true)
        written = 0L
        openedDay = currentDay()
        val logs = (directory.listFiles() ?: emptyArray())
            .filter { LOG_NAME.matches(it.name) && it != file }
            .sortedBy { it.name }
        for (old in logs.take((logs.size + 1 - MAX_LOG_FILES).coerceAtLeast(0))) {
            if (!old.delete()) Log.w("DocumentLogs", "Unable to remove an expired log file")
        }
    }

    fun exportTo(destination: Uri): Int {
        val parent = DocumentsContract.buildDocumentUriUsingTree(
            destination, DocumentsContract.getTreeDocumentId(destination))
        val logs = (directory.listFiles() ?: emptyArray()).filter { LOG_NAME.matches(it.name) }
        for (source in logs) {
            val target = DocumentsContract.createDocument(resolver, parent, "text/plain", source.name)
                ?: throw IOException("Unable to create an exported log")
            source.inputStream().use { input ->
                val out = resolver.openOutputStream(target, "w")
                    ?: throw IOException("Unable to write log ${source.name}")
                out.use { input.copyTo(it) }
            }
        }
        return logs.size
    }

    private fun currentDay(): Long = System.currentTimeMillis() / TimeUnit.DAYS.toMillis(1)

    companion object {
        const val AUTHORITY = "com.android.externalstorage.documents"
        const val PARENT_ID = "primary:Android/media"
        private const val MAX_LOG_BYTES = 16L * 1024 * 1024
        private const val MAX_LOG_FILES = 90
        private val LOG_NAME = Regex("prodesk-[0-9]+-[0-9a-f-]{36}\\.txt")
    }
}
