import ExplorerCore
import Testing

@testable import ExplorerApp

@Suite struct ColumnLayoutTests {
    @Test func aColumnAddedLaterComesBackHidden() {
        var saved = ColumnLayout.default
        saved.order.removeAll { $0 == "tags" || $0 == "kind" }
        saved.hidden = []
        let repaired = saved.repaired()
        #expect(repaired.order.count == ColumnLayout.default.order.count)
        #expect(repaired.hidden == ["tags", "kind"])
    }

    @Test func unknownColumnsGoAndTheNameStays() {
        var saved = ColumnLayout.default
        saved.order = ["bogus"]
        saved.hidden = ["name", "bogus"]
        saved.widths = ["name": 1]
        let repaired = saved.repaired()
        #expect(!repaired.order.contains("bogus"))
        #expect(!repaired.hidden.contains("name"))
        #expect(repaired.widths["name"] == ColumnLayout.minimumWidth)
    }
}
