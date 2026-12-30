import ClipKnotCore
import Observation

/// The unclear places of one check while the user decides about them. Every place starts as kept;
/// nothing is removed before `SettingsModel.applyRemainderReview()`.
@MainActor @Observable
public final class RemainderReview: Identifiable {
    public let places: [UnclearRemainder]
    /// What the cleaning of the clear remainders in front of this review did; nil without one.
    let earlierResult: String?
    /// The places to clean; the others are kept.
    public private(set) var cleanedIDs: Set<UnclearRemainder.ID> = []

    init(places: [UnclearRemainder], earlierResult: String? = nil) {
        self.places = places
        self.earlierResult = earlierResult
    }

    public func cleans(_ id: UnclearRemainder.ID) -> Bool { cleanedIDs.contains(id) }

    public func setCleans(_ cleans: Bool, _ id: UnclearRemainder.ID) {
        if cleans { cleanedIDs.insert(id) } else { cleanedIDs.remove(id) }
    }
}
