import SwiftUI

// MARK: - Shared cross-platform helpers

extension View {
    /// Turns off keyboard auto-capitalisation where the platform supports it.
    @ViewBuilder
    func noAutocapitalization() -> some View {
        #if os(iOS)
        self.autocapitalization(.none)
        #else
        self
        #endif
    }

    /// Caps an entry field at the length ledger validation accepts.
    func limitLedgerText(_ text: Binding<String>) -> some View {
        onChange(of: text.wrappedValue, initial: true) { _, value in
            if value.count > LedgerStateValidator.maximumTextLength {
                text.wrappedValue = String(value.prefix(LedgerStateValidator.maximumTextLength))
            }
        }
    }

    /// Uses the compact navigation title on iOS; no-op on macOS.
    @ViewBuilder
    func inlineNavigationTitle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}

/// Formats a decimal amount as currency.
func ledgerMoney(_ value: Decimal, currencyCode: String = "INR") -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .currency
    formatter.currencyCode = currencyCode
    formatter.locale = currencyCode.uppercased() == "INR"
        ? Locale(identifier: "en_IN")
        : Locale(identifier: "en_US")
    formatter.minimumFractionDigits = 2
    formatter.maximumFractionDigits = 2
    return formatter.string(from: value as NSDecimalNumber) ?? "\(value)"
}

/// Parses user-entered money text, accepting digits with an optional leading
/// minus and up to two decimal places. Commas and a rupee symbol are ignored.
func ledgerParseDecimal(_ text: String) -> Decimal? {
    let cleaned = text
        .replacingOccurrences(of: ",", with: "")
        .replacingOccurrences(of: "₹", with: "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !cleaned.isEmpty,
          cleaned.range(of: #"^-?\d+(\.\d{1,2})?$"#, options: .regularExpression) != nil else {
        return nil
    }
    return Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX"))
}

/// Parses a `yyyy-MM-dd` date string in the device's local time zone.
func ledgerParseISODate(_ text: String) -> Date? {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = .current
    formatter.dateFormat = "yyyy-MM-dd"
    formatter.isLenient = false
    return formatter.date(from: text)
}

/// Shown when the local SwiftData store cannot be opened.
struct LedgerStoreUnavailableView: View {
    let onRetry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Could Not Open Ledger", systemImage: "exclamationmark.triangle")
        } description: {
            Text("OfflineLedger could not open its local data store. Try again, or restart the app. Reinstall only after backing up your data.")
        } actions: {
            Button("Try Again", action: onRetry)
        }
    }
}
