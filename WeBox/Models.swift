import Foundation

struct VideoItem: Identifiable, Hashable {
    let id: String
    let title: String
    let thumb: String
}

struct CatItem: Identifiable, Hashable {
    let id: String
    let name: String
}

struct Quality: Identifiable, Hashable {
    let id: String
    let label: String
    let url: String
    let height: Int
}
