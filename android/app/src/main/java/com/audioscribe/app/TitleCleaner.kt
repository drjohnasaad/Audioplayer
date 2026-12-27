package com.audioscribe.app

/** Cleans file-name style titles: YouTube ids, "(Official Video)", curly quotes, "Artist - Title". */
object TitleCleaner {
    private val rules = listOf(
        Regex("\\s*[\\[(][A-Za-z0-9_-]{11}[\\])]"),
        Regex("(?i)\\s*[\\[(](official\\s*)?(music\\s*)?(video|audio|lyrics?|lyric video|visuali[sz]er|hd|hq|4k)[\\])]"),
        Regex("(?i)\\s*[\\[(]official[^\\])]*[\\])]"),
        Regex("(?i)\\s*[|\\-–]?\\s*(official\\s+)?(music\\s+|lyric\\s+)?(video|audio|visuali[sz]er)\\s*$"),
        Regex("(?i)\\s*official\\s+(lyric\\s+|music\\s+)?(video|audio)\\b.*$"),
    )

    fun clean(raw: String): String {
        var x = raw
        rules.forEach { x = x.replace(it, "") }
        x = x.replace("“", "").replace("”", "").replace("‘", "'").replace("’", "'")
            .replace("_", " ").replace(Regex("\\s+"), " ")
        return x.trim(' ', '|', '-', '–', '.')
    }

    /** Returns (artist, title). Splits "Artist - Title" when the artist is unknown. */
    fun split(rawTitle: String, rawArtist: String?): Pair<String, String> {
        val title = clean(rawTitle)
        val a = rawArtist?.trim().orEmpty()
        val unknown = a.isEmpty() || a.equals("<unknown>", true) || a.equals("unknown", true) || a.equals("unknown artist", true)
        if (unknown) {
            val m = Regex("^(.{1,60}?)\\s+[-–—]\\s+(.+)$").find(title)
            if (m != null) return clean(m.groupValues[1]) to clean(m.groupValues[2])
            return "" to title
        }
        return clean(a) to title
    }
}
