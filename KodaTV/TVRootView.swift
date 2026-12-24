import KodaCore
import SwiftUI

enum TVTab: Hashable { case home, subscriptions, search, library, settings }

struct TVRootView: View {
    @Environment(TVModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var receiver: TVReceiver?

    var body: some View {
        Group {
            if model.isLocked {
                TVLockScreen()
            } else {
                tabs
            }
        }
        .background(TVPageBackground())
        .task {
            let receiver = TVReceiver(model: model)
            self.receiver = receiver
            receiver.refresh(active: scenePhase == .active)
        }
        .onChange(of: scenePhase) { _, phase in
            receiver?.refresh(active: phase == .active)
            if phase == .active { model.syncSoon() }
            // The Top Shelf shows when the app is not, so what is left unfinished is written as it leaves.
            if phase == .background {
                model.publishTopShelf()
                model.lockIfNeeded()
            }
        }
        .onChange(of: model.links) { receiver?.refresh(active: scenePhase == .active) }
        .onOpenURL { model.open($0) }
    }

    private var tabs: some View {
        TabView(selection: Bindable(model).tab) {
            Tab("Home", systemImage: "house", value: TVTab.home) { TVHomeView() }
            if model.hasAccount {
                Tab("Subscriptions", systemImage: "play.square.stack", value: TVTab.subscriptions) { TVSubscriptionsView() }
            }
            Tab("Search", systemImage: "magnifyingglass", value: TVTab.search) { TVSearchView() }
            Tab("Library", systemImage: "books.vertical", value: TVTab.library) { TVLibraryView() }
            Tab("Settings", systemImage: "gearshape", value: TVTab.settings) { TVSettingsView() }
        }
        .id(model.tabsRevision)
        .tvPlayer(on: .tabs)
        .tvVideoPage(on: .tabs)
        .fullScreenCover(item: Bindable(model).searchScreen) {
            TVPageScreenView(screen: $0).tvPlayer(on: .search).tvVideoPage(on: .search)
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
