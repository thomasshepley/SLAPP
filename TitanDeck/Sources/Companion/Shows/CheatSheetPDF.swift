// Companion/Shows/CheatSheetPDF.swift
import UIKit

/// Draws a cheat sheet on A4 pages, in black on white so it copies well. Each
/// light has a box to tick once it's addressed.
@MainActor
enum CheatSheetPDF {
    static let page = CGRect(x: 0, y: 0, width: 595, height: 842)

    static func data(_ sheet: CheatSheet, date: Date = Date()) -> Data {
        // Once to count the pages, once more with the count on them.
        let counter = Pen(sheet: sheet, date: date, pages: nil)
        _ = renderer(sheet).pdfData { counter.draw($0) }
        return renderer(sheet).pdfData { Pen(sheet: sheet, date: date, pages: counter.number).draw($0) }
    }

    private static func renderer(_ sheet: CheatSheet) -> UIGraphicsPDFRenderer {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: sheet.title, kCGPDFContextCreator as String: "TitanDeck"]
        return UIGraphicsPDFRenderer(bounds: page, format: format)
    }

    @MainActor
    private final class Pen {
        let sheet: CheatSheet
        let date: Date
        let pages: Int?
        private(set) var number = 0
        private var context: UIGraphicsPDFRendererContext!
        private var y = 0.0

        private let left = 36.0, right = 559.0, top = 36.0, bottom = 796.0
        private var width: Double { right - left }

        init(sheet: CheatSheet, date: Date, pages: Int?) {
            self.sheet = sheet
            self.date = date
            self.pages = pages
        }

        func draw(_ context: UIGraphicsPDFRendererContext) {
            self.context = context
            newPage()
            header()
            for universe in sheet.universes { patch(universe) }
            if !sheet.charts.isEmpty {
                room(90)
                heading("What each channel does")
                for chart in sheet.charts { self.chart(chart) }
            }
        }

        // MARK: Pages

        private func newPage() {
            context.beginPage()
            number += 1
            y = top
            let foot = "\(sheet.title) · \(date.formatted(date: .abbreviated, time: .shortened))"
            let count = "Page \(number)" + (pages.map { " of \($0)" } ?? "")
            text(foot, .systemFont(ofSize: 8), .darkGray, CGRect(x: left, y: 808, width: width - 90, height: 12), lines: false)
            text(count, .systemFont(ofSize: 8), .darkGray, CGRect(x: right - 90, y: 808, width: 90, height: 12), .right, lines: false)
        }

        /// Starts a new page unless there's this much left.
        @discardableResult
        private func room(_ height: Double) -> Bool {
            guard y + height > bottom else { return false }
            newPage()
            return true
        }

        // MARK: Parts

        private func header() {
            paragraph(sheet.title, .systemFont(ofSize: 22, weight: .bold), .black)
            paragraph(sheet.summary, .systemFont(ofSize: 11), .darkGray)
            if let warning = sheet.warning {
                y += 6
                paragraph("CHECK: " + warning, .systemFont(ofSize: 11, weight: .bold), .black)
            }
            if !sheet.notes.isEmpty {
                y += 6
                paragraph(sheet.notes, .systemFont(ofSize: 10), .black)
            }
            y += 8
        }

        private func heading(_ title: String) {
            y += 6
            paragraph(title, .systemFont(ofSize: 15, weight: .bold), .black)
            y += 4
        }

        private struct Column {
            var title: String
            var width: Double
            var font: UIFont
        }

        private static let small = UIFont.systemFont(ofSize: 9)
        private static let columns = [
            Column(title: "", width: 20, font: small),
            Column(title: "ID", width: 42, font: .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)),
            Column(title: "Light", width: 110, font: .systemFont(ofSize: 10)),
            Column(title: "Type", width: 138, font: small),
            Column(title: "Mode", width: 128, font: small),
            Column(title: "Ch", width: 27, font: .monospacedDigitSystemFont(ofSize: 9, weight: .regular)),
            Column(title: "Address", width: 58, font: .monospacedDigitSystemFont(ofSize: 12, weight: .bold)),
        ]

        private func patch(_ universe: PatchList.Universe) {
            room(80)
            band(universe, continued: false)
            for line in universe.lines {
                let cells = ["", "\(line.id)", line.name, line.type, line.mode, "\(line.channels)", line.dmx]
                let height = max(18, zip(cells, Self.columns).map { self.height($0, $1.font, $1.width - 6) }.max()! + 6)
                if room(height) { band(universe, continued: true) }
                var x = left
                for (cell, column) in zip(cells, Self.columns) {
                    let tall = self.height(cell, column.font, column.width - 6)
                    text(cell, column.font, .black, CGRect(x: x + 3, y: y + (height - tall) / 2, width: column.width - 6, height: tall))
                    x += column.width
                }
                let box = UIBezierPath(rect: CGRect(x: left + 4, y: y + height / 2 - 4.5, width: 9, height: 9))
                box.lineWidth = 0.8
                UIColor.black.setStroke()
                box.stroke()
                y += height
                rule()
            }
            y += 12
        }

        private func band(_ universe: PatchList.Universe, continued: Bool) {
            UIColor(white: 0.88, alpha: 1).setFill()
            context.fill(CGRect(x: left, y: y, width: width, height: 20))
            text(universe.title + (continued ? " (continued)" : ""), .systemFont(ofSize: 11, weight: .bold), .black,
                 CGRect(x: left + 4, y: y + 3, width: width * 0.45, height: 14), lines: false)
            text("\(universe.detail) · \(universe.use.channels)/512", Self.small, .black,
                 CGRect(x: left + width * 0.46, y: y + 4.5, width: width * 0.54 - 4, height: 12), .right, lines: false)
            y += 22
            var x = left
            for column in Self.columns {
                text(column.title, .systemFont(ofSize: 8, weight: .semibold), .darkGray, CGRect(x: x + 3, y: y, width: column.width, height: 11), lines: false)
                x += column.width
            }
            y += 12
            rule()
        }

        /// Channels in columns, read down and then across.
        private func chart(_ chart: CheatSheet.Chart) {
            let across = 3, rowHeight = 12.0
            room(64)
            paragraph(chart.title, .systemFont(ofSize: 11, weight: .bold), .black)
            paragraph(chart.detail, Self.small, .darkGray)
            if let note = chart.note { paragraph(note, .italicSystemFont(ofSize: 9), .darkGray) }
            y += 3
            var left = chart.channels[...]
            while !left.isEmpty {
                let fits = Int((bottom - y) / rowHeight)
                if fits < 1 { newPage(); continue }
                let down = min(fits, (left.count + across - 1) / across)
                for (index, channel) in left.prefix(down * across).enumerated() {
                    let x = self.left + Double(index / down) * width / Double(across)
                    let at = y + Double(index % down) * rowHeight
                    text(channel.slots, .monospacedDigitSystemFont(ofSize: 9, weight: .bold), .black, CGRect(x: x, y: at, width: 36, height: rowHeight), lines: false)
                    text(channel.label, Self.small, .black, CGRect(x: x + 38, y: at, width: width / Double(across) - 42, height: rowHeight), lines: false)
                }
                left = left.dropFirst(down * across)
                y += Double(down) * rowHeight
            }
            y += 12
        }

        // MARK: Ink

        private func rule() {
            UIColor(white: 0.75, alpha: 1).setFill()
            context.fill(CGRect(x: left, y: y, width: width, height: 0.5))
        }

        /// As many lines as it takes, going over the page a line at a time.
        private func paragraph(_ string: String, _ font: UIFont, _ colour: UIColor) {
            for line in string.components(separatedBy: .newlines) {
                let height = line.isEmpty ? font.lineHeight / 2 : self.height(line, font, width)
                room(min(height, bottom - top))
                text(line, font, colour, CGRect(x: left, y: y, width: width, height: height))
                y += height + 1
            }
        }

        private func height(_ string: String, _ font: UIFont, _ width: Double) -> Double {
            guard !string.isEmpty else { return 0 }
            return (string as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                                     options: [.usesLineFragmentOrigin], attributes: [.font: font], context: nil).height.rounded(.up)
        }

        private func text(_ string: String, _ font: UIFont, _ colour: UIColor, _ rect: CGRect, _ side: NSTextAlignment = .left, lines: Bool = true) {
            let style = NSMutableParagraphStyle()
            style.alignment = side
            style.lineBreakMode = lines ? .byWordWrapping : .byTruncatingTail
            (string as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                      attributes: [.font: font, .foregroundColor: colour, .paragraphStyle: style], context: nil)
        }
    }
}
