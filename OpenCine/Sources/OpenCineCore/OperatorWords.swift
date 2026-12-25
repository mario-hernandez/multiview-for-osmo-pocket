import Foundation

/// The language of the few words written away from a string catalog: what the wrist says and what
/// the shoot's report keeps. Spanish when the device speaks it, English otherwise.
public enum OperatorWords {
    /// Tests choose it; nobody else does.
    @TaskLocal public static var spanish = Locale.preferredLanguages.first?.hasPrefix("es") == true

    public static func say(_ english: String, _ inSpanish: String) -> String {
        spanish ? inSpanish : english
    }
}
