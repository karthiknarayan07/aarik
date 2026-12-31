import Foundation
import Testing

@testable import AppCore

@Suite struct StudioCatalogIndexTests {
    @Test func rankingOrderFollowsStrictPriorityTiers() {
        let exactTitle = StudioCatalogEntry(
            id: "exact",
            title: "Scan",
            subtitle: "Capture pages",
            category: "Docs"
        )
        let titlePrefix = StudioCatalogEntry(
            id: "prefix",
            title: "Scanner Pro",
            subtitle: "Capture pages",
            category: "Docs"
        )
        let titleWordPrefix = StudioCatalogEntry(
            id: "word-prefix",
            title: "Batch Scan Tool",
            subtitle: "Capture pages",
            category: "Docs"
        )
        let titleSubstring = StudioCatalogEntry(
            id: "substring",
            title: "Rescan Pages",
            subtitle: "Capture pages",
            category: "Docs"
        )
        let keywordMatch = StudioCatalogEntry(
            id: "keyword",
            title: "OCR & Text",
            subtitle: "Recognize text",
            keywords: ["scan", "vision"],
            category: "Docs"
        )
        let subtitleMatch = StudioCatalogEntry(
            id: "subtitle",
            title: "Document Helper",
            subtitle: "Turn a scan into searchable text",
            category: "Docs"
        )
        let fuzzyMatch = StudioCatalogEntry(
            id: "fuzzy",
            title: "Smart Canvas",
            subtitle: "Arrange items",
            category: "Docs"
        )

        // Pass entries in reverse priority order to prove ranking overrides input order.
        let index = StudioCatalogSearchIndex(entries: [
            fuzzyMatch,
            subtitleMatch,
            keywordMatch,
            titleSubstring,
            titleWordPrefix,
            titlePrefix,
            exactTitle,
        ])

        let results = index.search("scan")
        #expect(
            results == [
                "exact",
                "prefix",
                "word-prefix",
                "substring",
                "keyword",
                "subtitle",
                "fuzzy",
            ]
        )

        let exactScore = StudioCatalogSearchIndex.score(entry: exactTitle, queryTokens: ["scan"], fullQuery: "scan")
        let prefixScore = StudioCatalogSearchIndex.score(entry: titlePrefix, queryTokens: ["scan"], fullQuery: "scan")
        let wordScore = StudioCatalogSearchIndex.score(
            entry: titleWordPrefix,
            queryTokens: ["scan"],
            fullQuery: "scan"
        )
        let subScore = StudioCatalogSearchIndex.score(
            entry: titleSubstring,
            queryTokens: ["scan"],
            fullQuery: "scan"
        )
        let keyScore = StudioCatalogSearchIndex.score(entry: keywordMatch, queryTokens: ["scan"], fullQuery: "scan")
        let descScore = StudioCatalogSearchIndex.score(entry: subtitleMatch, queryTokens: ["scan"], fullQuery: "scan")
        let fuzzyScore = StudioCatalogSearchIndex.score(entry: fuzzyMatch, queryTokens: ["scan"], fullQuery: "scan")

        #expect(exactScore > prefixScore)
        #expect(prefixScore > wordScore)
        #expect(wordScore > subScore)
        #expect(subScore > keyScore)
        #expect(keyScore > descScore)
        #expect(descScore > fuzzyScore)
        #expect(fuzzyScore > 0)
    }

    @Test func subtitleMatchOutranksMultiTokenWhichOutranksFuzzySubsequence() {
        let subtitlePhrase = StudioCatalogEntry(
            id: "subtitle-phrase",
            title: "Table Helper",
            subtitle: "Convert pdf csv files cleanly",
            category: "PDF"
        )
        let multiToken = StudioCatalogEntry(
            id: "multi-token",
            title: "Extract Tables",
            subtitle: "Pull structured tables from PDFs",
            keywords: ["csv", "excel"],
            category: "PDF"
        )
        let fuzzyOnly = StudioCatalogEntry(
            id: "fuzzy-only",
            title: "Padded Focus View",
            subtitle: "Review layouts",
            category: "PDF"
        )

        let index = StudioCatalogSearchIndex(entries: [fuzzyOnly, multiToken, subtitlePhrase])
        #expect(index.search("pdf csv") == ["subtitle-phrase", "multi-token", "fuzzy-only"])

        let subtitleScore = StudioCatalogSearchIndex.score(
            entry: subtitlePhrase,
            queryTokens: ["pdf", "csv"],
            fullQuery: "pdf csv"
        )
        let multiScore = StudioCatalogSearchIndex.score(
            entry: multiToken,
            queryTokens: ["pdf", "csv"],
            fullQuery: "pdf csv"
        )
        let fuzzyScore = StudioCatalogSearchIndex.score(
            entry: fuzzyOnly,
            queryTokens: ["pdf", "csv"],
            fullQuery: "pdf csv"
        )
        #expect(subtitleScore > multiScore)
        #expect(multiScore > fuzzyScore)
        #expect(fuzzyScore > 0)
    }

    @Test func emptyAndWhitespaceQueriesPreserveOriginalOrderAndRespectCategory() {
        let entries = [
            StudioCatalogEntry(id: "first", title: "Merge", category: "Combine & Split"),
            StudioCatalogEntry(id: "second", title: "Extract Tables", category: "Inspect & Organize"),
            StudioCatalogEntry(id: "third", title: "Split PDF", category: "Combine & Split"),
            StudioCatalogEntry(id: "fourth", title: "Watermark", category: "Protect & Mark"),
        ]
        let index = StudioCatalogSearchIndex(entries: entries)

        #expect(index.search("") == ["first", "second", "third", "fourth"])
        #expect(index.search("   \n\t  ") == ["first", "second", "third", "fourth"])
        #expect(index.search("", category: "Combine & Split") == ["first", "third"])
        #expect(index.search("   ", category: "combine & split") == ["first", "third"])
        #expect(index.search("", category: "Unknown Category").isEmpty)

        #expect(index.matches(id: "first", query: ""))
        #expect(index.matches(id: "first", query: "   "))
        #expect(!index.matches(id: "missing", query: ""))
    }

    @Test func categoryFilteringRestrictsSearchMatches() {
        let entries = [
            StudioCatalogEntry(
                id: "extract-tables",
                title: "Extract Tables",
                subtitle: "Export tables to CSV or Excel",
                keywords: ["csv", "excel"],
                category: "Inspect & Organize"
            ),
            StudioCatalogEntry(
                id: "spec-matrix",
                title: "Spec Matrix",
                subtitle: "Compare media specs and export CSV",
                keywords: ["csv", "specs"],
                category: "Privacy"
            ),
        ]
        let index = StudioCatalogSearchIndex(entries: entries)

        #expect(index.search("csv") == ["extract-tables", "spec-matrix"])
        #expect(index.search("csv", category: "Privacy") == ["spec-matrix"])
        #expect(index.search("csv", category: "Inspect & Organize") == ["extract-tables"])
        #expect(index.search("csv", category: "Convert").isEmpty)
    }

    @Test func diacriticAndCaseInsensitivityWorkAcrossFields() {
        let entries = [
            StudioCatalogEntry(
                id: "resume-builder",
                title: "Résumé Exporter",
                subtitle: "Export clean café menus and dossiers",
                keywords: ["naïve", "über"],
                category: "Docs"
            )
        ]
        let index = StudioCatalogSearchIndex(entries: entries)

        #expect(index.search("RESUME") == ["resume-builder"])
        #expect(index.search("résumé") == ["resume-builder"])
        #expect(index.search("CAFE") == ["resume-builder"])
        #expect(index.search("naive") == ["resume-builder"])
        #expect(index.search("UBER") == ["resume-builder"])
        #expect(index.matches(id: "resume-builder", query: "ReSuMe"))
    }

    @Test func multiWordQueriesRequireAllTermsAndRankRelevantToolsFirst() {
        let entries = [
            StudioCatalogEntry(
                id: "archive",
                title: "Clean Archive & Vault",
                subtitle: "Create clean .zip archives without .DS_Store clutter",
                keywords: ["zip", "vault", "aar", "encrypt"],
                category: "File Utilities"
            ),
            StudioCatalogEntry(
                id: "archive-peek",
                title: "Archive Peek & Extract",
                subtitle: "Inspect .zip contents without extracting and selectively unpack files",
                keywords: ["zip", "unzip", "inspect", "peek", "extract", "ds_store", "selective"],
                category: "File Utilities"
            ),
            StudioCatalogEntry(
                id: "extract-tables",
                title: "Extract Tables",
                subtitle: "Extract structured tables from PDFs to CSV, Excel TSV, JSON or Markdown",
                keywords: ["csv", "tsv", "excel", "spreadsheet", "invoice"],
                category: "Inspect & Organize"
            ),
            StudioCatalogEntry(
                id: "merge",
                title: "Merge",
                subtitle: "Combine PDFs in the order you choose",
                keywords: ["combine", "join"],
                category: "Combine & Split"
            ),
        ]
        let index = StudioCatalogSearchIndex(entries: entries)

        #expect(index.search("zip peek") == ["archive-peek"])
        #expect(index.search("peek zip") == ["archive-peek"])
        #expect(index.search("pdf csv") == ["extract-tables"])
        #expect(index.search("pdf excel") == ["extract-tables"])
        #expect(index.search("pdf zzz").isEmpty)
    }

    @Test func synonymAndSubsequenceFuzzyQueriesFindExpectedTools() {
        let entries = [
            StudioCatalogEntry(
                id: "extract-tables",
                title: "Extract Tables",
                subtitle: "Extract structured tables & invoices from PDFs",
                keywords: ["csv", "tsv", "excel", "spreadsheet"],
                category: "PDF"
            ),
            StudioCatalogEntry(
                id: "outline-editor",
                title: "Outline & Chapters",
                subtitle: "Edit PDF bookmarks and split by chapter",
                keywords: ["bookmark", "bookmarks", "toc", "table of contents"],
                category: "PDF"
            ),
            StudioCatalogEntry(
                id: "watermark-frame",
                title: "EXIF Frame & Watermark",
                subtitle: "Add gallery EXIF camera frames and watermarks",
                keywords: ["exif", "camera", "leica", "polaroid", "frame", "border"],
                category: "FileLab"
            ),
            StudioCatalogEntry(
                id: "archive-peek",
                title: "Archive Peek & Extract",
                subtitle: "Inspect .zip contents without extracting",
                keywords: ["zip", "unzip", "inspect", "peek", "selective"],
                category: "FileLab"
            ),
            StudioCatalogEntry(
                id: "dev-utils",
                title: "Text & Dev Utils",
                subtitle: "Offline JSON, Base64, URL, JWT & Timestamp tools",
                keywords: ["json", "base64", "jwt", "uuid", "epoch", "decode"],
                category: "FileLab"
            ),
            StudioCatalogEntry(
                id: "photos-hygiene",
                title: "Photos Deep Hygiene",
                subtitle: "Detect blurry shots, dark pocket photos, and old screenshots",
                keywords: ["blurry", "pocket", "screenshots", "out of focus"],
                category: "Cleaner"
            ),
            StudioCatalogEntry(
                id: "scrub",
                title: "Clean Metadata",
                subtitle: "Strip GPS location and camera serials into verified copies",
                keywords: ["gps", "location", "exif", "privacy", "strip"],
                category: "Metadata"
            ),
        ]
        let index = StudioCatalogSearchIndex(entries: entries)

        #expect(index.search("excel").first == "extract-tables")
        #expect(index.search("bookmark").first == "outline-editor")
        #expect(index.search("leica").first == "watermark-frame")
        #expect(index.search("unzip").first == "archive-peek")
        #expect(index.search("jwt").first == "dev-utils")
        #expect(index.search("blurry").first == "photos-hygiene")
        #expect(index.search("gps").first == "scrub")

        // Subsequence fuzzy queries on title and keywords.
        #expect(index.search("xtbl").first == "extract-tables")
        #expect(index.search("sprdsht").first == "extract-tables")
    }

    @Test func zeroMatchesAndDeterministicTieBreaking() {
        let first = StudioCatalogEntry(id: "alpha", title: "Alpha Tool", keywords: ["common"], category: "General")
        let second = StudioCatalogEntry(id: "beta", title: "Beta Tool", keywords: ["common"], category: "General")
        let index = StudioCatalogSearchIndex(entries: [first, second])

        #expect(index.search("common") == ["alpha", "beta"])
        #expect(index.search("zzzz").isEmpty)
        #expect(index.search("xylophone").isEmpty)
        #expect(index.search("!!!").isEmpty)
        #expect(!index.matches(id: "alpha", query: "zzzz"))
        #expect(StudioCatalogSearchIndex.score(entry: first, queryTokens: [], fullQuery: "   ") == 0)
    }

    @Test func entryEqualityAndHashingDependOnPublicFields() {
        let a = StudioCatalogEntry(
            id: "x",
            title: "Extract Tables",
            subtitle: "CSV export",
            keywords: ["excel"],
            category: "PDF"
        )
        let b = StudioCatalogEntry(
            id: "x",
            title: "Extract Tables",
            subtitle: "CSV export",
            keywords: ["excel"],
            category: "PDF"
        )
        let c = StudioCatalogEntry(
            id: "y",
            title: "Extract Tables",
            subtitle: "CSV export",
            keywords: ["excel"],
            category: "PDF"
        )

        #expect(a == b)
        #expect(a != c)
        #expect(Set([a, b, c]).count == 2)
    }
}
