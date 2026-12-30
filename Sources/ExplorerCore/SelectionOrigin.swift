import Foundation

/// Whether a selection was made by the user, which decides if its folders are added up.
public enum SelectionOrigin {
    /// Whether the selection is still the user's after the rows changed and `restored` of the
    /// `selected` items were selected again. A re-sort or reload that brings back some of them,
    /// and no others, changes nothing: the rest have gone. Neither does a refresh the user asked for.
    public static func staysUsers(
        _ wasUsers: Bool, selected: Set<URL>, restored: Set<URL>, isRefresh: Bool
    ) -> Bool {
        wasUsers && (isRefresh || selected == restored || !restored.isEmpty && restored.isSubset(of: selected))
    }
}
