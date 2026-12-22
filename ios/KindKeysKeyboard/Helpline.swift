import Foundation

/// Who a child who seems to be struggling can talk to, free and at any time, in the country the iPhone is set to.
/// Never a number from another country, which wouldn't work: where there's none here, it just says a helpline.
/// The same numbers as Android's Helpline.kt.
enum Helpline {
    /// Follows "Talk to someone you trust, ".
    static func words(_ country: String?) -> String {
        switch country?.uppercased() {
        case "GB", "GG", "JE", "IM": return "or call Childline free on 0800 1111, any time."
        case "IE": return "or call Childline free on 1800 66 66 66, any time."
        case "US", "CA": return "or call or text 988, any time."
        case "AU": return "or call Kids Helpline free on 1800 55 1800, any time."
        case "NZ": return "or call or text 1737 free, any time."
        default: return "or to a helpline near you."
        }
    }

    static var here: String { words(Locale.current.region?.identifier) }
}
