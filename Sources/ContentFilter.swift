import Foundation

/// "Show Islamic content" (Settings › Content, off by default): when off, Quran / Islamic stations and items are left out
/// of Radio, Featured Egypt, search results, Free Music and car voice results.
enum ContentFilter {
    static var showIslamic: Bool {
        get { UserDefaults.standard.bool(forKey: "showIslamicContent") }
        set { UserDefaults.standard.set(newValue, forKey: "showIslamicContent") }
    }
    private static let words = ["quran", "qur'an", "qur’an", "koran", "coran", "islam", "islamic", "muslim", "القرآن", "قرآن", "قران", "إسلام",
                                "اسلام", "اسلامي", "إسلامي", "إذاعة القرآن", "اذاعة القران"]
    /// True when the text names Quran/Islamic content.
    static func isIslamic(_ text: String) -> Bool {
        let t = text.lowercased()
        return words.contains { t.contains($0) }
    }
    /// True when this should be hidden right now.
    static func hides(_ parts: String?...) -> Bool {
        guard !showIslamic else { return false }
        return isIslamic(parts.compactMap { $0 }.joined(separator: " "))
    }
}
