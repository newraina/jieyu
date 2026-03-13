import Combine
import Foundation

struct TranscriptSegment: Identifiable {
    let sentence: FunASRSentence
    let billedDuration: Int?

    var id: String { sentence.id }
}

@MainActor
final class SpeechInputViewModel: ObservableObject {
    private enum DefaultsKey {
        static let shortcutPreset = "shortcut.preset"
    }

    @Published var apiKey: String
    @Published var selectedRegion: FunASRRegion = .china
    @Published var selectedShortcut: ShortcutPreset {
        didSet {
            guard oldValue != selectedShortcut else {
                return
            }

            UserDefaults.standard.set(selectedShortcut.rawValue, forKey: DefaultsKey.shortcutPreset)
            onShortcutChanged?(selectedShortcut)
        }
    }
    @Published var statusText = "待机"
    @Published var interimText = ""
    @Published var committedSegments: [TranscriptSegment] = []
    @Published var errorText: String?
    @Published var isRunning = false
    @Published var isOverlayVisible = false
    @Published var permissions = PermissionsManager.currentState()

    var onOverlayVisibilityChanged: ((Bool) -> Void)?
    var onShortcutChanged: ((ShortcutPreset) -> Void)?

    private let recognizer = FunASRRealtimeClient()
    private let microphone = MicrophoneAudioCapture()
    private let textInsertionService = TextInsertionService()
    private let keychainAccount = "dashscope.api-key"
    private var overlayHideTask: Task<Void, Never>?

    init() {
        selectedShortcut = ShortcutPreset(rawValue: UserDefaults.standard.string(forKey: DefaultsKey.shortcutPreset) ?? "")
            ?? .optionSpace
        apiKey = KeychainStore.load(account: keychainAccount)
            ?? ProcessInfo.processInfo.environment["DASHSCOPE_API_KEY"]
            ?? ""

        recognizer.onEvent = { [weak self] event in
            Task { @MainActor in
                self?.handle(event)
            }
        }
    }

    var finalText: String {
        committedSegments
            .map(\.sentence.text)
            .joined()
    }

    var shortcutDescription: String {
        selectedShortcut.holdDescription
    }

    var overlayTitle: String {
        if isRunning {
            return "正在识别"
        }

        if errorText != nil {
            return "识别失败"
        }

        if !finalText.isEmpty {
            return "识别完成"
        }

        return "解语"
    }

    var overlayText: String {
        if let errorText, !errorText.isEmpty {
            return errorText
        }

        if !interimText.isEmpty {
            return displayText(includeInterim: true)
        }

        if !finalText.isEmpty {
            return finalText
        }

        return selectedShortcut.startPrompt
    }

    func clearTranscript() {
        interimText = ""
        committedSegments.removeAll()
        errorText = nil
        statusText = isRunning ? "识别中" : "待机"
    }

    func refreshPermissions(requestIfNeeded: Bool) {
        permissions = requestIfNeeded ? PermissionsManager.requestMissingPermissions() : PermissionsManager.currentState()
    }

    func handleShortcutRegistrationError(_ message: String) {
        errorText = message
        statusText = "快捷键不可用"
        showOverlay()
        scheduleOverlayHide(after: 2.2)
    }

    func handleShortcutPressed() {
        guard !isRunning else {
            return
        }

        refreshPermissions(requestIfNeeded: false)
        if !permissions.isReadyForDictationInsertion {
            refreshPermissions(requestIfNeeded: true)
        }

        guard permissions.isReadyForDictationInsertion else {
            errorText = permissions.guidanceText
            statusText = "缺少权限"
            showOverlay()
            scheduleOverlayHide(after: 2.2)
            return
        }

        Task {
            await startRecognition()
        }
    }

    func handleShortcutReleased() {
        guard isRunning else {
            return
        }

        Task {
            await stopRecognitionAndInsert()
        }
    }

    private func startRecognition() async {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            errorText = "请先填写 DashScope API Key。"
            statusText = "缺少配置"
            showOverlay()
            scheduleOverlayHide(after: 2.0)
            return
        }

        do {
            try KeychainStore.save(trimmedKey, account: keychainAccount)
        } catch {
            errorText = error.localizedDescription
            statusText = "无法保存配置"
            showOverlay()
            scheduleOverlayHide(after: 2.0)
            return
        }

        overlayHideTask?.cancel()
        statusText = "连接中"
        errorText = nil
        interimText = ""
        committedSegments.removeAll()
        showOverlay()

        let configuration = FunASRConfiguration.default(apiKey: trimmedKey, region: selectedRegion)
        let recognizer = self.recognizer

        do {
            try await recognizer.start(with: configuration)
            try await microphone.start { [weak self] audioData in
                guard self != nil else {
                    return
                }
                recognizer.sendAudio(audioData)
            }
            isRunning = true
            statusText = "识别中"
        } catch {
            await recognizer.stop()
            microphone.stop()
            isRunning = false
            statusText = "连接失败"
            errorText = error.localizedDescription
            scheduleOverlayHide(after: 2.0)
        }
    }

    private func stopRecognitionAndInsert() async {
        microphone.stop()
        statusText = "收尾中"
        await recognizer.stop()
        isRunning = false
        interimText = ""

        if let errorText {
            statusText = "识别失败"
            self.errorText = errorText
            scheduleOverlayHide(after: 2.0)
            return
        }

        let text = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            statusText = "未识别到内容"
            scheduleOverlayHide(after: 1.2)
            return
        }

        let inserted = textInsertionService.insert(text)
        if inserted {
            statusText = "已填入输入框"
        } else {
            errorText = "未能把识别结果写入当前输入框，请检查辅助功能权限。"
            statusText = "填入失败"
        }

        scheduleOverlayHide(after: 1.0)
    }

    private func handle(_ event: FunASRClientEvent) {
        switch event {
        case .taskStarted:
            statusText = "识别中"
        case .partial(let sentence):
            interimText = sentence.text
        case .final(let sentence, let billedDuration):
            interimText = ""
            committedSegments.append(TranscriptSegment(sentence: sentence, billedDuration: billedDuration))
        case .taskFinished:
            interimText = ""
        case .failed(let message):
            errorText = message
            isRunning = false
            statusText = "识别失败"
            scheduleOverlayHide(after: 2.0)
        }
    }

    private func displayText(includeInterim: Bool) -> String {
        let committedText = finalText
        guard includeInterim, !interimText.isEmpty else {
            return committedText
        }

        if committedText.isEmpty {
            return interimText
        }

        return committedText + interimText
    }

    private func showOverlay() {
        if !isOverlayVisible {
            isOverlayVisible = true
            onOverlayVisibilityChanged?(true)
        }
    }

    private func hideOverlay() {
        if isOverlayVisible {
            isOverlayVisible = false
            onOverlayVisibilityChanged?(false)
        }
    }

    private func scheduleOverlayHide(after delay: TimeInterval) {
        overlayHideTask?.cancel()
        overlayHideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            hideOverlay()
        }
    }
}
