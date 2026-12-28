import Foundation

/// Repository names are byte sequences. Swift String equality merges canonical Unicode equivalents.
struct FilePath: Hashable, Identifiable {
    let value: String
    var id: Data { Data(value.utf8) }
    init(_ value: String) { self.value = value }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.value.utf8.elementsEqual(rhs.value.utf8) }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
