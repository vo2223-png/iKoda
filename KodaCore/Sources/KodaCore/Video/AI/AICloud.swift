import Foundation

/// Talks to the cloud providers: lists a key's text models and asks one for a reply. The key is
/// sent only to the provider's own API over https, in a header (never in the address, which
/// logs keep), and a redirect is never followed, so it can't be carried to another host.
public struct AICloud: Sendable {
    let session: URLSession

    /// - Parameter session: tests give one that never reaches the network.
    public init(session: URLSession? = nil) {
        self.session = session ?? Self.makeSession()
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 90
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    // MARK: Models

    /// The provider's models that write text, by name.
    public func models(_ provider: AIProvider, key: String) async throws -> [String] {
        guard let base = provider.baseURL else { return [] }
        var url = base.appending(path: "models")
        if provider == .gemini { url.append(queryItems: [URLQueryItem(name: "pageSize", value: "200")]) }
        let reply = try await send(URLRequest(url: url), provider: provider, key: key)
        let json = try JSON(data: reply)
        let names: [String]
        if provider == .gemini {
            names = json["models"].array.compactMap { model in
                guard model["supportedGenerationMethods"].array.contains(where: { $0.string == "generateContent" }),
                      let name = model["name"].string else { return nil }
                return name.hasPrefix("models/") ? String(name.dropFirst(7)) : name
            }
        } else {
            names = json["data"].array.compactMap { $0["id"].string }
        }
        return names.filter(provider.isTextModel).sorted()
    }

    // MARK: Replies

    /// The model's reply to `prompt`, as the text it wrote. With `json` the reply is asked to be
    /// one JSON object.
    public func complete(_ provider: AIProvider, model: String, key: String, instructions: String, prompt: String,
                         json: Bool) async throws -> String {
        guard let base = provider.baseURL else { throw AIError.badReply(provider) }
        guard !model.isEmpty else { throw AIError.noModel(provider) }
        var request: URLRequest
        let body: [String: Any]
        if provider.usesChatCompletions {
            request = URLRequest(url: base.appending(path: "chat/completions"))
            var chat: [String: Any] = ["model": model,
                                       "messages": [["role": "system", "content": instructions], ["role": "user", "content": prompt]]]
            if json, provider.supportsJSONMode { chat["response_format"] = ["type": "json_object"] }
            body = chat
        } else {
            // The model is part of the address: only what a model name is made of may go in it.
            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
            guard model.unicodeScalars.allSatisfy(allowed.contains) else { throw AIError.noModel(provider) }
            request = URLRequest(url: base.appending(path: "models/\(model):generateContent"))
            var gemini: [String: Any] = ["systemInstruction": ["parts": [["text": instructions]]],
                                         "contents": [["role": "user", "parts": [["text": prompt]]]]]
            if json { gemini["generationConfig"] = ["responseMimeType": "application/json"] }
            body = gemini
        }
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let reply = try JSON(data: try await send(request, provider: provider, key: key))
        let text: String?
        if provider.usesChatCompletions {
            text = reply["choices"][0]["message"]["content"].string
        } else {
            if reply["promptFeedback"]["blockReason"].exists { throw AIError.refused }
            let parts = reply["candidates"][0]["content"]["parts"].array
            text = parts.compactMap { $0["text"].string }.joined()
        }
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AIError.badReply(provider) }
        return text
    }

    // MARK: Requests

    private func send(_ request: URLRequest, provider: AIProvider, key: String) async throws -> Data {
        guard !key.isEmpty else { throw AIError.missingKey(provider) }
        var request = request
        guard request.url?.scheme == "https", request.url?.host == provider.baseURL?.host else { throw AIError.badReply(provider) }
        if provider == .gemini {
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        } else {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw AIError.network
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Self.failure(status, body: data, provider: provider) }
        return data
    }

    static func failure(_ status: Int, body: Data, provider: AIProvider) -> AIError {
        switch status {
        case 401, 403, 404: return .rejected(provider)
        case 429: return .rateLimited(provider)
        case 413: return .tooLarge
        case 400:
            // A request over the model's window comes back as a plain bad request.
            let text = String(decoding: body.prefix(2_000), as: UTF8.self).lowercased()
            return ["context", "too large", "too long", "maximum", "token"].contains { text.contains($0) } ? .tooLarge : .server(provider, status)
        default: return .server(provider, status)
        }
    }
}
