import XCTest

/// The second factor owners and admins must have: what the client makes of the
/// server's answers (CloudDTOs.swift).
final class SecondFactorTests: XCTestCase {
    private func body(_ json: String) -> Data { Data(json.utf8) }

    func testLoginThatOwesACodeCarriesNoSessionToken() throws {
        let resp = try JSONDecoder().decode(CloudLoginResponse.self, from: body(
            #"{"requires_2fa":true,"requires_passkey":false,"user_id":"usr_orchard","second_factor_token":"pending-1"}"#))
        XCTAssertNil(resp.token)
        XCTAssertEqual(resp.requiresTwoFactor, true)
        XCTAssertEqual(resp.secondFactorToken, "pending-1")
    }

    func testSecondFactorRequiredDoesNotSignThePersonOut() {
        let err = CloudError.from(status: 403, body: body(
            #"{"errors":[{"message":"Owners and admins must set up a second factor first.","status":403,"code":"second_factor_required"}]}"#))
        guard case .secondFactorRequired = err else { return XCTFail("expected secondFactorRequired, got \(err)") }
        XCTAssertFalse(err.isUnauthorized)   // only isUnauthorized clears the session
        XCTAssertEqual(err.errorDescription, "Owners and admins must set up a second factor first.")
    }

    func testOtherAnswersKeepTheirMeaning() {
        XCTAssertTrue(CloudError.from(status: 401, body: body(#"{"errors":[{"message":"Unauthorized"}]}"#)).isUnauthorized)
        // A 403 without the code is a plain refusal.
        guard case .http(403, "Forbidden") = CloudError.from(status: 403, body: body(#"{"errors":[{"message":"Forbidden"}]}"#))
        else { return XCTFail("a 403 without the code is not a second-factor answer") }
    }

    func testACodeAndARecoveryCodeGoUnderTheirOwnNames() {
        XCTAssertEqual(SecondFactor.verifyBody(" 123 456 "), ["code": "123456"])
        XCTAssertEqual(SecondFactor.verifyBody("a1b2c-3d4e5-f6a7b-8c9d0\n"), ["recovery_code": "a1b2c-3d4e5-f6a7b-8c9d0"])
    }

    func testWrongCodeAndTooManyTriesReadDifferently() {
        XCTAssertEqual(SecondFactor.verifyMessage(for: CloudError.http(422, "Invalid code")), "That code is wrong. Try again.")
        XCTAssertEqual(SecondFactor.verifyMessage(for: CloudError.http(429, "")),
                       "You tried too many wrong codes. Wait a few minutes, then try again.")
    }
}
