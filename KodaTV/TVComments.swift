import KodaCore
import SwiftUI

/// A video's comments on the Apple TV, a page at a time, each comment's replies as they are
/// opened, what the signed-in account does with them (post, reply, like, delete), and what the
/// commenters say, written on request. The same things the iPhone's comments do.
@MainActor
@Observable
final class TVCommentsModel {
    struct Replies {
        var comments: [VideoComment] = []
        var continuation: String?
        var isLoading = false
        var isOpen = false
    }

    enum Phase { case loading, loaded, failed(String) }

    enum Insights: Equatable {
        case idle
        case reading(String)
        case done(String)
        case failed(String)
    }

    private(set) var comments: [VideoComment] = []
    private(set) var phase: Phase = .loading
    private(set) var isLoadingMore = false
    private(set) var replies: [String: Replies] = [:]
    /// What posting a comment sends; nil signed out or with comments closed.
    private(set) var createParams: String?
    /// The orders YouTube offers (Top, Newest), the chosen one marked.
    private(set) var sorts: [CommentSort] = []
    private(set) var isSending = false
    private(set) var insights: Insights = .idle
    /// Something the account asked for didn't go, said once.
    var failure: String?

    var canLoadMore: Bool { continuation != nil }

    private let token: String
    private let videoId: String
    private unowned let app: TVModel
    @ObservationIgnored private var continuation: String?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var work: Task<Void, Never>?

    /// Asked once for the orders YouTube offers, when the list's own page carries none.
    private let sortToken: String?

    init(token: String, sortToken: String? = nil, videoId: String, app: TVModel) {
        self.token = token
        self.sortToken = sortToken
        self.videoId = videoId
        self.app = app
    }

    // MARK: Reading

    func loadIfNeeded() async {
        guard !started else { return }
        started = true
        do {
            let page = try await app.music.comments(token)
            continuation = page.continuation
            createParams = page.createParams
            sorts = page.sorts
            comments = page.comments
            phase = .loaded
            if sorts.isEmpty, let sortToken, let menu = try? await app.music.comments(sortToken) { sorts = menu.sorts }
        } catch {
            phase = .failed(error.localizedDescription)
        }
        await restoreInsights()
    }

    /// Start the list again in another order; what was open under the old one is dropped with it.
    func sort(by sort: CommentSort) async {
        guard !sort.isSelected else { return }
        guard let page = try? await app.music.comments(sort.token) else {
            failure = "The comments couldn't be sorted. Try again in a moment."
            return
        }
        continuation = page.continuation
        if let params = page.createParams { createParams = params }
        replies = [:]
        sorts = sorts.map { var other = $0; other.isSelected = other.id == sort.id; return other }
        comments = page.comments
    }

    func loadMore() async {
        guard !isLoadingMore, let token = continuation else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let page = try? await app.music.comments(token) else { return }
        continuation = page.continuation
        let known = Set(comments.map(\.id))
        comments += page.comments.filter { !known.contains($0.id) }
    }

    /// Open a comment's replies (asking for the first page the first time) or fold them away.
    func toggleReplies(of comment: VideoComment) async {
        var thread = replies[comment.id] ?? Replies(continuation: comment.repliesToken)
        thread.isOpen.toggle()
        replies[comment.id] = thread
        if thread.isOpen, thread.comments.isEmpty { await loadReplies(of: comment.id) }
    }

    func loadReplies(of id: String) async {
        guard var thread = replies[id], !thread.isLoading, let token = thread.continuation else { return }
        thread.isLoading = true
        replies[id] = thread
        let page = try? await app.music.comments(token)
        guard var thread = replies[id] else { return }
        thread.isLoading = false
        if let page {
            let known = Set(thread.comments.map(\.id))
            thread.comments += page.comments.filter { !known.contains($0.id) }
            thread.continuation = page.continuation
        }
        replies[id] = thread
    }

    // MARK: The account's own

    var canPost: Bool { app.hasAccount && createParams != nil }

    /// Post a comment, or a reply when `parent` is given. It shows at once where YouTube puts it:
    /// a comment on top, a reply at the end of its thread.
    func post(_ text: String, replyingTo parent: VideoComment?) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isSending, let params = parent == nil ? createParams : parent?.replyParams else { return false }
        isSending = true
        defer { isSending = false }
        let isReply = parent != nil
        let posted = await app.asAccount { music in
            if isReply { return try await music.postReply(text, params: params) }
            return try await music.postComment(text, params: params)
        }
        guard let posted else {
            failure = "Your comment couldn't be posted. Try again in a moment."
            return false
        }
        if let parent {
            // A reply to a reply joins the thread it is in.
            let threadId = topLevel(of: parent.id)
            // A thread never opened still has its earlier replies to fetch, under the new one.
            var thread = replies[threadId] ?? Replies(continuation: comments.first { $0.id == threadId }?.repliesToken)
            thread.comments.append(posted)
            thread.isOpen = true
            replies[threadId] = thread
            update(threadId) { $0.replies = Self.adding(1, to: $0.replies) }
        } else {
            comments.insert(posted, at: 0)
        }
        return true
    }

    func toggleLike(_ comment: VideoComment) async {
        guard let action = comment.isLiked ? comment.unlikeAction : comment.likeAction else { return }
        // Shown at once, taken back if the account refuses it.
        update(comment.id) { $0.isLiked.toggle() }
        let sent = await app.asAccount { music in
            try await music.performCommentAction(action)
            return true
        }
        if sent != true { update(comment.id) { $0.isLiked.toggle() } }
    }

    func delete(_ comment: VideoComment) async {
        guard let action = comment.deleteAction, !isSending else { return }
        isSending = true
        defer { isSending = false }
        let sent = await app.asAccount { music in
            try await music.performCommentAction(action)
            return true
        }
        guard sent == true else {
            failure = "The comment couldn't be deleted. Try again in a moment."
            return
        }
        if comments.contains(where: { $0.id == comment.id }) {
            comments.removeAll { $0.id == comment.id }
            replies[comment.id] = nil
        } else {
            let threadId = topLevel(of: comment.id)
            replies[threadId]?.comments.removeAll { $0.id == comment.id }
            update(threadId) { $0.replies = Self.adding(-1, to: $0.replies) }
        }
    }

    private func topLevel(of id: String) -> String {
        replies.first { $0.value.comments.contains { $0.id == id } }?.key ?? id
    }

    /// Change a comment wherever it is listed.
    private func update(_ id: String, _ change: (inout VideoComment) -> Void) {
        if let index = comments.firstIndex(where: { $0.id == id }) {
            change(&comments[index])
            return
        }
        for (threadId, thread) in replies {
            guard let index = thread.comments.firstIndex(where: { $0.id == id }) else { continue }
            change(&replies[threadId]!.comments[index])
            return
        }
    }

    /// A reply count moved by one, while it is a plain number ("12"); "1.2K" stays as it was.
    private static func adding(_ change: Int, to count: String) -> String {
        if count.isEmpty { return change > 0 ? "1" : "" }
        guard let number = Int(count) else { return count }
        return number + change > 0 ? String(number + change) : ""
    }

    // MARK: What the commenters say

    var isReading: Bool {
        if case .reading = insights { true } else { false }
    }

    /// What was written the last time this video was read, kept with the profile.
    private func restoreInsights() async {
        guard case .idle = insights else { return }
        let id = videoId
        let folder = app.profileFolder
        let saved = await Task.detached(priority: .userInitiated) { CommentInsightStore.load(id, in: folder) }.value
        if case .idle = insights, let saved { insights = .done(saved) }
    }

    /// Ask the chosen provider, once per tap: with a cloud provider the comments leave the Apple TV.
    func readInsights() {
        guard !isReading, !comments.isEmpty else { return }
        let reader: CloudReader
        do {
            reader = try app.makeReader()
        } catch {
            insights = .failed(error.localizedDescription)
            return
        }
        let id = videoId
        let folder = app.profileFolder
        let list = comments
        insights = .reading("")
        work = Task {
            do {
                let text = try await CommentInsights.read(list, language: Locale.current.language, reader: reader) { partial in
                    Task { @MainActor in
                        // A late partial must never replace the finished text.
                        if case .reading = self.insights, !partial.isEmpty { self.insights = .reading(partial) }
                    }
                }
                guard !Task.isCancelled else { return }
                guard let text, !text.isEmpty else {
                    insights = .failed("No insights came back. Try again.")
                    return
                }
                insights = .done(text)
                await Task.detached { CommentInsightStore.save(text, for: id, in: folder) }.value
            } catch is CancellationError {
                insights = .idle
            } catch {
                insights = .failed(error.localizedDescription)
            }
        }
    }

    func stop() {
        work?.cancel()
        if case .reading = insights { insights = .idle }
    }
}

/// The comments under a video's page: the insights, a way to add one, then the comments with their
/// replies. Selecting a comment opens a menu of what can be done with it.
struct TVCommentsSection: View {
    let model: TVCommentsModel
    let count: String?
    @Environment(TVModel.self) private var app
    @State private var acting: VideoComment?
    @State private var composing: Composition?
    @State private var confirmingInsights = false
    @State private var sorting = false

    /// A comment being written: new, or a reply to `parent`.
    private struct Composition: Identifiable {
        let id = UUID()
        var parent: VideoComment?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 16) {
                Text("Comments").font(.tv(.title3)).fontWeight(.semibold)
                if let count, !count.isEmpty { Text(count).font(.tv(.title3)).foregroundStyle(.secondary) }
            }
            controls
            insightCards
            switch model.phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity)
            case .failed(let message):
                Text(message).font(.tv(.caption)).foregroundStyle(.secondary)
            case .loaded:
                if model.comments.isEmpty {
                    Text("No comments yet.").font(.tv(.callout)).foregroundStyle(.secondary)
                }
                ForEach(model.comments) { comment in
                    thread(comment)
                }
                if model.canLoadMore {
                    Button { Task { await model.loadMore() } } label: {
                        if model.isLoadingMore { ProgressView() } else { Label("More Comments", systemImage: "ellipsis.bubble") }
                    }
                    .disabled(model.isLoadingMore)
                }
            }
        }
        .frame(maxWidth: 1400, alignment: .leading)
        .task { await model.loadIfNeeded() }
        .onDisappear { model.stop() }
        .tvDialogs {
            $0.confirmationDialog(acting?.author ?? "", isPresented: Binding(get: { acting != nil }, set: { if !$0 { acting = nil } }),
                                  titleVisibility: .visible, presenting: acting) { comment in
                actions(for: comment)
            } message: { comment in
                Text(comment.text).lineLimit(4)
            }
            .confirmationDialog("Sort Comments", isPresented: $sorting, titleVisibility: .visible) {
                ForEach(model.sorts) { sort in
                    Button(sort.isSelected ? "\(sort.title) ✓" : sort.title) { Task { await model.sort(by: sort) } }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .sheet(item: $composing) { composition in
            TVComposeView(parent: composition.parent) { text in
                await model.post(text, replyingTo: composition.parent)
            }
        }
        .tvDialogs {
            $0.alert("Comments", isPresented: Binding(get: { model.failure != nil }, set: { if !$0 { model.failure = nil } })) {
                Button("OK") {}
            } message: {
                Text(model.failure ?? "")
            }
        }
    }

    // MARK: Parts

    private var controls: some View {
        HStack(spacing: 20) {
            if model.sorts.count > 1 {
                Button { sorting = true } label: {
                    Label(model.sorts.first(where: \.isSelected)?.title ?? "Sort", systemImage: "arrow.up.arrow.down")
                }
            }
            if model.canPost {
                Button { composing = Composition() } label: { Label("Add Comment", systemImage: "square.and.pencil") }
            }
            Button {
                if app.activeProvider?.isCloud == true { confirmingInsights = true } else { model.readInsights() }
            } label: {
                Label("Comment Insights", systemImage: model.isReading ? "ellipsis" : "sparkles")
            }
            .disabled(model.comments.isEmpty || model.isReading)
            .confirmationDialog("Send Comments to \(app.activeProvider?.title ?? "AI")?", isPresented: $confirmingInsights, titleVisibility: .visible) {
                Button("Send") { model.readInsights() }
                Button("Cancel", role: .cancel) {}
            }
            Text(app.activeProvider.map { $0.isCloud ? "Sent to \($0.title)" : "On this device" } ?? "Needs an AI provider: pair with your iPhone")
                .font(.tv(.caption)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var insightCards: some View {
        switch model.insights {
        case .idle:
            EmptyView()
        case .reading(let text), .done(let text):
            ForEach(Array(CommentInsights.sections(text).enumerated()), id: \.offset) { _, section in
                VStack(alignment: .leading, spacing: 8) {
                    if !section.title.isEmpty { Text(section.title).font(.tv(.callout)).fontWeight(.semibold) }
                    ForEach(Array(section.points.enumerated()), id: \.offset) { _, point in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("•").foregroundStyle(.tertiary)
                            Text(point)
                        }
                        .font(.tv(.callout))
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.white.opacity(0.08), in: .rect(cornerRadius: 16, style: .continuous))
            }
        case .failed(let message):
            Text(message).font(.tv(.caption)).foregroundStyle(.secondary)
        }
    }

    private func thread(_ comment: VideoComment) -> some View {
        let opened = model.replies[comment.id]
        return VStack(alignment: .leading, spacing: 12) {
            row(comment)
            if let opened, opened.isOpen {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(opened.comments) { reply in row(reply) }
                    if opened.isLoading { ProgressView() }
                    if opened.continuation != nil, !opened.isLoading {
                        Button { Task { await model.loadReplies(of: comment.id) } } label: {
                            Label("More Replies", systemImage: "arrowshape.turn.up.left")
                        }
                    }
                }
                .padding(.leading, 60)
            }
        }
    }

    private func row(_ comment: VideoComment) -> some View {
        Button { acting = comment } label: {
            HStack(alignment: .top, spacing: 20) {
                AsyncImage(url: comment.avatar) { $0.resizable().scaledToFill() } placeholder: { Color.white.opacity(0.12) }
                    .frame(width: 56, height: 56)
                    .clipShape(.circle)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        if comment.isPinned { Image(systemName: "pin.fill").font(.tv(.caption)) }
                        Text(comment.author).fontWeight(.semibold).lineLimit(1)
                        if comment.isCreator { Image(systemName: "checkmark.seal.fill").font(.tv(.caption)) }
                        Text(comment.published).foregroundStyle(.secondary)
                    }
                    .font(.tv(.caption))
                    Text(comment.text).font(.tv(.callout)).lineLimit(5).multilineTextAlignment(.leading)
                    HStack(spacing: 22) {
                        Label(comment.isLiked ? comment.likesIfLiked : comment.likes, systemImage: comment.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                            .opacity(comment.isLiked || !comment.likes.isEmpty ? 1 : 0)
                        if comment.isHearted { Image(systemName: "heart.fill") }
                        if !comment.replies.isEmpty {
                            Label(comment.replies, systemImage: "arrowshape.turn.up.left")
                        }
                    }
                    .font(.tv(.caption)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(TVCommentCardStyle())
    }

    @ViewBuilder private func actions(for comment: VideoComment) -> some View {
        if comment.repliesToken != nil || model.replies[comment.id]?.comments.isEmpty == false {
            let isOpen = model.replies[comment.id]?.isOpen == true
            Button(isOpen ? "Hide Replies" : "Show \(comment.replies.isEmpty ? "" : comment.replies + " ")Replies") {
                Task { await model.toggleReplies(of: comment) }
            }
        }
        if comment.likeAction != nil || comment.unlikeAction != nil {
            Button(comment.isLiked ? "Unlike" : "Like") { Task { await model.toggleLike(comment) } }
        }
        if comment.replyParams != nil {
            Button("Reply") { composing = Composition(parent: comment) }
        }
        if comment.deleteAction != nil {
            Button("Delete", role: .destructive) { Task { await model.delete(comment) } }
        }
        Button("Cancel", role: .cancel) {}
    }
}

/// Where a comment or a reply is typed, with the Apple TV's keyboard.
private struct TVComposeView: View {
    let parent: VideoComment?
    let send: (String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var sending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            Text(parent.map { "Reply to \($0.author)" } ?? "Add a Comment").font(.tv(.title3)).fontWeight(.semibold)
            TextField("Write something", text: $text)
            HStack(spacing: 20) {
                Button {
                    sending = true
                    Task {
                        if await send(text) { dismiss() }
                        sending = false
                    }
                } label: {
                    Label(sending ? "Posting…" : "Post", systemImage: "paperplane.fill")
                }
                .disabled(sending || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel", role: .cancel) { dismiss() }
            }
        }
        .padding(80)
        .frame(maxWidth: 1400, alignment: .leading)
    }
}

/// A comment's card: rounded, and lit when focused, without the system card's square focus shape.
private struct TVCommentCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Card(configuration: configuration) }

    private struct Card: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .background(.white.opacity(focused ? 0.18 : 0.08), in: .rect(cornerRadius: 20, style: .continuous))
                .scaleEffect(configuration.isPressed ? 0.98 : focused ? 1.02 : 1)
                .animation(.smooth(duration: 0.2), value: focused)
        }
    }
}
