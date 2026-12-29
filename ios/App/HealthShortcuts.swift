import AppIntents
import Fit3Kit
import Foundation

// Apple Health through the Shortcuts app.
//
// A sideloaded app signed with a free Apple ID loses the HealthKit entitlement, so it cannot write
// to Apple Health itself. Shortcuts can: its "Log Health Sample" action writes with Shortcuts' own
// permission. These two actions hand the band's history to a shortcut:
//
//   Get New Band Health Data (kind) -> Repeat with Each -> Log Health Sample(value, start, end)
//   ... once per kind ...
//   Mark Band Health Data as Logged
//
// "Get" never marks anything. Only "Mark" does, at the end of the shortcut, so a run that fails
// half way hands the same records over again next time instead of losing them.

enum BandHealthKind: String, AppEnum, CaseIterable {
    case steps, distance, activeCalories, heartRate, bloodOxygen, sleep

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Health Data"
    static var caseDisplayRepresentations: [BandHealthKind: DisplayRepresentation] = [
        .steps: "Steps",
        .distance: "Walking + Running Distance (km)",
        .activeCalories: "Active Energy (kcal)",
        .heartRate: "Heart Rate (bpm)",
        .bloodOxygen: "Blood Oxygen (%)",
        .sleep: "Sleep",
    ]
}

struct BandHealthRecord: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Band Health Record"
    static var defaultQuery = BandHealthRecordQuery()

    let id: String

    @Property(title: "Value")
    var value: Double

    @Property(title: "Start Date")
    var start: Date

    @Property(title: "End Date")
    var end: Date

    /// Sleep only: In Bed, Asleep, Awake, Core, Deep or REM. Empty for the other kinds.
    @Property(title: "Sleep Stage")
    var stage: String

    init(_ item: HealthArchive.ShortcutItem) {
        id = item.key
        value = item.value
        start = item.start
        end = item.end
        stage = item.stage
    }

    var displayRepresentation: DisplayRepresentation {
        let when = start.formatted(date: .abbreviated, time: .shortened)
        let what = stage.isEmpty ? value.formatted(.number.precision(.fractionLength(0...3))) : stage
        return DisplayRepresentation(title: "\(what) · \(when)")
    }
}

/// Records exist only as the result of "Get New Band Health Data"; there is nothing to look up.
struct BandHealthRecordQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [BandHealthRecord] { [] }
}

struct GetBandHealthIntent: AppIntent {
    static var title: LocalizedStringResource = "Get New Band Health Data"
    static var description = IntentDescription(
        "Returns band measurements not yet logged to Apple Health, oldest first. Loop over them with Repeat with Each and Log Health Sample, and end the shortcut with Mark Band Health Data as Logged.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Data", default: .steps)
    var kind: BandHealthKind

    static var parameterSummary: some ParameterSummary {
        Summary("Get new \(\.$kind) from the band")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[BandHealthRecord]> {
        .result(value: HealthSync.shared.shortcutRecords(kind).map(BandHealthRecord.init))
    }
}

struct MarkBandHealthLoggedIntent: AppIntent {
    static var title: LocalizedStringResource = "Mark Band Health Data as Logged"
    static var description = IntentDescription(
        "Marks everything returned by Get New Band Health Data since the last mark as logged, so it is not returned again. Put it at the end of the shortcut, after every Log Health Sample.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> {
        .result(value: HealthSync.shared.confirmShortcutRecords())
    }
}

extension HealthArchive {
    struct ShortcutItem {
        /// Stable id of what this record covers, e.g. one hour of steps or one heart-rate reading.
        let key: String
        /// Running total for the key. Step-type kinds hand over only what was added since the last
        /// mark, so an hour that grows after it was logged adds a sample instead of double counting.
        let total: Double
        let value: Double
        let start: Date
        let end: Date
        let stage: String
        /// Step-type kinds: end of the newest minute this record covers. Remembered on mark, so the
        /// next top-up for the same hour starts where this one stopped instead of at the hour's start.
        var coveredUntil: Date? = nil

        /// Key under which `coveredUntil` is remembered (as seconds since 1970) next to the total.
        static func timeKey(_ key: String) -> String { key + ".t" }
    }

    /// Most records one call returns. A first run over 30 days of history catches up over a few runs
    /// instead of one very long shortcut.
    static let shortcutBatchLimit = 300

    func shortcutItems(_ kind: BandHealthKind, now: Date = Date(),
                       calendar: Calendar = .current) -> [ShortcutItem] {
        let done = shortcutExported ?? [:]
        var items: [ShortcutItem] = []
        switch kind {
        case .steps, .distance, .activeCalories:
            // One sample per hour at most per run: the band reports minutes, which would make
            // thousands of actions. A later run in the same hour adds only what is new, stamped at
            // the first minute it did not cover before, so each top-up sits where its steps happened.
            var hours: [Date: [(start: Date, end: Date, v: Double)]] = [:]
            for bin in steps.values {
                let v: Double
                switch kind {
                case .steps: v = Double(bin.count)
                case .distance: v = bin.distanceMeters / 1000
                default: v = bin.calories
                }
                guard v > 0 else { continue }
                let hour = calendar.dateInterval(of: .hour, for: bin.start)?.start ?? bin.start
                hours[hour, default: []].append((start: bin.start, end: bin.end, v: v))
            }
            let minimum: Double = kind == .steps ? 1 : kind == .distance ? 0.001 : 0.1
            for (hour, bins) in hours {
                let key = "sc.\(kind.rawValue).\(Self.key(hour))"
                let total = bins.reduce(0) { $0 + $1.v }
                let delta = total - (done[key] ?? 0)
                guard delta >= minimum, let last = bins.map({ $0.end }).max(),
                      var first = bins.map({ $0.start }).min() else { continue }
                if let t = done[ShortcutItem.timeKey(key)] {
                    let covered = Date(timeIntervalSince1970: t)
                    // The band can also revise a minute already logged; then there is no newer
                    // minute, and the top-up goes at the newest one.
                    first = bins.filter({ $0.start >= covered }).map({ $0.start }).min()
                        ?? bins.map({ $0.start }).max() ?? first
                }
                let value = kind == .steps ? delta.rounded() : (delta * 1000).rounded() / 1000
                items.append(ShortcutItem(key: key, total: total, value: value, start: first,
                                          end: max(first, last), stage: "", coveredUntil: last))
            }
        case .heartRate, .bloodOxygen:
            let points = kind == .heartRate ? heartRate : spo2
            let prefix = kind == .heartRate ? "sc.hr." : "sc.spo2."
            for (k, p) in points where done[prefix + k] == nil {
                items.append(ShortcutItem(key: prefix + k, total: 1, value: Double(p.value),
                                          start: p.start, end: max(p.start, p.end), stage: ""))
            }
        case .sleep:
            for (k, ep) in sleep {
                let bedKey = "sc.sleep.\(k).bed"
                if done[bedKey] == nil {
                    items.append(ShortcutItem(key: bedKey, total: 1, value: ep.end.timeIntervalSince(ep.start) / 3600,
                                              start: ep.start, end: ep.end, stage: "In Bed"))
                }
                let epStages = stages.filter {
                    $0.value.sleepId == ep.id && $0.value.start < ep.end && $0.value.end > ep.start
                }
                if epStages.isEmpty {
                    // Stages may still be on their way; wait 3 h after the night ends, as the HealthKit
                    // export does, before logging the whole night as plain "Asleep".
                    let asleepKey = "sc.sleep.\(k).asleep"
                    if done[asleepKey] == nil, ep.end < now.addingTimeInterval(-3 * 3600) {
                        items.append(ShortcutItem(key: asleepKey, total: 1,
                                                  value: ep.end.timeIntervalSince(ep.start) / 3600,
                                                  start: ep.start, end: ep.end, stage: "Asleep"))
                    }
                } else {
                    for (stageKey, st) in epStages where done["sc.stage.\(stageKey)"] == nil {
                        let s = max(st.start, ep.start), e = min(st.end, ep.end)
                        guard e > s else { continue }
                        items.append(ShortcutItem(key: "sc.stage.\(stageKey)", total: 1,
                                                  value: e.timeIntervalSince(s) / 3600,
                                                  start: s, end: e, stage: Self.stageName(st.kind)))
                    }
                }
            }
        }
        return Array(items.sorted { $0.start < $1.start }.prefix(Self.shortcutBatchLimit))
    }

    static func stageName(_ kind: Int) -> String {
        switch kind {
        case BandHealth.sleepAwake: return "Awake"
        case BandHealth.sleepLight: return "Core"
        case BandHealth.sleepDeep: return "Deep"
        case BandHealth.sleepREM: return "REM"
        default: return "Asleep"
        }
    }

    /// Keys the current history can still produce; anything else in `shortcutExported` is stale.
    func liveShortcutKeys(calendar: Calendar = .current) -> Set<String> {
        var live = Set<String>()
        for bin in steps.values {
            let hour = Self.key(calendar.dateInterval(of: .hour, for: bin.start)?.start ?? bin.start)
            for kind in [BandHealthKind.steps, .distance, .activeCalories] {
                live.insert("sc.\(kind.rawValue).\(hour)")
                live.insert(ShortcutItem.timeKey("sc.\(kind.rawValue).\(hour)"))
            }
        }
        for k in heartRate.keys { live.insert("sc.hr.\(k)") }
        for k in spo2.keys { live.insert("sc.spo2.\(k)") }
        for k in sleep.keys {
            live.insert("sc.sleep.\(k).bed")
            live.insert("sc.sleep.\(k).asleep")
        }
        for k in stages.keys { live.insert("sc.stage.\(k)") }
        return live
    }
}
