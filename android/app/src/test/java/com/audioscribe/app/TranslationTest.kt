package com.audioscribe.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Runs on the build machine (JVM), with real requests to MyMemory. */
class TranslationTest {
    @Test fun myMemoryEnglishToArabic() {
        val url = Translator.myMemoryUrl("I love you", arabic = false, src = "en", email = "")
        assertTrue(url.contains("langpair=en%7Car"))
        val body = Http.get(url, 20000)
        assertNotNull("MyMemory unreachable", body)
        val (tr, limit) = Translator.parseMyMemory(body!!, "I love you")
        println("en->ar: $tr (limit=$limit)")
        assertTrue(!limit && tr != null && Franco.containsArabic(tr))
    }

    @Test fun myMemoryArabicToEnglish() {
        val url = Translator.myMemoryUrl("أنا أحبك", arabic = true, src = "en", email = "")
        assertTrue(url.contains("langpair=ar%7Cen"))
        val body = Http.get(url, 20000)
        assertNotNull("MyMemory unreachable", body)
        val (tr, limit) = Translator.parseMyMemory(body!!, "أنا أحبك")
        println("ar->en: $tr (limit=$limit)")
        assertTrue(!limit && tr != null && tr.lowercase().contains("love"))
    }

    @Test fun parsesQuotaWarningAndEntities() {
        val (tr, limit) = Translator.parseMyMemory("""{"responseData":{"translatedText":"MYMEMORY WARNING: YOU USED ALL AVAILABLE FREE TRANSLATIONS FOR TODAY"},"responseStatus":429}""", "x")
        assertEquals(null, tr); assertTrue(limit)
        assertEquals("it's \"ok\" & fine", Translator.decodeEntities("it&#39;s &quot;ok&quot; &amp; fine"))
    }

    @Test fun franco() {
        assertEquals("7abibi", Franco.transliterate("حبيبي"))
        println("Franco: " + Franco.transliterate("يا حبيبي تعالى الحفلة"))
    }

    @Test fun updateVersionCompare() {
        assertTrue(Updater.newer("1.3", "1.2.1")); assertTrue(!Updater.newer("1.3", "1.3")); assertTrue(Updater.newer("1.10", "1.9"))
    }
}
