import Foundation

/// The only Edge voice exposed by this build. Other MyVoice engines, cloned
/// voices and alternate vendors from the supplied archive are intentionally not
/// registered.
@MainActor
enum EdgeTTSVoiceCatalog {
    static let entryId = "\(EdgeTTSVoiceProvider.builtinProviderId)/\(EdgeTTSVoiceProvider.voiceId)"

    static var entry: ModelEntry {
        ModelEntry(
            uuid: EdgeTTSVoiceProvider.voiceId,
            providerInstanceId: EdgeTTSVoiceProvider.builtinProviderId,
            model: LLMModel(
                id: EdgeTTSVoiceProvider.voiceId,
                displayName: AppLocalized("Edge · 晓晓（普通话）", comment: "The only built-in Microsoft Edge TTS voice"),
                provider: EdgeTTSVoiceProvider.builtinProviderId,
                modalityOverride: [.textInput, .audioOutput]
            ),
            isHidden: true
        )
    }

    static func entry(forCompositeId id: String) -> ModelEntry? {
        guard id == entryId else { return nil }
        return entry
    }
}
