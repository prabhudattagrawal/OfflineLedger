import CoreGraphics
import CoreText
import Foundation
import PDFKit

private var failures = 0

private func check(_ condition: Bool, _ message: String) {
    if condition {
        print("PASS: \(message)")
    } else {
        failures += 1
        print("FAIL: \(message)")
    }
}

private func makePDF(pageCount: Int) -> Data {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 300, height: 400)
    guard let consumer = CGDataConsumer(data: data as CFMutableData),
          let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
    for _ in 0..<pageCount {
        context.beginPDFPage(nil)
        context.endPDFPage()
    }
    context.closePDF()
    return data as Data
}

private func makeTextPDF(_ text: String) -> Data {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    guard let consumer = CGDataConsumer(data: data as CFMutableData),
          let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
    context.beginPDFPage(nil)
    let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    context.textPosition = CGPoint(x: 24, y: 720)
    CTLineDraw(line, context)
    context.endPDFPage()
    context.closePDF()
    return data as Data
}

private func errorMessage(_ body: () async throws -> Void) async -> String? {
    do {
        try await body()
        return nil
    } catch {
        return error.localizedDescription
    }
}

@main
struct ReceiptEdgeTests {
    static func main() async {
        // normalizedAmount
        check(ReceiptFieldParser.normalizedAmount(" 1,299.00 ") == "1299.00", "normalizedAmount strips spaces and thousands separators")
        check(ReceiptFieldParser.normalizedAmount("₹799.00") == "799.00", "normalizedAmount accepts rupee symbol")
        check(ReceiptFieldParser.normalizedAmount("INR 2,788.98") == "2788.98", "normalizedAmount accepts currency code")
        check(ReceiptFieldParser.normalizedAmount("") == nil, "normalizedAmount rejects empty input")
        check(ReceiptFieldParser.normalizedAmount("   ") == nil, "normalizedAmount rejects whitespace")
        check(ReceiptFieldParser.normalizedAmount("-50.00") == nil, "normalizedAmount rejects negative amount")
        check(ReceiptFieldParser.normalizedAmount("abc") == nil, "normalizedAmount rejects non-numeric input")
        check(ReceiptFieldParser.normalizedAmount("0.00") == nil, "normalizedAmount rejects zero")
        check(ReceiptFieldParser.normalizedAmount("12.3.4") == nil, "normalizedAmount rejects multiple decimal points")
        check(ReceiptFieldParser.normalizedAmount("1" + String(repeating: "0", count: 400)) == nil, "normalizedAmount rejects non-finite overflow")

        // Date validation and parsing
        check(ReceiptFieldParser.isISODate("2024-02-29"), "isISODate accepts leap day")
        check(!ReceiptFieldParser.isISODate("2026-02-29"), "isISODate rejects non-leap day")
        check(!ReceiptFieldParser.isISODate("2026-13-01"), "isISODate rejects month 13")
        check(!ReceiptFieldParser.isISODate("2026-2-3"), "isISODate rejects unpadded date")
        check(!ReceiptFieldParser.isISODate(""), "isISODate rejects empty string")
        check(!ReceiptFieldParser.isISODate("2026-12-17 "), "isISODate rejects trailing space")
        check(ReceiptFieldParser.isISODate("2026-12-17"), "isISODate accepts valid ISO date")
        check(ReceiptFieldParser.parseReceiptDate("27.09.2019") == "2019-09-27", "parseReceiptDate parses dd.MM.yyyy")
        check(ReceiptFieldParser.parseReceiptDate("2026-12-17") == "2026-12-17", "parseReceiptDate accepts ISO date")
        check(ReceiptFieldParser.parseReceiptDate("31/02/2024") == nil, "parseReceiptDate rejects impossible date")
        check(ReceiptFieldParser.parseReceiptDate("12/17/2026") == "2026-12-17", "parseReceiptDate falls back to MM/dd/yyyy")
        check(ReceiptFieldParser.parseReceiptDate("01/02/26") == "2026-02-01", "a two-digit year is not read as the year 26")
        let eureka = ReceiptFieldParser.applySuggestions(from: "EUREKA STORES\nHOURS 9-5\nTotal 10.00", parsedFields: [:])
        check(!eureka.containsNonINRCurrency, "words that merely contain EUR are not a currency")
        check(eureka.assumesINR, "words ending in RS do not count as a rupee marker")
        let bad = ReceiptFieldParser.applySuggestions(from: "Shop\nTotal 42.00", parsedFields: ["amount": "nan"])
        check(bad.amount != "nan", "an AI amount of nan is ignored")
        let negative = ReceiptFieldParser.applySuggestions(from: "Shop\nTotal 42.00", parsedFields: ["amount": "-5"])
        check(negative.amount != "-5", "a negative AI amount is ignored")

        // OCR suggestion fixture
        let invoiceText = """
            Amazon.in
            Tax Invoice/Bill of Supply/Cash Memo
            Order Date: 25.09.2022
            Invoice Date : 27.09.2022
            Infinity Speaker
            TOTAL: ₹1,204.93 ₹7,899.00
            """
        let parsed = ReceiptFieldParser.applySuggestions(
            from: invoiceText,
            parsedFields: ["merchant": "Amazon.in"]
        )
        check(parsed.merchant == "Amazon.in", "applySuggestions keeps parsed merchant")
        check(parsed.date == "2022-09-27", "applySuggestions prefers invoice date")
        check(parsed.amount == "7899.00", "applySuggestions takes final total amount")
        check(parsed.description == "Infinity Speaker", "applySuggestions fills a description from detail lines")
        check(!parsed.containsNonINRCurrency && !parsed.assumesINR, "applySuggestions recognizes rupee marker")

        let hints = ReceiptHints(
            moneyAmounts: ["100.00"],
            dates: ["2020-01-02"],
            currencies: ["INR"],
            tableTotals: ["250.00"]
        )
        let hinted = ReceiptFieldParser.applySuggestions(
            from: "Corner Store\nThank you",
            parsedFields: [:],
            hints: hints
        )
        check(hinted.amount == "250.00", "applySuggestions prefers detected table total")
        check(hinted.date == "2020-01-02", "applySuggestions uses detected date hint")
        check(!hinted.containsNonINRCurrency && !hinted.assumesINR, "applySuggestions honors INR currency hint")

        let foreign = ReceiptFieldParser.applySuggestions(
            from: "Coffee Shop\nTotal $12.50",
            parsedFields: ["merchant": "Coffee Shop"]
        )
        check(foreign.containsNonINRCurrency && !foreign.assumesINR, "applySuggestions flags non-INR currency")

        // AI fill-missing-only behavior and malformed output
        var complete = ReceiptFieldValues()
        complete.merchant = "Existing"
        complete.description = "Existing description"
        complete.amount = "100.00"
        complete.date = "2026-01-01"
        let beforeComplete = complete
        ReceiptFieldParser.mergeAIFields(
            ["merchant": "Other", "description": "Other description", "amount": "200.00", "date": "2025-12-31"],
            into: &complete
        )
        check(complete == beforeComplete, "mergeAIFields never overwrites existing fields")

        var missing = ReceiptFieldValues()
        ReceiptFieldParser.mergeAIFields(
            ["merchant": "Shop", "description": "Item", "amount": "₹1,299.00", "date": "27.09.2019"],
            into: &missing
        )
        check(missing.merchant == "Shop", "mergeAIFields fills missing merchant")
        check(missing.description == "Item", "mergeAIFields fills missing description")
        check(missing.amount == "1299.00", "mergeAIFields normalizes missing amount")
        check(missing.date == "2019-09-27", "mergeAIFields parses missing date")

        var malformed = ReceiptFieldValues()
        ReceiptFieldParser.mergeAIFields(
            ["merchant": "  ", "description": "...", "amount": "not-a-number", "date": "2026-02-29"],
            into: &malformed
        )
        check(malformed.merchant.isEmpty, "mergeAIFields ignores blank merchant")
        check(malformed.description == "...", "mergeAIFields accepts nonempty description")
        check(malformed.amount.isEmpty, "mergeAIFields rejects malformed AI amount")
        check(malformed.date.isEmpty, "mergeAIFields rejects malformed AI date")

        var unavailable = ReceiptFieldValues()
        ReceiptFieldParser.mergeAIFields([:], into: &unavailable)
        check(unavailable == ReceiptFieldValues(), "mergeAIFields leaves fields unchanged when AI returns nothing")

        check(!ReceiptFieldParser.needsAIFields(beforeComplete), "needsAIFields is false when all fields are present")
        var missingAmount = beforeComplete
        missingAmount.amount = ""
        check(ReceiptFieldParser.needsAIFields(missingAmount), "needsAIFields detects a missing amount")

        // OCR edge cases and fast failure paths
        let corruptPDF = await errorMessage {
            _ = try await ReceiptOCR.read(data: Data(), isPDF: true, maximumPDFPages: 3, engine: .vision)
        }
        check(corruptPDF == "This PDF could not be opened.", "ReceiptOCR rejects invalid PDF data")

        let corruptImage = await errorMessage {
            _ = try await ReceiptOCR.read(data: Data(), isPDF: false, maximumPDFPages: 3, engine: .vision)
        }
        check(corruptImage == "This image format could not be opened.", "ReceiptOCR rejects invalid image data")

        let tooManyPages = await errorMessage {
            _ = try await ReceiptOCR.read(data: makePDF(pageCount: 4), isPDF: true, maximumPDFPages: 3, engine: .vision)
        }
        check(tooManyPages == "Receipt PDFs may contain at most 3 pages.", "ReceiptOCR rejects PDFs over the page limit")

        let fastStart = Date()
        let textPDF = makeTextPDF("Tax Invoice Order Date 27.09.2019 Invoice Value 1299.00 Sold by Example Store")
        let textResult = try? await ReceiptOCR.read(data: textPDF, isPDF: true, maximumPDFPages: 3, engine: .vision)
        let fastElapsed = Date().timeIntervalSince(fastStart)
        check(textResult?.engines == ["PDF text layer"], "ReceiptOCR uses an embedded PDF text layer first")
        check(textResult?.text.contains("Tax Invoice") == true, "ReceiptOCR returns embedded PDF text")
        check(fastElapsed < 5, "ReceiptOCR embedded-text path returns promptly")

        if failures > 0 {
            print("FAILED: \(failures) check(s)")
            exit(1)
        }
        print("All receipt edge tests passed.")
    }
}
