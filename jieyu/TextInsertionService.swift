import ApplicationServices
import AppKit
import Carbon.HIToolbox
import Foundation
import os.log

private let logger = Logger(subsystem: "com.jieyu.app", category: "TextInsertion")

final class TextInsertionService {
    func insert(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return false
        }

        if insertViaClipboard(text) {
            logger.info("插入成功（剪贴板+粘贴）")
            return true
        }

        if insertViaAccessibility(text) {
            logger.info("插入成功（辅助功能 API）")
            return true
        }

        logger.error("所有插入方式均失败")
        return false
    }

    // MARK: - Clipboard + Paste

    private func insertViaClipboard(_ text: String) -> Bool {
        let pasteboard = NSPasteboard.general
        let savedItems = savePasteboard(pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        guard simulatePaste() else {
            logger.error("模拟粘贴失败，CGEvent 无法创建")
            restorePasteboard(pasteboard, from: savedItems)
            return false
        }

        if let savedItems {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.restorePasteboard(pasteboard, from: savedItems)
            }
        }

        return true
    }

    private func simulatePaste() -> Bool {
        let vKeyCode = UInt16(kVK_ANSI_V)

        for stateID: CGEventSourceStateID in [.combinedSessionState, .hidSystemState, .privateState] {
            if let source = CGEventSource(stateID: stateID),
               postPasteEvent(source: source, keyCode: vKeyCode) {
                logger.info("CGEventSource stateID=\(stateID.rawValue) 成功")
                return true
            }
        }

        if postPasteEvent(source: nil, keyCode: vKeyCode) {
            logger.info("CGEventSource=nil 成功")
            return true
        }

        return false
    }

    private func postPasteEvent(source: CGEventSource?, keyCode: UInt16) -> Bool {
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return false
        }

        keyDown.flags = CGEventFlags.maskCommand
        keyUp.flags = CGEventFlags.maskCommand

        keyDown.post(tap: CGEventTapLocation.cgAnnotatedSessionEventTap)
        keyUp.post(tap: CGEventTapLocation.cgAnnotatedSessionEventTap)

        return true
    }

    private func savePasteboard(_ pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]]? {
        guard let items = pasteboard.pasteboardItems, !items.isEmpty else {
            return nil
        }

        return items.map { item in
            var itemData: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    itemData[type] = data
                }
            }
            return itemData
        }
    }

    private func restorePasteboard(_ pasteboard: NSPasteboard, from savedItems: [[NSPasteboard.PasteboardType: Data]]?) {
        guard let savedItems else { return }
        pasteboard.clearContents()
        for itemData in savedItems {
            let item = NSPasteboardItem()
            for (type, data) in itemData {
                item.setData(data, forType: type)
            }
            pasteboard.writeObjects([item])
        }
    }

    // MARK: - Accessibility API (fallback)

    private func insertViaAccessibility(_ text: String) -> Bool {
        for target in candidateTargets() {
            if focusIfPossible(target), insertAX(text, into: target) {
                return true
            }

            if insertAX(text, into: target) {
                return true
            }
        }

        return false
    }

    private func insertAX(_ text: String, into element: AXUIElement) -> Bool {
        guard canSetAttribute(kAXValueAttribute, on: element) else {
            return false
        }

        let currentValue = copyStringAttribute(kAXValueAttribute, from: element) ?? ""
        let selectedRange = copySelectedRange(from: element) ?? CFRange(location: currentValue.utf16.count, length: 0)
        let nsValue = currentValue as NSString
        let clampedLocation = max(0, min(selectedRange.location, nsValue.length))
        let clampedLength = max(0, min(selectedRange.length, nsValue.length - clampedLocation))
        let clampedRange = NSRange(location: clampedLocation, length: clampedLength)

        let nextValue = nsValue.replacingCharacters(in: clampedRange, with: text)
        let setValueResult = AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, nextValue as CFTypeRef)
        guard setValueResult == .success else {
            return false
        }

        var nextRange = CFRange(location: clampedLocation + (text as NSString).length, length: 0)
        if let rangeValue = AXValueCreate(.cfRange, &nextRange) {
            _ = AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, rangeValue)
        }

        return true
    }

    private func candidateTargets() -> [AXUIElement] {
        var elements: [AXUIElement] = []

        if let mouseElement = mouseTargetElement(), let editable = editableAncestor(startingFrom: mouseElement) {
            elements.append(editable)
        }

        if let focusedElement = focusedElement(), let editable = editableAncestor(startingFrom: focusedElement) {
            let alreadyIncluded = elements.contains { CFEqual($0, editable) }
            if !alreadyIncluded {
                elements.append(editable)
            }
        }

        return elements
    }

    private func focusedElement() -> AXUIElement? {
        let systemWide = AXUIElementCreateSystemWide()
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &value)
        guard result == .success, let value else {
            return nil
        }

        guard CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }

        return unsafeBitCast(value, to: AXUIElement.self)
    }

    private func mouseTargetElement() -> AXUIElement? {
        let systemWide = AXUIElementCreateSystemWide()
        let location = topLeftRelativeMouseLocation()
        var element: AXUIElement?
        let result = AXUIElementCopyElementAtPosition(systemWide, Float(location.x), Float(location.y), &element)
        guard result == .success else {
            return nil
        }

        return element
    }

    private func topLeftRelativeMouseLocation() -> CGPoint {
        let mouseLocation = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main else {
            return mouseLocation
        }

        return CGPoint(x: mouseLocation.x, y: screen.frame.maxY - mouseLocation.y)
    }

    private func editableAncestor(startingFrom element: AXUIElement) -> AXUIElement? {
        var current: AXUIElement? = element
        var remainingDepth = 12

        while remainingDepth > 0, let element = current {
            if canSetAttribute(kAXValueAttribute, on: element) {
                return element
            }

            current = parent(of: element)
            remainingDepth -= 1
        }

        return nil
    }

    private func focusIfPossible(_ element: AXUIElement) -> Bool {
        if canSetAttribute(kAXFocusedAttribute, on: element) {
            let result = AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            if result == .success {
                return true
            }
        }

        return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }

    private func parent(of element: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &value)
        guard result == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }

        return unsafeBitCast(value, to: AXUIElement.self)
    }

    private func canSetAttribute(_ attribute: String, on element: AXUIElement) -> Bool {
        var settable = DarwinBoolean(false)
        let result = AXUIElementIsAttributeSettable(element, attribute as CFString, &settable)
        return result == .success && settable.boolValue
    }

    private func copyStringAttribute(_ attribute: String, from element: AXUIElement) -> String? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard result == .success else {
            return nil
        }

        return value as? String
    }

    private func copySelectedRange(from element: AXUIElement) -> CFRange? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value)
        guard result == .success, let value else {
            return nil
        }

        guard CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }

        var range = CFRange()
        return AXValueGetValue(value as! AXValue, .cfRange, &range) ? range : nil
    }
}
