import KodaCore
import SwiftUI

struct TVRootView: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        TabView {
            Tab("Home", systemImage: "house") { TVHomeView() }
            if model.hasAccount {
                Tab("Subscriptions", systemImage: "play.square.stack") { TVSubscriptionsView() }
            }
            Tab("Search", systemImage: "magnifyingglass") { TVSearchView() }
            Tab("Library", systemImage: "books.vertical") { TVLibraryView() }
            Tab("Settings", systemImage: "gearshape") { TVSettingsView() }
        }
        .background(TVTheme.page.ignoresSafeArea())
        .tvPlayer(inPage: false)
        .fullScreenCover(item: Bindable(model).pageVideo) { video in
            NavigationStack { TVVideoPage(video: video) }
                .background(TVTheme.page.ignoresSafeArea())
                .tvPlayer(inPage: true)
        }
        .alert("Couldn't Summarize", isPresented: Binding(get: { model.summaryNotice != nil }, set: { if !$0 { model.summaryNotice = nil } }),
               presenting: model.summaryNotice) { _ in
            Button("OK") {}
        } message: { notice in
            Text("\(notice.title)\n\n\(notice.message)")
        }
    }
}
