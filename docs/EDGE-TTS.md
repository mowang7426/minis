# Microsoft Edge TTS (single voice)

This integration adds exactly one output-only voice to the built-in Voice Output picker: **Microsoft Edge Xiaoxiao Neural** (`zh-CN-XiaoxiaoNeural`). It is separate from the Apple System voices and does not add voice input.

Only the Edge neural-synthesis path from the supplied `MyVoice.zip` was ported. The tweak, recorder, voice cloning, Flite, SILK codec, licensing subsystem, other cloud vendors, and their voices are not included. No alternate Edge voices are exposed in this first version.

## Network and compatibility

Synthesis sends the text selected for read-aloud to Microsoft-operated Translator token and regional Speech endpoints. It requires an Internet connection. The provider uses a community-reversed Microsoft client-token exchange and speech endpoint, not a documented Microsoft public TTS API; Microsoft can change or block it at any time. It needs no user-supplied API key, but availability, privacy terms, and service limits are controlled by Microsoft. It is not an offline voice. The app caches the short-lived bearer token in memory only and does not persist it.

The Edge option appears as its own built-in provider section in the voice-output model picker. Selecting the Apple System entry or Edge does not change other configured providers or the app's default output selection.
