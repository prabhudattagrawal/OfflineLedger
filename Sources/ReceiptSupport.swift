import CoreGraphics
import Foundation
import FoundationModels
import ImageIO
import PDFKit
import Vision

enum ReceiptCaptureError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        if case let .message(text) = self { return text }
        return "Could not read this receipt."
    }
}

struct ReceiptHints: Sendable {
    var moneyAmounts: [String] = []
    var dates: [String] = []
    var currencies: [String] = []
    var tableTotals: [String] = []

    mutating func merge(_ other: ReceiptHints) {
        for value in other.moneyAmounts where !moneyAmounts.contains(value) {
            moneyAmounts.append(value)
        }
        for value in other.dates where !dates.contains(value) {
            dates.append(value)
        }
        for value in other.currencies where !currencies.contains(value) {
            currencies.append(value)
        }
        tableTotals.append(contentsOf: other.tableTotals)
    }
}

struct ReceiptRecognition: Sendable {
    let text: String
    let engines: [String]
    let hints: ReceiptHints
}

enum ReceiptEngine: Sendable {
    case vision
    case tesseract

    var label: String {
        switch self {
        case .vision: return "Apple Vision"
        case .tesseract: return "Tesseract"
        }
    }
}

enum ReceiptOCR {
    static var tesseractAvailable: Bool {
        tesseractExecutable() != nil && tesseractDataDirectory() != nil
    }

    static func read(data: Data, isPDF: Bool, maximumPDFPages: Int,
                     engine: ReceiptEngine) async throws -> ReceiptRecognition {
        if engine == .tesseract, !tesseractAvailable {
            throw ReceiptCaptureError.message("Tesseract OCR is not available in this build.")
        }
        var pageText: [String] = []
        var hints = ReceiptHints()
        if isPDF {
            guard let document = PDFDocument(data: data), document.pageCount > 0 else {
                throw ReceiptCaptureError.message("This PDF could not be opened.")
            }
            guard document.pageCount <= maximumPDFPages else {
                throw ReceiptCaptureError.message("Receipt PDFs may contain at most 3 pages.")
            }
            if engine == .vision, let embedded = embeddedPDFText(in: document) {
                return ReceiptRecognition(
                    text: embedded,
                    engines: ["PDF text layer"],
                    hints: hints
                )
            }
            for index in 0..<document.pageCount {
                #if os(macOS)
                guard let page = document.page(at: index),
                      let image = page.thumbnail(of: CGSize(width: 2200, height: 3000), for: .cropBox)
                        .cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    throw ReceiptCaptureError.message("A PDF page could not be rendered.")
                }
                if engine == .vision {
                    let pageResult = try await visionText(from: image)
                    pageText.append(pageResult.text)
                    hints.merge(pageResult.hints)
                } else {
                    pageText.append(try await text(from: image, engine: engine))
                }
                #else
                throw ReceiptCaptureError.message("PDF page rendering not available on iOS.")
                #endif
            }
        } else {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetCount(source) > 0,
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 3000,
                  ] as CFDictionary) else {
                throw ReceiptCaptureError.message("This image format could not be opened.")
            }
            if engine == .vision {
                let pageResult = try await visionText(from: image)
                pageText.append(pageResult.text)
                hints.merge(pageResult.hints)
            } else {
                pageText.append(try await text(from: image, engine: engine))
            }
        }
        let result = pageText.joined(separator: "\n\n")
        guard !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ReceiptCaptureError.message("No readable text was found. Try retrying with Tesseract, another image, or enter the transaction manually.")
        }
        return ReceiptRecognition(text: result, engines: [engine.label], hints: hints)
    }

    private static func embeddedPDFText(in document: PDFDocument) -> String? {
        guard let text = document.string else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let meaningful = trimmed.unicodeScalars.filter {
            !CharacterSet.whitespacesAndNewlines.contains($0)
        }.count
        return meaningful >= 40 ? trimmed : nil
    }

    private static func text(from image: CGImage, engine: ReceiptEngine) async throws -> String {
        switch engine {
        case .vision:
            return try await visionText(from: image).text
        case .tesseract:
            guard let text = tesseractText(from: image) else {
                throw ReceiptCaptureError.message("Tesseract could not read this page.")
            }
            return text
        }
    }

    private static func visionText(from image: CGImage) async throws -> (text: String, hints: ReceiptHints) {
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.recognitionLanguages = [Locale.Language(identifier: "en-US")]
        request.textRecognitionOptions.useLanguageCorrection = true
        request.textRecognitionOptions.automaticallyDetectLanguage = false
        let observations = try await request.perform(on: image)
        var transcript: [String] = []
        var hints = ReceiptHints()
        for observation in observations {
            let document = observation.document
            transcript.append(document.text.transcript)
            var containers = [document.text]
            containers.append(contentsOf: document.paragraphs)
            for container in containers {
                for detected in container.detectedData {
                    switch detected.match.details {
                    case .moneyAmount(let money):
                        let amount = NSDecimalNumber(decimal: money.amount).doubleValue
                        if amount.isFinite, amount > 0 {
                            let formatted = String(format: "%.2f", amount)
                            if !hints.moneyAmounts.contains(formatted) {
                                hints.moneyAmounts.append(formatted)
                            }
                        }
                        let code = money.currency.identifier
                        if !code.isEmpty, !hints.currencies.contains(code) {
                            hints.currencies.append(code)
                        }
                    case .calendarEvent(let event):
                        if let start = event.startDate {
                            let formatted = ReceiptFieldParser.isoDateString(start)
                            if !hints.dates.contains(formatted) {
                                hints.dates.append(formatted)
                            }
                        }
                    default:
                        break
                    }
                }
            }
            for table in document.tables {
                for row in table.rows {
                    let joined = row.map {
                        $0.content.text.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                    }.joined(separator: " ")
                    let lower = joined.lowercased()
                    guard lower.contains("total") || lower.contains("invoice value")
                        || lower.contains("amount payable") || lower.contains("net payable") else { continue }
                    guard !lower.contains("subtotal") && !lower.contains("sub total")
                        && !lower.contains("tax total") else { continue }
                    if let amount = lastAmount(in: joined) {
                        hints.tableTotals.append(amount)
                    }
                }
            }
        }
        return (transcript.joined(separator: "\n"), hints)
    }

    private static func lastAmount(in text: String) -> String? {
        guard let regex = try? NSRegularExpression(
            pattern: #"(?<![\d.])\d[\d,]*\.\d{2}(?!\d)"#
        ) else { return nil }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard let last = matches.last, let range = Range(last.range, in: text) else { return nil }
        let raw = String(text[range]).replacingOccurrences(of: ",", with: "")
        guard let value = Double(raw), value.isFinite, value > 0 else { return nil }
        return String(format: "%.2f", value)
    }

    #if os(macOS)
    private static func tesseractText(from image: CGImage) -> String? {
        guard let executable = tesseractExecutable(), let png = pngData(from: image) else {
            return nil
        }
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = ["stdin", "stdout", "-l", "eng", "--psm", "3"]
        var environment = ProcessInfo.processInfo.environment
        if let tessdata = tesseractDataDirectory() {
            environment["TESSDATA_PREFIX"] = tessdata.path
        }
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        // Nobody reads stderr; a full pipe would stall Tesseract until the timeout.
        process.standardError = FileHandle.nullDevice
        let timeout = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInitiated))
        timeout.schedule(deadline: .now() + 25)
        timeout.setEventHandler {
            if process.isRunning { process.terminate() }
        }
        // A timer that was never resumed crashes when it is released, so start it first.
        timeout.resume()
        do {
            try process.run()
            input.fileHandleForWriting.write(png)
            try? input.fileHandleForWriting.close()
            let recognized = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            timeout.cancel()
            guard process.terminationStatus == 0,
                  let text = String(data: recognized, encoding: .utf8) else { return nil }
            return text
        } catch {
            timeout.cancel()
            if process.isRunning { process.terminate() }
            return nil
        }
    }
    #else
    private static func tesseractText(from image: CGImage) -> String? {
        return nil // Tesseract not available on iOS
    }
    #endif

    private static func pngData(from image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, "public.png" as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private static func tesseractExecutable() -> URL? {
        var candidates: [URL] = []
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("Tesseract/bin/tesseract"))
        }
        candidates.append(URL(fileURLWithPath: "/opt/homebrew/bin/tesseract"))
        candidates.append(URL(fileURLWithPath: "/usr/local/bin/tesseract"))
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private static func tesseractDataDirectory() -> URL? {
        var candidates: [URL] = []
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("Tesseract/tessdata"))
        }
        candidates.append(URL(fileURLWithPath: "/opt/homebrew/share/tessdata"))
        candidates.append(URL(fileURLWithPath: "/usr/local/share/tessdata"))
        return candidates.first {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("eng.traineddata").path)
        }
    }
}

struct ReceiptFieldValues: Equatable, Sendable {
    var merchant = ""
    var description = ""
    var amount = ""
    var date = ""
    var containsNonINRCurrency = false
    var assumesINR = false
}

enum ReceiptFieldParser {
    static func applySuggestions(from text: String, parsedFields: [String: String],
                                 hints: ReceiptHints = ReceiptHints()) -> ReceiptFieldValues {
        var values = ReceiptFieldValues()
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        values.merchant = parsedFields["merchant"].flatMap { $0.isEmpty ? nil : $0 } ?? lines.first ?? ""

        let normalized = text.uppercased()
        let hintCurrencies = Set(hints.currencies.map { $0.uppercased() })
        let hasNonINRHint = hintCurrencies.contains { !$0.isEmpty && $0 != "INR" }
        // Whole words only: "EUREKA" or "OFFICERS " are not currency markers.
        values.containsNonINRCurrency = firstCapture(pattern: #"\b(USD|EUR|GBP)\b"#, in: normalized) != nil
            || text.contains("$") || text.contains("€") || text.contains("£")
            || hasNonINRHint
        values.assumesINR = !values.containsNonINRCurrency
            && firstCapture(pattern: #"\b(INR)\b"#, in: normalized) == nil
            && !normalized.contains("INR")
            && !text.contains("₹")
            && firstCapture(pattern: #"\b(RS)\b"#, in: normalized) == nil
            && !hintCurrencies.contains("INR")

        let labeledDate = firstCapture(
            pattern: #"(?i)\binvoice\s*date\b\s*[:#-]?\s*(\d{1,4}[./-]\d{1,2}[./-]\d{2,4})"#,
            in: text
        ) ?? firstCapture(
            pattern: #"(?i)\border\s*date\b\s*[:#-]?\s*(\d{1,4}[./-]\d{1,2}[./-]\d{2,4})"#,
            in: text
        )
        if let suggestedDate = parsedFields["date"], isISODate(suggestedDate) {
            values.date = suggestedDate
        } else if let dateMatch = labeledDate, let parsed = parseReceiptDate(dateMatch) {
            values.date = parsed
        } else if let hinted = hints.dates.first(where: { isISODate($0) }) {
            values.date = hinted
        }

        // normalizedAmount refuses "nan", "inf", negative and zero values.
        if let suggestedAmount = parsedFields["amount"], let clean = normalizedAmount(suggestedAmount) {
            values.amount = clean
        } else if let tableTotal = hints.tableTotals.last {
            values.amount = tableTotal
        } else if let moneyAmount = hints.moneyAmounts.last {
            values.amount = moneyAmount
        } else {
            let amounts = lines.flatMap {
                allMatches(pattern: #"\d[\d,]*\.\d{2}"#, in: $0)
                    .compactMap { Double($0.replacingOccurrences(of: ",", with: "")) }
            }
            if let amount = amounts.last, amount > 0 {
                values.amount = String(format: "%.2f", amount)
            }
        }
        if let suggestedDescription = parsedFields["description"], !suggestedDescription.isEmpty {
            values.description = suggestedDescription
        } else {
            let detailLines = lines.filter {
                let lower = $0.lowercased()
                return !lower.contains("tax invoice") && !lower.contains("bill of supply")
                    && !lower.contains("cash memo") && !lower.contains("total")
                    && !lower.contains("amount due") && !lower.contains("invoice date")
                    && !lower.contains("order date") && !$0.localizedCaseInsensitiveContains("sold by")
            }
            values.description = detailLines.first(where: { $0 != values.merchant }) ?? ""
        }
        return values
    }

    static func needsAIFields(_ values: ReceiptFieldValues) -> Bool {
        values.merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || values.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || values.amount.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !isISODate(values.date)
    }

    static func mergeAIFields(_ fields: [String: String], into values: inout ReceiptFieldValues) {
        let merchantValue = fields["merchant"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if values.merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !merchantValue.isEmpty {
            values.merchant = merchantValue
        }
        let descriptionValue = fields["description"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if values.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !descriptionValue.isEmpty {
            values.description = descriptionValue
        }
        if values.amount.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let rawAmount = fields["amount"],
           let amount = normalizedAmount(rawAmount) {
            values.amount = amount
        }
        let dateValue = fields["date"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !isISODate(values.date) {
            if isISODate(dateValue) {
                values.date = dateValue
            } else if let parsed = parseReceiptDate(dateValue) {
                values.date = parsed
            }
        }
    }

    static func normalizedAmount(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("-") else { return nil }
        let cleaned = String(trimmed.filter { $0.isNumber || $0 == "." })
        guard cleaned.filter({ $0 == "." }).count <= 1,
              let value = Double(cleaned), value.isFinite, value > 0 else { return nil }
        return String(format: "%.2f", value)
    }

    static func parseReceiptDate(_ value: String) -> String? {
        for format in ["yyyy-MM-dd", "yyyy/MM/dd", "dd/MM/yyyy", "dd-MM-yyyy", "dd.MM.yyyy",
                       "MM/dd/yyyy", "dd/MM/yy", "dd-MM-yy", "dd.MM.yy", "MM/dd/yy"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_IN")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = format
            formatter.isLenient = false
            // "01/02/26" must not be read as the year 26 by a four-digit-year format.
            if let date = formatter.date(from: value),
               let year = Calendar(identifier: .gregorian).dateComponents(in: formatter.timeZone, from: date).year,
               (1990...2100).contains(year) {
                return isoDateString(date)
            }
        }
        return nil
    }

    static func isISODate(_ value: String) -> Bool {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let date = formatter.date(from: value) else { return false }
        return formatter.string(from: date) == value
    }

    static func isoDateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func firstCapture(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    private static func allMatches(pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }
}

@Generable
struct ReceiptAIFields {
    @Guide(description: "Merchant or store name exactly as printed on the receipt, or an empty string if not visible")
    var merchant: String
    @Guide(description: "Short description of the purchase, or an empty string if unclear")
    var summary: String
    @Guide(description: "Final total amount paid as digits with two decimal places and no currency symbol, or an empty string if not visible")
    var amount: String
    @Guide(description: "Purchase date in YYYY-MM-DD format exactly as printed on the receipt, or an empty string if not visible")
    var date: String
}

enum ReceiptAI {
    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    static func extractFields(from text: String) async -> [String: String] {
        guard isAvailable else { return [:] }
        let instructions = """
            You extract structured fields from OCR text of a store receipt.
            Use only text that is visibly present in the receipt text. Never guess, invent, or calculate values.
            Return an empty string for any field that is not clearly printed.
            The amount must be the final total paid, not a subtotal, tax, or line item.
            """
        let prompt = "Receipt OCR text:\n\(text)"
        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(
                to: prompt,
                generating: ReceiptAIFields.self,
                options: GenerationOptions(samplingMode: .greedy)
            )
            let content = response.content
            var fields: [String: String] = [:]
            for (key, value) in [
                ("merchant", content.merchant),
                ("description", content.summary),
                ("amount", content.amount),
                ("date", content.date),
            ] {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { fields[key] = trimmed }
            }
            return fields
        } catch {
            return [:]
        }
    }
}
