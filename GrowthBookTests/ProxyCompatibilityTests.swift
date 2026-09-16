@testable import GrowthBook
import XCTest

final class ProxyCompatibilityTests: XCTestCase {
    func testBothSchemasLoadFalseAndZeroAndTrackAssignments() throws {
        for legacy in [true, false] {
            for value: Any in [false, 0] {
                let key = UUID().uuidString
                let features = try decode(featuresJSON(tracks: [track(key: key, legacy: legacy, value: value)], value: value))
                var assignments: [ExperimentResult] = []
                let context = makeContext(features: features) { _, result in assignments.append(result) }
                let result = evaluate(context)
                XCTAssertEqual(result.value, JSON(value))
                XCTAssertEqual(assignments.count, 1)
                XCTAssertEqual(assignments.first?.variationId, 1)
                XCTAssertEqual(assignments.first?.valueHash, "user")
                XCTAssertEqual(assignments.first?.hashAttribute, "device_id")
                XCTAssertEqual(assignments.first?.featureId, "feature")
                _ = evaluate(context)
                XCTAssertEqual(assignments.count, 1)
            }
        }
    }

    func testMixedSchemasAndPrerequisiteTracksDeduplicatePerPhaseAndUser() throws {
        let key = UUID().uuidString
        let holdout = UUID().uuidString
        var exposures: [String] = []
        let context = makeContext(features: [:]) { experiment, result in
            exposures.append("\(experiment.key):\(experiment.phase ?? ""):\(result.valueHash ?? "")")
        }
        for (phase, user, legacy) in [("0", "user", true), ("0", "user", false), ("1", "user", false), ("1", "other", false)] {
            context.features = try decode(featuresJSON(tracks: [
                track(key: key, legacy: legacy, phase: phase, user: user),
                track(key: holdout, legacy: !legacy, phase: phase, user: user),
            ]))
            _ = evaluate(context)
        }
        XCTAssertEqual(exposures, ["\(key):0:user", "\(holdout):0:user", "\(key):1:user", "\(holdout):1:user", "\(key):1:other", "\(holdout):1:other"])
    }

    func testBothSchemasSurviveCacheEncodingAndEncryptedLoading() throws {
        for legacy in [true, false] {
            let features = try decode(featuresJSON(tracks: [track(key: UUID().uuidString, legacy: legacy)]))
            let encoded = try JSONEncoder().encode(features)
            let cached = try JSONDecoder().decode(Features.self, from: encoded)
            var count = 0
            XCTAssertEqual(evaluate(makeContext(features: cached) { _, _ in count += 1 }).value, JSON(false))
            XCTAssertEqual(count, 1)

            // Encrypt the original wire shape, not the normalized cache representation.
            let wire = try JSONSerialization.data(withJSONObject: featuresJSON(tracks: [track(key: UUID().uuidString, legacy: legacy)]))
            let key = [UInt8](repeating: 7, count: 16)
            let iv = [UInt8](repeating: 3, count: 16)
            let cipher = try Crypto().encrypt(key: key, iv: iv, plainText: Array(wire))
            let encrypted = Data(iv).base64EncodedString() + "." + Data(cipher).base64EncodedString()
            let decrypted = try XCTUnwrap(Crypto().getFeaturesFromEncryptedFeatures(encryptedString: encrypted, encryptionKey: Data(key).base64EncodedString()))
            XCTAssertEqual(evaluate(makeContext(features: decrypted) { _, _ in count += 1 }).value, JSON(false))
            XCTAssertEqual(count, 2)
        }
    }

    func testDictionaryInitializerSupportsBothSchemas() {
        for legacy in [true, false] {
            let json = JSON(featuresJSON(tracks: [track(key: UUID().uuidString, legacy: legacy)]))
            let features = ["feature": Feature(json: json["feature"].dictionaryValue)]
            var assignments: [ExperimentResult] = []
            _ = evaluate(makeContext(features: features) { _, result in assignments.append(result) })
            XCTAssertEqual(assignments.count, 1)
            XCTAssertEqual(assignments.first?.valueHash, "user")
        }
    }

    func testOldCachedHashSpellingStillDecodes() throws {
        var old = track(key: UUID().uuidString, legacy: true)
        var wrapper = try XCTUnwrap(old["result"] as? [String: Any])
        var result = try XCTUnwrap(wrapper["experimentResult"] as? [String: Any])
        result["valueHash"] = result.removeValue(forKey: "hashValue")
        wrapper["experimentResult"] = result
        old["result"] = wrapper
        let features = try decode(featuresJSON(tracks: [old]))
        var user: String?
        _ = evaluate(makeContext(features: features) { _, result in user = result.valueHash })
        XCTAssertEqual(user, "user")
    }

    func testMalformedResultIsRejectedInsteadOfInventingAnAssignment() throws {
        for result: [String: Any] in [["value": false], ["inExperiment": true, "variationId": "invalid", "value": false, "key": "1"]] {
            var invalid = track(key: UUID().uuidString, legacy: false)
            invalid["result"] = result
            XCTAssertThrowsError(try decode(featuresJSON(tracks: [invalid])))
            XCTAssertNil(Track(json: JSON(invalid).dictionaryValue).result)
        }
    }

    func testLegacyNestedExperimentFallbackAndAbsentAssignment() throws {
        var legacy = track(key: UUID().uuidString, legacy: true)
        legacy.removeValue(forKey: "experiment")
        let features = try decode(featuresJSON(tracks: [legacy]))
        var assignments = 0
        _ = evaluate(makeContext(features: features) { _, _ in assignments += 1 })
        XCTAssertEqual(assignments, 1)

        var wrapper = try XCTUnwrap(legacy["result"] as? [String: Any])
        wrapper.removeValue(forKey: "experimentResult")
        legacy["result"] = wrapper
        let noAssignment = try decode(featuresJSON(tracks: [legacy]))
        XCTAssertEqual(evaluate(makeContext(features: noAssignment) { _, _ in assignments += 1 }).value, JSON(false))
        XCTAssertEqual(assignments, 1)
    }

    func testHashWirePrecedenceAndBanditMetadataSurviveCacheRoundTrip() throws {
        var current = track(key: UUID().uuidString, legacy: false)
        var result = try XCTUnwrap(current["result"] as? [String: Any])
        result["valueHash"] = "stale-cache-spelling"
        result["leafId"] = 3
        result["variationWeights"] = [0.25, 0.75]
        result["banditVersion"] = 7
        current["result"] = result
        let encoded = try JSONEncoder().encode(decode(featuresJSON(tracks: [current])))
        let cached = try JSONDecoder().decode(Features.self, from: encoded)
        var assignment: ExperimentResult?
        _ = evaluate(makeContext(features: cached) { _, result in assignment = result })
        XCTAssertEqual(assignment?.valueHash, "user")
        XCTAssertEqual(assignment?.leafId, 3)
        XCTAssertEqual(assignment?.variationWeights, [0.25, 0.75])
        XCTAssertEqual(assignment?.banditVersion, 7)
    }

    private func track(key: String, legacy: Bool, phase: String = "0", user: String = "user", value: Any = false) -> [String: Any] {
        let experiment: [String: Any] = ["key": key, "variations": [true, value], "phase": phase]
        let assignment: [String: Any] = [
            "inExperiment": true, "variationId": 1, "value": value, "key": "variant",
            "hashAttribute": "device_id", "hashValue": user, "hashUsed": true,
            "featureId": "feature", "stickyBucketUsed": false,
        ]
        let result: [String: Any] = legacy ? [
            "value": value, "on": false, "off": true, "source": "experiment",
            "experiment": experiment, "experimentResult": assignment,
        ] : assignment
        return ["experiment": experiment, "result": result]
    }

    private func featuresJSON(tracks: [[String: Any]], value: Any = false) -> [String: Any] {
        ["feature": ["defaultValue": true, "rules": [["force": value, "tracks": tracks]]]]
    }

    private func decode(_ features: [String: Any]) throws -> Features {
        let response = try JSONSerialization.data(withJSONObject: ["status": 200, "features": features])
        let model = try JSONDecoder().decode(FeaturesDataModel.self, from: response)
        return try XCTUnwrap(model.features)
    }

    private func evaluate(_ context: Context) -> FeatureResult {
        FeatureEvaluator(context: evaluationContext(context), featureKey: "feature").evaluateFeature()
    }

    private func evaluationContext(_ context: Context) -> EvalContext {
        EvalContext(
            globalContext: GlobalContext(features: context.features),
            userContext: UserContext(attributes: context.attributes),
            stackContext: StackContext(),
            options: ClientOptions(isEnabled: true, isQaMode: false, trackingClosure: context.trackingClosure)
        )
    }

    private func makeContext(features: Features, tracking: @escaping TrackingCallback) -> Context {
        let context = Context(apiHost: nil, streamingHost: nil, clientKey: nil, encryptionKey: nil,
                              isEnabled: true, attributes: JSON(["device_id": "user"]), forcedVariations: nil,
                              isQaMode: false, trackingClosure: tracking)
        context.features = features
        return context
    }
}
