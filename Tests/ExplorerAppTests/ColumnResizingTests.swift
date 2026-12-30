import AppKit
import ExplorerCore
import Testing

@testable import ExplorerApp

/// The real table in a window that is never shown.
@MainActor private struct Table {
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1100, height: 400),
        styleMask: [.titled, .resizable], backing: .buffered, defer: false
    )
    let controller = FileTableViewController(
        state: BrowserState(start: URL(filePath: "/", directoryHint: .isDirectory), persists: false),
        persists: false
    )
    let table: NSTableView

    init() throws {
        window.isReleasedWhenClosed = false
        controller.view.frame = window.contentLayoutRect
        controller.view.autoresizingMask = [.width, .height]
        window.contentView?.addSubview(controller.view)
        window.layoutIfNeeded()
        let scroll = try #require(controller.view.subviews.compactMap { $0 as? NSScrollView }.first)
        table = try #require(scroll.documentView as? NSTableView)
    }

    var widths: [String: CGFloat] {
        Dictionary(uniqueKeysWithValues: table.tableColumns.map { ($0.identifier.rawValue, $0.width) })
    }

    func column(_ id: String) throws -> NSTableColumn {
        try #require(table.tableColumns.first { $0.identifier.rawValue == id })
    }

    /// Moves the column `id` to the front.
    func moveToFront(_ id: String) throws {
        let from = try #require(table.tableColumns.firstIndex { $0.identifier.rawValue == id })
        table.moveColumn(from, toColumn: 0)
    }

    func resize(to width: CGFloat) {
        window.setContentSize(NSSize(width: width, height: 400))
        window.layoutIfNeeded()
    }

    var others: [String: CGFloat] { widths.filter { $0.key != "name" } }
}

@MainActor @Suite struct ColumnResizingTests {
    @Test func onlyNameAbsorbsResizesWhereverItIs() throws {
        let t = try Table()
        try t.moveToFront("size")
        #expect(t.table.tableColumns.first?.identifier.rawValue == "size")
        let before = t.widths

        t.resize(to: 1400)
        let wide = t.widths
        #expect(wide["name"]! == before["name"]! + 300)
        #expect(t.others == before.filter { $0.key != "name" })

        t.resize(to: 1200)
        #expect(t.widths["name"]! == wide["name"]! - 200)
        #expect(t.others == before.filter { $0.key != "name" })
    }

    @Test func nameShrinksToItsMinimumBeforeTheTableScrolls() throws {
        let t = try Table()
        try t.moveToFront("kind")
        let before = t.others

        t.resize(to: 500)
        #expect(t.widths["name"] == 200)
        #expect(t.others == before)
        #expect(t.table.frame.width > 500)

        // Still too narrow by less: Name stays at its minimum.
        t.resize(to: 600)
        #expect(t.widths["name"] == 200)
        #expect(t.others == before)

        t.resize(to: 1100)
        #expect(t.widths["name"]! > 200)
        #expect(t.others == before)
        #expect(t.table.frame.width == 1100)
        let last = t.table.rect(ofColumn: try #require(t.table.tableColumns.lastIndex { !$0.isHidden }))
        #expect(last.maxX <= 1100 && last.maxX > 1060)
    }

    @Test func nameGivesWayToShownColumnsAndTakesBackHiddenOnes() throws {
        let t = try Table()
        try t.moveToFront("size")
        let before = t.widths
        let menu = NSMenu()
        t.controller.menuNeedsUpdate(menu)
        let index = menu.indexOfItem(withTitle: "Extension")
        #expect(index >= 0)

        menu.performActionForItem(at: index)
        #expect(try !t.column("fileExtension").isHidden)
        #expect(t.widths["name"]! < before["name"]!)
        #expect(t.widths["size"] == before["size"])
        #expect(t.widths["dateModified"] == before["dateModified"])

        menu.performActionForItem(at: index)
        #expect(t.widths["name"] == before["name"])
    }
}
