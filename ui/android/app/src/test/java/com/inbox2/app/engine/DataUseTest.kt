package com.inbox2.app.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Which provider gets mail text (engine/DataUse.kt). */
class DataUseTest {
    @Test fun anOnDeviceChoiceNeverGoesToOpenAI() {
        assertFalse(usesOpenAIForText(pickedOpenAI = false, chosen = true, hasKey = true, onDeviceReady = false))
        assertFalse(usesOpenAIForText(pickedOpenAI = false, chosen = true, hasKey = true, onDeviceReady = true))
    }

    @Test fun noChoiceUsesOpenAIOnlyWithAKeyAndNoWorkingModel() {
        assertTrue(usesOpenAIForText(pickedOpenAI = false, chosen = false, hasKey = true, onDeviceReady = false))
        assertFalse(usesOpenAIForText(pickedOpenAI = false, chosen = false, hasKey = true, onDeviceReady = true))
        assertFalse(usesOpenAIForText(pickedOpenAI = false, chosen = false, hasKey = false, onDeviceReady = false))
    }

    @Test fun anOpenAIChoiceNeedsAKey() {
        assertTrue(usesOpenAIForText(pickedOpenAI = true, chosen = true, hasKey = true, onDeviceReady = true))
        assertFalse(usesOpenAIForText(pickedOpenAI = true, chosen = true, hasKey = false, onDeviceReady = true))
    }

    @Test fun recipientsFollowTheConfiguration() {
        assertEquals(listOf("Nobody. Mail text stays on this phone."), aiRecipients(openAI = false, jev = false))
        assertEquals(2, aiRecipients(openAI = true, jev = true).size)
        assertTrue(aiRecipients(openAI = false, jev = true)[0].startsWith("TypeSafe"))
    }

    @Test fun googlesSentenceIsWordForWord() {
        assertEquals(
            "inbox2's use and transfer of information received from Google APIs to any other app will adhere to the Google API Services User Data Policy, including the Limited Use requirements.",
            LegalCopy.GOOGLE_LIMITED_USE,
        )
        assertTrue(LegalCopy.GOOGLE_LIMITED_USE.contains(LegalCopy.GOOGLE_POLICY_NAME))
    }
}
