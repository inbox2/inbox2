package com.inbox2.app.cloud

import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The second factor owners and admins must have: what the client makes of the server's answers (cloud/CloudClient.kt). */
class SecondFactorTest {
    @Test fun aLoginThatOwesACodeCarriesNoSessionToken() {
        val resp = Json { ignoreUnknownKeys = true }.decodeFromString<CloudLoginResponse>(
            """{"requires_2fa":true,"requires_passkey":false,"user_id":"usr_orchard","second_factor_token":"pending-1"}""")
        assertNull(resp.token)
        assertEquals(true, resp.requiresTwoFactor)
        assertEquals("pending-1", resp.secondFactorToken)
    }

    @Test fun secondFactorRequiredIsNotASignOut() {
        val e = cloudError("""{"errors":[{"message":"Owners and admins must set up a second factor first.","status":403,"code":"second_factor_required"}]}""", 403)
        assertTrue(e.secondFactorRequired)   // restore() keeps the token for this one
        assertEquals("Owners and admins must set up a second factor first.", e.message)
    }

    @Test fun otherAnswersKeepTheirMeaning() {
        assertFalse(cloudError("""{"errors":[{"message":"Forbidden"}]}""", 403).secondFactorRequired)
        assertFalse(cloudError("""{"errors":[{"message":"Unauthorized","code":"second_factor_required"}]}""", 401).secondFactorRequired)
        assertEquals("Request failed (502)", cloudError("<html>", 502).message)
    }

    @Test fun aCodeAndARecoveryCodeGoUnderTheirOwnNames() {
        assertEquals("""{"code":"123456"}""", SecondFactor.verifyBody(" 123 456 "))
        assertEquals("""{"recovery_code":"a1b2c-3d4e5-f6a7b-8c9d0"}""", SecondFactor.verifyBody("a1b2c-3d4e5-f6a7b-8c9d0\n"))
    }

    @Test fun aWrongCodeAndTooManyTriesReadDifferently() {
        assertEquals("That code is wrong. Try again.", SecondFactor.verifyMessage(CloudException("Invalid code", 422)))
        assertEquals("You tried too many wrong codes. Wait a few minutes, then try again.", SecondFactor.verifyMessage(CloudException("", 429)))
    }
}
