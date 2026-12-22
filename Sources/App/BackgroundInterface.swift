import AppKit
import ApplicationServices

// The real thing behind `AppInterface`: another app's windows and controls, through macOS's Accessibility. It needs
// that permission, which Wingsuit has once it is set up; nothing here makes macOS ask for it.

extension AppInterface {
    /// How long an app gets for each answer, in seconds. One that hangs says nothing, and is asked no more.
    private static let patience: Float = 1

    /// The interface of a running app.
    static func live(_ processID: pid_t) -> AppInterface {
        let app = AXUIElementCreateApplication(processID)
        return AppInterface(
            app: AppElement(app),
            values: { element, attributes in
                let target = ax(element)
                var answers: CFArray?
                let result = AXUIElementCopyMultipleAttributeValues(target, attributes.map(\.rawValue) as CFArray, [], &answers)
                if let trouble = trouble(result) { return trouble == .notPossible ? .success([:]) : .failure(trouble) }
                // What an element doesn't have comes back as an error in its place.
                var values: Values = [:]
                for (attribute, answer) in zip(attributes, answers as? [CFTypeRef] ?? []) { values[attribute] = value(answer) }
                return .success(values)
            },
            isSettable: { element, attribute in
                if attribute == .textOperation { return takesTextOperations(ax(element)) }
                var settable = DarwinBoolean(false)
                return AXUIElementIsAttributeSettable(ax(element), attribute.rawValue as CFString, &settable) == .success && settable.boolValue
            },
            set: { element, attribute, value in
                if attribute == .textOperation { return value.text.map { replaceSelection(with: $0, ax(element)) } ?? .notPossible }
                guard let value = reference(value) else { return .notPossible }
                return trouble(AXUIElementSetAttributeValue(ax(element), attribute.rawValue as CFString, value))
            },
            actions: { element in
                var names: CFArray?
                guard AXUIElementCopyActionNames(ax(element), &names) == .success else { return [] }
                return (names as? [String] ?? []).compactMap(ElementAction.init(rawValue:))
            },
            perform: { element, action in trouble(AXUIElementPerformAction(ax(element), action.rawValue as CFString)) },
            ask: { element, attribute, parameter in
                guard let parameter = reference(parameter) else { return nil }
                var answer: CFTypeRef?
                guard AXUIElementCopyParameterizedAttributeValue(ax(element), attribute.rawValue as CFString, parameter, &answer) == .success,
                      let answer else { return nil }
                return value(answer)
            },
            element: { point in
                AXUIElementSetMessagingTimeout(app, patience)
                var found: AXUIElement?
                guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &found) == .success, let found else { return nil }
                return AppElement(found)
            },
            isOwnProcess: processID == getpid()
        )
    }

    /// The element as macOS knows it, given only so long to answer.
    private static func ax(_ element: AppElement) -> AXUIElement {
        let element = element.reference as! AXUIElement    // only elements of this interface get here
        AXUIElementSetMessagingTimeout(element, patience)
        return element
    }

    /// Safari's pages take a text for what is selected on them as a question with an answer: which text was replaced by which.
    private static func takesTextOperations(_ element: AXUIElement) -> Bool {
        var names: CFArray?
        return AXUIElementCopyParameterizedAttributeNames(element, &names) == .success && (names as? [String])?.contains(ElementAttribute.textOperation.rawValue) == true
    }

    private static func replaceSelection(with text: String, _ element: AXUIElement) -> ElementTrouble? {
        var selection: CFTypeRef?, answer: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXSelectedTextMarkerRange" as CFString, &selection) == .success, let selection else { return .notPossible }
        let operation: [String: Any] = ["AXTextOperationType": "TextOperationReplace", "AXTextOperationMarkerRanges": [selection],
                                        "AXTextOperationReplacementString": text, "AXTextOperationSmartReplace": false]
        return trouble(AXUIElementCopyParameterizedAttributeValue(element, ElementAttribute.textOperation.rawValue as CFString, operation as CFDictionary, &answer))
    }

    private static func trouble(_ result: AXError) -> ElementTrouble? {
        switch result {
        case .success: return nil
        case .invalidUIElement: return .gone
        case .cannotComplete: return .noAnswer
        case .apiDisabled: return .notAllowed
        default: return .notPossible
        }
    }

    // MARK: Values

    private static func value(_ answer: CFTypeRef) -> ElementValue? {
        switch CFGetTypeID(answer) {
        case CFStringGetTypeID(): return .text(answer as! String)
        case CFBooleanGetTypeID(): return .flag(CFBooleanGetValue((answer as! CFBoolean)))
        case CFNumberGetTypeID(): return .number((answer as! NSNumber).doubleValue)
        case AXUIElementGetTypeID(): return .element(AppElement(answer))
        case CFAttributedStringGetTypeID(): return .text((answer as! NSAttributedString).string)
        case CFArrayGetTypeID():
            let parts = answer as! [CFTypeRef]
            guard parts.allSatisfy({ CFGetTypeID($0) == AXUIElementGetTypeID() }) else { return nil }
            return .elements(parts.map { AppElement($0) })
        case AXValueGetTypeID():
            let value = answer as! AXValue
            switch AXValueGetType(value) {
            case .cgPoint:
                var point = CGPoint.zero
                return AXValueGetValue(value, .cgPoint, &point) ? .point(point) : nil
            case .cgSize:
                var size = CGSize.zero
                return AXValueGetValue(value, .cgSize, &size) ? .size(size) : nil
            case .cgRect:
                var rect = CGRect.zero
                return AXValueGetValue(value, .cgRect, &rect) ? .rect(rect) : nil
            case .cfRange:
                var range = CFRange()
                guard AXValueGetValue(value, .cfRange, &range), range.location >= 0, range.length >= 0 else { return nil }
                return .range(NSRange(location: range.location, length: range.length))
            default: return nil
            }
        default: return nil
        }
    }

    private static func reference(_ value: ElementValue) -> CFTypeRef? {
        switch value {
        case .text(let text): return text as CFString
        case .number(let number): return NSNumber(value: number)
        case .flag(let flag): return flag ? kCFBooleanTrue : kCFBooleanFalse
        case .element(let element): return element.reference
        case .elements(let elements): return elements.map(\.reference) as CFArray
        case .point(var point): return AXValueCreate(.cgPoint, &point)
        case .size(var size): return AXValueCreate(.cgSize, &size)
        case .rect(var rect): return AXValueCreate(.cgRect, &rect)
        case .range(let range):
            var range = CFRange(location: range.location, length: range.length)
            return AXValueCreate(.cfRange, &range)
        }
    }

    // MARK: Windows

    /// The number macOS knows a window by. Accessibility itself doesn't say: a call that Apple hasn't made public does. It
    /// only reads, and is looked up as Wingsuit runs. On a Mac without it, the window is found by its place and size.
    static func number(of window: BackgroundWindow, in processID: pid_t) -> CGWindowID? {
        typealias NumberOfWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") {
            var number: CGWindowID = 0
            if unsafeBitCast(symbol, to: NumberOfWindow.self)(ax(window.element), &number) == .success, number != 0 { return number }
        }
        let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.first { found in
            guard found[kCGWindowOwnerPID as String] as? Int32 == processID, let bounds = found[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return false }
            return abs(frame.minX - window.frame.minX) < 2 && abs(frame.minY - window.frame.minY) < 2
                && abs(frame.width - window.frame.width) < 2 && abs(frame.height - window.frame.height) < 2
        }.flatMap { ($0[kCGWindowNumber as String] as? Int).flatMap { CGWindowID(exactly: $0) } }
    }

    /// Whether nothing of a window can be seen, by what macOS lists in front of it. Only ordinary windows count there: what floats above them,
    /// as Wingsuit's own circles do, can be as large as the screen and yet clear.
    static func isOutOfSight(_ window: BackgroundWindow, in processID: pid_t) -> Bool {
        guard let number = number(of: window, in: processID) else { return false }
        func windows(_ options: CGWindowListOption) -> [[String: Any]] { CGWindowListCopyWindowInfo(options, number) as? [[String: Any]] ?? [] }
        func frame(_ window: [String: Any]) -> CGRect? { (window[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
        guard let itself = windows([.optionIncludingWindow]).first, let place = frame(itself) else { return false }
        // Minimized, hidden, or in another Space.
        guard itself[kCGWindowIsOnscreen as String] as? Bool == true else { return true }
        let inFront = windows([.optionOnScreenAboveWindow, .excludeDesktopElements]).filter {
            $0[kCGWindowLayer as String] as? Int == 0 && ($0[kCGWindowAlpha as String] as? Double ?? 1) > 0.99 && $0[kCGWindowOwnerPID as String] as? Int32 != getpid()
        }
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success, count > 0 else { return false }
        return WindowSight.isCovered(place, by: inFront.compactMap(frame), on: ids.prefix(Int(count)).map(CGDisplayBounds))
    }

    /// What of the app lies over one of its windows and belongs to it, by the numbers macOS knows windows by.
    static func belongings(of number: CGWindowID, in processID: pid_t, besides: WindowNeighbours) -> Set<CGWindowID> {
        let listed = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow, .optionIncludingWindow, .excludeDesktopElements], number) as? [[String: Any]] ?? []
        let windows = listed.compactMap { window -> ScreenWindow? in
            guard window[kCGWindowOwnerPID as String] as? Int32 == processID, (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let number = (window[kCGWindowNumber as String] as? Int).flatMap({ CGWindowID(exactly: $0) }),
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return ScreenWindow(number: number, layer: window[kCGWindowLayer as String] as? Int ?? 0, frame: frame)
        }
        let above = windows.filter { $0.number != number }
        guard let window = windows.first(where: { $0.number == number }), !above.isEmpty else { return [] }
        let others = Set(besides.others.compactMap { self.number(of: $0, in: processID) })
        return Set(window.belongings(above, others: others, floating: besides.floating).map(\.number))
    }
}
