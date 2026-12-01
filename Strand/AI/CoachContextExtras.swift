import Foundation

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
}
