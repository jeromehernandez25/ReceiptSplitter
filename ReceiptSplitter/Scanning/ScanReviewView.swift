//
//  ScanReviewView.swift
//  ReceiptSplitter
//
//  Shown after a receipt is scanned or picked from Photos. Reads the text,
//  shows what was found so mistakes can be fixed, then adds it to the receipt.
//

import SwiftUI

// The images to read, wrapped so they can drive .sheet(item:)
struct ScanSession: Identifiable {
    let id = UUID()
    let images: [UIImage]
}

struct ScanReviewView: View {
    let images: [UIImage]
    @Binding var receipt: Receipt
    @Environment(\.dismiss) private var dismiss

    private enum Phase { case reading, review, failed(String) }
    @State private var phase: Phase = .reading

    // Editable copy of what the parser found
    @State private var merchant: String = ""
    @State private var items: [ParsedReceipt.Item] = []
    @State private var printedSubtotal: Double?
    @State private var tax: Double = 0
    @State private var tip: Double = 0
    @State private var total: Double?
    @State private var replaceExistingItems = false

    private var itemsSum: Double { items.reduce(0) { $0 + $1.price } }
    private var computedTotal: Double { itemsSum + tax + tip }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Review Scan")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add to Receipt", action: apply)
                            .disabled(!isReviewing)
                    }
                }
        }
        .task { await readReceipt() }
    }

    private var isReviewing: Bool {
        if case .review = phase { return true }
        return false
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .reading:
            VStack(spacing: 12) {
                ProgressView()
                Text("Reading receipt…").foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .failed(let message):
            ContentUnavailableView("Couldn't read receipt",
                                   systemImage: "doc.text.magnifyingglass",
                                   description: Text(message))

        case .review:
            reviewForm
        }
    }

    private var reviewForm: some View {
        Form {
            Section {
                TextField("Receipt name", text: $merchant)
            } header: {
                Text("Name")
            } footer: {
                Text("Check the items and amounts below, fix anything that was misread, then tap Add to Receipt. You'll assign people afterwards.")
            }

            Section("Items (\(items.count))") {
                ForEach($items) { $item in
                    HStack {
                        TextField("Item", text: $item.name)
                        TextField("0.00", value: $item.price, format: .number.precision(.fractionLength(2)))
                            .keyboardType(.numbersAndPunctuation)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 90)
                    }
                }
                .onDelete { items.remove(atOffsets: $0) }

                Button {
                    items.append(.init(name: "", price: 0))
                } label: {
                    Label("Add Missing Item", systemImage: "plus.circle")
                }
            }

            Section {
                amountRow("Items add up to", value: itemsSum)
                if let printedSubtotal {
                    amountRow("Subtotal on receipt", value: printedSubtotal)
                }
                currencyField("Tax", value: $tax)
                currencyField("Tip / Gratuity", value: $tip)
                HStack {
                    Text("Total on receipt")
                    Spacer()
                    TextField("None found", value: $total, format: .currency(code: "USD"))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(minWidth: 100)
                }
            } header: {
                Text("Totals")
            } footer: {
                totalsWarning
            }

            if !receipt.items.isEmpty {
                Section {
                    Toggle("Replace the \(receipt.items.count) existing item(s)", isOn: $replaceExistingItems)
                }
            }
        }
    }

    // Point out when the numbers don't add up, so the user knows to look for a misread line
    @ViewBuilder
    private var totalsWarning: some View {
        if let printedSubtotal, !sameAmount(printedSubtotal, itemsSum) {
            Label("Items add up to \(money(itemsSum)) but the receipt's subtotal is \(money(printedSubtotal)). An item may be missing or misread.",
                  systemImage: "exclamationmark.triangle")
                .foregroundColor(.orange)
        } else if let total, !sameAmount(total, computedTotal) {
            VStack(alignment: .leading, spacing: 6) {
                Label("Items + tax + tip = \(money(computedTotal)), but the receipt total is \(money(total)).",
                      systemImage: "exclamationmark.triangle")
                    .foregroundColor(.orange)
                let difference = total - itemsSum - tax
                if difference > 0 {
                    Button("Set tip to \(money(difference))") { tip = round2(difference) }
                }
            }
        } else if total != nil {
            Label("Everything adds up.", systemImage: "checkmark.circle")
                .foregroundColor(.green)
        }
    }

    private func amountRow(_ label: String, value: Double) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(money(value)).foregroundColor(.secondary)
        }
    }

    private func currencyField(_ label: String, value: Binding<Double>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("0.00", value: value, format: .currency(code: "USD"))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(minWidth: 100)
        }
    }

    // MARK: - Actions

    private func readReceipt() async {
        guard case .reading = phase else { return }
        do {
            let lines = try await ReceiptTextRecognizer.recognizeLines(in: images)
            let parsed = ReceiptParser.parse(lines: lines)
            guard !lines.isEmpty else {
                phase = .failed("No text was found. Try again with the whole receipt in view and good lighting.")
                return
            }
            merchant = receipt.title.isEmpty ? (parsed.merchant ?? "") : receipt.title
            items = parsed.items
            printedSubtotal = parsed.subtotal
            tax = parsed.tax ?? receipt.tax
            tip = parsed.tip ?? receipt.tip
            total = parsed.total
            phase = .review
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func apply() {
        let newItems = items
            .filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty || $0.price != 0 }
            .map { ReceiptItem(name: $0.name.isEmpty ? "Item" : $0.name, price: $0.price) }

        if replaceExistingItems {
            receipt.items = newItems
        } else {
            receipt.items += newItems
        }
        if !merchant.isEmpty { receipt.title = merchant }
        receipt.tax = tax
        receipt.tip = tip
        receipt.printedTotal = total
        dismiss()
    }

    // MARK: - Helpers

    private func sameAmount(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.005 }
    private func round2(_ value: Double) -> Double { (value * 100).rounded() / 100 }
    private func money(_ value: Double) -> String { value.formatted(.currency(code: "USD")) }
}
