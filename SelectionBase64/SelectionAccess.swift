import ApplicationServices
import Foundation

struct TextSelection {
    let element: AXUIElement
    let text: String
    let range: NSRange?
    let screenBounds: CGRect?

    func matches(_ other: TextSelection) -> Bool {
        CFEqual(element, other.element) && range == other.range && text == other.text
    }

    var editorValue: String? {
        let value = SelectionAccess.attribute(kAXValueAttribute, of: element)
        return (value as? String) ?? (value as? NSAttributedString)?.string
    }

    var editableValue: String? {
        guard let range else { return nil }
        var writable: DarwinBoolean = false
        let attribute = kAXSelectedTextAttribute as CFString
        guard AXUIElementIsAttributeSettable(element, attribute, &writable) == .success,
              writable.boolValue else { return nil }
        // A web view can expose the page selection on an unrelated focused editor.
        guard let textValue = editorValue else { return nil }
        let editor = textValue as NSString
        guard range.location <= editor.length, range.length <= editor.length - range.location,
              editor.substring(with: range) == text else { return nil }
        return textValue
    }

    func replace(with replacement: String) {
        AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, replacement as CFString)
    }
}

enum SelectionAccess {
    static func selection(in pid: pid_t, includeBounds: Bool = true) -> TextSelection? {
        let application = AXUIElementCreateApplication(pid)
        guard let focused = elementAttribute(kAXFocusedUIElementAttribute, of: application) else { return nil }

        // Some editors expose selected text on the containing text view or web area.
        var candidate = focused
        for _ in 0..<8 {
            let subrole = attribute(kAXSubroleAttribute, of: candidate) as? String
            guard subrole != kAXSecureTextFieldSubrole else { return nil }
            if let selection = readSelection(of: candidate, includeBounds: includeBounds) {
                return selection
            }
            guard let parent = elementAttribute(kAXParentAttribute, of: candidate),
                  !CFEqual(candidate, parent) else { break }
            candidate = parent
        }
        return nil
    }

    private static func readSelection(of element: AXUIElement, includeBounds: Bool) -> TextSelection? {
        let rangeValue = attribute(kAXSelectedTextRangeAttribute, of: element)
        let range = rangeValue.flatMap(textRange)
        let selectedText = attribute(kAXSelectedTextAttribute, of: element) as? String
        if let selectedText, !selectedText.isEmpty {
            let bounds = includeBounds ? selectionBounds(of: element, characterRange: range == nil ? nil : rangeValue) : nil
            return TextSelection(element: element, text: selectedText, range: range, screenBounds: bounds)
        }

        // A range can be available even when the editor omits AXSelectedText.
        if let rangeValue, let range,
           let text = parameterizedAttribute(kAXStringForRangeParameterizedAttribute, of: element, parameter: rangeValue) as? String,
           !text.isEmpty {
            let bounds = includeBounds ? selectionBounds(of: element, characterRange: rangeValue) : nil
            return TextSelection(element: element, text: text, range: range, screenBounds: bounds)
        }

        // Browser documents may report the selection through text markers instead of a character range.
        guard let markerRange = attribute("AXSelectedTextMarkerRange", of: element),
              let text = parameterizedAttribute("AXStringForTextMarkerRange", of: element, parameter: markerRange) as? String,
              !text.isEmpty else { return nil }
        let bounds = includeBounds ? parameterizedAttribute(
            "AXBoundsForTextMarkerRange", of: element, parameter: markerRange
        ).flatMap(rect) : nil
        return TextSelection(element: element, text: text, range: nil, screenBounds: bounds)
    }

    private static func selectionBounds(of element: AXUIElement, characterRange: CFTypeRef?) -> CGRect? {
        if let characterRange,
           let bounds = parameterizedAttribute(
               kAXBoundsForRangeParameterizedAttribute, of: element, parameter: characterRange
           ).flatMap(rect) {
            return bounds
        }
        // WebKit text often exposes its selected rectangle through a text marker range.
        guard let markerRange = attribute("AXSelectedTextMarkerRange", of: element) else { return nil }
        return parameterizedAttribute("AXBoundsForTextMarkerRange", of: element, parameter: markerRange).flatMap(rect)
    }

    private static func elementAttribute(_ name: String, of element: AXUIElement) -> AXUIElement? {
        guard let value = attribute(name, of: element), CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return (value as! AXUIElement)
    }

    fileprivate static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func parameterizedAttribute(_ name: String, of element: AXUIElement, parameter: CFTypeRef) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, name as CFString, parameter, &value) == .success else {
            return nil
        }
        return value
    }

    private static func textRange(_ value: CFTypeRef) -> NSRange? {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range), range.location >= 0, range.length > 0 else {
            return nil
        }
        return NSRange(location: range.location, length: range.length)
    }

    private static func rect(_ value: CFTypeRef) -> CGRect? {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var bounds = CGRect.zero
        guard AXValueGetValue(value as! AXValue, .cgRect, &bounds), bounds.width > 0, bounds.height > 0,
              bounds.origin.x.isFinite, bounds.origin.y.isFinite, bounds.width.isFinite, bounds.height.isFinite else {
            return nil
        }
        return bounds
    }
}
