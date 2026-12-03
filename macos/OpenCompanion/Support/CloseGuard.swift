import AppKit
import SwiftUI

/// Asks before a window closes. Put it in the background of a window's content: when
/// `shouldAsk` is true, closing the window (red button or ⌘W) calls `ask` instead of closing.
struct CloseGuard: NSViewRepresentable {
    let shouldAsk: Bool
    let ask: () -> Void

    func makeCoordinator() -> Proxy { Proxy() }

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let proxy = context.coordinator
        proxy.shouldAsk = shouldAsk
        proxy.ask = ask
        Task {
            // Stand in front of the window's own delegate, passing everything else through to it.
            guard let window = view.window, window.delegate !== proxy else { return }
            proxy.original = window.delegate
            window.delegate = proxy
        }
    }

    final class Proxy: NSObject, NSWindowDelegate {
        /// The window's own delegate. Only ever touched on the main thread, where AppKit calls
        /// delegates; marked unsafe because the forwarding overrides below can't say so.
        nonisolated(unsafe) weak var original: (any NSWindowDelegate)?
        var shouldAsk = false
        var ask: () -> Void = {}

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard shouldAsk else { return original?.windowShouldClose?(sender) ?? true }
            ask()
            return false
        }

        nonisolated override func responds(to selector: Selector!) -> Bool {
            if selector == #selector(NSWindowDelegate.windowShouldClose(_:)) { return true }
            return (original?.responds(to: selector) ?? false) || super.responds(to: selector)
        }

        nonisolated override func forwardingTarget(for selector: Selector!) -> Any? { original }
    }
}
