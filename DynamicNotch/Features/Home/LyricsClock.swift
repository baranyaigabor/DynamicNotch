import SwiftUI

/// Draws its content again at given positions of the song, and sleeps in between. `TimelineView` with
/// explicit dates runs late and never delivers the last one, so the final line of a song would not come.
struct LyricsClock<Content: View>: View {
    let item: NowPlaying
    /// Positions in seconds, in ascending order.
    let moments: [Double]
    /// How much earlier than the song everything happens.
    var lead: Double = 0
    @ViewBuilder let content: (Double) -> Content
    @State private var ticks = 0

    var body: some View {
        // Read, so that each tick draws anew.
        let _ = ticks
        content(item.elapsed(at: .now) + lead)
            .task(id: item) {
                guard item.isPlaying, item.timestamp != .distantPast else { return }
                for moment in moments {
                    let wait = Self.date(of: moment - lead, in: item).timeIntervalSinceNow
                    guard wait > 0 else { continue }
                    // A touch later, so that the line has begun for certain.
                    try? await Task.sleep(for: .seconds(wait + 0.01), tolerance: .milliseconds(15))
                    if Task.isCancelled { return }
                    ticks += 1
                }
            }
    }

    static func date(of moment: Double, in item: NowPlaying) -> Date {
        item.timestamp.addingTimeInterval((moment - item.elapsed) / (item.rate > 0 ? item.rate : 1))
    }
}
