import CoreGraphics
import Foundation

/// Moves and presses the real mouse: drags and context menus are tracked by the window server,
/// which events posted to one process do not reach. The pointer goes back where it was.
enum MouseSender {
    static func click(_ point: CGPoint, right: Bool = false) throws {
        try restoringPointer {
            try post(.mouseMoved, point)
            try post(right ? .rightMouseDown : .leftMouseDown, point, right ? .right : .left)
            usleep(30_000)
            try post(right ? .rightMouseUp : .leftMouseUp, point, right ? .right : .left)
        }
    }

    /// A click of the middle button, or of the left one with Command held.
    static func openClick(_ point: CGPoint, middle: Bool) throws {
        try restoringPointer {
            try post(.mouseMoved, point)
            for type in middle ? [CGEventType.otherMouseDown, .otherMouseUp] : [.leftMouseDown, .leftMouseUp] {
                guard let event = CGEvent(
                    mouseEventSource: nil, mouseType: type, mouseCursorPosition: point,
                    mouseButton: middle ? .center : .left
                ) else { throw ScenarioError("cannot create a mouse event") }
                event.flags = middle ? [] : .maskCommand
                event.setIntegerValueField(.mouseEventClickState, value: 1)
                event.post(tap: .cghidEventTap)
                usleep(30_000)
            }
        }
    }

    /// With `via`, the drag first rests there for `holdMs`, long enough to spring a folder open.
    static func drag(from start: CGPoint, via: CGPoint? = nil, holdMs: Int = 0, to end: CGPoint) throws {
        try restoringPointer {
            try post(.mouseMoved, start)
            try post(.leftMouseDown, start)
            usleep(150_000)
            func glide(_ from: CGPoint, _ to: CGPoint) throws {
                for step in 1...30 {
                    let part = CGFloat(step) / 30
                    try post(.leftMouseDragged, CGPoint(
                        x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part
                    ))
                }
            }
            if let via {
                try glide(start, via)
                for step in 0..<(holdMs / 100) {
                    try post(.leftMouseDragged, CGPoint(x: via.x + CGFloat(step % 2), y: via.y))
                    usleep(100_000)
                }
                try glide(via, end)
            } else {
                try glide(start, end)
            }
            // The destination has to have seen the pointer before the drop.
            try post(.leftMouseDragged, CGPoint(x: end.x + 1, y: end.y))
            try post(.leftMouseDragged, end)
            usleep(300_000)
            try post(.leftMouseUp, end)
            usleep(500_000)
        }
    }

    private static func restoringPointer(_ body: () throws -> Void) throws {
        let before = CGEvent(source: nil)?.location
        defer {
            // Not before the app has taken the events.
            usleep(100_000)
            if let before { CGWarpMouseCursorPosition(before) }
        }
        try body()
    }

    private static func post(_ type: CGEventType, _ point: CGPoint, _ button: CGMouseButton = .left) throws {
        guard let event = CGEvent(
            mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button
        ) else { throw ScenarioError("cannot create a mouse event") }
        event.flags = []
        if type != .mouseMoved { event.setIntegerValueField(.mouseEventClickState, value: 1) }
        event.post(tap: .cghidEventTap)
        usleep(15_000)
    }
}
