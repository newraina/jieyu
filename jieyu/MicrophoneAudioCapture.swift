import AVFoundation

final class MicrophoneAudioCapture {
    enum CaptureError: LocalizedError {
        case permissionDenied
        case missingInputNode
        case unsupportedFormat
        case conversionFailed

        var errorDescription: String? {
            switch self {
            case .permissionDenied:
                return "没有麦克风权限，请在系统设置中允许解语访问麦克风。"
            case .missingInputNode:
                return "未找到可用的麦克风输入设备。"
            case .unsupportedFormat:
                return "当前麦克风音频格式不受支持。"
            case .conversionFailed:
                return "麦克风音频转码失败。"
            }
        }
    }

    private let engine = AVAudioEngine()
    private let outputFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: 16_000,
        channels: 1,
        interleaved: true
    )!
    private var converter: AVAudioConverter?
    private var onAudioData: ((Data) -> Void)?

    func start(onAudioData: @escaping (Data) -> Void) async throws {
        guard await requestPermissionIfNeeded() else {
            throw CaptureError.permissionDenied
        }

        let inputNode = engine.inputNode
        let inputFormat = inputNode.inputFormat(forBus: 0)

        guard inputFormat.channelCount > 0 else {
            throw CaptureError.missingInputNode
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            throw CaptureError.unsupportedFormat
        }

        self.converter = converter
        self.onAudioData = onAudioData

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 2_048, format: inputFormat) { [weak self] buffer, _ in
            self?.handleBuffer(buffer)
        }

        engine.prepare()
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        converter = nil
        onAudioData = nil
    }

    private func requestPermissionIfNeeded() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    continuation.resume(returning: granted)
                }
            }
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    private func handleBuffer(_ buffer: AVAudioPCMBuffer) {
        guard let converter else {
            return
        }

        let ratio = outputFormat.sampleRate / buffer.format.sampleRate
        let frameCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1

        guard let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: outputFormat,
            frameCapacity: max(frameCapacity, 1)
        ) else {
            return
        }

        var sourceBuffer: AVAudioPCMBuffer? = buffer
        var conversionError: NSError?
        let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            if let availableBuffer = sourceBuffer {
                outStatus.pointee = .haveData
                sourceBuffer = nil
                return availableBuffer
            } else {
                outStatus.pointee = .noDataNow
                return nil
            }
        }

        guard conversionError == nil, status != .error else {
            return
        }

        guard let audioData = outputBuffer.linearPCMData(), !audioData.isEmpty else {
            return
        }

        onAudioData?(audioData)
    }
}

private extension AVAudioPCMBuffer {
    func linearPCMData() -> Data? {
        let audioBuffer = audioBufferList.pointee.mBuffers

        guard let rawPointer = audioBuffer.mData else {
            return nil
        }

        return Data(bytes: rawPointer, count: Int(audioBuffer.mDataByteSize))
    }
}
