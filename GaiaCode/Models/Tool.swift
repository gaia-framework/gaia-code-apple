enum Tool: String, Identifiable {
    case files = "Files"
    case rebase = "Rebase"
    case merge = "Merge file"
    case extensions = "Extensions"
    case command = "Run command"
    case shell = "Terminal"
    var id: String { rawValue }
}
