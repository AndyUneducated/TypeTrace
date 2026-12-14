// Clicks TypeTrace's menu bar item and then its "Open TypeTrace" button through
// the Accessibility API, and reports whether the main window came up.
//   menubar <pid>
import AppKit
import ApplicationServices

func attr<T>(_ e: AXUIElement, _ name: String) -> T? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v as? T : nil
}
func children(_ e: AXUIElement) -> [AXUIElement] { attr(e, kAXChildrenAttribute) ?? [] }
func find(_ e: AXUIElement, depth: Int = 0, where match: (AXUIElement) -> Bool) -> AXUIElement? {
    if match(e) { return e }
    guard depth < 8 else { return nil }
    for c in children(e) { if let hit = find(c, depth: depth + 1, where: match) { return hit } }
    return nil
}

let pid = pid_t(CommandLine.arguments[1])!
let app = AXUIElementCreateApplication(pid)
guard let extras: AXUIElement = attr(app, "AXExtrasMenuBar"), let item = children(extras).first else {
    print("no menu bar item found"); exit(1)
}
AXUIElementPerformAction(item, kAXPressAction as CFString)
usleep(900_000)
let button = find(app) { e in
    (attr(e, kAXRoleAttribute) as String?) == (kAXButtonRole as String)
        && ["Open TypeTrace", "打开字迹"].contains((attr(e, kAXTitleAttribute) as String?) ?? "")
}
guard let button else { print("panel opened, but no Open button found"); exit(1) }
AXUIElementPerformAction(button, kAXPressAction as CFString)
usleep(1_200_000)
let windows: [AXUIElement] = attr(app, kAXWindowsAttribute) ?? []
let main = windows.filter { (attr($0, kAXTitleAttribute) as String?) == "TypeTrace" }
let running = NSRunningApplication(processIdentifier: pid)
print("main windows: \(main.count), frontmost: \(NSWorkspace.shared.frontmostApplication?.processIdentifier == pid), dock policy regular: \(running?.activationPolicy == .regular)")
