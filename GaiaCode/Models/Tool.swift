enum Tool: String, Identifiable {
    case files = "Files"
    case command = "Run command"
    case shell = "Terminal"
    var id: String { rawValue }
}
