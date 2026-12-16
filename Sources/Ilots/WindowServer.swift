import AppKit

/// Window-server calls that have no public equivalent: which spaces exist, and putting
/// one of our own windows on a space other than the active one. This is what lets each
/// desktop carry its own bar, the way macOS gives each desktop its own menu bar.
/// Every call is looked up at run time, so a missing one only disables the feature.
enum WindowServer {
    struct Display {
        let uuid: String
        let current: UInt64
        /// The space shown on this display is a native fullscreen one.
        let fullscreen: Bool
        /// The regular desktops of this display.
        let desktops: [UInt64]
        /// Its native fullscreen spaces.
        let fullscreens: [UInt64]
    }

    private typealias ConnectionFn = @convention(c) () -> Int32
    private typealias LayoutFn = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias MoveFn = @convention(c) (Int32, CFArray, UInt64) -> Void
    private typealias SpacesFn = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias ImageFn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: T.self) }
    }

    private static let connection = symbol("CGSMainConnectionID", as: ConnectionFn.self)?()
    private static let copyLayout = symbol("CGSCopyManagedDisplaySpaces", as: LayoutFn.self)
    private static let moveWindows = symbol("CGSMoveWindowsToManagedSpace", as: MoveFn.self)
    private static let copySpaces = symbol("CGSCopySpacesForWindows", as: SpacesFn.self)
    private static let createImage = symbol("CGWindowListCreateImage", as: ImageFn.self)

    private static let fullscreenType = 4

    private static func id(_ space: [String: Any]) -> UInt64? {
        ((space["id64"] ?? space["ManagedSpaceID"]) as? NSNumber)?.uint64Value
    }

    static func displays() -> [Display]? {
        guard let connection, moveWindows != nil, copySpaces != nil,
              let raw = copyLayout?(connection)?.takeRetainedValue() as? [[String: Any]] else { return nil }
        return raw.compactMap { d in
            guard let uuid = d["Display Identifier"] as? String,
                  let current = d["Current Space"] as? [String: Any], let currentID = id(current),
                  let spaces = d["Spaces"] as? [[String: Any]] else { return nil }
            let desktops = spaces.filter { ($0["type"] as? Int) == 0 }.compactMap(id)
            let fullscreens = spaces.filter { ($0["type"] as? Int) == fullscreenType }.compactMap(id)
            return Display(uuid: uuid, current: currentID, fullscreen: (current["type"] as? Int) == fullscreenType,
                           desktops: desktops, fullscreens: fullscreens)
        }
    }

    static func spaces(of window: NSWindow) -> [UInt64] {
        guard let connection, let copySpaces else { return [] }
        let list = copySpaces(connection, 7, [window.windowNumber] as CFArray)?.takeRetainedValue() as? [NSNumber]
        return list?.map(\.uint64Value) ?? []
    }

    /// Returns false when the window did not end up on that space.
    static func move(_ window: NSWindow, to space: UInt64) -> Bool {
        guard let connection, let moveWindows else { return false }
        if spaces(of: window) == [space] { return true }
        moveWindows(connection, [window.windowNumber] as CFArray, space)
        return spaces(of: window) == [space]
    }

    /// What the window server currently holds for one of our own windows, on whatever
    /// space it is (an app may read its own windows without the screen recording permission).
    static func image(of window: NSWindow) -> CGImage? {
        let includingWindow: UInt32 = 1 << 3, ignoreFraming: UInt32 = 1 << 0, bestResolution: UInt32 = 1 << 3
        return createImage?(.null, includingWindow, UInt32(window.windowNumber), ignoreFraming | bestResolution)?
            .takeRetainedValue()
    }
}
