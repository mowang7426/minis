import Foundation
import Combine

/// Passive, in-memory connection observations for model requests, keyed by the
/// stable execution-control session ID. This type never owns a request.
@MainActor
final class ChatSessionConnectionStatus: ObservableObject {
    static let shared = ChatSessionConnectionStatus()

    enum Phase { case idle, waiting, connected, retrying, failed }

    struct State {
        var phase: Phase = .idle
        var detail: String = "尚未验证模型连接"
        var since: Date = .distantPast
    }

    @Published private var states: [String: State] = [:]
    private var requestTokens: [String: UUID] = [:]

    private init() {}

    func status(for sessionID: String) -> State {
        states[sessionID] ?? State()
    }

    @discardableResult
    func begin(sessionID: String) -> UUID {
        let token = UUID()
        requestTokens[sessionID] = token
        states[sessionID] = State(phase: .waiting, detail: "正在等待模型响应", since: Date())
        return token
    }

    func retrying(sessionID: String, token: UUID) {
        guard requestTokens[sessionID] == token else { return }
        states[sessionID] = State(phase: .retrying, detail: "模型请求正在重试", since: Date())
    }

    /// Call only after consuming an actual provider event, never when a stream
    /// handle is returned or a network route appears available.
    func receivedEvent(sessionID: String, token: UUID) {
        guard requestTokens[sessionID] == token else { return }
        states[sessionID] = State(phase: .connected, detail: "已收到模型响应", since: Date())
    }

    func finish(sessionID: String, token: UUID) {
        guard requestTokens[sessionID] == token else { return }
        if states[sessionID]?.phase == .waiting || states[sessionID]?.phase == .retrying {
            states[sessionID] = State(phase: .failed, detail: "模型请求结束，未收到响应事件", since: Date())
        }
        requestTokens[sessionID] = nil
    }

    func fail(sessionID: String, token: UUID, cancelled: Bool) {
        guard requestTokens[sessionID] == token else { return }
        states[sessionID] = State(
            phase: cancelled ? .idle : .failed,
            detail: cancelled ? "模型请求已取消" : "模型请求失败",
            since: Date()
        )
        requestTokens[sessionID] = nil
    }
}
