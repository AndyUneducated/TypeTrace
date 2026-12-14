// Live capture test driver: types known keys into one specific app and reads
// back what actually landed in the focused field, so TypeTrace's counters can
// be compared with ground truth. Needs Accessibility for the process running it.
//
//   livetest type --pid <pid> [--title <text>] [--source abc|pinyin] [--delay ms] <tokens…>
//   livetest read --pid <pid>
//   livetest source [abc|pinyin|<id>]      (no argument: print the current one)
//
// Tokens: a letter or digit, word=<letters>, space, ret, bs, esc, tab, cmd+a,
// cmd+v, cmd+w, cmd+z, wait=<ms>. Every key is sent only while the target
// process is frontmost; otherwise the run stops, so stray keys never reach
// another app.
import AppKit
import ApplicationServices
import Carbon

let letters: [Character: CGKeyCode] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
    "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
    "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25, "0": 29,
]
let named: [String: (CGKeyCode, CGEventFlags)] = [
    "space": (49, []), "ret": (36, []), "bs": (51, []), "esc": (53, []), "tab": (48, []),
    "cmd+a": (0, .maskCommand), "cmd+v": (9, .maskCommand), "cmd+w": (13, .maskCommand), "cmd+z": (6, .maskCommand),
]

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

func currentSourceID() -> String {
    let src = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
    guard let p = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { return "?" }
    return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
}

func selectSource(_ name: String) {
    let id = ["abc": ProcessInfo.processInfo.environment["LIVETEST_LATIN"] ?? "com.apple.keylayout.ABC",
              "pinyin": "com.apple.inputmethod.SCIM.ITABC"][name] ?? name
    if currentSourceID() == id { return }
    let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
    guard let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource], let source = list.first else {
        fail("input source not found: \(id)")
    }
    TISSelectInputSource(source)
    usleep(400_000)
}

func focusedElement(pid: pid_t) -> AXUIElement? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &value) == .success,
          let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
}

func attribute(_ element: AXUIElement, _ name: String) -> String? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value as? String
}

func windowTitle(pid: pid_t) -> String {
    let app = AXUIElementCreateApplication(pid)
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success, let value else { return "" }
    return attribute(value as! AXUIElement, kAXTitleAttribute) ?? ""
}

func option(_ name: String, in args: inout [String]) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let value = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return value
}

var args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { fail("usage: livetest type|read|source …") }
args.removeFirst()

switch command {
case "source":
    if let name = args.first { selectSource(name) }
    print(currentSourceID())

case "sources":
    let list = TISCreateInputSourceList([kTISPropertyInputSourceIsSelectCapable as String: true] as CFDictionary, false)
        .takeRetainedValue() as! [TISInputSource]
    for source in list {
        if let p = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) {
            print(Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String)
        }
    }

case "read":
    guard let pid = option("--pid", in: &args).flatMap({ pid_t($0) }) else { fail("--pid required") }
    guard let element = focusedElement(pid: pid) else { fail("no focused element") }
    let text = attribute(element, kAXValueAttribute) ?? ""
    var han = 0, latin = 0, digit = 0, other = 0
    for ch in text where !ch.isWhitespace {
        let v = ch.unicodeScalars.first!.value
        if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) { han += 1 }
        else if ch.isASCII && ch.isLetter { latin += 1 }
        else if ch.isNumber { digit += 1 }
        else { other += 1 }
    }
    let role = attribute(element, kAXRoleAttribute) ?? "?"
    print("role=\(role) han=\(han) latin=\(latin) digit=\(digit) other=\(other) text=\(String(reflecting: text))")

case "type":
    guard let pid = option("--pid", in: &args).flatMap({ pid_t($0) }) else { fail("--pid required") }
    let title = option("--title", in: &args)
    let delay = UInt32(option("--delay", in: &args) ?? "70") ?? 70
    if let source = option("--source", in: &args) { selectSource(source) }
    guard let app = NSRunningApplication(processIdentifier: pid) else { fail("no such process") }
    app.activate()
    usleep(600_000)
    if let title, !windowTitle(pid: pid).contains(title) { fail("focused window is not the test window: \(windowTitle(pid: pid))") }

    let source = CGEventSource(stateID: .hidSystemState)
    func press(_ code: CGKeyCode, _ flags: CGEventFlags) {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            fail("target lost focus to \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"); stopped")
        }
        if let title, !windowTitle(pid: pid).contains(title) { fail("test window lost focus; stopped") }
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
            usleep(12_000)
        }
        usleep(delay * 1000)
    }
    for token in args {
        if let key = named[token] {
            press(key.0, key.1)
        } else if token.hasPrefix("wait=") {
            usleep((UInt32(token.dropFirst(5)) ?? 0) * 1000)
        } else if token.hasPrefix("word=") {
            for ch in token.dropFirst(5) {
                guard let code = letters[ch] else { fail("unknown key: \(ch)") }
                press(code, [])
            }
        } else if token.count == 1, let code = letters[Character(token)] {
            press(code, [])
        } else {
            fail("unknown token: \(token)")
        }
    }

default:
    fail("unknown command: \(command)")
}
