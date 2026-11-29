import Foundation

struct Entitlement: Codable, Equatable {
    var firstOpen: Date
    var trialClaimedAt: Date?
    var purchasedPro = false
    var proStartedAt: Date?
    var trialDays: Int

    static let legacyTrialDays = 30
    static let freeRecordLimit = 5
    static let freeHistoryDays = 30

    init(firstOpen: Date = Date(), trialDays: Int = 0) {
        self.firstOpen = firstOpen
        self.trialDays = trialDays
    }

    private enum CodingKeys: String, CodingKey {
        case firstOpen, trialClaimedAt, purchasedPro, proStartedAt, trialDays
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        firstOpen = try container.decode(Date.self, forKey: .firstOpen)
        trialClaimedAt = try container.decodeIfPresent(Date.self, forKey: .trialClaimedAt)
        purchasedPro = try container.decodeIfPresent(Bool.self, forKey: .purchasedPro) ?? false
        proStartedAt = try container.decodeIfPresent(Date.self, forKey: .proStartedAt)
        trialDays = try container.decodeIfPresent(Int.self, forKey: .trialDays) ?? Self.legacyTrialDays
    }

    var trialStart: Date { trialClaimedAt ?? max(firstOpen, proStartedAt ?? firstOpen) }
    var trialEnd: Date { trialStart.addingTimeInterval(Double(trialDays) * 86400) }
    func remainingDays(at now: Date) -> Int {
        guard trialDays > 0, now >= trialStart.addingTimeInterval(-600), now < trialEnd else { return 0 }
        return min(trialDays, Int(ceil(trialEnd.timeIntervalSince(now) / 86400)))
    }
    mutating func restoreLegacyTrial(purchasedAt date: Date) {
        trialDays = Self.legacyTrialDays
        trialClaimedAt = min(trialClaimedAt ?? date, date)
    }
    func isPremium(at now: Date) -> Bool { purchasedPro || remainingDays(at: now) > 0 }
    func hasPro(at now: Date, free: Bool = Launch.isFree) -> Bool { free || isPremium(at: now) }
    func canAddRecord(count: Int, at now: Date) -> Bool {
        count < Self.freeRecordLimit || hasPro(at: now)
    }
    func canViewRecord(dated date: Date, grandfathered: Bool, at now: Date) -> Bool {
        grandfathered || hasPro(at: now) || date >= now.addingTimeInterval(-Double(Self.freeHistoryDays) * 86400)
    }
}

enum PremiumFeature: String {
    case camera, hanging, leveling, voice, slopeTarget, angleTarget, recordPhoto
    case taskCode, cameraWatermark, shareBrand, finePrecision, csv, history, statistics
}

struct FeatureSamples {
    private(set) var used: Set<String>

    init(used: [String] = []) { self.used = Set(used) }
    func isAvailable(_ feature: PremiumFeature) -> Bool { !used.contains(feature.rawValue) }
    mutating func consume(_ feature: PremiumFeature) -> Bool { used.insert(feature.rawValue).inserted }
}
