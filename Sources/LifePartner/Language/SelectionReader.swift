import AppKit
import Carbon.HIToolbox

enum SelectionResult: Sendable, Equatable {
    case text(String)
    case range
    case unavailable
    case empty
    case secure
    case noPermission
}

/// Resolve the selection before the translation panel takes focus. Badge probes never read
/// the text or issue a copy command.
@MainActor struct SelectionReader {
    let history: ClipboardHistory
    var frontmost: () -> pid_t? = { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    var inspect: @Sendable (pid_t, Bool) -> SelectionResult = { pid, rangeOnly in
        AccessibilitySelection.inspect(pid: pid, rangeOnly: rangeOnly)
    }
    var requestCopy: (pid_t) -> Bool = { pid in
        guard pid != getpid(), AXIsProcessTrusted(), CGPreflightPostEventAccess(),
            !IsSecureEventInputEnabled(), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
            let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
            let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false)
        else { return false }
        // Target just the source app. Do not include modifiers held for the translation shortcut.
        for event in [down, up] {
            event.flags = .maskCommand
            event.postToPid(pid)
        }
        return true
    }

    func read(pid: pid_t, badgeOnly: Bool, compatible: Bool, active: @escaping () -> Bool) async -> SelectionResult
    {
        let inspect = inspect
        let result = await Task.detached { inspect(pid, badgeOnly) }.value
        guard !Task.isCancelled, active(), frontmost() == pid else { return .empty }
        guard !badgeOnly, compatible, result == .unavailable else { return result }
        let copied = await history.temporarySelection(
            isCurrent: { active() && frontmost() == pid },
            sendCopy: { requestCopy(pid) })
        return copied.map(SelectionResult.text) ?? .unavailable
    }
}

private enum AccessibilitySelection {
    static func inspect(pid: pid_t, rangeOnly: Bool) -> SelectionResult {
        guard AXIsProcessTrusted() else { return .noPermission }
        guard !IsSecureEventInputEnabled() else { return .secure }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.2)
        guard var element = child(app, kAXFocusedUIElementAttribute) ?? child(system, kAXFocusedUIElementAttribute)
        else { return .unavailable }
        let deadline = ContinuousClock.now + .milliseconds(350)
        var caret = false
        // Chromium can put focus on a child while its enclosing AXWebArea owns the selection.
        for _ in 0..<12 {
            AXUIElementSetMessagingTimeout(element, 0.15)
            if value(element, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole { return .secure }
            if !rangeOnly, let text = string(value(element, kAXSelectedTextAttribute)) {
                return .text(text)
            }
            if let raw = value(element, kAXSelectedTextRangeAttribute), CFGetTypeID(raw) == AXValueGetTypeID() {
                var range = CFRange()
                if AXValueGetValue(raw as! AXValue, .cfRange, &range) {
                    if range.length > 0 {
                        if rangeOnly { return .range }
                        if let text = string(parameter(element, kAXStringForRangeParameterizedAttribute, raw)) {
                            return .text(text)
                        }
                    } else if let role = value(element, kAXRoleAttribute) as? String,
                        [kAXTextFieldRole, kAXTextAreaRole].contains(role)
                    {
                        // Some editors copy an entire line when there is only an insertion point.
                        caret = true
                    }
                }
            }
            if let markers = value(element, kAXSelectedTextMarkerRangeAttribute) {
                if rangeOnly {
                    let length = parameter(element, kAXLengthForTextMarkerRangeParameterizedAttribute, markers)
                    if (length as? NSNumber)?.intValue ?? 0 > 0 { return .range }
                } else if let text = string(
                    parameter(element, kAXStringForTextMarkerRangeParameterizedAttribute, markers))
                {
                    return .text(text)
                }
            }
            guard ContinuousClock.now < deadline, let parent = child(element, kAXParentAttribute),
                !CFEqual(parent, app)
            else { break }
            element = parent
        }
        return caret ? .empty : .unavailable
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else {
            return nil
        }
        return result
    }

    private static func child(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let raw = value(element, attribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }

    private static func parameter(_ element: AXUIElement, _ key: String, _ range: CFTypeRef) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, key as CFString, range, &result) == .success
        else { return nil }
        return result
    }

    private static func string(_ value: CFTypeRef?) -> String? {
        guard let text = value as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return text
    }
}
