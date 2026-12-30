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

    static func drag(from start: CGPoint, to end: CGPoint) throws {
        try restoringPointer {
            try post(.mouseMoved, start)
            try post(.leftMouseDown, start)
            usleep(150_000)
            for step in 1...30 {
                let part = CGFloat(step) / 30
                try post(.leftMouseDragged, CGPoint(
                    x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part
                ))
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
