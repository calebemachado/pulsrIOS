import Foundation

/// One weigh-in from a smart scale's CSV export. Carries everything the scale's app reports,
/// including the values Apple Health has no type for (muscle, water, bone…).
struct ScaleRecord: Codable, Hashable {
    var time: Date
    var weight: Double            // kg
    var bmi: Double?
    var bodyFat: Double?          // 0...1
    var fatMass: Double?          // kg
    var muscleMass: Double?       // kg
    var water: Double?            // 0...1
    var boneMass: Double?         // kg
    var protein: Double?          // 0...1
    var bmr: Double?              // kcal / day
    var visceralFat: Double?      // rating
    var leanMass: Double?         // kg
    var score: Double?
    var bodyType: Int?
    var metabolicAge: Double?
}

/// Parser for the CSV that Tuya-based scale apps export.
///
/// The file has a "User Info" block, then a header row and one row per weigh-in. Header names are
/// translated into the app's language, so columns are read by position, in the order the app writes them:
/// time, weight, BMI, body fat %, fat mass, (fat index, unused), muscle mass, water %, bone mass,
/// protein %, BMR, visceral fat, fat-free mass, score, body type, metabolic age.
enum ScaleCSV {
    enum ImportError: LocalizedError {
        case noRecords

        var errorDescription: String? {
            L("No weigh-ins were found in this file. Pulsr expects the CSV exported from the scale's page in the Tuya Smart app.")
        }
    }

    static let columnCount = 16

    static func parse(_ text: String, timeZone: TimeZone = .current) throws -> [ScaleRecord] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

        var records: [ScaleRecord] = []
        for line in text.replacingOccurrences(of: "\u{FEFF}", with: "").components(separatedBy: .newlines) {
            let f = fields(line)
            // Data rows are the ones that start with a timestamp; titles, headers and the user block do not.
            guard f.count >= columnCount, let time = formatter.date(from: f[0]) else { continue }
            guard let weight = mass(f[1], factor: nil), (20...400).contains(weight.kg) else { continue }
            let k = weight.factor   // masses without a unit are in the same unit as the weight
            func percent(_ s: String) -> Double? { number(s).flatMap { (0...100).contains($0) ? $0 / 100 : nil } }
            func kg(_ s: String) -> Double? { mass(s, factor: k).flatMap { $0.kg > 0 ? $0.kg : nil } }
            func positive(_ s: String) -> Double? { number(s).flatMap { $0 > 0 ? $0 : nil } }

            records.append(ScaleRecord(
                time: time, weight: weight.kg, bmi: positive(f[2]), bodyFat: percent(f[3]).flatMap { $0 > 0 ? $0 : nil },
                fatMass: kg(f[4]), muscleMass: kg(f[6]), water: percent(f[7]).flatMap { $0 > 0 ? $0 : nil },
                boneMass: kg(f[8]), protein: percent(f[9]).flatMap { $0 > 0 ? $0 : nil }, bmr: positive(f[10]),
                visceralFat: positive(f[11]), leanMass: kg(f[12]), score: positive(f[13]),
                bodyType: number(f[14]).map { Int($0) }, metabolicAge: positive(f[15])))
        }
        guard !records.isEmpty else { throw ImportError.noRecords }
        return records.sorted { $0.time < $1.time }
    }

    /// Adds `new` to `existing`; a record with the same timestamp replaces the old one, so importing
    /// the same export twice changes nothing. Returns the merged list and how many were not there before.
    static func merge(_ existing: [ScaleRecord], with new: [ScaleRecord]) -> (records: [ScaleRecord], added: Int) {
        var byTime = Dictionary(existing.map { ($0.time, $0) }, uniquingKeysWith: { _, b in b })
        var added = 0
        for r in new {
            if byTime[r.time] == nil { added += 1 }
            byTime[r.time] = r
        }
        return (byTime.values.sorted { $0.time < $1.time }, added)
    }

    // MARK: Helpers

    /// Splits one CSV line, honouring double-quoted fields.
    static func fields(_ line: String) -> [String] {
        var out: [String] = [], current = "", quoted = false
        for ch in line {
            if ch == "\"" { quoted.toggle() }
            else if ch == ",", !quoted { out.append(current); current = "" }
            else { current.append(ch) }
        }
        out.append(current)
        return out.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// The leading number of a field such as "91.95kg" or "180cm".
    static func number(_ field: String) -> Double? {
        let digits = field.prefix { $0.isNumber || $0 == "." || $0 == "-" }
        return Double(digits)
    }

    /// A mass in kilograms plus the factor that converted it. A field with a unit ("201.5lb") uses its
    /// own unit; a bare number uses `factor` (the weight column's unit), or kilograms if there is none.
    static func mass(_ field: String, factor: Double?) -> (kg: Double, factor: Double)? {
        guard let value = number(field) else { return nil }
        let unit = field.drop { $0.isNumber || $0 == "." || $0 == "-" }.trimmingCharacters(in: .whitespaces).lowercased()
        let k: Double
        switch unit {
        case "kg": k = 1
        case "lb", "lbs": k = 0.45359237
        case "jin", "斤": k = 0.5
        default: k = factor ?? 1
        }
        return (value * k, k)
    }
}

/// Imported weigh-ins, kept as a JSON file in Application Support. Never leaves the device.
enum ScaleImportFile {
    private static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("scale-import.json")
    }

    static func load() -> [ScaleRecord] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([ScaleRecord].self, from: data)) ?? []
    }

    static func save(_ records: [ScaleRecord]) {
        if records.isEmpty { try? FileManager.default.removeItem(at: url); return }
        if let data = try? JSONEncoder().encode(records) { try? data.write(to: url, options: .atomic) }
    }
}
