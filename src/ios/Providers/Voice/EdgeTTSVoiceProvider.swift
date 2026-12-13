import CryptoKit
import Foundation

/// Built-in, output-only Edge neural TTS. This uses Microsoft's undocumented
/// Translator/Edge speech endpoints (the same protocol used by the supplied
/// MyVoice Edge engine), so Microsoft may change or disable it without notice.
/// Only TTS is implemented; voice cloning, local recording, Flite, cloud voice
/// vendors and the rest of MyVoice are deliberately not included.
final class EdgeTTSVoiceProvider: VoiceProvider {
    static let builtinProviderId = "__builtin_edge_tts__"
    static let voiceId = "zh-CN-XiaoxiaoNeural"
    static let voiceName = "Edge · Xiaoxiao Neural"
    private static let authEndpoint = URL(string: "https://dev.microsofttranslator.com/apps/endpoint?api-version=1.0")!
    private static let signingKey = Data(base64Encoded: "oik6PdDdMnOXemTbwvMn9de/h9lFnfBaCWbGMMZqqoSaQaqUOqjVGm5NqsmjcBI1x+sS9ugjB55HEJWRiFXYFw==")!
    private static let signingPrefix = "MSTranslatorAndroidApp"

    static let providerInstance = ProviderInstance(
        id: builtinProviderId,
        label: AppLocalized("Microsoft Edge TTS", comment: "Built-in Edge text-to-speech provider"),
        providerType: .openAI, // synthetic config; VoiceProviderFactory routes by id
        credentialType: .apiKey, // arbitrary; the Edge client endpoint needs no user key
        isEnabled: true,
        createdAt: Date(timeIntervalSince1970: 0)
    )

    private struct AccessToken: Sendable {
        let region: String
        let bearer: String
        let expiresAt: Date
    }

    private actor TokenCache {
        static let shared = TokenCache()
        private var value: AccessToken?
        func current() -> AccessToken? {
            guard let value, value.expiresAt.timeIntervalSinceNow > 30 else { return nil }
            return value
        }
        func store(_ token: AccessToken) { value = token }
    }

    init() {
        super.init(providerId: Self.builtinProviderId,
                   baseURL: "https://edge-tts.invalid", apiKey: nil)
    }

    override var supportsVoiceInput: Bool { false }
    override var supportsVoiceOutput: Bool { true }
    override func defaultVoiceOutputModel() -> String { Self.voiceId }
    override func defaultVoiceOutputVoice() -> String { Self.voiceId }

    override func transcribe(_ request: VoiceInputRequest) async throws -> VoiceInputResponse {
        throw VoiceProviderError.unsupported("Edge TTS provides speech synthesis only")
    }

    override func synthesize(_ request: VoiceOutputRequest) async throws -> Data {
        let text = request.input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw VoiceProviderError.noAudioData }
        let voice = request.voice ?? request.model ?? Self.voiceId
        guard voice == Self.voiceId else {
            throw VoiceProviderError.unsupported("Only the bundled Edge Xiaoxiao voice is enabled")
        }
        let session = self.session
        let access: AccessToken
        if let cached = await TokenCache.shared.current() {
            access = cached
        } else {
            access = try await fetchAccessToken(using: session)
            await TokenCache.shared.store(access)
        }
        return try await requestSpeech(text: text, voice: voice, access: access,
                                       speed: request.speed, using: session)
    }

    private func fetchAccessToken(using session: URLSession) async throws -> AccessToken {
        let date = Self.httpDate(Date())
        let uuid = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let urlText = Self.authEndpoint.absoluteString
        guard let marker = urlText.range(of: "://") else {
            throw VoiceProviderError.parseError("Edge authentication URL is invalid")
        }
        let signedURL = String(urlText[marker.upperBound...])
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        guard let encodedURL = signedURL.addingPercentEncoding(withAllowedCharacters: allowed) else {
            throw VoiceProviderError.parseError("Could not encode Edge authentication URL")
        }
        let material = (Self.signingPrefix + encodedURL + date + uuid).lowercased()
        let mac = HMAC<SHA256>.authenticationCode(for: Data(material.utf8), using: SymmetricKey(data: Self.signingKey))
        let signature = "\(Self.signingPrefix)::\(Data(mac).base64EncodedString())::\(date.lowercased())::\(uuid)"

        var request = URLRequest(url: Self.authEndpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.httpBody = Data()
        request.setValue("zh-Hans", forHTTPHeaderField: "Accept-Language")
        request.setValue("4.0.530a 5fe1dc6c", forHTTPHeaderField: "X-ClientVersion")
        request.setValue("0f04d16a175c411e", forHTTPHeaderField: "X-UserId")
        request.setValue("zh-Hans-CN", forHTTPHeaderField: "X-HomeGeographicRegion")
        request.setValue(uuid, forHTTPHeaderField: "X-ClientTraceId")
        request.setValue(signature, forHTTPHeaderField: "X-MT-Signature")
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/127.0.0.0 Safari/537.36 Edg/127.0.0.0",
                         forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw VoiceProviderError.parseError("Edge authentication returned a non-HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw VoiceProviderError.service("Microsoft Edge token request failed (HTTP \(http.statusCode)). The undocumented service may have changed.")
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let region = object["r"] as? String, !region.isEmpty,
              let bearer = object["t"] as? String, !bearer.isEmpty else {
            throw VoiceProviderError.parseError("Unexpected Microsoft Edge token response")
        }
        let expiry = Self.jwtExpiry(bearer) ?? Date().addingTimeInterval(8 * 60)
        return AccessToken(region: region, bearer: bearer, expiresAt: expiry)
    }

    private func requestSpeech(text: String, voice: String, access: AccessToken,
                               speed: Float?, using session: URLSession) async throws -> Data {
        guard let url = URL(string: "https://\(access.region).tts.speech.microsoft.com/cognitiveservices/v1") else {
            throw VoiceProviderError.parseError("Invalid Microsoft Edge speech endpoint")
        }
        let language = String(voice.prefix(while: { $0 != "-" })) == "zh" ? "zh-CN" : "en-US"
        let rate = speed.map { max(-50, min(100, (Double($0) - 1) * 100)) } ?? 0
        let rateText = String(format: "%+.0f%%", rate)
        let ssml = "<speak version=\"1.0\" xml:lang=\"\(language)\" xmlns=\"http://www.w3.org/2001/10/synthesis\"><voice name=\"\(voice)\"><prosody rate=\"\(rateText)\">\(Self.escapeXML(text))</prosody></voice></speak>"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.httpBody = Data(ssml.utf8)
        request.setValue("Bearer \(access.bearer)", forHTTPHeaderField: "Authorization")
        request.setValue("application/ssml+xml", forHTTPHeaderField: "Content-Type")
        // VoiceOutputPlayer's split-retry path concatenates PCM WAV chunks.
        request.setValue("riff-24khz-16bit-mono-pcm", forHTTPHeaderField: "X-Microsoft-OutputFormat")
        request.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/127.0.0.0 Safari/537.36 Edg/127.0.0.0",
                         forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw VoiceProviderError.parseError("Microsoft Edge returned a non-HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw VoiceProviderError.service("Microsoft Edge speech request failed (HTTP \(http.statusCode)). The undocumented service may have changed.")
        }
        guard !data.isEmpty else { throw VoiceProviderError.noAudioData }
        return data
    }

    private static func httpDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.string(from: date)
    }

    private static func jwtExpiry(_ token: String) -> Date? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload.append("=") }
        guard let data = Data(base64Encoded: payload),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let expiry = object["exp"] as? NSNumber else { return nil }
        return Date(timeIntervalSince1970: expiry.doubleValue)
    }

    private static func escapeXML(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
