import KodaCore
import SwiftUI

struct TVRootView: View {
    var body: some View {
        TabView {
            Tab("Home", systemImage: "house") { TVHomeView() }
            Tab("Search", systemImage: "magnifyingglass") { TVSearchView() }
            Tab("Library", systemImage: "books.vertical") { TVLibraryView() }
            Tab("Settings", systemImage: "gearshape") { TVSettingsView() }
        }
        .background(TVTheme.page.ignoresSafeArea())
    }
}
