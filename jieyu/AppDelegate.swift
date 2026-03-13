import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let speechController = SpeechInputViewModel()

    private var overlayController: SpeechOverlayWindowController?
    private var shortcutMonitor: GlobalShortcutMonitor?

    func applicationDidFinishLaunching(_ notification: Notification) {
        overlayController = SpeechOverlayWindowController(viewModel: speechController)
        speechController.onOverlayVisibilityChanged = { [weak self] isVisible in
            if isVisible {
                self?.overlayController?.show()
            } else {
                self?.overlayController?.hide()
            }
        }

        shortcutMonitor = GlobalShortcutMonitor()
        shortcutMonitor?.shortcut = speechController.selectedShortcut
        shortcutMonitor?.onPress = { [weak self] in
            Task { @MainActor in
                self?.speechController.handleShortcutPressed()
            }
        }
        shortcutMonitor?.onRelease = { [weak self] in
            Task { @MainActor in
                self?.speechController.handleShortcutReleased()
            }
        }
        shortcutMonitor?.onRegistrationError = { [weak self] message in
            Task { @MainActor in
                self?.speechController.handleShortcutRegistrationError(message)
            }
        }
        shortcutMonitor?.start()

        speechController.onShortcutChanged = { [weak self] shortcut in
            self?.shortcutMonitor?.shortcut = shortcut
        }

        speechController.refreshPermissions(requestIfNeeded: false)
    }

    func applicationWillTerminate(_ notification: Notification) {
        shortcutMonitor?.stop()
    }
}
