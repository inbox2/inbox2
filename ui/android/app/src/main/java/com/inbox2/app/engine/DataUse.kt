package com.inbox2.app.engine

/**
 * The words and links a person reads about where their data goes (iOS `LegalCopy`).
 * One place, so the Add account screen, the remove dialog and Settings cannot drift
 * apart. The web and iOS apps carry the same sentences.
 */
object LegalCopy {
    const val PRIVACY_URL = "https://inbox2.com/privacy"
    const val GOOGLE_USER_DATA_POLICY_URL = "https://developers.google.com/terms/api-services-user-data-policy"

    const val GOOGLE_TITLE = "Connect your Google account"
    const val GOOGLE_ACCESS = "You let inbox2 read and change your mail, your calendar events and your calendars. Your mail stays on this device."
    const val GOOGLE_SERVERS = "inbox2's servers receive your Gmail address, so new mail reaches you at once. Your Google sign-in tokens pass through them when Google issues or renews them. They also receive the start and end of your busy times, and sender addresses for sender pictures. On iPhone they receive the sender, subject and first line of each new message for the lock-screen card. When you load pictures in a message, the picture addresses pass through inbox2's servers."
    /** Google's own sentence. It stays word for word; [GOOGLE_POLICY_NAME] is the part that links. */
    const val GOOGLE_LIMITED_USE = "inbox2's use and transfer of information received from Google APIs to any other app will adhere to the Google API Services User Data Policy, including the Limited Use requirements."
    const val GOOGLE_POLICY_NAME = "Google API Services User Data Policy"

    const val REVOKE_CHOICE = "Also end inbox2's access to this Google account on all your devices"
    const val OPENAI_KEY_NOTE = "When you pick OpenAI, mail text is sent to OpenAI with your key."
}

/**
 * True when mail text goes to OpenAI for briefs, summaries and replies (iOS
 * `AiTextLane.usesOpenAI`). A person's own choice always stands: the on-device choice
 * is strict in the core and never calls a cloud provider. With no choice made, OpenAI
 * is used only when a key is stored and this phone has no on-device model that works.
 */
fun usesOpenAIForText(pickedOpenAI: Boolean, chosen: Boolean, hasKey: Boolean, onDeviceReady: Boolean): Boolean =
    hasKey && if (chosen) pickedOpenAI else !onDeviceReady

/** The Settings list of who receives mail text, from the configuration in use. */
fun aiRecipients(openAI: Boolean, jev: Boolean): List<String> = buildList {
    if (openAI) add("OpenAI, with your key, for briefs, summaries and spoken text.")
    if (jev) add("TypeSafe, with your key, for the labels and priority Jev gives your mail.")
}.ifEmpty { listOf("Nobody. Mail text stays on this phone.") }
