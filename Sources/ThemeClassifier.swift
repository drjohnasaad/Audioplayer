import Foundation
import NaturalLanguage

/// Sorts audio into themes from its metadata, its file/folder names and (once transcribed) what is said in it.
/// Everything runs on the device.
enum ThemeClassifier {
    static let themeOrder = [
        "Faith & Worship", "Health & Medicine", "Learning", "Tech & Career",
        "Kids & Family", "Talks & Podcasts", "News & Money", "Sports",
        "Arabic Music", "Pop & Hits", "Rock & Alternative", "Hip-Hop & R&B",
        "Chill & Instrumental", "Voice Notes", "Unsorted"
    ]

    static let seeds: [String: [String]] = [
        "Faith & Worship": ["god", "jesus", "christ", "lord", "church", "prayer", "pray", "bible", "gospel", "holy", "spirit", "saint", "hymn", "worship", "psalm", "liturgy", "coptic", "mass", "sermon", "faith", "amen", "tasbeha", "praise", "orthodox",
                            "الله", "يسوع", "المسيح", "الرب", "كنيسة", "صلاة", "ترنيمة", "ترانيم", "قداس", "تسبحة", "الانجيل", "الإنجيل", "القديس", "عظة", "مزمور", "كيهك"],
        "Health & Medicine": ["health", "patient", "doctor", "medicine", "medication", "drug", "pharmacy", "pharmacist", "dose", "clinical", "disease", "blood", "heart", "diabetes", "insulin", "therapy", "hospital", "nurse", "symptoms", "vaccine", "prescription", "weight", "diet",
                              "دواء", "صحة", "مريض", "طبيب", "صيدلية", "علاج", "مستشفى"],
        "Learning": ["lesson", "lecture", "course", "chapter", "exam", "study", "student", "teacher", "class", "learn", "grammar", "vocabulary", "math", "science", "history", "english", "quiz", "school", "university",
                     "درس", "محاضرة", "شرح", "امتحان", "مذاكرة", "تعليم"],
        "Tech & Career": ["data", "sql", "software", "computer", "code", "python", "network", "cisco", "server", "cloud", "analyst", "power bi", "excel", "interview", "resume", "career", "job", "manager", "epic", "database", "ai", "security",
                          "برمجة", "وظيفة", "شغل", "كمبيوتر"],
        "Kids & Family": ["kids", "children", "story", "bedtime", "lullaby", "nursery", "princess", "cartoon", "baby", "mommy", "daddy", "abc", "frozen", "disney", "toy", "fairy",
                          "اطفال", "أطفال", "حدوتة", "قصة", "نونو"],
        "Talks & Podcasts": ["podcast", "episode", "interview", "guest", "host", "welcome back", "today we", "conversation", "audiobook", "chapter one",
                             "بودكاست", "حلقة", "برنامج"],
        "News & Money": ["news", "market", "stock", "economy", "president", "government", "election", "money", "tax", "invest", "bank", "budget", "price", "inflation",
                         "أخبار", "اقتصاد", "فلوس"],
        "Sports": ["game", "match", "goal", "team", "football", "soccer", "basketball", "score", "league", "coach", "player", "workout", "gym", "training",
                   "مباراة", "كورة", "هدف", "تمرين"],
        "Arabic Music": ["arabic", "arab", "habibi", "ya", "tarab", "mahraganat", "khaleeji", "egyptian", "lebanese", "amr diab", "fairuz", "umm kulthum", "abdel halim", "tamer hosny",
                         "حبيبي", "اغنية", "أغنية", "قلبي", "عمرو دياب", "فيروز", "ام كلثوم", "أم كلثوم"],
        "Pop & Hits": ["pop", "dance", "hits", "love", "baby", "tonight", "party", "edm", "house", "disco", "k-pop", "latin", "reggaeton"],
        "Rock & Alternative": ["rock", "metal", "punk", "alternative", "indie", "grunge", "guitar"],
        "Hip-Hop & R&B": ["hip-hop", "hip hop", "rap", "r&b", "soul", "trap", "funk"],
        "Chill & Instrumental": ["instrumental", "classical", "piano", "ambient", "lofi", "lo-fi", "jazz", "chill", "relax", "sleep", "meditation", "soundtrack", "score", "nature", "rain", "orchestra", "oud"],
        "Voice Notes": ["voice memo", "voice note", "recording", "new recording", "memo", "whatsapp", "ptt", "aud-", "audio_"]
    ]

    static func classify(track: Track) -> String {
        let meta = [track.genre, track.title, track.album, track.artist, track.location]
            .joined(separator: " ").lowercased()
        let spoken = track.fullTranscript.lowercased()
        var scores: [String: Double] = [:]

        for (theme, words) in seeds {
            var s = 0.0
            for w in words {
                if meta.contains(w) { s += 3 }            // metadata is a strong signal
                if !spoken.isEmpty {
                    let hits = spoken.components(separatedBy: w).count - 1
                    s += min(Double(hits), 6) * 0.6
                }
            }
            scores[theme] = s
        }
        // Semantic similarity of transcript keywords to each theme (English embedding, if available)
        if let emb = NLEmbedding.wordEmbedding(for: .english), !track.keywords.isEmpty {
            for (theme, words) in seeds {
                let anchors = words.filter { !$0.contains(" ") && emb.contains($0) }.prefix(10)
                var best = 0.0
                for k in track.keywords where emb.contains(k) {
                    for a in anchors {
                        let d = emb.distance(between: k, and: a)
                        best = max(best, 1.2 - d)            // cosine distance: lower is closer
                    }
                }
                scores[theme, default: 0] += max(0, best) * 2
            }
        }

        if let top = scores.max(by: { $0.value < $1.value }), top.value >= 1.5 { return top.key }

        // Nothing matched: decide by the shape of the audio
        if track.transcriptState == .done {
            let wordsPerMinute = Double(spoken.split(separator: " ").count) / max(track.duration / 60, 0.1)
            if wordsPerMinute > 60 { return track.duration < 300 ? "Voice Notes" : "Talks & Podcasts" }
            if wordsPerMinute < 8 { return "Chill & Instrumental" }
        }
        if track.source == .musicLibrary { return "Pop & Hits" }
        return "Unsorted"
    }

    /// Most frequent meaningful nouns and names in a transcript.
    static func keywords(from text: String, limit: Int = 8) -> [String] {
        guard !text.isEmpty else { return [] }
        let tagger = NLTagger(tagSchemes: [.lexicalClass, .nameType])
        tagger.string = text
        var counts: [String: Int] = [:]
        let options: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass, options: options) { tag, range in
            let word = text[range].lowercased()
            if word.count > 3, tag == .noun || tag == .otherWord {
                counts[word, default: 0] += 1
            }
            return true
        }
        return counts.sorted { $0.value > $1.value }.prefix(limit).map(\.key)
    }
}
