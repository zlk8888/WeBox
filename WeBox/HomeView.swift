import SwiftUI

struct HomeView: View {
    @State private var cats: [CatItem] = []
    @State private var videos: [VideoItem] = []
    @State private var loading = true
    @State private var message = ""

    var body: some View {
        NavigationView {
            List {
                if !cats.isEmpty {
                    Section(header: Text("分类")) {
                        ForEach(cats) { c in
                            NavigationLink(destination: VideoListView(title: c.name, path: "/video?c=" + c.id)) {
                                Text(c.name)
                            }
                        }
                    }
                }

                Section(header: Text("最新")) {
                    if loading && videos.isEmpty {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    }
                    ForEach(videos) { v in
                        NavigationLink(destination: DetailView(item: v)) {
                            VideoRow(item: v)
                        }
                    }
                    if !message.isEmpty {
                        Text(message)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("WeBox")
            .refreshable {
                await load()
            }
            .task {
                if videos.isEmpty {
                    await load()
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    @MainActor
    func load() async {
        loading = true
        message = ""

        do {
            let html = try await Web.shared.html(Web.shared.host + "/")
            let c = Parser.parseCategories(html)
            let v = Parser.parseList(html)
            cats = c
            videos = v
            loading = false
            if v.isEmpty {
                message = "没解析到内容，站点可能改版了"
            }
        } catch {
            loading = false
            if videos.isEmpty {
                message = "加载失败，检查网络后下拉重试"
            }
        }
    }
}

struct SearchView: View {
    @State private var keyword = ""
    @State private var submitted = ""

    var body: some View {
        NavigationView {
            VStack {
                if submitted.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.largeTitle)
                            .foregroundColor(.secondary)
                        Text("输入关键词，点键盘上的搜索")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VideoListView(title: submitted, path: "/video/search?search=" + encode(submitted))
                        .id(submitted)
                }
            }
            .navigationTitle("搜索")
            .searchable(text: $keyword, prompt: "关键词")
            .onSubmit(of: .search) {
                let t = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty {
                    submitted = t
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    func encode(_ s: String) -> String {
        return s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? s
    }
}
