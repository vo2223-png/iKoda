import Foundation

/// Who reads a video's transcript for Ask and Summarize: Apple Intelligence on the device, or a
/// cloud service the listener has an API key for. The transcript leaves the device only for the
/// cloud ones.
public enum AIProvider: String, CaseIterable, Identifiable, Sendable, Codable {
    case apple, openAI, gemini, groq, nvidia

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .apple: "Apple Intelligence"
        case .openAI: "OpenAI"
        case .gemini: "Google Gemini"
        case .groq: "Groq"
        case .nvidia: "NVIDIA"
        }
    }

    public var isCloud: Bool { self != .apple }

    /// The service's API, fixed: a key is only ever sent here. Nil for the on-device model.
    /// The one host this provider's key and transcripts are ever sent to; nil on the device.
    public var host: String? { baseURL?.host() }

    var baseURL: URL? {
        switch self {
        case .apple: nil
        case .openAI: URL(string: "https://api.openai.com/v1")
        case .gemini: URL(string: "https://generativelanguage.googleapis.com/v1beta")
        case .groq: URL(string: "https://api.groq.com/openai/v1")
        case .nvidia: URL(string: "https://integrate.api.nvidia.com/v1")
        }
    }

    /// OpenAI, Groq and NVIDIA speak the same chat-completions API; Gemini has its own.
    var usesChatCompletions: Bool { self == .openAI || self == .groq || self == .nvidia }

    /// Whether the service honours `response_format: json_object`; NVIDIA's models are asked
    /// for JSON in the instructions alone.
    var supportsJSONMode: Bool { self == .openAI || self == .groq }

    /// Words of transcript read in one go. Far under the models' windows: the free tiers of the
    /// smaller services refuse a request over their per-minute token allowance, and a longer
    /// video is simply read in sections.
    var sectionWords: Int {
        switch self {
        case .apple: 1_500
        case .openAI: 40_000
        case .gemini: 80_000
        case .groq: 6_000
        case .nvidia: 12_000
        }
    }

    /// The services list every model they have; Ask needs the ones that write text.
    func isTextModel(_ model: String) -> Bool {
        let id = model.lowercased()
        let others = ["embed", "rerank", "whisper", "tts", "speech", "audio", "transcribe", "realtime", "moderation",
                      "dall-e", "image", "imagen", "veo", "guard", "safety", "clip", "parakeet", "canary", "vila"]
        return !others.contains { id.contains($0) }
    }
}
