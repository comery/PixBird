import AppKit
import CoreGraphics
import Foundation

// Minimal window-id helper for reproducible screenshots: lists on-screen windows whose owner
// name contains the filter (default: PixBird), optionally restricted to one process id.
//
// Output lines: "<windowNumber>\t<layer>\t<pid>\t<owner>\t<width>x<height>"
// Use `-l <windowNumber>` with `screencapture` to capture just that window.
//
// Compiled on demand by scripts/capture_window.sh with the Xcode toolchain.

var filter = "PixBird"
var pidFilter: Int?
var activate = false
var index = 1
let arguments = CommandLine.arguments
while index < arguments.count {
    switch arguments[index] {
    case "--pid":
        index += 1
        if index < arguments.count { pidFilter = Int(arguments[index]) }
    case "--filter":
        index += 1
        if index < arguments.count { filter = arguments[index] }
    case "--activate":
        activate = true
    default:
        filter = arguments[index]
    }
    index += 1
}

/// Bring the app for `pid` to the front. A directly-launched debug app can keep its windows
/// unordered ("not on screen") until it is activated; NSRunningApplication activation needs no
/// Accessibility permission and targets exactly the process we started (unlike
/// `tell application "PixBird"`, which may resolve to another installed copy).
if activate, let pidFilter {
    let app = NSRunningApplication(processIdentifier: pid_t(pidFilter))
    _ = app?.activate(options: [.activateAllWindows])
    Thread.sleep(forTimeInterval: 0.35)
}

let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
guard let windowList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
    exit(1)
}

for window in windowList {
    let owner = window[kCGWindowOwnerName as String] as? String ?? ""
    guard owner.contains(filter) else { continue }
    let pid = window[kCGWindowOwnerPID as String] as? Int ?? 0
    if let pidFilter, pid != pidFilter { continue }
    let number = window[kCGWindowNumber as String] as? Int ?? 0
    let layer = window[kCGWindowLayer as String] as? Int ?? 0
    let bounds = window[kCGWindowBounds as String] as? [String: Any] ?? [:]
    let width = (bounds["Width"] as? NSNumber)?.intValue ?? 0
    let height = (bounds["Height"] as? NSNumber)?.intValue ?? 0
    print("\(number)\t\(layer)\t\(pid)\t\(owner)\t\(width)x\(height)")
}
