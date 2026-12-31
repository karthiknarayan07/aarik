import Foundation

/// A single searchable tool or action entry whose normalized search fields are pre-computed once at initialization.
public struct StudioCatalogEntry: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let keywords: [String]
    public let category: String

    // Pre-computed normalized fields built once at init so per-keystroke search performs zero entry normalization.
    let normalizedTitle: String
    let titleWords: [String]
    let titleCharacters: [Character]
    let normalizedSubtitle: String
    let subtitleWords: [String]
    let normalizedKeywords: [String]
    let keywordWords: [String]
    let keywordCharacterArrays: [[Character]]
    let normalizedCategory: String
    let categoryWords: [String]

    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    public init(
        id: String,
        title: String,
        subtitle: String = "",
        keywords: [String] = [],
        category: String = ""
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.keywords = keywords
        self.category = category

        let normTitle = Self.normalize(title)
        let normSubtitle = Self.normalize(subtitle)
        let normCategory = Self.normalize(category)
        let normKeywords = keywords.compactMap { keyword -> String? in
            let normalized = Self.normalize(keyword)
            return normalized.isEmpty ? nil : normalized
        }

        self.normalizedTitle = normTitle
        self.titleWords = Self.tokenize(normTitle)
        self.titleCharacters = Array(normTitle)
        self.normalizedSubtitle = normSubtitle
        self.subtitleWords = Self.tokenize(normSubtitle)
        self.normalizedKeywords = normKeywords
        self.keywordWords = normKeywords.flatMap(Self.tokenize)
        self.keywordCharacterArrays = normKeywords.map(Array.init)
        self.normalizedCategory = normCategory
        self.categoryWords = Self.tokenize(normCategory)
    }

    public static func == (lhs: StudioCatalogEntry, rhs: StudioCatalogEntry) -> Bool {
        lhs.id == rhs.id
            && lhs.title == rhs.title
            && lhs.subtitle == rhs.subtitle
            && lhs.keywords == rhs.keywords
            && lhs.category == rhs.category
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(title)
        hasher.combine(subtitle)
        hasher.combine(keywords)
        hasher.combine(category)
    }

    /// Folds diacritics and case, trims outer whitespace, and collapses internal whitespace runs.
    public static func normalize(_ text: String) -> String {
        let folded =
            text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: posixLocale)
            .lowercased()
        return
            folded
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    /// Splits normalized text into alphanumeric word tokens.
    public static func tokenize(_ text: String) -> [String] {
        text
            .split { !($0.isLetter || $0.isNumber) }
            .map(String.init)
    }
}

/// Pre-indexed offline fuzzy and synonym search engine for tool suite catalogs.
public struct StudioCatalogSearchIndex: Sendable {
    public let entries: [StudioCatalogEntry]
    private let entriesByID: [String: StudioCatalogEntry]

    public init(entries: [StudioCatalogEntry]) {
        var byID: [String: StudioCatalogEntry] = [:]
        byID.reserveCapacity(entries.count)
        for entry in entries where byID[entry.id] == nil {
            byID[entry.id] = entry
        }
        self.entries = entries
        self.entriesByID = byID
    }

    /// Returns ordered matching entry IDs ranked deterministically:
    /// exact title match > exact title prefix > title word prefix > title substring >
    /// keyword match > subtitle match > multi-token all-terms match > subsequence fuzzy match.
    /// Empty or whitespace-only queries return all entry IDs in their original order (optionally filtered by category).
    public func search(_ rawQuery: String, category: String? = nil) -> [String] {
        let normalizedCategory = category.map(StudioCatalogEntry.normalize)
        let categoryFilter = (normalizedCategory?.isEmpty == false) ? normalizedCategory : nil

        let fullQuery = StudioCatalogEntry.normalize(rawQuery)
        if fullQuery.isEmpty {
            if let categoryFilter {
                return entries.compactMap { entry in
                    entry.normalizedCategory == categoryFilter ? entry.id : nil
                }
            }
            return entries.map(\.id)
        }

        let queryTokens = StudioCatalogEntry.tokenize(fullQuery)
        let compactQuery = Array(fullQuery.filter { !$0.isWhitespace })

        var scored: [(index: Int, id: String, score: Int)] = []
        scored.reserveCapacity(entries.count)

        for (index, entry) in entries.enumerated() {
            if let categoryFilter, entry.normalizedCategory != categoryFilter {
                continue
            }
            let entryScore = Self.scoreNormalized(
                entry: entry,
                queryTokens: queryTokens,
                fullQuery: fullQuery,
                compactQuery: compactQuery
            )
            if entryScore > 0 {
                scored.append((index: index, id: entry.id, score: entryScore))
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.index < rhs.index
        }

        return scored.map(\.id)
    }

    /// Returns whether the entry with `id` matches `rawQuery`.
    public func matches(id: String, query rawQuery: String) -> Bool {
        guard let entry = entriesByID[id] else { return false }
        let fullQuery = StudioCatalogEntry.normalize(rawQuery)
        if fullQuery.isEmpty { return true }
        let queryTokens = StudioCatalogEntry.tokenize(fullQuery)
        let compactQuery = Array(fullQuery.filter { !$0.isWhitespace })
        return Self.scoreNormalized(
            entry: entry,
            queryTokens: queryTokens,
            fullQuery: fullQuery,
            compactQuery: compactQuery
        ) > 0
    }

    /// Pure deterministic relevance scorer for one pre-normalized catalog entry.
    public static func score(entry: StudioCatalogEntry, queryTokens: [String], fullQuery: String) -> Int {
        let normalizedFull = StudioCatalogEntry.normalize(fullQuery)
        let normalizedTokens: [String]
        if queryTokens.isEmpty {
            normalizedTokens = StudioCatalogEntry.tokenize(normalizedFull)
        } else {
            normalizedTokens = queryTokens.flatMap { token in
                StudioCatalogEntry.tokenize(StudioCatalogEntry.normalize(token))
            }
        }
        let effectiveFull = normalizedFull.isEmpty ? normalizedTokens.joined(separator: " ") : normalizedFull
        guard !effectiveFull.isEmpty else { return 0 }
        let compactQuery = Array(effectiveFull.filter { !$0.isWhitespace })
        return scoreNormalized(
            entry: entry,
            queryTokens: normalizedTokens,
            fullQuery: effectiveFull,
            compactQuery: compactQuery
        )
    }

    // Score bands — strictly ordered so higher tiers always outrank lower tiers:
    //   10_000          : exact title match
    //    8_000 ..< 9_000: exact title prefix
    //    7_000 ..< 8_000: title word prefix
    //    6_000 ..< 7_000: title substring
    //    4_800 ..< 6_000: keyword exact / prefix / word-prefix / substring
    //    3_500 ..< 4_500: subtitle match
    //    2_000 ..< 3_200: multi-token all-terms match
    //      500 ..< 1_500: subsequence fuzzy match on title or keywords
    private static func scoreNormalized(
        entry: StudioCatalogEntry,
        queryTokens: [String],
        fullQuery: String,
        compactQuery: [Character]
    ) -> Int {
        // 1. Exact title match & exact title prefix.
        if entry.normalizedTitle == fullQuery {
            return 10_000
        }
        if entry.normalizedTitle.hasPrefix(fullQuery) {
            let excess = max(0, entry.normalizedTitle.count - fullQuery.count)
            return 8_000 + max(0, 500 - excess * 5)
        }

        // 2. Title word prefix.
        var bestTitleWordScore = 0
        for (wordIndex, word) in entry.titleWords.enumerated() {
            let positionBonus = max(0, 50 - wordIndex * 10)
            if word == fullQuery {
                bestTitleWordScore = max(bestTitleWordScore, 7_400 + positionBonus)
            } else if word.hasPrefix(fullQuery) {
                let excess = max(0, word.count - fullQuery.count)
                bestTitleWordScore = max(bestTitleWordScore, 7_000 + positionBonus + max(0, 200 - excess * 10))
            }
        }
        if bestTitleWordScore > 0 {
            return bestTitleWordScore
        }

        // 3. Title substring.
        if entry.normalizedTitle.contains(fullQuery) {
            let excess = max(0, entry.normalizedTitle.count - fullQuery.count)
            return 6_000 + max(0, 400 - excess * 5)
        }

        // 4. Keyword exact / prefix / word-prefix / substring.
        let keywordScore = scoreKeywords(entry: entry, fullQuery: fullQuery)
        if keywordScore > 0 {
            return keywordScore
        }

        // 5. Subtitle match.
        let subtitleScore = scoreSubtitle(entry: entry, fullQuery: fullQuery)
        if subtitleScore > 0 {
            return subtitleScore
        }

        // 6. Multi-token all-terms match across title, keywords, subtitle, and category.
        if queryTokens.count > 1 {
            let multiTokenScore = scoreMultiToken(entry: entry, queryTokens: queryTokens)
            if multiTokenScore > 0 {
                return multiTokenScore
            }
        }

        // 7. Subsequence fuzzy match on title (higher) or keywords (lower).
        return scoreSubsequence(entry: entry, compactQuery: compactQuery)
    }

    private static func scoreKeywords(entry: StudioCatalogEntry, fullQuery: String) -> Int {
        var bestScore = 0
        for keyword in entry.normalizedKeywords {
            if keyword == fullQuery {
                return 5_600
            }
            if keyword.hasPrefix(fullQuery) {
                let excess = max(0, keyword.count - fullQuery.count)
                bestScore = max(bestScore, 5_200 + max(0, 250 - excess * 10))
            } else if keyword.contains(fullQuery) {
                let excess = max(0, keyword.count - fullQuery.count)
                bestScore = max(bestScore, 4_800 + max(0, 200 - excess * 5))
            }
        }

        if bestScore < 5_400 {
            for word in entry.keywordWords {
                if word == fullQuery {
                    bestScore = max(bestScore, 5_400)
                } else if word.hasPrefix(fullQuery) {
                    let excess = max(0, word.count - fullQuery.count)
                    bestScore = max(bestScore, 5_100 + max(0, 150 - excess * 10))
                }
            }
        }
        return bestScore
    }

    private static func scoreSubtitle(entry: StudioCatalogEntry, fullQuery: String) -> Int {
        var bestScore = 0
        for word in entry.subtitleWords {
            if word == fullQuery {
                return 3_900
            }
            if word.hasPrefix(fullQuery) {
                bestScore = max(bestScore, 3_700)
            }
        }
        if bestScore == 0, entry.normalizedSubtitle.contains(fullQuery) {
            return 3_500
        }
        return bestScore
    }

    private static func scoreMultiToken(entry: StudioCatalogEntry, queryTokens: [String]) -> Int {
        var totalTokenScore = 0
        for token in queryTokens {
            let tokenScore = singleTokenScore(entry: entry, token: token)
            guard tokenScore > 0 else { return 0 }
            totalTokenScore += tokenScore
        }
        let averageBonus = min(999, (totalTokenScore * 10) / queryTokens.count)
        return 2_000 + averageBonus
    }

    private static func singleTokenScore(entry: StudioCatalogEntry, token: String) -> Int {
        var bestTitle = 0
        for word in entry.titleWords {
            if word == token { return 100 }
            if word.hasPrefix(token) { bestTitle = max(bestTitle, 85) }
        }
        if bestTitle > 0 { return bestTitle }
        if entry.normalizedTitle.contains(token) { return 70 }

        var bestKeyword = 0
        for keyword in entry.normalizedKeywords {
            if keyword == token { return 80 }
            if keyword.hasPrefix(token) {
                bestKeyword = max(bestKeyword, 65)
            } else if keyword.contains(token) {
                bestKeyword = max(bestKeyword, 50)
            }
        }
        for word in entry.keywordWords {
            if word == token { return 80 }
            if word.hasPrefix(token) { bestKeyword = max(bestKeyword, 65) }
        }
        if bestKeyword > 0 { return bestKeyword }

        var bestSubtitle = 0
        for word in entry.subtitleWords {
            if word == token { return 45 }
            if word.hasPrefix(token) { bestSubtitle = max(bestSubtitle, 35) }
        }
        if bestSubtitle > 0 { return bestSubtitle }
        if entry.normalizedSubtitle.contains(token) { return 25 }

        for word in entry.categoryWords where word == token || word.hasPrefix(token) {
            return 20
        }
        if entry.normalizedCategory.contains(token) { return 20 }
        return 0
    }

    private static func scoreSubsequence(entry: StudioCatalogEntry, compactQuery: [Character]) -> Int {
        guard compactQuery.count >= 2 else { return 0 }

        let titleScore = subsequenceScore(
            query: compactQuery,
            target: entry.titleCharacters,
            base: 900,
            cap: 1_400
        )
        if titleScore > 0 {
            return titleScore
        }

        var bestKeywordScore = 0
        for keywordChars in entry.keywordCharacterArrays {
            let candidate = subsequenceScore(
                query: compactQuery,
                target: keywordChars,
                base: 500,
                cap: 850
            )
            bestKeywordScore = max(bestKeywordScore, candidate)
        }
        return bestKeywordScore
    }

    private static func subsequenceScore(
        query: [Character],
        target: [Character],
        base: Int,
        cap: Int
    ) -> Int {
        guard query.count >= 2, query.count <= target.count else { return 0 }

        var queryIndex = 0
        var previousMatchIndex = -2
        var consecutiveRuns = 0
        var wordStartHits = 0
        var firstMatchIndex = -1
        var lastMatchIndex = -1

        for (targetIndex, char) in target.enumerated() {
            guard char == query[queryIndex] else { continue }
            if firstMatchIndex == -1 {
                firstMatchIndex = targetIndex
            }
            lastMatchIndex = targetIndex
            if targetIndex == previousMatchIndex + 1 {
                consecutiveRuns += 1
            }
            if targetIndex == 0 || (!target[targetIndex - 1].isLetter && !target[targetIndex - 1].isNumber) {
                wordStartHits += 1
            }
            previousMatchIndex = targetIndex
            queryIndex += 1
            if queryIndex == query.count {
                break
            }
        }

        guard queryIndex == query.count else { return 0 }

        let span = max(1, lastMatchIndex - firstMatchIndex + 1)
        let compactnessBonus = (query.count * 120) / span
        let bonus = consecutiveRuns * 40 + wordStartHits * 50 + compactnessBonus
        return min(cap, base + bonus)
    }
}
