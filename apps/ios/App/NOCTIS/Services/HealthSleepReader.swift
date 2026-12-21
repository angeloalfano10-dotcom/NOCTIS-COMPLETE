import Foundation
import HealthKit
import NoctisCore

/// Optional, read-only Apple Health sleep reader requesting only `HKCategoryType(.sleepAnalysis)`.
/// Kept separate from NOCTIS room-sound reports; refusing access leaves NOCTIS features unaffected.
@MainActor
final class HealthSleepReader: ExternalSleepSource {
    private let healthStore = HKHealthStore()
    private static let requestedKey = "noctis.health.requested.v1"
    private static let hasDataKey = "noctis.health.hasData.v1"
    private static let deniedKey = "noctis.health.lastDenied.v1"

    var access: HealthAccess {
        guard HKHealthStore.isHealthDataAvailable(),
              HKObjectType.categoryType(forIdentifier: .sleepAnalysis) != nil else {
            return .unavailable
        }
        if UserDefaults.standard.bool(forKey: Self.deniedKey) {
            return .denied
        }
        if UserDefaults.standard.bool(forKey: Self.hasDataKey) {
            return .allowed
        }
        if UserDefaults.standard.bool(forKey: Self.requestedKey) {
            // Apple intentionally does not reveal whether read access was denied or simply has no data.
            return .requestedNoData
        }
        return .notAsked
    }

    func requestAccess() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable(),
              let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
            return false
        }
        let completed: Bool = await withCheckedContinuation { continuation in
            healthStore.requestAuthorization(toShare: Set<HKSampleType>(), read: Set<HKObjectType>([sleepType])) { ok, _ in
                continuation.resume(returning: ok)
            }
        }
        UserDefaults.standard.set(true, forKey: Self.requestedKey)
        UserDefaults.standard.set(!completed, forKey: Self.deniedKey)
        return completed
    }

    func readSleepSummary(from start: Date, to end: Date) async -> ExternalSleepSummary? {
        guard HKHealthStore.isHealthDataAvailable(),
              let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
            return nil
        }
        guard end > start else { return nil }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        let sort = [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]

        let samples: [HKCategorySample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: sleepType, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: sort) { _, results, _ in
                continuation.resume(returning: (results as? [HKCategorySample]) ?? [])
            }
            healthStore.execute(query)
        }
        guard !samples.isEmpty else { return nil }

        var asleep: [DateInterval] = []
        var inBed: [DateInterval] = []
        let asleepValues = HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue)
        for sample in samples where sample.startDate < sample.endDate {
            let interval = DateInterval(start: sample.startDate, end: sample.endDate)
            if sample.value == HKCategoryValueSleepAnalysis.inBed.rawValue {
                inBed.append(interval)
            } else if asleepValues.contains(sample.value) {
                asleep.append(interval)
            }
        }
        let asleepSeconds = ExternalSleepSummary.coveredDuration(asleep, from: start, to: end)
        let inBedSeconds = ExternalSleepSummary.coveredDuration(inBed, from: start, to: end)
        guard asleepSeconds > 0 || inBedSeconds > 0 else { return nil }

        UserDefaults.standard.set(false, forKey: Self.deniedKey)
        UserDefaults.standard.set(true, forKey: Self.hasDataKey)
        return ExternalSleepSummary(
            sourceLabel: "Apple Health (external)",
            start: start,
            end: end,
            asleepDuration: asleepSeconds,
            inBedDuration: inBedSeconds
        )
    }
}
