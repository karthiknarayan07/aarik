import AppCore
import Foundation
import Testing

@testable import FileLabTool

private func makeDataTableTestDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(
        path: "data-table-studio-tests-\(UUID().uuidString)",
        directoryHint: .isDirectory
    )
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func listDirectoryEntries(in directory: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(
        at: directory,
        includingPropertiesForKeys: nil,
        options: []
    ).map(\.lastPathComponent)
}

@Suite struct DataTableStudioTests {
    @Test func parseCSVHandlesRFC4180QuotesMultilineAndCRLF() {
        let csv =
            "\u{FEFF}Name,Notes,Score\r\n"
            + "\"Doe, Jane\",\"She said \"\"hello\"\"\",98.5\r\n"
            + "\"Smith, Bob\",\"Line 1\r\nLine 2\",42\r\n"

        let parsed = DataTableStudioService.parseCSV(csv)
        #expect(parsed.headers == ["Name", "Notes", "Score"])
        #expect(parsed.rows.count == 2)
        #expect(parsed.rows[0] == ["Doe, Jane", "She said \"hello\"", "98.5"])
        #expect(parsed.rows[1] == ["Smith, Bob", "Line 1\nLine 2", "42"])
    }

    @Test func parseTSVParsesTabDelimitedRows() {
        let tsv = "City\tPopulation\tCoastal\nAustin\t974447\tfalse\nSeattle\t749256\ttrue\n"
        let parsed = DataTableStudioService.parseCSV(tsv, delimiter: "\t")
        #expect(parsed.headers == ["City", "Population", "Coastal"])
        #expect(parsed.rows == [["Austin", "974447", "false"], ["Seattle", "749256", "true"]])
    }

    @Test func parseJSONHandlesArrayOfObjectsArrayOfArraysAndErrors() throws {
        let objectJSON = """
            [
                {"name": "Alice", "score": 95, "active": true},
                {"name": "Bob", "score": 82, "city": "Austin", "active": null}
            ]
            """
        let parsedObjects = try DataTableStudioService.parseJSON(Data(objectJSON.utf8))
        #expect(parsedObjects.headers == ["name", "score", "active", "city"])
        #expect(parsedObjects.rows.count == 2)
        #expect(parsedObjects.rows[0] == ["Alice", "95", "true", ""])
        #expect(parsedObjects.rows[1] == ["Bob", "82", "", "Austin"])

        let arrayJSON = """
            [["Item", "Qty"], ["Apples", 12], ["Oranges", 5]]
            """
        let parsedArrays = try DataTableStudioService.parseJSON(Data(arrayJSON.utf8))
        #expect(parsedArrays.headers == ["Item", "Qty"])
        #expect(parsedArrays.rows == [["Apples", "12"], ["Oranges", "5"]])

        #expect(throws: DataTableStudioError.invalidJSONStructure) {
            try DataTableStudioService.parseJSON(Data("{\"not\": \"an array\"}".utf8))
        }
        #expect(throws: DataTableStudioError.invalidJSONStructure) {
            try DataTableStudioService.parseJSON(Data("[{\"a\": 1}, \"bad\"]".utf8))
        }
        #expect(throws: DataTableStudioError.invalidJSONStructure) {
            try DataTableStudioService.parseJSON(Data("[not valid json".utf8))
        }
        #expect(throws: DataTableStudioError.emptyContent) {
            try DataTableStudioService.parseJSON(Data("[]".utf8))
        }
    }

    @Test func detectFormatUsesExtensionAndSampleSniffing() {
        #expect(
            DataTableStudioService.detectFormat(url: URL(filePath: "/tmp/sales.csv"), sample: "")
                == .csv
        )
        #expect(
            DataTableStudioService.detectFormat(url: URL(filePath: "/tmp/sales.tsv"), sample: "")
                == .tsv
        )
        #expect(
            DataTableStudioService.detectFormat(url: URL(filePath: "/tmp/sales.json"), sample: "")
                == .json
        )
        #expect(
            DataTableStudioService.detectFormat(
                url: URL(filePath: "/tmp/unknown.txt"),
                sample: "a\tb\tc\n1\t2\t3"
            ) == .tsv
        )
        #expect(
            DataTableStudioService.detectFormat(
                url: URL(filePath: "/tmp/unknown.txt"),
                sample: "[{\"id\": 1}]"
            ) == .json
        )
    }

    @Test func computeColumnStatsDetectsTypesAndNumericSummaries() {
        let headers = ["Amount", "Paid", "Date", "Region", "Notes"]
        let rows = [
            ["10", "true", "2026-01-15", "North", ""],
            ["20", "false", "2026-02-20", "South", "   "],
            ["", "true", "2026-03-01", "North", ""],
            ["30", "no", "2026-04-10T09:30:00Z", "West", ""],
        ]

        let stats = DataTableStudioService.computeColumnStats(headers: headers, rows: rows)
        #expect(stats.count == 5)

        let amount = stats[0]
        #expect(amount.kind == .number)
        #expect(amount.nonEmptyCount == 3)
        #expect(amount.uniqueCount == 3)
        #expect(amount.numericMin == 10)
        #expect(amount.numericMax == 30)
        #expect(amount.numericSum == 60)
        #expect(amount.numericMean == 20)

        let paid = stats[1]
        #expect(paid.kind == .boolean)
        #expect(paid.nonEmptyCount == 4)
        #expect(paid.uniqueCount == 3)
        #expect(paid.numericMin == nil)

        let date = stats[2]
        #expect(date.kind == .date)
        #expect(date.nonEmptyCount == 4)
        #expect(date.uniqueCount == 4)

        let region = stats[3]
        #expect(region.kind == .text)
        #expect(region.nonEmptyCount == 4)
        #expect(region.uniqueCount == 3)

        let notes = stats[4]
        #expect(notes.kind == .empty)
        #expect(notes.nonEmptyCount == 0)
        #expect(notes.uniqueCount == 0)
    }

    @Test func filterAndSortSupportsNumericAndCaseInsensitiveLexicographicSorting() {
        let rows = [
            ["beta", "100", "West"],
            ["Alpha", "2", "East"],
            ["gamma", "10", "East"],
            ["delta", "-5", "North"],
        ]

        let ascNumeric = DataTableStudioService.filterAndSort(
            rows: rows,
            query: "",
            sortColumn: 1,
            direction: .ascending
        )
        #expect(ascNumeric.map { $0[1] } == ["-5", "2", "10", "100"])

        let descNumeric = DataTableStudioService.filterAndSort(
            rows: rows,
            query: "",
            sortColumn: 1,
            direction: .descending
        )
        #expect(descNumeric.map { $0[1] } == ["100", "10", "2", "-5"])

        let ascText = DataTableStudioService.filterAndSort(
            rows: rows,
            query: "",
            sortColumn: 0,
            direction: .ascending
        )
        #expect(ascText.map { $0[0] } == ["Alpha", "beta", "delta", "gamma"])

        let filtered = DataTableStudioService.filterAndSort(
            rows: rows,
            query: "east",
            sortColumn: 1,
            direction: .ascending
        )
        #expect(filtered.count == 2)
        #expect(filtered.map { $0[0] } == ["Alpha", "gamma"])
    }

    @Test func renderProducesValidCSVTSVJSONAndMarkdownAndExportsCollisionFree() async throws {
        let headers = ["Name", "Amount", "Note"]
        let rows = [
            ["Doe, Jane", "12.5", "Has \"quotes\" | pipe"],
            ["Bob", "3", "Line1\nLine2"],
        ]

        let csv = DataTableStudioService.render(headers: headers, rows: rows, format: .csv)
        let roundTripCSV = DataTableStudioService.parseCSV(csv)
        #expect(roundTripCSV.headers == headers)
        #expect(roundTripCSV.rows == rows)

        let tsv = DataTableStudioService.render(headers: headers, rows: rows, format: .tsv)
        let roundTripTSV = DataTableStudioService.parseCSV(tsv, delimiter: "\t")
        #expect(roundTripTSV.headers == headers)
        #expect(roundTripTSV.rows == rows)

        let json = DataTableStudioService.render(headers: headers, rows: rows, format: .json)
        let roundTripJSON = try DataTableStudioService.parseJSON(Data(json.utf8))
        #expect(roundTripJSON.headers == ["Amount", "Name", "Note"])
        #expect(roundTripJSON.rows[0] == ["12.5", "Doe, Jane", "Has \"quotes\" | pipe"])

        let markdown = DataTableStudioService.render(headers: headers, rows: rows, format: .markdown)
        #expect(markdown.contains("| Name | Amount | Note |"))
        #expect(markdown.contains("| --- | --- | --- |"))
        #expect(markdown.contains("Has \"quotes\" \\| pipe"))
        #expect(markdown.contains("Line1<br>Line2"))

        let tempDir = try makeDataTableTestDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let firstURL = try await DataTableStudioService.writeExport(
            headers: headers,
            rows: rows,
            baseName: "report",
            format: .json,
            into: tempDir
        )
        #expect(firstURL.lastPathComponent == "report.json")
        #expect(try String(contentsOf: firstURL, encoding: .utf8) == json)

        let secondURL = try await DataTableStudioService.writeExport(
            headers: headers,
            rows: rows,
            baseName: "report",
            format: .json,
            into: tempDir
        )
        #expect(secondURL.lastPathComponent == "report-2.json")
        #expect(try String(contentsOf: secondURL, encoding: .utf8) == json)
        #expect(try String(contentsOf: firstURL, encoding: .utf8) == json)

        let allEntries = try listDirectoryEntries(in: tempDir)
        #expect(allEntries.allSatisfy { !$0.contains(".partial-") })
        #expect(Set(allEntries) == Set(["report.json", "report-2.json"]))
    }

    @Test @MainActor func modelLoadSortFilterExportRoundTripWithRecentOutputsAndRelaunchGate() async throws {
        let tempDir = try makeDataTableTestDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let csvURL = tempDir.appending(path: "metrics.csv")
        let csvContent = """
            Team,Revenue,Region
            Core,120,West
            Studio,45,East
            Cloud,950,East
            """
        try Data(csvContent.utf8).write(to: csvURL)

        let exportDir = tempDir.appending(path: "exports", directoryHint: .isDirectory)
        let suiteName = "data-table-model-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let gate = RelaunchGate()
        let recentOutputs = RecentOutputsStore(defaults: defaults)
        let model = DataTableStudioModel(relaunchGate: gate, recentOutputs: recentOutputs)

        #expect(!model.canExport)
        model.loadFile(from: csvURL)
        await model.waitForCurrentTask()

        #expect(model.error == nil)
        let doc = try #require(model.document)
        #expect(doc.fileName == "metrics.csv")
        #expect(doc.detectedFormat == .csv)
        #expect(doc.rowCount == 3)
        #expect(doc.columnCount == 3)
        #expect(doc.columnStats[1].kind == .number)
        #expect(doc.columnStats[1].numericMax == 950)
        #expect(model.canExport)

        // Sort ascending, then descending on Revenue column (index 1).
        model.toggleSort(column: 1)
        #expect(model.sortColumn == 1)
        #expect(model.sortDirection == .ascending)
        #expect(model.displayedRows.map { $0[0] } == ["Studio", "Core", "Cloud"])

        model.toggleSort(column: 1)
        #expect(model.sortDirection == .descending)
        #expect(model.displayedRows.map { $0[0] } == ["Cloud", "Core", "Studio"])

        // Filter to East region only and export as JSON.
        model.searchQuery = "east"
        #expect(model.displayedRows.map { $0[0] } == ["Cloud", "Studio"])

        model.exportFormat = .json
        model.exportFilteredOnly = true
        model.export(to: exportDir)
        await model.waitForCurrentTask()

        #expect(!gate.isBusy)
        #expect(model.error == nil)
        let exportedURL = try #require(model.lastExportURL)
        #expect(exportedURL.lastPathComponent == "metrics.json")

        let exportedData = try Data(contentsOf: exportedURL)
        let exportedTable = try DataTableStudioService.parseJSON(exportedData)
        #expect(exportedTable.rows.count == 2)
        #expect(exportedTable.rows[0].contains("Cloud"))
        #expect(exportedTable.rows[1].contains("Studio"))

        #expect(recentOutputs.entries.count == 1)
        #expect(recentOutputs.entries[0].toolID == FileLabTool().id)
        #expect(recentOutputs.entries[0].actionTitle == "Data Table Studio")
        #expect(
            recentOutputs.entries[0].outputURLs.map(\.standardizedFileURL)
                == [exportedURL.standardizedFileURL]
        )

        // Verify full export (exportFilteredOnly = false) writes collision-free metrics-2.json.
        model.exportFilteredOnly = false
        model.export(to: exportDir)
        await model.waitForCurrentTask()

        let secondURL = try #require(model.lastExportURL)
        #expect(secondURL.lastPathComponent == "metrics-2.json")
        let fullExported = try DataTableStudioService.parseJSON(try Data(contentsOf: secondURL))
        #expect(fullExported.rows.count == 3)

        let exportEntries = try listDirectoryEntries(in: exportDir)
        #expect(exportEntries.allSatisfy { !$0.contains(".partial-") })

        model.clear()
        #expect(model.document == nil)
        #expect(!model.canExport)

        await model.cancelAndWait()
    }
}
