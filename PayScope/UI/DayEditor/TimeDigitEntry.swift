import Foundation

/// Interprets typing in a two-digit time field.
nonisolated enum TimeDigitEntry {
    enum Unit {
        case hour
        case minute

        /// Larger first digits can only mean a single-digit value ("9" is 09).
        fileprivate var highestTensDigit: Int {
            switch self {
            case .hour: return 2
            case .minute: return 5
            }
        }
    }

    struct Result: Equatable {
        let text: String
        /// The user has just finished this field, so focus can move on.
        let isComplete: Bool
    }

    static func resolve(old: String, new: String, unit: Unit) -> Result {
        var digits = new.filter(\.isNumber)
        var isFreshStart = old.isEmpty

        // Typing into a full field starts over instead of being swallowed.
        if old.count == 2, digits.count == 3, digits.hasPrefix(old) {
            digits = String(digits.suffix(1))
            isFreshStart = true
        }
        digits = String(digits.prefix(2))

        if isFreshStart, digits.count == 1, let digit = Int(digits), digit > unit.highestTensDigit {
            return Result(text: "0" + digits, isComplete: true)
        }

        let grew = isFreshStart || digits.count > old.count
        return Result(text: digits, isComplete: digits.count == 2 && grew)
    }
}
