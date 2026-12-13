//
//  ReceiptDetailView.swift
//  ReceiptSplitter
//
//  Created by Jerome Hernandez on 8/21/25.
//  Show details for a single receipt including people responsible, items,
//  tax/tip, splitt settings, and calculated totals for each person

import SwiftUI
import PhotosUI

struct ReceiptDetailView: View {
    @Binding var receipt: Receipt
    @State private var showingNewItem = false
    @State private var editingItem: ReceiptItem?   // for tap-to-edit
    @FocusState private var titleFocused: Bool     // for focusing title field

    // Receipt scanning
    @State private var showingCamera = false
    @State private var showingPhotoPicker = false
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var scannedPages: [UIImage] = []
    @State private var scanSession: ScanSession?    // set when there are images to read

    // MARK: - Totals
    private var itemsSubtotal: Double {
        // Sum of all item prices (note: items may be split across people)
        receipt.items.reduce(0) { $0 + $1.price }
    }
    private var grandTotal: Double {
        itemsSubtotal + receipt.tax + receipt.tip
    }

    // Local type for UI
    private struct PersonRow: Identifiable {
        var id: UUID { personId }
        let personId: UUID
        let name: String
        let subtotal: Double
        let taxShare: Double
        let tipShare: Double
        var total: Double { subtotal + taxShare + tipShare }
        var paid: Bool
    }

    // Compute per-person rows using receipt.personTotals and reflect paid state
    private var perPersonRows: [PersonRow] {
        let totals = receipt.personTotals
        // Build mapping id -> paid status & name (from receipt.people)
        let paidById: [UUID: Bool] = Dictionary(uniqueKeysWithValues: receipt.people.map { ($0.id, $0.paid) })
        let namesById: [UUID: String] = Dictionary(uniqueKeysWithValues: receipt.people.map { ($0.id, $0.name) })

        return totals.map { t in
            PersonRow(
                personId: t.personId,
                name: namesById[t.personId] ?? t.name,
                subtotal: t.subtotal,
                taxShare: t.taxShare,
                tipShare: t.tipShare,
                paid: paidById[t.personId] ?? false
            )
        }
    }

    var body: some View {
        List {
            // RECEIPT TITLE (editable at top)
            Section {
                TextField("Receipt Title", text: $receipt.title)
                    .font(.title2)
                    .fontWeight(.bold)
                    .focused($titleFocused)
            }
            
            // PEOPLE RESPONSIBLE
            Section("People Responsible") {
                ForEach($receipt.people) { $person in
                    HStack {
                        TextField("Name", text: $person.name)
                        Spacer()
                        Toggle("Paid", isOn: $person.paid)
                            .labelsHidden()
                    }
                }
                .onDelete { offsets in
                    // Remove person and also remove references from items
                    let idsToRemove = offsets.map { receipt.people[$0].id }
                    receipt.people.remove(atOffsets: offsets)
                    for id in idsToRemove {
                        // Remove the person from any items that referenced them
                        for idx in receipt.items.indices {
                            receipt.items[idx].people.removeAll { $0 == id }
                        }
                    }
                }

                Button {
                    receipt.people.append(Person(name: ""))
                } label: {
                    Label("Add Person", systemImage: "plus")
                }
            }


            // ITEMS
            Section("Items") {
                ForEach($receipt.items) { $item in
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name).font(.headline)
                            // Show comma-separated list of assigned people
                            let assignedNames = item.people.compactMap { pid in
                                receipt.people.first(where: { $0.id == pid })?.name
                            }.joined(separator: ", ")
                            Text(assignedNames.isEmpty ? "Unassigned" : assignedNames)
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Text("$\(item.price, specifier: "%.2f")")
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        editingItem = item
                    }
                }
                .onDelete { offsets in
                    receipt.items.remove(atOffsets: offsets)
                }

                Button {
                    showingNewItem = true
                } label: {
                    Label("Add Item", systemImage: "plus.circle")
                }

                scanMenu {
                    Label("Scan Receipt", systemImage: "doc.text.viewfinder")
                }
            }

            // SUMMARY (editable tax/tip)
            Section("Summary") {
                HStack {
                    Text("Items Subtotal")
                    Spacer()
                    Text("$\(itemsSubtotal, specifier: "%.2f")")
                }

                HStack {
                    Text("Tax")
                    Spacer()
                    TextField("0.00", value: $receipt.tax, format: .currency(code: "USD"))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(minWidth: 100)
                }
                

                HStack {
                    Text("Tip")
                    Spacer()
                    TextField("0.00", value: $receipt.tip, format: .currency(code: "USD"))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(minWidth: 100)
                }


                HStack {
                    Text("Grand Total")
                    Spacer()
                    Text("$\(grandTotal, specifier: "%.2f")")
                        .bold()
                }

                // After a scan, compare against the total printed on the receipt
                if let printed = receipt.printedTotal {
                    HStack {
                        Text("Receipt Total")
                        Spacer()
                        Text("$\(printed, specifier: "%.2f")")
                            .foregroundColor(.secondary)
                    }
                    if abs(printed - grandTotal) >= 0.005 {
                        Label("Grand total is off from the receipt by $\(abs(printed - grandTotal), specifier: "%.2f")",
                              systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundColor(.orange)
                    }
                }
            }

            // PER-PERSON TOTALS
            Section("Per-Person Totals") {
                ForEach(perPersonRows) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(row.name).font(.headline)
                            Spacer()
                            if row.paid {
                                Label("Paid", systemImage: "checkmark.circle.fill")
                                    .foregroundColor(.green)
                            }
                        }
                        HStack {
                            Text("Subtotal")
                            Spacer()
                            Text("$\(row.subtotal, specifier: "%.2f")")
                        }
                        HStack {
                            Text("Tax share")
                            Spacer()
                            Text("$\(row.taxShare, specifier: "%.2f")")
                        }
                        HStack {
                            Text("Tip share")
                            Spacer()
                            Text("$\(row.tipShare, specifier: "%.2f")")
                        }
                        Divider()
                        HStack {
                            Text("Total Owed")
                            Spacer()
                            Text("$\(row.total, specifier: "%.2f")").bold()
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            // SPLIT OPTIONS
            Section("Split Options") {
                Picker("Tax & Tip Split", selection: $receipt.splitMode) {
                    ForEach(SplitMode.allCases) { mode in
                        Text(mode.rawValue.capitalized).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
        .navigationTitle(receipt.title)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                scanMenu {
                    Image(systemName: "doc.text.viewfinder")
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) { EditButton() }
        }
        // Receipt scanning: camera, photo library, then the review screen
        .fullScreenCover(isPresented: $showingCamera, onDismiss: {
            // Open the review screen only once the camera is fully closed
            if !scannedPages.isEmpty {
                scanSession = ScanSession(images: scannedPages)
                scannedPages = []
            }
        }) {
            DocumentScannerView { pages in
                scannedPages = pages
                showingCamera = false
            }
            .ignoresSafeArea()
        }
        .photosPicker(isPresented: $showingPhotoPicker, selection: $pickedPhoto, matching: .images)
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    scanSession = ScanSession(images: [image])
                }
                pickedPhoto = nil
            }
        }
        .sheet(item: $scanSession) { session in
            ScanReviewView(images: session.images, receipt: $receipt)
        }
        // New item sheet
        .sheet(isPresented: $showingNewItem) {
            NewItemView(people: receipt.people) { newItem in
                receipt.items.append(newItem)
            }
        }
        // Edit item sheet
        .sheet(item: $editingItem) { item in
            EditItemView(item: binding(for: item), people: receipt.people)
        }
    }

    // Menu offering both ways to scan, used in the toolbar and the Items section
    private func scanMenu<L: View>(@ViewBuilder label: () -> L) -> some View {
        Menu {
            Button {
                showingCamera = true
            } label: {
                Label("Scan with Camera", systemImage: "camera")
            }
            .disabled(!DocumentScannerView.isSupported)

            Button {
                showingPhotoPicker = true
            } label: {
                Label("Choose from Photos", systemImage: "photo.on.rectangle")
            }
        } label: {
            label()
        }
    }

    // Bind the correct array element for editing
    private func binding(for item: ReceiptItem) -> Binding<ReceiptItem> {
        guard let idx = receipt.items.firstIndex(where: { $0.id == item.id }) else {
            fatalError("Editing item not found")
        }
        return $receipt.items[idx]
    }
}
