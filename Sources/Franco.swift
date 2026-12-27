import Foundation

/// Rule-based Arabic → Franco-Arabic ("Arabizi") transliteration, the way Arabic is typed in Latin letters
/// in chats: ع=3, ح=7, ء/ق=2, خ=5 (or kh), ط=6, ص=s, ض=d, ظ=z, غ=gh, ش=sh, ث=th, ذ=dh/z.
/// It works letter by letter with a few context rules (long vowels, the article "ال", tashkeel when present);
/// short vowels that are not written in Arabic are guessed only where the rules can, so the result is a
/// readable guide, not a perfect pronunciation.
enum Franco {
    /// User choices (Settings › Lyrics): q for ق instead of 2, kh/gh/sh digraphs vs 5/8.
    static var qafAsQ: Bool { UserDefaults.standard.bool(forKey: "francoQaf") }
    static var khAs5: Bool { UserDefaults.standard.object(forKey: "francoKh5") as? Bool ?? true }

    static func containsArabic(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) || (0x0750...0x077F).contains($0.value) }
    }

    private static let base: [Character: String] = [
        "ا": "a", "أ": "a", "إ": "e", "آ": "aa", "ٱ": "a",
        "ب": "b", "ت": "t", "ث": "th", "ج": "g", "ح": "7", "خ": "5", "د": "d", "ذ": "z",
        "ر": "r", "ز": "z", "س": "s", "ش": "sh", "ص": "s", "ض": "d", "ط": "6", "ظ": "z",
        "ع": "3", "غ": "gh", "ف": "f", "ق": "2", "ك": "k", "ل": "l", "م": "m", "ن": "n",
        "ه": "h", "ة": "a", "و": "w", "ي": "y", "ى": "a", "ء": "2", "ؤ": "2", "ئ": "2",
        "پ": "p", "چ": "ch", "ڤ": "v", "گ": "g",
        "،": ",", "؟": "?", "؛": ";", "٪": "%", "ـ": ""
    ]
    private static let digits: [Character: Character] = [
        "٠": "0", "١": "1", "٢": "2", "٣": "3", "٤": "4", "٥": "5", "٦": "6", "٧": "7", "٨": "8", "٩": "9",
        "۰": "0", "۱": "1", "۲": "2", "۳": "3", "۴": "4", "۵": "5", "۶": "6", "۷": "7", "۸": "8", "۹": "9"
    ]
    // tashkeel
    private static let fatha: Character = "\u{064E}", damma: Character = "\u{064F}", kasra: Character = "\u{0650}"
    private static let sukun: Character = "\u{0652}", shadda: Character = "\u{0651}"
    private static let tanween: [Character: String] = ["\u{064B}": "an", "\u{064C}": "un", "\u{064D}": "in"]
    private static let sun: Set<Character> = ["ت", "ث", "د", "ذ", "ر", "ز", "س", "ش", "ص", "ض", "ط", "ظ", "ل", "ن"]

    static func transliterate(_ text: String) -> String {
        guard containsArabic(text) else { return text }
        return text.split(separator: " ", omittingEmptySubsequences: false).map { word(String($0)) }.joined(separator: " ")
    }

    private static func letter(_ c: Character) -> String {
        if c == "ق" { return qafAsQ ? "q" : "2" }
        if c == "خ" { return khAs5 ? "5" : "kh" }
        return base[c] ?? String(c)
    }

    static func word(_ w: String) -> String {
        let chars = Array(w)
        guard chars.contains(where: { containsArabic(String($0)) }) else { return String(chars.map { digits[$0] ?? $0 }) }
        var out = ""
        var i = 0
        // the article: "ال" / "وال" / "بال" / "فال" / "لل"
        func isArt(_ at: Int) -> Bool { at + 1 < chars.count && chars[at] == "ا" && chars[at + 1] == "ل" && chars.count > at + 3 }
        var prefix = ""
        if chars.count > 3, ["و", "ب", "ف", "ك"].contains(chars[0]), isArt(1) {
            prefix = letter(chars[0]) + (chars[0] == "و" ? "e" : "e"); i = 1
        }
        if isArt(i) {
            let next = chars[i + 2]
            out += prefix + (sun.contains(next) && next != "ل" ? "e" + letter(next) + "-" : "el-")
            i += 2
        } else { out += prefix }
        var prevConsonant = false
        var letters = 0          // Arabic letters written so far in this word (after the article)
        while i < chars.count {
            let c = chars[i]
            if let d = digits[c] { out.append(d); i += 1; prevConsonant = false; continue }
            if c == fatha { out += "a"; i += 1; prevConsonant = false; continue }
            if c == damma { out += "o"; i += 1; prevConsonant = false; continue }
            if c == kasra { out += "e"; i += 1; prevConsonant = false; continue }
            if c == sukun { i += 1; continue }
            if c == shadda { if let last = out.last, last.isLetter || last.isNumber { out.append(last) }; i += 1; continue }
            if let t = tanween[c] { out += t; i += 1; continue }
            let last = i == chars.count - 1
            switch c {
            case "و" where letters > 0 && prevConsonant:
                out += last ? "o" : "ou"; prevConsonant = false
            case "ي" where letters > 0 && prevConsonant:
                out += "i"; prevConsonant = false
            case "ا", "ى", "ة", "آ", "أ", "إ":
                out += letter(c); prevConsonant = false
            default:
                guard base[c] != nil else { out.append(c); prevConsonant = false; i += 1; continue }
                // two consonants at the start of a word nearly always have a short "a" between them (a guess)
                if prevConsonant && letters == 1 { out += "a" }
                out += letter(c); prevConsonant = true
            }
            letters += 1
            i += 1
        }
        return out
    }
}
