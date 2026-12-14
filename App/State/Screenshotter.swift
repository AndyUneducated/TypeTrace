import AppKit
import SwiftUI

/// Renders every page to PNG files (used with `--demo --screenshots <dir>` to
/// produce the README images). Draws offscreen; needs no screen-recording permission.
@MainActor
enum Screenshotter {
    static func run(state: AppState, directory: String) async {
        let size = CGSize(width: 1040, height: 720)
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        state.range = TimeRange(unit: .month, anchor: Date())
        for language in [AppState.Language.en, .zhHans] {
            state.language = language
            for (appearanceName, suffix) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
                for route in Route.allCases {
                    let root = MainWindow(initial: route)
                        .environment(state)
                        .environment(\.locale, state.locale)
                        .frame(width: size.width, height: size.height)
                    let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size),
                                          styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: appearanceName)
                    window.titlebarAppearsTransparent = true
                    window.isReleasedWhenClosed = false
                    let host = NSHostingView(rootView: root)
                    window.contentView = host
                    window.orderFrontRegardless()
                    try? await Task.sleep(for: .milliseconds(700))
                    host.layoutSubtreeIfNeeded()
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        let name = "\(route.rawValue)-\(suffix)-\(language == .en ? "en" : "zh").png"
                        try? rep.representation(using: .png, properties: [:])?
                            .write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
                    }
                    window.close()
                }
            }
        }
    }
}
