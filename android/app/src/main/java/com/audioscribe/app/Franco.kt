package com.audioscribe.app

/**
 * Rule-based Arabic -> Franco-Arabic ("Arabizi") transliteration, same rules as the iPhone app:
 * ع=3, ح=7, ء/ق=2, خ=5, ط=6, ص=s, ض=d, ظ=z, غ=gh, ش=sh, ث=th, ذ=z. Letter by letter with a few context rules
 * (long vowels, the article "ال", tashkeel when present). A readable guide, not perfect pronunciation.
 */
object Franco {
    private val base = mapOf(
        'ا' to "a", 'أ' to "a", 'إ' to "e", 'آ' to "aa", 'ٱ' to "a",
        'ب' to "b", 'ت' to "t", 'ث' to "th", 'ج' to "g", 'ح' to "7", 'خ' to "5", 'د' to "d", 'ذ' to "z",
        'ر' to "r", 'ز' to "z", 'س' to "s", 'ش' to "sh", 'ص' to "s", 'ض' to "d", 'ط' to "6", 'ظ' to "z",
        'ع' to "3", 'غ' to "gh", 'ف' to "f", 'ق' to "2", 'ك' to "k", 'ل' to "l", 'م' to "m", 'ن' to "n",
        'ه' to "h", 'ة' to "a", 'و' to "w", 'ي' to "y", 'ى' to "a", 'ء' to "2", 'ؤ' to "2", 'ئ' to "2",
        'پ' to "p", 'چ' to "ch", 'ڤ' to "v", 'گ' to "g",
        '،' to ",", '؟' to "?", '؛' to ";", '٪' to "%", 'ـ' to "",
    )
    private val digits = "٠١٢٣٤٥٦٧٨٩".mapIndexed { i, c -> c to ('0' + i) }.toMap() + "۰۱۲۳۴۵۶۷۸۹".mapIndexed { i, c -> c to ('0' + i) }.toMap()
    private const val FATHA = '\u064E'; private const val DAMMA = '\u064F'; private const val KASRA = '\u0650'
    private const val SUKUN = '\u0652'; private const val SHADDA = '\u0651'
    private val tanween = mapOf('\u064B' to "an", '\u064C' to "un", '\u064D' to "in")
    private val sun = "تثدذرزسشصضطظلن".toSet()

    fun containsArabic(s: String) = s.any { it.code in 0x0600..0x06FF || it.code in 0x0750..0x077F }

    fun transliterate(text: String): String =
        if (!containsArabic(text)) text else text.split(" ").joinToString(" ") { word(it) }

    private fun letter(c: Char) = base[c] ?: c.toString()

    fun word(w: String): String {
        val chars = w.toCharArray()
        if (chars.none { containsArabic(it.toString()) }) return String(chars.map { digits[it] ?: it }.toCharArray())
        val out = StringBuilder()
        var i = 0
        fun isArt(at: Int) = at + 1 < chars.size && chars[at] == 'ا' && chars[at + 1] == 'ل' && chars.size > at + 3
        var prefix = ""
        if (chars.size > 3 && chars[0] in listOf('و', 'ب', 'ف', 'ك') && isArt(1)) { prefix = letter(chars[0]) + "e"; i = 1 }
        if (isArt(i)) {
            val next = chars[i + 2]
            out.append(prefix + if (next in sun && next != 'ل') "e" + letter(next) + "-" else "el-")
            i += 2
        } else out.append(prefix)
        var prevConsonant = false
        var letters = 0
        while (i < chars.size) {
            val c = chars[i]
            val d = digits[c]
            if (d != null) { out.append(d); i++; prevConsonant = false; continue }
            run {
                when {
                    c == FATHA -> { out.append("a"); prevConsonant = false }
                    c == DAMMA -> { out.append("o"); prevConsonant = false }
                    c == KASRA -> { out.append("e"); prevConsonant = false }
                    c == SUKUN -> {}
                    c == SHADDA -> { val last = out.lastOrNull(); if (last != null && last.isLetterOrDigit()) out.append(last) }
                    tanween.containsKey(c) -> out.append(tanween[c])
                    else -> {
                        val last = i == chars.size - 1
                        when {
                            c == 'و' && letters > 0 && prevConsonant -> { out.append(if (last) "o" else "ou"); prevConsonant = false }
                            c == 'ي' && letters > 0 && prevConsonant -> { out.append("i"); prevConsonant = false }
                            c in "اىةآأإ" -> { out.append(letter(c)); prevConsonant = false }
                            base[c] == null -> { out.append(c); prevConsonant = false; i++; return@run }
                            else -> {
                                if (prevConsonant && letters == 1) out.append("a")
                                out.append(letter(c)); prevConsonant = true
                            }
                        }
                        letters++
                    }
                }
                i++
            }
        }
        return out.toString()
    }
}
