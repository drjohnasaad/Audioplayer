package com.audioscribe.app

import android.media.audiofx.BassBoost
import android.media.audiofx.Equalizer
import android.media.audiofx.LoudnessEnhancer
import android.media.audiofx.Virtualizer

/** Equalizer, bass boost, 3D virtualizer and volume boost on the player's audio session. Settings persist. */
object SoundFx {
    var eq: Equalizer? = null; private set
    private var bass: BassBoost? = null
    private var virt: Virtualizer? = null
    private var loud: LoudnessEnhancer? = null
    private var attached = 0

    fun attach(sessionId: Int) {
        if (sessionId == 0 || sessionId == attached) return
        release(); attached = sessionId
        eq = try { Equalizer(0, sessionId) } catch (_: Throwable) { null }
        bass = try { BassBoost(0, sessionId) } catch (_: Throwable) { null }
        virt = try { Virtualizer(0, sessionId) } catch (_: Throwable) { null }
        loud = try { LoudnessEnhancer(sessionId) } catch (_: Throwable) { null }
        applySaved()
    }

    private fun release() {
        listOf(eq, bass, virt, loud).forEach { try { it?.release() } catch (_: Throwable) { } }
        eq = null; bass = null; virt = null; loud = null
    }

    val available get() = eq != null
    val bandCount: Int get() = eq?.numberOfBands?.toInt() ?: 0
    val levelRange: Pair<Int, Int> get() = eq?.bandLevelRange?.let { it[0].toInt() to it[1].toInt() } ?: (-1500 to 1500)
    fun bandFreqLabel(b: Int): String {
        val hz = (eq?.getCenterFreq(b.toShort()) ?: 0) / 1000
        return if (hz >= 1000) "${hz / 1000}k" else "$hz"
    }
    fun presets(): List<String> = eq?.let { e -> (0 until e.numberOfPresets).map { e.getPresetName(it.toShort()) } } ?: emptyList()

    var enabled: Boolean
        get() = Prefs.getBool("fx_on", false)
        set(v) { Prefs.putBool("fx_on", v); applySaved() }

    fun bandLevel(b: Int): Int = Prefs.getInt("eq_band_$b", 0)
    fun setBand(b: Int, level: Int) {
        Prefs.putInt("eq_band_$b", level); Prefs.putInt("eq_preset", -1)
        try { eq?.setBandLevel(b.toShort(), level.toShort()) } catch (_: Throwable) { }
    }
    var preset: Int
        get() = Prefs.getInt("eq_preset", -1)
        set(v) {
            Prefs.putInt("eq_preset", v)
            try {
                eq?.usePreset(v.toShort())
                for (b in 0 until bandCount) Prefs.putInt("eq_band_$b", eq?.getBandLevel(b.toShort())?.toInt() ?: 0)
                Prefs.putInt("eq_preset", v)
            } catch (_: Throwable) { }
        }
    var bassStrength: Int   // 0..1000
        get() = Prefs.getInt("bass", 0)
        set(v) { Prefs.putInt("bass", v); try { bass?.setStrength(v.toShort()) } catch (_: Throwable) { } }
    var virtStrength: Int   // 0..1000
        get() = Prefs.getInt("virt", 0)
        set(v) { Prefs.putInt("virt", v); try { virt?.setStrength(v.toShort()) } catch (_: Throwable) { } }
    var boostMb: Int        // 0..1200 millibels (+12 dB)
        get() = Prefs.getInt("boost", 0)
        set(v) { Prefs.putInt("boost", v); try { loud?.setTargetGain(v) } catch (_: Throwable) { } }

    fun applySaved() {
        val on = enabled
        try {
            eq?.enabled = on
            if (on) {
                val p = preset
                if (p >= 0) eq?.usePreset(p.toShort()) else for (b in 0 until bandCount) eq?.setBandLevel(b.toShort(), bandLevel(b).toShort())
            }
        } catch (_: Throwable) { }
        try { bass?.enabled = on; if (on) bass?.setStrength(bassStrength.toShort()) } catch (_: Throwable) { }
        try { virt?.enabled = on; if (on) virt?.setStrength(virtStrength.toShort()) } catch (_: Throwable) { }
        try { loud?.enabled = on; if (on) loud?.setTargetGain(boostMb) } catch (_: Throwable) { }
    }
}
