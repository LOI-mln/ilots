import AppKit
import ApplicationServices

/// A real macOS menu, opened by pressing the system's own menu bar item through the
/// accessibility API. Those items sit under the bar: hidden, but alive.
enum SystemMenu: String {
    case controlCenter = "Centre de contrôle"
    case wifi = "Wi-Fi"

    /// Looked for in an item's identifier (com.apple.menuextra.wifi) and description
    /// ("Wi‑Fi", "Centre de contrôle"), both reduced to bare lowercase letters.
    fileprivate var needles: [String] {
        switch self {
        case .controlCenter: return ["controlcenter", "centredecontrole", "bentobox"]
        case .wifi: return ["wifi"]
        }
    }
}

enum SystemMenus {
    private static let queue = DispatchQueue(label: "ilots.systemmenus", qos: .userInitiated)

    static var trusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt and lists the app under Privacy > Accessibility.
    static func requestAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    private static var controlCenterPID: pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter").first?.processIdentifier
    }

    /// True while Control Center shows one of its popups (its menu bar items are
    /// windows too, but never taller than the menu bar).
    static func popupIsOpen() -> Bool {
        guard let pid = controlCenterPID else { return false }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { w in
            guard (w[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: dict) else { return false }
            return b.height > 80
        }
    }

    /// Presses the menu bar item. `done(false)` means it could not be found or pressed.
    static func open(_ menu: SystemMenu, done: @escaping (Bool) -> Void) {
        queue.async {
            let ok = press(menu)
            DispatchQueue.main.async { done(ok) }
        }
    }

    private static func press(_ menu: SystemMenu) -> Bool {
        guard let pid = controlCenterPID else {
            log("\(menu.rawValue): Control Center ne tourne pas")
            return false
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.5)

        var bars: [AXUIElement] = []
        if let extras = element(app, "AXExtrasMenuBar") { bars.append(extras) }
        bars += children(app).filter { string($0, kAXRoleAttribute) == kAXMenuBarRole }
        var items: [(element: AXUIElement, id: String, desc: String)] = []
        for bar in bars { collect(bar, depth: 2, into: &items) }

        // An identifier names exactly one item, a description may mention others.
        let match = items.first { item in menu.needles.contains { item.id.hasSuffix($0) } }
            ?? items.first { item in menu.needles.contains { item.desc.contains($0) } }
        guard let match else {
            let seen = Set(items.map { "\($0.id)/\($0.desc)" }).sorted().joined(separator: ", ")
            log("\(menu.rawValue): élément introuvable parmi [\(seen)]")
            // Wi-Fi taken out of the menu bar: Control Center still has it.
            return menu == .wifi ? press(.controlCenter) : false
        }
        let status = AXUIElementPerformAction(match.element, kAXPressAction as CFString)
        // A menu that tracks the mouse keeps the call waiting until it times out: it did open.
        let ok = status == .success || status == .cannotComplete
        log("\(menu.rawValue): \(ok ? "ouvert" : "échec") (\(match.id), AX \(status.rawValue))")
        return ok
    }

    // MARK: Accessibility helpers

    private static func value(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    private static func string(_ e: AXUIElement, _ name: String) -> String {
        value(e, name) as? String ?? ""
    }

    private static func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = value(e, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    private static func children(_ e: AXUIElement) -> [AXUIElement] {
        value(e, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func bare(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
    }

    private static func collect(_ e: AXUIElement, depth: Int,
                                into out: inout [(element: AXUIElement, id: String, desc: String)]) {
        for child in children(e) {
            let id = bare(string(child, kAXIdentifierAttribute).split(separator: ".").last.map(String.init) ?? "")
            let desc = bare(string(child, kAXDescriptionAttribute) + string(child, kAXTitleAttribute))
            if !id.isEmpty || !desc.isEmpty { out.append((child, id, desc)) }
            if depth > 1 { collect(child, depth: depth - 1, into: &out) }
        }
    }
}
