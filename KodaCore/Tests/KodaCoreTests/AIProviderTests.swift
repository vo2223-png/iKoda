import Foundation
@testable import KodaCore
import Synchronization
import Testing

/// The cloud providers, against a network that never leaves the process: what is sent where
/// (the key only in a header, only to the provider's own host) and how replies are read.
@Suite("AI providers", .serialized)
struct AIProviderTests {
    /// Answers every request with `reply`, keeping what was sent.
    final class Stub: URLProtocol {
        nonisolated(unsafe) static var reply: (status: Int, body: String) = (200, "{}")
        nonisolated(unsafe) static var sent: [(request: URLRequest, body: Data)] = []

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            var body = request.httpBody ?? Data()
            if let stream = request.httpBodyStream {
                stream.open()
                var buffer = [UInt8](repeating: 0, count: 4_096)
                while stream.hasBytesAvailable {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    if count <= 0 { break }
                    body.append(buffer, count: count)
                }
                stream.close()
            }
            Self.sent.append((request, body))
            let response = HTTPURLResponse(url: request.url!, statusCode: Self.reply.status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(Self.reply.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private func cloud(status: Int = 200, _ body: String) -> AICloud {
        Stub.reply = (status, body)
        Stub.sent = []
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        return AICloud(session: URLSession(configuration: configuration))
    }

    /// A streamed reply that writes `chunks` in turn, in `provider`'s own event shape.
    private func events(_ chunks: [String], gemini: Bool = false) throws -> String {
        try chunks.map { chunk in
            let event: [String: Any] = gemini ? ["candidates": [["content": ["parts": [["text": chunk]]]]]]
                                              : ["choices": [["delta": ["content": chunk]]]]
            return "data: " + String(decoding: try JSONSerialization.data(withJSONObject: event), as: UTF8.self) + "\n\n"
        }.joined() + (gemini ? "" : "data: [DONE]\n\n")
    }

    private func sentJSON() throws -> [String: Any] {
        let last = try #require(Stub.sent.last)
        return try #require(JSONSerialization.jsonObject(with: last.body) as? [String: Any])
    }

    // MARK: Requests

    @Test func openAIAsksForJSONWithTheKeyInAHeader() async throws {
        let api = cloud(#"{"choices":[{"message":{"content":"{\"answer\":\"hi\"}"}}]}"#)
        let text = try await api.complete(.openAI, model: "gpt-x", key: "sk-secret", instructions: "Rules", prompt: "Question", json: true)
        #expect(text.contains("answer"))
        let (request, _) = try #require(Stub.sent.last)
        #expect(request.url?.absoluteString == "https://api.openai.com/v1/chat/completions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-secret")
        #expect(request.url?.absoluteString.contains("sk-secret") == false)
        let body = try sentJSON()
        #expect(body["model"] as? String == "gpt-x")
        #expect((body["response_format"] as? [String: String])?["type"] == "json_object")
        let messages = try #require(body["messages"] as? [[String: String]])
        #expect(messages.map { $0["role"] } == ["system", "user"])
        #expect(messages.map { $0["content"] } == ["Rules", "Question"])
    }

    @Test func nvidiaIsAskedForJSONInTheInstructionsAlone() async throws {
        let api = cloud(#"{"choices":[{"message":{"content":"ok"}}]}"#)
        _ = try await api.complete(.nvidia, model: "meta/llama", key: "nv", instructions: "i", prompt: "p", json: true)
        #expect(try sentJSON()["response_format"] == nil)
        #expect(Stub.sent.last?.request.url?.host == "integrate.api.nvidia.com")
    }

    @Test func geminiUsesItsOwnShapeAndHeader() async throws {
        let api = cloud(#"{"candidates":[{"content":{"parts":[{"text":"{\"a\":1}"}]}}]}"#)
        let text = try await api.complete(.gemini, model: "gemini-flash", key: "g-secret", instructions: "Rules", prompt: "Question", json: true)
        #expect(text == #"{"a":1}"#)
        let (request, _) = try #require(Stub.sent.last)
        #expect(request.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models/gemini-flash:generateContent")
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "g-secret")
        #expect(request.url?.absoluteString.contains("g-secret") == false)
        let body = try sentJSON()
        #expect((body["generationConfig"] as? [String: String])?["responseMimeType"] == "application/json")
        #expect(((body["systemInstruction"] as? [String: Any])?["parts"] as? [[String: String]])?.first?["text"] == "Rules")
    }

    @Test func aModelNameCannotChangeTheAddress() async {
        let api = cloud("{}")
        await #expect(throws: AIError.noModel(.gemini)) {
            try await api.complete(.gemini, model: "x:generateContent?key=evil#", key: "k", instructions: "", prompt: "", json: false)
        }
        await #expect(throws: AIError.noModel(.openAI)) {
            try await api.complete(.openAI, model: "", key: "k", instructions: "", prompt: "", json: false)
        }
        #expect(Stub.sent.isEmpty)
    }

    @Test func noKeyMeansNoRequest() async {
        let api = cloud("{}")
        await #expect(throws: AIError.missingKey(.groq)) {
            try await api.models(.groq, key: "")
        }
        #expect(Stub.sent.isEmpty)
    }

    // MARK: Models

    @Test func modelListsKeepOnlyTextModels() async throws {
        let openAI = cloud(#"{"data":[{"id":"gpt-b"},{"id":"text-embedding-3"},{"id":"whisper-1"},{"id":"gpt-a"},{"id":"dall-e-3"},{"id":"gpt-4o-mini-tts"}]}"#)
        #expect(try await openAI.models(.openAI, key: "k") == ["gpt-a", "gpt-b"])
        #expect(Stub.sent.last?.request.httpMethod == "GET")

        let gemini = cloud("""
            {"models":[{"name":"models/gemini-pro","supportedGenerationMethods":["generateContent"]},
                       {"name":"models/embedding-001","supportedGenerationMethods":["embedContent"]},
                       {"name":"models/gemini-flash","supportedGenerationMethods":["generateContent","countTokens"]}]}
            """)
        #expect(try await gemini.models(.gemini, key: "k") == ["gemini-flash", "gemini-pro"])
        #expect(Stub.sent.last?.request.url?.query == "pageSize=200")
    }

    @Test func failuresAreToldApart() async {
        for (status, expected) in [(401, AIError.rejected(.groq)), (403, .rejected(.groq)), (429, .rateLimited(.groq)),
                                   (413, .tooLarge), (500, .server(.groq, 500))] {
            let api = cloud(status: status, "{}")
            await #expect(throws: expected) { try await api.models(.groq, key: "k") }
        }
        let big = cloud(status: 400, #"{"error":{"message":"This model's maximum context length is 8192 tokens"}}"#)
        await #expect(throws: AIError.tooLarge) { try await big.models(.openAI, key: "k") }
        let plain = cloud(status: 400, #"{"error":{"message":"Invalid parameter"}}"#)
        await #expect(throws: AIError.server(.openAI, 400)) { try await plain.models(.openAI, key: "k") }
    }

    @Test func aBlockedGeminiPromptIsARefusal() async {
        let api = cloud(#"{"promptFeedback":{"blockReason":"SAFETY"}}"#)
        await #expect(throws: AIError.refused) {
            try await api.complete(.gemini, model: "m", key: "k", instructions: "", prompt: "", json: true)
        }
    }

    // MARK: Reading a reply

    @Test func replyJSONIsFoundInsideAFenceAndPassageNumbersCanBeText() async throws {
        let wrapped = "Sure!\n```json\n{\"answer\":\"Because.\",\"passages\":[3,\"[7]\",\"12\"]}\n```"
        let reader = CloudReader(provider: .openAI, model: "m", key: "k", cloud: cloud(try events([wrapped])))
        let answer = try await reader.answer("Question", instructions: "Rules") { _ in }
        #expect(answer == AnswerDraft(text: "Because.", passages: [3, 7, 12]))
        // The instructions tell the model the shape to reply in.
        let system = try #require((try sentJSON()["messages"] as? [[String: String]])?.first?["content"])
        #expect(system.hasPrefix("Rules") && system.contains("\"passages\""))
    }

    @Test func summariesAndNotesAreRead() async throws {
        let summary = CloudReader(provider: .groq, model: "m", key: "k", cloud: cloud(try events(
            [#"{"overview":"About X.","moments":[{"passage":2,"title":"Start"},{"passage":5,"title":"End"}]}"#])))
        let draft = try await summary.summary("Summarize", instructions: "Rules") { _ in }
        #expect(draft == SummaryDraft(text: "About X.", moments: [MomentDraft(passage: 2, title: "Start"), MomentDraft(passage: 5, title: "End")]))

        let notes = CloudReader(provider: .groq, model: "m", key: "k", cloud: cloud(
            #"{"choices":[{"message":{"content":"{\"notes\":[{\"passage\":4,\"fact\":\"He quit.\"},{\"passage\":9}]}"}}]}"#))
        #expect(try await notes.notes("Question", instructions: "Rules") == [NoteDraft(passage: 4, fact: "He quit.")])
    }

    @Test func aReplyThatIsNotJSONIsNotAnAnswer() async throws {
        let reader = CloudReader(provider: .gemini, model: "m", key: "k",
                                 cloud: cloud(try events(["I cannot help."], gemini: true)))
        await #expect(throws: AIError.badReply(.gemini)) {
            try await reader.answer("Question", instructions: "Rules") { _ in }
        }
    }

    @Test func tooLargeBecomesAShorterReading() async {
        let reader = CloudReader(provider: .openAI, model: "m", key: "k", cloud: cloud(status: 413, "{}"))
        await #expect(throws: ReadingError.contextExceeded) {
            try await reader.answer("Question", instructions: "Rules") { _ in }
        }
    }

    // MARK: Streaming

    @Test func anAnswerShowsAsItIsWrittenThenCitesItsPassages() async throws {
        let reader = CloudReader(provider: .openAI, model: "m", key: "k", cloud: cloud(try events(
            [#"{"answer":"Bec"#, #"ause.","pass"#, #"ages":[3]}"#])))
        let shown = Mutex<[String]>([])
        let answer = try await reader.answer("Question", instructions: "Rules") { draft in shown.withLock { $0.append(draft.text) } }
        #expect(shown.withLock { $0 } == ["Bec", "Because.", "Because."])
        #expect(answer == AnswerDraft(text: "Because.", passages: [3]))
        let body = try sentJSON()
        #expect(body["stream"] as? Bool == true)
        #expect(Stub.sent.last?.request.value(forHTTPHeaderField: "Accept") == "text/event-stream")
    }

    @Test func geminiStreamsFromItsOwnAddress() async throws {
        let reader = CloudReader(provider: .gemini, model: "gemini-flash", key: "g-secret", cloud: cloud(try events(
            [#"{"overview":"One "#, #"two.","moments":[]}"#], gemini: true)))
        let shown = Mutex<[String]>([])
        let draft = try await reader.summary("Summarize", instructions: "Rules") { piece in shown.withLock { $0.append(piece.text) } }
        #expect(draft.text == "One two.")
        #expect(shown.withLock { $0 } == ["One ", "One two."])
        let request = try #require(Stub.sent.last?.request)
        #expect(request.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models/gemini-flash:streamGenerateContent?alt=sse")
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "g-secret")
    }

    @Test func aStreamedOverviewIsPlainText() async throws {
        let reader = CloudReader(provider: .groq, model: "m", key: "k", cloud: cloud(try events(["  The video ", "is about X.\n"])))
        let shown = Mutex<[String]>([])
        let text = try await reader.overview("Overall", instructions: "Rules") { piece in shown.withLock { $0.append(piece) } }
        #expect(text == "The video is about X.")
        #expect(shown.withLock { $0 } == ["The video", "The video is about X."])
        #expect(try sentJSON()["response_format"] == nil)
    }

    @Test func aStreamRefusedUpFrontIsToldApart() async {
        let rejected = CloudReader(provider: .openAI, model: "m", key: "k", cloud: cloud(status: 401, "{}"))
        await #expect(throws: AIError.rejected(.openAI)) { try await rejected.answer("Q", instructions: "R") { _ in } }
        let blocked = CloudReader(provider: .gemini, model: "m", key: "k",
                                  cloud: cloud(#"data: {"promptFeedback":{"blockReason":"SAFETY"}}"# + "\n\n"))
        await #expect(throws: AIError.refused) { try await blocked.answer("Q", instructions: "R") { _ in } }
    }

    @Test func partialJSONTextIsReadWhileItIsOpen() {
        func read(_ text: String) -> String? { PartialJSON.string(forKey: "answer", in: text) }
        #expect(read(#"{"ans"#) == nil)
        #expect(read(#"{"answer": "#) == nil)
        #expect(read(#"{"answer": "Hel"#) == "Hel")
        #expect(read(#"{"answer":"Say \"hi\"\nnow","passages":[1]}"#) == "Say \"hi\"\nnow")
        // An escape cut short waits for the rest of it.
        #expect(read(#"{"answer":"a\"#) == "a")
        #expect(read(#"{"answer":"caf\u00"#) == "caf")
        #expect(read(#"{"answer":"caf\u00e9"#) == "café")
        #expect(read(#"{"answer":"\ud83d\ude00!"#) == "😀!")
        #expect(read(#"{"answer":"\ud83d"#) == "")
    }
}
