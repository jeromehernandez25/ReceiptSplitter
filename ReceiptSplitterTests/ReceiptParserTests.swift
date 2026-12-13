//
//  ReceiptParserTests.swift
//  ReceiptSplitterTests
//
//  Checks that text read from typical receipts turns into the right items and totals.
//

import Testing
@testable import ReceiptSplitter

struct ReceiptParserTests {

    @Test func restaurantReceiptWithTipAndSuggestedTipGuide() {
        let lines = [
            "Joe's Diner",
            "123 Main St",
            "Server: Amy   Table 4",
            "2 Cheeseburger      25.98",
            "Fries                4.50",
            "Iced Tea             2.95",
            "Subtotal            33.43",
            "Sales Tax            2.76",
            "Total               36.19",
            "Suggested Tip:",
            "18% Tip 6.02 Total 42.21",
            "20% Tip 6.69 Total 42.88",
            "Tip:                 7.00",
            "Total:              43.19",
        ]
        let r = ReceiptParser.parse(lines: lines)
        #expect(r.merchant == "Joe's Diner")
        #expect(r.items.map(\.name) == ["2 Cheeseburger", "Fries", "Iced Tea"])
        #expect(r.items.map(\.price) == [25.98, 4.50, 2.95])
        #expect(r.subtotal == 33.43)
        #expect(r.tax == 2.76)
        #expect(r.tip == 7.00)
        #expect(r.total == 43.19)
    }

    @Test func grocerySkusTaxFlagsAndDiscounts() {
        let lines = [
            "FRESH MART",
            "BANANAS 4011        1.29 F",
            "MILK 2% 012345678901 3.49 F",
            "CASHEW CHICKEN      8.99 T",
            "COUPON              1.00-",
            "SUBTOTAL           12.77",
            "TAX 1               0.72",
            "TAX 2               0.10",
            "TOTAL              13.59",
            "VISA TEND          13.59",
            "CHANGE DUE          0.00",
        ]
        let r = ReceiptParser.parse(lines: lines)
        #expect(r.items.map(\.name) == ["BANANAS 4011", "MILK 2%", "CASHEW CHICKEN", "COUPON"])
        #expect(r.items.map(\.price) == [1.29, 3.49, 8.99, -1.00])
        #expect(r.subtotal == 12.77)
        #expect(r.tax == 0.82)
        #expect(r.tip == nil)
        #expect(r.total == 13.59)
    }

    @Test func priceOnTheLineAfterTheName() {
        let lines = [
            "Taqueria",
            "Al Pastor Tacos",
            "3 @ 3.50 10.50",
            "Horchata",
            "$4.00",
            "Gratuity (18%)  2.61",
            "Tax 1.21",
            "Amount Due $18.32",
        ]
        let r = ReceiptParser.parse(lines: lines)
        #expect(r.items.map(\.name) == ["Al Pastor Tacos", "Horchata"])
        #expect(r.items.map(\.price) == [10.50, 4.00])
        #expect(r.subtotal == nil)   // no subtotal printed on this receipt
        #expect(r.tip == 2.61)
        #expect(r.tax == 1.21)
        #expect(r.total == 18.32)
    }

    @Test func amountFormats() {
        #expect(ReceiptParser.trailingAmount(in: "Steak $1,234.50") == 1234.50)
        #expect(ReceiptParser.trailingAmount(in: "Wine 12345.67") == 12345.67)
        #expect(ReceiptParser.trailingAmount(in: "Pasta 12,50") == 12.50)
        #expect(ReceiptParser.trailingAmount(in: "Discount (2.00)") == -2.00)
        #expect(ReceiptParser.trailingAmount(in: "12/13/2026 7:45 PM") == nil)
        #expect(ReceiptParser.trailingAmount(in: "Call (555) 123-4567") == nil)
    }
}
