import Foundation
import Testing
import ExplorerCore

private let a = URL(filePath: "/a"), b = URL(filePath: "/b")

@Suite struct SelectionOriginTests {
    @Test func restoringTheSameItemsKeepsAUsersSelection() {
        #expect(SelectionOrigin.staysUsers(true, selected: [a, b], restored: [b, a], isRefresh: false))
    }

    @Test func whatIsLeftOfAUsersSelectionStaysTheUsers() {
        #expect(SelectionOrigin.staysUsers(true, selected: [a, b], restored: [a], isRefresh: false))
    }

    @Test func losingEverythingMakesItNotTheUsers() {
        #expect(!SelectionOrigin.staysUsers(true, selected: [a], restored: [], isRefresh: false))
    }

    @Test func anItemThatWasNotSelectedMakesItNotTheUsers() {
        #expect(!SelectionOrigin.staysUsers(true, selected: [a], restored: [a, b], isRefresh: false))
    }

    @Test func aRefreshKeepsAUsersSelection() {
        #expect(SelectionOrigin.staysUsers(true, selected: [a, b], restored: [a], isRefresh: true))
    }

    @Test func anAutomaticSelectionNeverBecomesTheUsers() {
        #expect(!SelectionOrigin.staysUsers(false, selected: [a], restored: [a], isRefresh: false))
        #expect(!SelectionOrigin.staysUsers(false, selected: [a], restored: [a], isRefresh: true))
    }
}
