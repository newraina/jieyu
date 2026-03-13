import Foundation

enum FunASRRegion: String, CaseIterable, Identifiable {
    case china = "cn-beijing"
    case international = "intl-singapore"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .china:
            return "中国内地"
        case .international:
            return "国际"
        }
    }

    var endpointURL: URL {
        switch self {
        case .china:
            return URL(string: "wss://dashscope.aliyuncs.com/api-ws/v1/inference")!
        case .international:
            return URL(string: "wss://dashscope-intl.aliyuncs.com/api-ws/v1/inference")!
        }
    }
}

struct FunASRConfiguration {
    let apiKey: String
    let region: FunASRRegion
    let modelName: String
    let sampleRate: Int
    let format: String
    let semanticPunctuationEnabled: Bool
    let maxSentenceSilence: Int
    let heartbeatEnabled: Bool

    static func `default`(apiKey: String, region: FunASRRegion) -> FunASRConfiguration {
        FunASRConfiguration(
            apiKey: apiKey,
            region: region,
            modelName: "fun-asr-realtime",
            sampleRate: 16_000,
            format: "pcm",
            semanticPunctuationEnabled: true,
            maxSentenceSilence: 600,
            heartbeatEnabled: true
        )
    }
}

struct FunASRWord: Decodable, Identifiable {
    let beginTime: Int
    let endTime: Int
    let text: String

    var id: String {
        "\(beginTime)-\(endTime)-\(text)"
    }
}

struct FunASRSentence: Decodable, Identifiable {
    let beginTime: Int
    let endTime: Int?
    let text: String
    let heartbeat: Bool?
    let sentenceEnd: Bool
    let words: [FunASRWord]?

    var id: String {
        "\(beginTime)-\(endTime ?? -1)-\(text)"
    }
}

enum FunASRClientEvent {
    case taskStarted
    case partial(FunASRSentence)
    case final(FunASRSentence, billedDuration: Int?)
    case taskFinished
    case failed(String)
}

final class FunASRRealtimeClient {
    var onEvent: ((FunASRClientEvent) -> Void)?

    private var webSocketTask: URLSessionWebSocketTask?
    private var currentTaskID = ""
    private var isTaskStarted = false
    private var isTaskFinished = false
    private var isStopping = false
    private var startContinuation: CheckedContinuation<Void, Error>?
    private var finishContinuation: CheckedContinuation<Void, Never>?
    private let sendQueue = DispatchQueue(label: "com.jieyu.funasr.send")
    private lazy var session = URLSession(configuration: .default)

    func start(with configuration: FunASRConfiguration) async throws {
        await stopIfNeededBeforeRestart()

        var request = URLRequest(url: configuration.region.endpointURL)
        request.setValue("bearer \(configuration.apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("Jieyu/0.1 (macOS)", forHTTPHeaderField: "user-agent")

        let task = session.webSocketTask(with: request)
        webSocketTask = task
        currentTaskID = Self.makeTaskID()
        isTaskStarted = false
        isTaskFinished = false
        isStopping = false

        task.resume()
        receiveNextMessage()

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            startContinuation = continuation
            let runTask = RunTaskMessage(taskID: currentTaskID, configuration: configuration)
            send(text: runTask.jsonString) { [weak self] error in
                if let error {
                    self?.resumeStartIfNeeded(with: error)
                }
            }
        }
    }

    func sendAudio(_ data: Data) {
        guard isTaskStarted, !isTaskFinished else {
            return
        }

        sendQueue.async { [weak self] in
            guard let self,
                  let webSocketTask = self.webSocketTask,
                  self.isTaskStarted,
                  !self.isTaskFinished else {
                return
            }

            webSocketTask.send(.data(data)) { [weak self] error in
                if let error {
                    self?.handleFailure(error.localizedDescription)
                }
            }
        }
    }

    func stop() async {
        guard let webSocketTask else {
            cleanup()
            return
        }

        isStopping = true

        if isTaskStarted, !isTaskFinished {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                finishContinuation = continuation
                let finishTask = FinishTaskMessage(taskID: currentTaskID)
                send(text: finishTask.jsonString) { [weak self] error in
                    if error != nil {
                        self?.resumeFinishIfNeeded()
                    }
                }
            }
        }

        webSocketTask.cancel(with: .normalClosure, reason: nil)
        cleanup()
    }

    private func stopIfNeededBeforeRestart() async {
        guard webSocketTask != nil else {
            return
        }

        await stop()
    }

    private func receiveNextMessage() {
        webSocketTask?.receive { [weak self] result in
            guard let self else {
                return
            }

            switch result {
            case .failure(let error):
                self.handleFailure(error.localizedDescription)
            case .success(let message):
                switch message {
                case .string(let text):
                    self.handleMessage(text)
                    if !self.isTaskFinished {
                        self.receiveNextMessage()
                    }
                case .data:
                    if !self.isTaskFinished {
                        self.receiveNextMessage()
                    }
                @unknown default:
                    if !self.isTaskFinished {
                        self.receiveNextMessage()
                    }
                }
            }
        }
    }

    private func handleMessage(_ text: String) {
        guard let data = text.data(using: .utf8) else {
            return
        }

        do {
            let message = try JSONDecoder.funASR.decode(ServerMessage.self, from: data)
            switch message.header.event {
            case "task-started":
                isTaskStarted = true
                resumeStartIfNeeded()
                onEvent?(.taskStarted)
            case "result-generated":
                guard let sentence = message.payload?.output?.sentence else {
                    return
                }

                if sentence.heartbeat == true {
                    return
                }

                if sentence.sentenceEnd {
                    onEvent?(.final(sentence, billedDuration: message.payload?.usage?.duration))
                } else {
                    onEvent?(.partial(sentence))
                }
            case "task-finished":
                isTaskFinished = true
                onEvent?(.taskFinished)
                resumeFinishIfNeeded()
            case "task-failed":
                handleFailure(message.header.errorMessage ?? "Fun-ASR 任务失败。")
            default:
                break
            }
        } catch {
            handleFailure("无法解析 Fun-ASR 返回结果：\(error.localizedDescription)")
        }
    }

    private func handleFailure(_ message: String) {
        guard !isStopping else {
            resumeFinishIfNeeded()
            return
        }

        resumeStartIfNeeded(with: ClientError.connectionFailed(message))
        isTaskFinished = true
        onEvent?(.failed(message))
        resumeFinishIfNeeded()
    }

    private func send(text: String, completion: @escaping (Error?) -> Void) {
        guard let webSocketTask else {
            completion(ClientError.connectionFailed("WebSocket 未初始化。"))
            return
        }

        webSocketTask.send(.string(text)) { error in
            completion(error)
        }
    }

    private func resumeStartIfNeeded() {
        startContinuation?.resume()
        startContinuation = nil
    }

    private func resumeStartIfNeeded(with error: Error) {
        startContinuation?.resume(throwing: error)
        startContinuation = nil
    }

    private func resumeFinishIfNeeded() {
        finishContinuation?.resume()
        finishContinuation = nil
    }

    private func cleanup() {
        webSocketTask = nil
        currentTaskID = ""
        isTaskStarted = false
        isTaskFinished = false
        startContinuation = nil
        finishContinuation = nil
    }

    private static func makeTaskID() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }
}

private enum ClientError: LocalizedError {
    case connectionFailed(String)

    var errorDescription: String? {
        switch self {
        case .connectionFailed(let message):
            return message
        }
    }
}

private struct RunTaskMessage: Encodable {
    let header: Header
    let payload: Payload

    init(taskID: String, configuration: FunASRConfiguration) {
        header = Header(action: "run-task", taskId: taskID, streaming: "duplex")
        payload = Payload(
            taskGroup: "audio",
            task: "asr",
            function: "recognition",
            model: configuration.modelName,
            parameters: Parameters(
                format: configuration.format,
                sampleRate: configuration.sampleRate,
                semanticPunctuationEnabled: configuration.semanticPunctuationEnabled,
                maxSentenceSilence: configuration.maxSentenceSilence,
                heartbeat: configuration.heartbeatEnabled
            ),
            input: EmptyObject()
        )
    }

    var jsonString: String {
        let encoder = JSONEncoder.funASR
        let data = try! encoder.encode(self)
        return String(decoding: data, as: UTF8.self)
    }

    struct Header: Encodable {
        let action: String
        let taskId: String
        let streaming: String
    }

    struct Payload: Encodable {
        let taskGroup: String
        let task: String
        let function: String
        let model: String
        let parameters: Parameters
        let input: EmptyObject
    }

    struct Parameters: Encodable {
        let format: String
        let sampleRate: Int
        let semanticPunctuationEnabled: Bool
        let maxSentenceSilence: Int
        let heartbeat: Bool
    }
}

private struct FinishTaskMessage: Encodable {
    let header: Header
    let payload: Payload

    init(taskID: String) {
        header = Header(action: "finish-task", taskId: taskID, streaming: "duplex")
        payload = Payload(input: EmptyObject())
    }

    var jsonString: String {
        let encoder = JSONEncoder.funASR
        let data = try! encoder.encode(self)
        return String(decoding: data, as: UTF8.self)
    }

    struct Header: Encodable {
        let action: String
        let taskId: String
        let streaming: String
    }

    struct Payload: Encodable {
        let input: EmptyObject
    }
}

private struct EmptyObject: Codable {}

private struct ServerMessage: Decodable {
    let header: ResponseHeader
    let payload: ResponsePayload?
}

private struct ResponseHeader: Decodable {
    let event: String?
    let taskId: String?
    let errorCode: String?
    let errorMessage: String?
}

private struct ResponsePayload: Decodable {
    let output: ResponseOutput?
    let usage: Usage?
}

private struct ResponseOutput: Decodable {
    let sentence: FunASRSentence?
}

private struct Usage: Decodable {
    let duration: Int?
}

private extension JSONDecoder {
    static var funASR: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }
}

private extension JSONEncoder {
    static var funASR: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }
}
