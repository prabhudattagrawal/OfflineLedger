import Foundation

/// Repairs one profile's rows after data from two devices has been combined.
///
/// Every device must reach the same result on its own, so winners depend only
/// on the rows themselves. Merging duplicates keeps `updatedAt` unchanged: a
/// newer edit made on another device must still win when it arrives.
enum LedgerStateReconciler {
    typealias Tables = [String: [[String: Any]]]

    static func reconcile(_ input: Tables, now: Date = .now) -> Tables {
        var state = input
        let stamp = LedgerDate.timestampString(from: now)
        mergeCategories(&state, stamp: stamp)
        if restoreReferencedRows(&state, stamp: stamp) {
            // A restored category can have the same name as another one.
            mergeCategories(&state, stamp: stamp)
        }
        mergeBudgets(&state, stamp: stamp)
        return state
    }

    /// Type plus case-insensitive name: unique among a profile's categories.
    static func categoryKey(_ row: [String: Any]) -> String? {
        guard let type = row["type"] as? String,
              let name = row["name"] as? String else { return nil }
        return type + "\u{0}" + name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Month plus category: unique among a profile's budgets.
    static func budgetKey(_ row: [String: Any]) -> String {
        text(row, "period") + "\u{0}" + text(row, "categoryId")
    }

    // MARK: - Duplicates

    private static func mergeCategories(_ state: inout Tables, stamp: String) {
        var categories = state["categories"] ?? []
        var winners: [String: Int] = [:]
        for index in categories.indices where !LedgerStateValidator.isTombstone(categories[index]) {
            guard let key = categoryKey(categories[index]) else { continue }
            if let current = winners[key],
               !precedes(text(categories[index], "id"), text(categories[current], "id")) { continue }
            winners[key] = index
        }

        var replacements: [String: (id: String, name: String)] = [:]
        for index in categories.indices {
            guard let key = categoryKey(categories[index]), let winner = winners[key], winner != index else { continue }
            // Deleted categories are included, so an entry that still points to
            // an already merged duplicate moves to the one that was kept.
            replacements[text(categories[index], "id")] =
                (text(categories[winner], "id"), text(categories[winner], "name"))
            guard !LedgerStateValidator.isTombstone(categories[index]) else { continue }
            if isTrue(categories[winner]["archived"]), !isTrue(categories[index]["archived"]) {
                categories[winner]["archived"] = false
                categories[winner]["updatedAt"] = stamp
            }
            categories[index]["deletedAt"] = stamp
        }
        guard !replacements.isEmpty else { return }
        state["categories"] = categories

        for table in ["transactions", "categoryRules", "budgets", "recurring"] {
            state[table] = (state[table] ?? []).map { row in
                guard let replacement = replacements[text(row, "categoryId")] else { return row }
                var updated = row
                updated["categoryId"] = replacement.id
                if table == "transactions" { updated["category"] = replacement.name }
                return updated
            }
        }
    }

    /// Starter categories have the same ID on every device, so prefer those.
    private static func precedes(_ lhs: String, _ rhs: String) -> Bool {
        let lhsStarter = lhs.hasPrefix("default-")
        let rhsStarter = rhs.hasPrefix("default-")
        return lhsStarter == rhsStarter ? lhs < rhs : lhsStarter
    }

    /// Keeps the most recently changed budget for each month and category.
    private static func mergeBudgets(_ state: inout Tables, stamp: String) {
        var budgets = state["budgets"] ?? []
        let live = budgets.indices.filter { !LedgerStateValidator.isTombstone(budgets[$0]) }
        for (_, group) in Dictionary(grouping: live, by: { budgetKey(budgets[$0]) }) where group.count > 1 {
            let ranked = group.sorted { lhs, rhs in
                let left = LedgerDate.timestamp(from: text(budgets[lhs], "updatedAt")) ?? .distantPast
                let right = LedgerDate.timestamp(from: text(budgets[rhs], "updatedAt")) ?? .distantPast
                if left != right { return left > right }
                return text(budgets[lhs], "id") < text(budgets[rhs], "id")
            }
            for index in ranked.dropFirst() { budgets[index]["deletedAt"] = stamp }
        }
        state["budgets"] = budgets
    }

    // MARK: - Deleted rows that are still needed

    /// One device can delete an account, loan, or category while another adds a
    /// record that uses it. The record is kept, so what it points to comes back.
    private static func restoreReferencedRows(_ state: inout Tables, stamp: String) -> Bool {
        var restored = false

        func references(_ sources: [(table: String, field: String)]) -> Set<String> {
            var ids = Set<String>()
            for source in sources {
                for row in state[source.table] ?? [] where !LedgerStateValidator.isTombstone(row) {
                    ids.insert(text(row, source.field))
                }
            }
            return ids
        }
        func restore(_ table: String, _ ids: Set<String>) {
            state[table] = (state[table] ?? []).map { row in
                guard LedgerStateValidator.isTombstone(row), ids.contains(text(row, "id")) else { return row }
                restored = true
                var live = row
                live["deletedAt"] = NSNull()
                live["updatedAt"] = stamp
                return live
            }
        }

        // Loans first: a restored loan can need its account.
        restore("emis", references([("transactions", "loanId")]))
        restore("accounts", references([
            ("transactions", "accountId"), ("transactions", "transferToAccountId"),
            ("emis", "accountId"), ("investments", "accountId"), ("recurring", "accountId"),
        ]))
        restore("categories", references([
            ("transactions", "categoryId"), ("categoryRules", "categoryId"),
            ("budgets", "categoryId"), ("recurring", "categoryId"),
        ]))
        return restored
    }

    // MARK: - Values

    private static func text(_ row: [String: Any], _ key: String) -> String {
        LedgerStateValidator.stringValue(row[key]) ?? ""
    }

    private static func isTrue(_ value: Any?) -> Bool {
        (try? LedgerValue.bool(value)) ?? false
    }
}
