package com.audioscribe.app

/** "Show Islamic content" (Settings › Content, off by default): Quran / Islamic stations and items are left out of
 *  Radio, Featured Egypt, search, Free Music and Android Auto results while it is off. Same words as the iPhone. */
object ContentFilter {
    var showIslamic: Boolean
        get() = Prefs.getBool("show_islamic", false)
        set(v) = Prefs.putBool("show_islamic", v)
    private val words = listOf("quran", "qur'an", "qur’an", "koran", "coran", "islam", "islamic", "muslim", "القرآن", "قرآن", "قران",
        "إسلام", "اسلام", "اسلامي", "إسلامي", "إذاعة القرآن", "اذاعة القران")
    fun isIslamic(text: String): Boolean { val t = text.lowercase(); return words.any { t.contains(it) } }
    fun hides(vararg parts: String?): Boolean = !showIslamic && isIslamic(parts.filterNotNull().joinToString(" "))
}
