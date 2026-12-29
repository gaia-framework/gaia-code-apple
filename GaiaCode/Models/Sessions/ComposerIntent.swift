enum ComposerIntent {
    case ask, code, queue, steer

    var title: String {
        switch self {
        case .ask: "Ask"
        case .code: "Send task"
        case .queue: "Queue follow-up"
        case .steer: "Steer"
        }
    }

    var prompt: String {
        switch self {
        case .ask: "Ask about these changes"
        case .code: "Describe a change or check to run"
        case .queue: "Queue a follow-up for this task"
        case .steer: "Guide the current task"
        }
    }

    var shortPrompt: String {
        switch self {
        case .ask: "Ask a question"
        case .code: "Describe a task"
        case .queue: "Add to queue"
        case .steer: "Guide this task"
        }
    }

    var hint: String {
        switch self {
        case .ask: "Asking a question won’t change files or interrupt the agent."
        case .code: "The agent can change files and run checks in this session."
        case .queue: "The agent will work on this after the current turn."
        case .steer: "Send guidance to the running task."
        }
    }
}
