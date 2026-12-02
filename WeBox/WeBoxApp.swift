import SwiftUI

@main
struct WeBoxApp: App {
    init() {
        Proxy.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            HomeView()
                .tabItem {
                    Label("首页", systemImage: "house")
                }
            SearchView()
                .tabItem {
                    Label("搜索", systemImage: "magnifyingglass")
                }
        }
    }
}

struct VideoRow: View {
    let item: VideoItem

    var body: some View {
        HStack(spacing: 10) {
            AsyncImage(url: URL(string: item.thumb)) { phase in
                if phase.image != nil {
                    phase.image!
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Color.gray.opacity(0.25)
                }
            }
            .frame(width: 120, height: 68)
            .clipped()
            .cornerRadius(6)

            Text(item.title)
                .font(.subheadline)
                .lineLimit(3)
        }
    }
}
