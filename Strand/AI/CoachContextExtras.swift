import Foundation
import SwiftUI

/// Fork hook: an extra block an app layer adds to Coach's data context, after the metrics summary and
/// workouts. Empty by default (macOS); the iOS Toolbox registers its body goal, weigh-ins, food log and
/// gym sessions at launch. Only reached when Coach's data consent is on, the same consent that covers
/// the metrics summary, and it rides the same text-only request.
@MainActor
enum CoachContextExtras {
    /// The block to append, or nil for none.
    static var block: @MainActor () -> String? = { nil }
    /// Rough size of the block in tokens, for Coach's token estimate.
    static var estimatedTokens: @MainActor () -> Int = { 0 }
    /// Extra suggested questions shown with Coach's own (empty by default).
    static var suggestions: @MainActor () -> [String] = { [] }
    /// Extra follow-ups offered after a reply, after Coach's own (empty by default).
    static var followUps: @MainActor () -> [String] = { [] }
    /// Extra instructions added to Coach's system prompt for chat replies, such as the format for
    /// proposing a change (empty by default).
    static var systemAddendum: @MainActor () -> String = { "" }
    /// Draws the card for one proposed change in a reply. Nil when no app layer takes changes: the
    /// blocks are then hidden from the reply and nothing is offered.
    static var actionCard: (@MainActor (CoachActionBlock) -> AnyView)? = nil
}

/// One proposed change in a Coach reply: a fenced `noop-action` block holding a JSON object. Nothing is
/// changed by the block itself; the app layer draws it as a card and acts only when the user taps it.
struct CoachActionBlock {
    let json: String
    /// Stable for a given reply and position, so a card remembers whether it was applied.
    let key: String
    /// True for the newest reply once it has finished arriving.
    let isLatest: Bool
}

enum CoachActionText {
    static let fence = "```noop-action"
    /// Questions the reply suggests asking next: a JSON array of strings.
    static let followUpFence = "```noop-followups"

    /// Splits a reply into the text to show, its action blocks in order, and the follow-up questions it
    /// suggests. A block whose closing fence has not arrived yet (the reply is still streaming) is
    /// hidden and not returned.
    static func split(_ text: String) -> (text: String, blocks: [String], followUps: [String]) {
        guard text.contains(fence) || text.contains(followUpFence) else { return (text, [], []) }
        var shown = "", blocks: [String] = [], followUps: [String] = []
        var rest = Substring(text)
        while true {
            let action = rest.range(of: fence), follow = rest.range(of: followUpFence)
            guard let start = [action, follow].compactMap({ $0 }).min(by: { $0.lowerBound < $1.lowerBound }) else { break }
            shown += rest[..<start.lowerBound]
            let after = rest[start.upperBound...]
            guard let end = after.range(of: "```") else { rest = ""; break }
            let body = after[..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            if start == follow { followUps += questions(body) } else { blocks.append(body) }
            rest = after[end.upperBound...]
        }
        shown += rest
        return (shown.trimmingCharacters(in: .whitespacesAndNewlines), blocks, followUps)
    }

    /// The questions in a follow-up block: a JSON array of strings, or failing that one per line.
    private static func questions(_ body: String) -> [String] {
        let list: [String]
        if let data = body.data(using: .utf8), let array = try? JSONDecoder().decode([String].self, from: data) {
            list = array
        } else {
            list = body.split(separator: "\n").map {
                $0.trimmingCharacters(in: CharacterSet(charactersIn: "-*•\"', ").union(.whitespaces))
            }
        }
        return list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty && $0.count <= 120 }
    }
}
