import Foundation

/// The words and links a person reads about where their data goes. One place, so
/// the Add account sheet, the remove dialog and Settings cannot drift apart. The
/// web and Android apps carry the same sentences.
enum LegalCopy {
    static let privacyURL = URL(string: "https://inbox2.com/privacy")!
    static let googleUserDataPolicyURL = URL(string: "https://developers.google.com/terms/api-services-user-data-policy")!

    static let googleTitle = "Connect your Google account"
    static let googleAccess = "You let inbox2 read and change your mail, your calendar events and your calendars. Your mail stays on this device."
    static let googleServers = "inbox2's servers receive your Gmail address, so new mail reaches you at once. Your Google sign-in tokens pass through them when Google issues or renews them. They also receive the start and end of your busy times, and sender addresses for sender pictures. On iPhone they receive the sender, subject and first line of each new message for the lock-screen card. When you load pictures in a message, the picture addresses pass through inbox2's servers."
    /// Google's own sentence. It stays word for word; `googlePolicyName` is the part that links.
    static let googleLimitedUse = "inbox2's use and transfer of information received from Google APIs to any other app will adhere to the Google API Services User Data Policy, including the Limited Use requirements."
    static let googlePolicyName = "Google API Services User Data Policy"

    static let revokeChoice = "Also end inbox2's access to this Google account on all your devices"
    static let openAIKeyNote = "When you pick OpenAI, mail text is sent to OpenAI with your key."
}

/// Who writes briefs, summaries and replies. The on-device choice is strict in the
/// core: it never calls a cloud provider, with or without a stored key.
enum AiTextLane {
    /// True when mail text goes to OpenAI. A person's own choice always stands.
    /// With no choice made, OpenAI is used only when a key is stored and this
    /// device has no on-device model that works.
    static func usesOpenAI(pickedOpenAI: Bool, chosen: Bool, hasKey: Bool, onDeviceReady: Bool) -> Bool {
        guard hasKey else { return false }
        if chosen { return pickedOpenAI }
        return !onDeviceReady
    }

    /// The Settings list of who receives mail text, from the configuration in use.
    static func recipients(openAI: Bool, jev: Bool) -> [String] {
        var out: [String] = []
        if openAI { out.append("OpenAI, with your key, for briefs, summaries and spoken text.") }
        if jev { out.append("TypeSafe, with your key, for the labels and priority Jev gives your mail.") }
        return out.isEmpty ? ["Nobody. Mail text stays on this phone."] : out
    }
}
