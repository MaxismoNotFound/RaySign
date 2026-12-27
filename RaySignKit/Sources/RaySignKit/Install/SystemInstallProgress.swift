/// Makes sense of the progress that iOS reports for an installation, one reading after the other.
public struct SystemInstallProgress: Sendable {
    public enum Reading: Equatable, Sendable {
        /// iOS hasn't reported this installation, and may never do so.
        case unknown
        /// The share of the installation that is done, from the moment iOS has the whole app.
        case installing(Double)
        /// iOS worked on it and doesn't any more. That also happens when it gives up, which it tells the user itself.
        case ended
    }

    private var highest: Double?
    private var misses = 0

    public init() {}

    /// `fraction` is what iOS reports now, or nil without a report.
    public mutating func read(_ fraction: Double?) -> Reading {
        if let fraction, fraction > 0, fraction < 1 {
            misses = 0
            // Up to 0.6 iOS fetches the app, and near 0.9 the report disappears. Observed by Feather, Apple documents neither.
            let share = max(highest ?? 0, min(1, max(0, (fraction - 0.6) / 0.3)))
            highest = share
            return .installing(share)
        }
        guard let highest else { return .unknown }
        // A single gap can lie between two steps. Before the installation itself iOS may take longer, and ending
        // there would announce an app that isn't installed yet.
        misses += 1
        return misses > (highest > 0 ? 1 : 10) ? .ended : .installing(highest)
    }
}
