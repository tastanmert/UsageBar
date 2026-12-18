import Foundation

/// Google Colab's compute-unit balance (Google AI Pro grants 200 a month), read through Google's own
/// Colab CLI (`colab usage`, google-colab-cli), never its token. `colab whoami` names the account,
/// so the balance shows only on the Gemini card of the same Google account.
enum ColabUsage {
    static let cliName = "colab"

    static func balance(_ output: String) -> Double? {
        guard let match = output.firstMatch(of: #/(?im)^Current balance:\h*([0-9][0-9,]*(?:\.[0-9]+)?)\h*compute units\h*$/#),
              let units = Double(match.1.replacingOccurrences(of: ",", with: "")),
              units.isFinite, units >= 0 else { return nil }
        return units
    }

    static func email(_ output: String) -> String? {
        guard let match = output.firstMatch(of: #/(?m)^Email:\h*(\S+@\S+)/#),
              !match.1.contains("<unavailable") else { return nil }
        var address = match.1
        while let last = address.last, ".,;:)>]".contains(last) { address.removeLast() }
        return String(address)
    }
}
