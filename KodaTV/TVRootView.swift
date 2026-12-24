import KodaCore
import SwiftUI

struct TVRootView: View {
    @Environment(TVModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var receiver: TVReceiver?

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
        .tvPlayer(on: .tabs)
        .task {
            let receiver = TVReceiver(model: model)
            self.receiver = receiver
            receiver.refresh(active: scenePhase == .active)
        }
        .onChange(of: scenePhase) { _, phase in
            receiver?.refresh(active: phase == .active)
            if phase == .active { model.syncSoon() }
            // The Top Shelf shows when the app is not, so what is left unfinished is written as it leaves.
            if phase == .background { model.publishTopShelf() }
        }
        .onChange(of: model.links) { receiver?.refresh(active: scenePhase == .active) }
        .onOpenURL { model.open($0) }
        .fullScreenCover(item: Bindable(model).pageVideo) { video in
            NavigationStack { TVVideoPage(video: video) }
                .id(video.id)
                .background(TVTheme.page.ignoresSafeArea())
                .tvPlayer(on: .page)
                .fullScreenCover(item: Bindable(model).pageScreen) { TVPageScreenView(screen: $0).tvPlayer(on: .pageScreen) }
        }
        .tvDialogs {
            $0.alert("Couldn't Summarize", isPresented: Binding(get: { model.summaryNotice != nil }, set: { if !$0 { model.summaryNotice = nil } }),
                     presenting: model.summaryNotice) { _ in
                Button("OK") {}
            } message: { notice in
                Text("\(notice.title)\n\n\(notice.message)")
            }
        }
    }
}
