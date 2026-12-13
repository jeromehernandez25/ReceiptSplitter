//
//  ReceiptParser.swift
//  ReceiptSplitter
//
//  Turns the lines of text read from a receipt photo into items, subtotal,
//  tax, tip and total. Pure Swift (Foundation only) so it can be unit tested
//  without a camera or the Vision framework.
//

import Foundation

// Result of parsing one receipt. Every field is optional/empty when it
// couldn't be found, so the user can fill it in on the review screen.
struct ParsedReceipt: Equatable {
    struct Item: Identifiable, Equatable {
        var id = UUID()
        var name: String
        var price: Double

        static func == (lhs: Item, rhs: Item) -> Bool {
            lhs.name == rhs.name && lhs.price == rhs.price
        }
    }

    var merchant: String?
    var items: [Item] = []
    var subtotal: Double?      // only set when the receipt prints one
    var tax: Double?
    var tip: Double?
    var total: Double?

    // Sum of the item prices that were found
    var itemsSum: Double { items.reduce(0) { $0 + $1.price } }
}

enum ReceiptParser {

    // What a single line of the receipt represents
    private enum LineKind {
        case subtotal, tax, tip, total, ignored, other
    }

    // MARK: - Public entry point

    /// Parse receipt lines, ordered top to bottom as printed.
    static func parse(lines rawLines: [String]) -> ParsedReceipt {
        var result = ParsedReceipt()
        let lines = rawLines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var pendingName: String?      // a text-only line waiting for a price on the next line
        var reachedSummary = false     // true once subtotal/tax/total appear: no more items after that
        var foundTotal = false
        var taxSum = 0.0, foundTax = false
        var tipSum = 0.0, foundTip = false

        for (index, line) in lines.enumerated() {
            let kind = classify(line)
            let amount = trailingAmount(in: line)

            // Merchant name: first line near the top with real words and no price
            if result.merchant == nil, index < 4, amount == nil, kind == .other, looksLikeName(line) {
                result.merchant = line
                continue
            }

            switch kind {
            case .subtotal:
                reachedSummary = true
                pendingName = nil
                if let amount { result.subtotal = amount }

            case .tax:
                reachedSummary = true
                pendingName = nil
                // Some receipts list several taxes (state + city): add them up.
                // Ignore tax lines that appear after the total (e.g. "Tax included" footers).
                if let amount, !foundTotal {
                    taxSum += amount
                    foundTax = true
                }

            case .tip:
                pendingName = nil
                guard let amount else { break }
                let lower = line.lowercased()
                // "Suggested tip 18% ..." lines are a guide, not a charge
                if lower.contains("suggest") || lower.contains("guide") { break }
                // After the total, percentage rows are the tip guide too
                if foundTotal && lower.contains("%") { break }
                if foundTotal {
                    // A tip written in after the total (signed copy) replaces any earlier tip
                    tipSum = amount
                } else {
                    tipSum += amount
                }
                foundTip = true

            case .total:
                reachedSummary = true
                pendingName = nil
                guard let amount else { break }
                // Keep the first total, unless a tip was added after it (then the later total includes the tip)
                if !foundTotal || foundTip {
                    result.total = amount
                }
                foundTotal = true

            case .ignored:
                pendingName = nil

            case .other:
                guard !reachedSummary else { continue }
                let name = itemName(from: line)
                if let amount {
                    if !name.isEmpty {
                        result.items.append(.init(name: name, price: amount))
                        pendingName = nil
                    } else if let pending = pendingName {
                        // Price was read on its own line right after the item name
                        result.items.append(.init(name: pending, price: amount))
                        pendingName = nil
                    }
                } else if looksLikeName(line) {
                    pendingName = name.isEmpty ? line : name
                }
            }
        }

        if foundTax { result.tax = round2(taxSum) }
        if foundTip { result.tip = round2(tipSum) }

        return result
    }

    // MARK: - Line classification

    private static func classify(_ line: String) -> LineKind {
        let lower = line.lowercased()
        let compact = lower.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")

        // Payment / loyalty lines that carry an amount but aren't part of the bill
        let ignoredWords = [
            "change", "cash", "visa", "mastercard", "amex", "discover", "debit", "credit",
            "tender", "tendered", "payment", "auth", "approval", "account", "acct",
            "points", "rewards", "card",
        ]
        let ignoredPhrases = [
            "master card", "balance forward", "you saved", "savings total",
            "items sold", "item count", "# of items",
        ]

        if compact.contains("subtotal") || compact.contains("subtl") || lower.contains("food total")
            || lower.contains("merchandise total") || lower.contains("net total") {
            return .subtotal
        }
        if containsWord(lower, anyOf: ["tax", "hst", "gst", "pst", "vat"]) {
            return .tax
        }
        if containsWord(lower, anyOf: ["tip", "gratuity", "grat"]) || lower.contains("service charge")
            || lower.contains("svc chg") || lower.contains("serv chg") {
            return .tip
        }
        if containsWord(lower, anyOf: ignoredWords) || ignoredPhrases.contains(where: { lower.contains($0) }) {
            return .ignored
        }
        if lower.contains("total") || lower.contains("amount due") || lower.contains("balance due")
            || lower.contains("amt due") || containsWord(lower, anyOf: ["due", "balance"]) {
            return .total
        }
        return .other
    }

    // MARK: - Amounts

    // Matches a money amount at the end of the line, optionally followed by a
    // one or two letter tax flag (e.g. "4.99 T", "4.99 F", "4.99 N")
    private static let trailingAmountRegex = try! NSRegularExpression(
        pattern: #"(\(?-?\s?\$?\s?(?:\d{1,3}(?:,\d{3})+|\d+)[.,]\d{2}\)?-?)\s*[A-Za-z]{0,2}\s*$"#
    )

    /// The money amount printed at the end of a line, if any. Negative for discounts.
    static func trailingAmount(in line: String) -> Double? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = trailingAmountRegex.firstMatch(in: line, range: range),
              let r = Range(match.range(at: 1), in: line) else { return nil }
        var token = String(line[r])
        let negative = token.contains("-") || token.hasPrefix("(")
        token.removeAll { "()$- ".contains($0) }

        // "1,234.56" -> "1234.56", "12,50" (comma decimal) -> "12.50"
        if let lastSep = token.lastIndex(where: { $0 == "," || $0 == "." }) {
            let whole = token[..<lastSep].filter { $0.isNumber }
            let cents = token[token.index(after: lastSep)...]
            token = whole + "." + cents
        }
        guard let value = Double(token) else { return nil }
        return negative ? -value : value
    }

    // MARK: - Names

    /// Strip the trailing price (and tax flag) and any leading item codes from a line.
    private static func itemName(from line: String) -> String {
        let range = NSRange(line.startIndex..., in: line)
        var name = line
        if let match = trailingAmountRegex.firstMatch(in: line, range: range),
           let r = Range(match.range, in: line) {
            name = String(line[..<r.lowerBound])
        }
        // Drop long SKU/UPC numbers (6+ digits) that stores print next to names
        name = name.replacingOccurrences(of: #"\b\d{6,}\b"#, with: "", options: .regularExpression)
        // Drop leftover separators like "....." or "@" between name and price
        name = name.replacingOccurrences(of: #"[.\s@$]+$"#, with: "", options: .regularExpression)
        name = name.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        name = name.trimmingCharacters(in: .whitespaces)
        return looksLikeName(name) ? name : ""
    }

    /// True when the text has at least two letters (so it's a word, not just digits/punctuation)
    private static func looksLikeName(_ text: String) -> Bool {
        text.filter { $0.isLetter }.count >= 2
    }

    /// Whole-word match, so "tip" doesn't match "multiple" and "tax" doesn't match "taxi"
    private static func containsWord(_ text: String, anyOf words: [String]) -> Bool {
        let tokens = text.split(whereSeparator: { !$0.isLetter })
        return tokens.contains { words.contains(String($0)) }
    }

    private static func round2(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }
}
