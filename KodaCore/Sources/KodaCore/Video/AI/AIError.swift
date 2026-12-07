import Foundation

/// Why a provider couldn't read a video, in words for the listener.
public enum AIError: LocalizedError, Sendable, Equatable {
    case missingKey(AIProvider)
    case noModel(AIProvider)
    /// The key or the model isn't allowed (HTTP 401 or 403).
    case rejected(AIProvider)
    case rateLimited(AIProvider)
    /// The request was bigger than the model takes; the reader tries again with less.
    case tooLarge
    /// The service's safety filters declined it.
    case refused
    case badReply(AIProvider)
    case server(AIProvider, Int)
    case network

    public var errorDescription: String? {
        switch self {
        case .missingKey(let provider): "Add your \(provider.title) API key in Settings first."
        case .noModel(let provider): "Choose a \(provider.title) model first."
        case .rejected(let provider): "\(provider.title) didn't accept the API key or the model. Check them in Settings."
        case .rateLimited(let provider): "\(provider.title)'s rate limit or quota was reached. Try again in a moment."
        case .tooLarge: "This video is too long for the model."
        case .refused: "The model won't answer this one. Try asking another way."
        case .badReply(let provider): "\(provider.title) didn't send a usable answer. Try another model."
        case .server(let provider, let status): "\(provider.title) answered with HTTP \(status). Check the model and your account."
        case .network: "Couldn't reach the service. Check your connection."
        }
    }
}
