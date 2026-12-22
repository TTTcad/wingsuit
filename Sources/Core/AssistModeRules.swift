import Foundation

// What Claude may do in each of the three modes. The tool router asks these for every tool
// call, so they hold whatever Claude does, and any new tool that acts goes by them too.

extension AssistMode {
    /// The mode's name, as the chat shows it.
    var title: String {
        switch self {
        case .act: return "Do it for me"
        case .guide: return "Show me how"
        case .answer: return "Just answer"
        }
    }

    /// Whether Claude may click, type, scroll, drag and open things.
    var mayOperate: Bool { self == .act }

    /// Whether Claude may circle things on the screen.
    var mayCircle: Bool { self != .answer }

    /// Whether Claude may ask for the user's OK. In "Just answer" there is nothing to allow.
    var mayAskForApproval: Bool { self != .answer }

    /// Whether what Claude says is all that comes of a request: nothing is done or circled on
    /// the screen. Such an answer is shown, also after a request made with the chat closed.
    var onlyAnswers: Bool { !mayOperate && !mayCircle }

    /// Why Claude may not use a tool in this mode, in words for Claude; nil if it may.
    func refusal(for tool: ToolName) -> String? {
        if tool.operatesComputer, !mayOperate {
            return self == .guide
                ? "The user chose \"Show me how\" for this request, so you must not operate the computer\(tool.worksWithFiles ? " or change files" : ""). Use highlight to circle what they should click, and explain the step."
                : "The user chose \"Just answer\" for this request, so you must not operate the computer\(tool.worksWithFiles ? " or change files" : ""). Take a screenshot if you need to see the screen, and answer in words."
        }
        if tool == .highlight, !mayCircle {
            return "The user chose \"Just answer\" for this request, so you must not circle anything. Answer in words, and say where on the screen to look if that helps."
        }
        if tool == .requestApproval, !mayAskForApproval {
            return "The user chose \"Just answer\" for this request, so nothing is done on the computer and there is nothing to ask permission for. Answer in words."
        }
        return nil
    }
}
