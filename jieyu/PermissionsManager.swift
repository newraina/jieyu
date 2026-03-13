import ApplicationServices

struct PermissionsState {
    let canControlFocusedElement: Bool

    var isReadyForDictationInsertion: Bool {
        canControlFocusedElement
    }

    var guidanceText: String? {
        if canControlFocusedElement {
            return nil
        }

        return "请在系统设置 > 隐私与安全性中允许解语的“辅助功能”。解语会通过 macOS 辅助功能接口把识别结果写回当前焦点输入框，不再需要“输入监控”权限。"
    }
}

enum PermissionsManager {
    static func currentState() -> PermissionsState {
        PermissionsState(
            canControlFocusedElement: AXIsProcessTrusted()
        )
    }

    static func requestMissingPermissions() -> PermissionsState {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        return PermissionsState(canControlFocusedElement: trusted)
    }
}
