package com.audioscribe.app

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import java.io.File

/**
 * Read-only provider for cover images, so the media notification, lock screen and Android Auto (other processes)
 * can show covers that live in the app's private storage. Only image files under the art cache or the
 * downloads' .covers folder are served.
 */
class ArtProvider : ContentProvider() {
    companion object {
        const val AUTH = "com.audioscribe.app.art"
        fun uriFor(f: File): Uri = Uri.Builder().scheme("content").authority(AUTH).appendPath(f.parentFile?.name ?: "art").appendPath(f.name).build()
    }

    private fun resolve(uri: Uri): File? {
        val ctx = context ?: return null
        val seg = uri.pathSegments; if (seg.size != 2) return null
        val dir = when (seg[0]) {
            "art" -> File(ctx.filesDir, "art")
            ".covers" -> File(Dirs.downloadsBase(ctx), ".covers")
            else -> return null
        }
        val f = File(dir, seg[1])
        if (f.parentFile?.canonicalPath != dir.canonicalPath) return null   // no ../ tricks
        if (f.extension.lowercase() !in setOf("jpg", "jpeg", "png", "webp")) return null
        return f.takeIf { it.isFile }
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor? {
        if (mode != "r") return null
        val f = resolve(uri) ?: return null
        return ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun getType(uri: Uri): String = if (uri.lastPathSegment?.endsWith(".png") == true) "image/png" else "image/jpeg"
    override fun onCreate() = true
    override fun query(uri: Uri, p: Array<out String>?, s: String?, a: Array<out String>?, o: String?): Cursor? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, s: String?, a: Array<out String>?) = 0
    override fun update(uri: Uri, v: ContentValues?, s: String?, a: Array<out String>?) = 0
}
