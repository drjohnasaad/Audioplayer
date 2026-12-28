package com.audioscribe.app

import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.guava.await
import kotlinx.coroutines.launch
import org.json.JSONObject

/**
 * Auto-play in the car (mirrors the iPhone setting): when Android Auto connects, or a Bluetooth device the user marked
 * as their car connects, start the last song, Favorites, an album/playlist, or a radio station.
 */
object CarAutoPlay {
    enum class Mode(val label: String) { Off("Off"), Resume("Resume last song"), Favorites("Favorites (shuffled)"), Album("An album / playlist"), Station("A radio station") }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private const val AUTO_PKG = "com.google.android.projection.gearhead"
    private var lastFired = 0L

    var mode: Mode
        get() = runCatching { Mode.valueOf(Prefs.getString("car_mode") ?: "Off") }.getOrDefault(Mode.Off)
        set(v) = Prefs.putString("car_mode", v.name)
    var album: String
        get() = Prefs.getString("car_album") ?: ""
        set(v) = Prefs.putString("car_album", v)
    var onAndroidAuto: Boolean
        get() = Prefs.getBool("car_on_auto", true)
        set(v) = Prefs.putBool("car_on_auto", v)

    var station: Track?
        get() {
            val raw = Prefs.getString("car_station") ?: return null
            return try {
            val o = JSONObject(raw)
            Track(o.getString("id"), o.getString("uri"), o.optString("title"), o.optString("artist"), "Radio", 0, false,
                o.optString("art").ifBlank { null }, mime = o.optString("mime").ifBlank { null })
            } catch (_: Exception) { null }
        }
        set(t) = Prefs.putString("car_station", t?.let {
            JSONObject().put("id", it.id).put("uri", it.uri).put("title", it.title).put("artist", it.artist).put("art", it.artUrl ?: "").put("mime", it.mime ?: "").toString()
        })

    /** Bluetooth devices (addresses) marked as the car. */
    fun carDevices(): Set<String> = (Prefs.getString("car_devices") ?: "").split(",").filter { it.isNotBlank() }.toSet()
    fun setCarDevice(address: String, on: Boolean) {
        val s = carDevices().toMutableSet(); if (on) s += address else s -= address
        Prefs.putString("car_devices", s.joinToString(","))
    }

    /** Paired Bluetooth devices (name, address); empty without the Nearby devices permission. */
    @SuppressLint("MissingPermission")
    fun pairedDevices(ctx: Context): List<Pair<String, String>> = try {
        val bm = ctx.getSystemService(BluetoothManager::class.java)
        bm?.adapter?.bondedDevices?.map { (it.name ?: it.address) to it.address }?.sortedBy { it.first.lowercase() } ?: emptyList()
    } catch (_: SecurityException) { emptyList() }

    fun startTracks(ctx: Context): List<Track> = when (mode) {
        Mode.Off -> emptyList()
        Mode.Resume -> listOfNotNull(History.last())
        Mode.Favorites -> Library.favorites.value.mapNotNull { Library.byId(it) }.shuffled()
        Mode.Album -> Library.tracks.value.filter { it.album == album }
        Mode.Station -> listOfNotNull(station)
    }

    /** Called when a media browser connects to the service; Android Auto's package triggers auto-play. */
    fun onCarBrowserConnected(ctx: Context, pkg: String) { if (pkg == AUTO_PKG && onAndroidAuto) fire(ctx) }

    fun fire(ctx: Context) {
        if (mode == Mode.Off) return
        val now = System.currentTimeMillis()
        if (now - lastFired < 5 * 60_000) return   // once per car trip
        lastFired = now
        scope.launch {
            try {
                Prefs.init(ctx); Dirs.app = ctx.applicationContext; Library.init(); History.load(); Radio.loadFavorites()
                if (Library.tracks.value.isEmpty()) Library.scan(ctx, MainActivity.hasAudioPermission(ctx))
                val list = startTracks(ctx); if (list.isEmpty()) return@launch
                // go through the service so playback runs with the media notification
                val c = MediaController.Builder(ctx, SessionToken(ctx, ComponentName(ctx, PlaybackService::class.java))).buildAsync().await()
                if (c.isPlaying) { c.release(); return@launch }
                list.forEach { if (!it.isLocal || it.isLive) Library.extra[it.id] = it }
                c.setMediaItems(list.map { Playback.item(it) }, 0, History.resumePosition(list[0]))
                c.prepare(); c.play()
                kotlinx.coroutines.delay(3000); c.release()
            } catch (_: Exception) { }
        }
    }
}

/** Bluetooth connection broadcast: auto-play when the connected device is one the user marked as the car. */
class CarBluetoothReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        if (intent.action != BluetoothDevice.ACTION_ACL_CONNECTED) return
        val dev: BluetoothDevice? = if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE, BluetoothDevice::class.java)
            else @Suppress("DEPRECATION") intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
        val addr = try { dev?.address } catch (_: SecurityException) { null } ?: return
        Prefs.init(ctx)
        if (addr in CarAutoPlay.carDevices()) CarAutoPlay.fire(ctx.applicationContext)
    }
}
