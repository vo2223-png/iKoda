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
    }
}
