import AppKit

/// Placeholder strip with a single tab, right of the traffic lights.
final class TabStripView: NSVisualEffectView {
    private let label = NSTextField(labelWithString: "")

    var title: String {
        get { label.stringValue }
        set { label.stringValue = newValue }
    }

    init() {
        super.init(frame: .zero)
        material = .titlebar
        blendingMode = .withinWindow
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("tabStrip")

        let tab = NSBox()
        tab.boxType = .custom
        tab.titlePosition = .noTitle
        tab.borderWidth = 0
        tab.cornerRadius = 8
        tab.fillColor = .controlBackgroundColor
        tab.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tab)

        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            tab.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 80),
            tab.centerYAnchor.constraint(equalTo: centerYAnchor),
            tab.heightAnchor.constraint(equalToConstant: 28),
            tab.widthAnchor.constraint(equalToConstant: 200),
            label.leadingAnchor.constraint(equalTo: tab.leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: tab.trailingAnchor, constant: -12),
            label.centerYAnchor.constraint(equalTo: tab.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}
