import XCTest

/// The live voice session's wire format (Sources/Audio/Live/LiveWire.swift): what the
/// app reads from the service's events, and what it sends.
final class LiveWireTests: XCTestCase {
    private func parse(_ json: String) -> LiveEvent { LiveCodec.parse(Data(json.utf8)) }

    func testReadsSoundAndWords() {
        let pcm = Data([1, 2, 3, 4])
        guard case .audio(let d) = parse(#"{"type":"session.output_audio.delta","delta":"\#(pcm.base64EncodedString())"}"#) else { return XCTFail("no audio") }
        XCTAssertEqual(d, pcm)
        guard case .heard("archive it") = parse(#"{"type":"session.input_transcript.delta","delta":"archive it"}"#) else { return XCTFail("no heard") }
        guard case .said("Archived.") = parse(#"{"type":"session.output_transcript.delta","delta":"Archived."}"#) else { return XCTFail("no said") }
        guard case .started = parse(#"{"type":"session.started"}"#) else { return XCTFail("no start") }
    }

    func testReadsAToolCallWithItsArguments() {
        let event = parse(#"{"type":"response.event","event":{"type":"response.output_item.done","item":{"type":"function_call","call_id":"c1","name":"trash","arguments":"{\"target\":\"current\",\"confirmed\":true}"}}}"#)
        guard case .call(let call) = event else { return XCTFail("no call") }
        XCTAssertEqual(call.id, "c1")
        XCTAssertEqual(call.name, "trash")
        XCTAssertEqual(call.args["target"] as? String, "current")
        XCTAssertEqual(call.args["confirmed"] as? Bool, true)
    }

    func testAnythingElseIsIgnoredNotACrash() {
        guard case .other = parse("not json") else { return XCTFail() }
        guard case .other = parse(#"{"type":"something.new"}"#) else { return XCTFail() }
        guard case .other = parse(#"{"type":"response.event","event":{"type":"response.output_item.done","item":{"type":"message"}}}"#) else { return XCTFail() }
        guard case .responseDone = parse(#"{"type":"response.event","event":{"type":"response.completed"}}"#) else { return XCTFail() }
        guard case .error("bad") = parse(#"{"type":"error","error":{"message":"bad"}}"#) else { return XCTFail() }
    }

    func testTheStartCarriesTheToolsToTheBackendNotTheVoice() {
        let tools: [[String: Any]] = [["type": "function", "name": "brief"]]
        let start = LiveCodec.start(voice: "marin", voiceInstructions: "v", backendInstructions: "b", tools: tools)
        let session = start["session"] as? [String: Any]
        XCTAssertEqual(start["type"] as? String, "session.start")
        XCTAssertNil(session?["tools"])
        let responses = (session?["delegation"] as? [String: Any])?["responses"] as? [String: Any]
        XCTAssertEqual((responses?["tools"] as? [[String: Any]])?.first?["name"] as? String, "brief")
        XCTAssertEqual(responses?["instructions"] as? String, "b")
    }

    func testAToolResultNamesItsCall() {
        let item = LiveCodec.result("c1", "Done.")["item"] as? [String: Any]
        XCTAssertEqual(item?["call_id"] as? String, "c1")
        XCTAssertEqual(item?["output"] as? String, "Done.")
    }

    func testTheModelCanNeverConfirmADelete() {
        let slots = LiveCodec.modelSlots("trash", ["target": "latest", "confirmed": true, "conversation": "conv_9"])
        XCTAssertEqual(slots["confirmed"] as? Bool, false)
        XCTAssertNil(slots["conversation"])
        XCTAssertEqual(slots["target"] as? String, "latest")
        // Other actions pass as they are.
        XCTAssertEqual(LiveCodec.modelSlots("archive", ["target": "current"])["target"] as? String, "current")
    }
}
