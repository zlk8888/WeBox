import SwiftUI

struct VideoListView: View {
    let title: String
    let path: String

    @State private var items: [VideoItem] = []
    @State private var page = 0
    @State private var loading = false
    @State private var finished = false
    @State private var message = ""

    var body: some View {
        List {
            ForEach(items) { v in
                NavigationLink(destination: DetailView(item: v)) {
                    VideoRow(item: v)
                }
            }

            if loading {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
            } else if !finished {
                HStack {
                    Spacer()
                    Text("加载更多")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .onAppear {
                    Task { await loadMore() }
                }
            } else if items.isEmpty {
                Text(message.isEmpty ? "没有内容" : message)
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .navigationTitle(title)
        .task {
            if page == 0 {
                await loadMore()
            }
        }
    }

    @MainActor
    func loadMore() async {
        if loading || finished {
            return
        }
        loading = true

        let next = page + 1
        let url = Web.shared.pageURL(path, page: next)

        do {
            let html = try await Web.shared.html(url)
            let got = Parser.parseList(html)

            var seen = Set<String>()
            for v in items {
                seen.insert(v.id)
            }
            var added = 0
            for v in got {
                if !seen.contains(v.id) {
                    items.append(v)
                    seen.insert(v.id)
                    added += 1
                }
            }
            page = next
            loading = false
            message = ""
            if got.isEmpty || added == 0 {
                finished = true
                if items.isEmpty {
                    message = "这一页没解析到内容"
                }
            }
        } catch {
            loading = false
            if items.isEmpty {
                finished = true
                message = "加载失败，检查网络"
            }
        }
    }
}
