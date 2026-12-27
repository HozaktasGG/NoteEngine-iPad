import Foundation

extension Date {
    /// The current time at the millisecond precision documents store, so values compare equal after a round trip.
    public static var documentNow: Date {
        Date(timeIntervalSince1970: (Date().timeIntervalSince1970 * 1000).rounded() / 1000)
    }
}

enum DocumentCoding {
    private static let dateStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            // Nudged by a tenth of a millisecond because the formatter truncates.
            try container.encode(date.addingTimeInterval(0.0001).formatted(dateStyle))
        }
        return try encoder.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            guard let date = (try? dateStyle.parse(string)) ?? (try? Date.ISO8601FormatStyle().parse(string)) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid date '\(string)'")
            }
            return Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000)
        }
        return try decoder.decode(type, from: data)
    }
}
