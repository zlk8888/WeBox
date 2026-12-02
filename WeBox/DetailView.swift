import SwiftUI

struct DetailView: View {
    let item: VideoItem

    @State private var qualities: [Quality] = []
    @State private var pageTitle = ""
    @State private var loading = true
    @State private var message = ""
    @State private var playerURL: String? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                AsyncImage(url: URL(string: item.thumb)) { phase in
                    if phase.image != nil {
                        phase.image!
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    } else {
                        Color.gray.opacity(0.25)
                            .frame(height: 200)
                    }
                }
                .frame(maxWidth: .infinity)
                .cornerRadius(8)

                Text(pageTitle.isEmpty ? item.title : pageTitle)
                    .font(.headline)

                if loading {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .padding(.top, 20)
                } else if qualities.isEmpty {
                    Text(message.isEmpty ? "没拿到播放地址" : message)
                        .font(.footnote)
                        .foregroundColor(.secondary)

                    Button("重新加载") {
                        Task { await load() }
                    }
                    .padding(.top, 8)
                } else {
                    Text("选清晰度")
                        .font(.footnote)
                        .foregroundColor(.secondary)

                    ForEach(qualities) { q in
                        Button(action: {
                            Task { await play(q) }
                        }) {
                            HStack {
                                Text(q.label)
                                    .bold()
                                if q.url == qualities[0].url {
                                    Text("默认")
                                        .font(.caption)
                                        .foregroundColor(.green)
                                }
                                Spacer()
                                Image(systemName: "play.circle.fill")
                                    .font(.title3)
                            }
                            .padding(.vertical, 10)
                        }
                        Divider()
                    }
                }
            }
            .padding()
        }
        .navigationTitle("详情")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if loading {
                await load()
            }
        }
        .fullScreenCover(isPresented: Binding(get: {
            playerURL != nil
        }, set: { on in
            if !on {
                playerURL = nil
            }
        })) {
            if let s = playerURL, let u = URL(string: s) {
                PlayerScreen(url: u)
            }
        }
    }

    @MainActor
    func load() async {
        loading = true
        message = ""

        let url = Web.shared.host + "/view_video.php?viewkey=" + item.id

        do {
            let html = try await Web.shared.html(url)
            let qs = Parser.parseQualities(html)
            let t = Parser.parseTitle(html)
            qualities = qs
            pageTitle = t
            loading = false
            if qs.isEmpty {
                message = "没解析到播放地址（可能要会员，或这个视频已下架）"
            }
        } catch {
            loading = false
            message = "加载失败，检查网络"
        }
    }

    @MainActor
    func play(_ q: Quality) async {
        let p = await Proxy.shared.waitReady()
        if p == 0 {
            message = "转发服务没起来，退出去重开 app 再试"
            return
        }
        if let s = Proxy.shared.localURL(q.url) {
            playerURL = s
        } else {
            message = "地址转换失败"
        }
    }
}
