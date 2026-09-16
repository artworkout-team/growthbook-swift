@testable import GrowthBook
import XCTest

final class PhaseTrackingTests: XCTestCase {
    func testSameVariationIsTrackedOncePerPhase() {
        let helper = ExperimentHelper()
        let result = assignment()
        for phase in ["0", "1"] {
            let experiment = Experiment(key: "experiment", phase: phase)
            XCTAssertFalse(helper.isTracked(experiment, result))
            XCTAssertTrue(helper.isTracked(experiment, result))
        }
        XCTAssertTrue(helper.isTracked(Experiment(key: "experiment", phase: "0"), result))
    }

    func testMissingAndEmptyPhaseKeepLegacyDeduplication() {
        let helper = ExperimentHelper()
        let result = assignment()
        XCTAssertFalse(helper.isTracked(Experiment(key: "experiment"), result))
        XCTAssertTrue(helper.isTracked(Experiment(key: "experiment"), result))
        XCTAssertTrue(helper.isTracked(Experiment(key: "experiment", phase: ""), result))
        XCTAssertFalse(helper.isTracked(Experiment(key: "experiment", phase: "0"), result))
    }

    func testVariationChangesAreStillTrackedWithinPhase() {
        let helper = ExperimentHelper()
        let experiment = Experiment(key: "experiment", phase: "1")
        XCTAssertFalse(helper.isTracked(experiment, assignment(variationID: 0)))
        XCTAssertFalse(helper.isTracked(experiment, assignment(variationID: 1)))
        XCTAssertTrue(helper.isTracked(experiment, assignment(variationID: 1)))
    }

    func testUsersAndHashAttributesRemainIndependent() {
        let helper = ExperimentHelper()
        let experiment = Experiment(key: "experiment", phase: "1")
        XCTAssertFalse(helper.isTracked(experiment, assignment(userID: "first")))
        XCTAssertFalse(helper.isTracked(experiment, assignment(userID: "second")))
        XCTAssertFalse(helper.isTracked(experiment, assignment(userID: "first", hashAttribute: "device_id")))
        XCTAssertTrue(helper.isTracked(experiment, assignment(userID: "first")))
    }

    func testPhaseAndVariationCannotCollide() {
        let helper = ExperimentHelper()
        XCTAssertFalse(helper.isTracked(Experiment(key: "experiment", phase: "12"), assignment(variationID: 3)))
        XCTAssertFalse(helper.isTracked(Experiment(key: "experiment", phase: "2"), assignment(variationID: 31)))
        XCTAssertFalse(helper.isTracked(Experiment(key: "experiment", phase: "1"), assignment(variationID: 23)))
    }

    func testLocalEvaluationEmitsUnchangedVariationForNewPhase() {
        let experimentKey = UUID().uuidString
        var phases: [String] = []
        let context = makeContext { experiment, _ in phases.append(experiment.phase ?? "") }
        let evaluator = ExperimentEvaluator()
        var variations: [Int] = []
        for phase in ["0", "0", "1", "1"] {
            let experiment = Experiment(key: experimentKey, variations: [false, true], phase: phase)
            let result = evaluator.evaluateExperiment(context: evaluationContext(context), experiment: experiment)
            XCTAssertTrue(result.inExperiment)
            variations.append(result.variationId)
        }
        XCTAssertEqual(Set(variations).count, 1)
        XCTAssertEqual(phases, ["0", "1"])
    }

    func testRemoteTracksEmitUnchangedVariationForNewPhase() throws {
        let experimentKey = UUID().uuidString
        var phases: [String] = []
        let context = makeContext { experiment, _ in phases.append(experiment.phase ?? "") }
        for phase in ["0", "0", "1", "1"] {
            let experiment = Experiment(key: experimentKey, variations: [false, true], phase: phase)
            let experimentJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(experiment))
            let resultJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(assignment()))
            let featureJSON: [String: Any] = [
                "defaultValue": true,
                "rules": [["force": false, "tracks": [[
                    "experiment": experimentJSON,
                    "result": [
                        "value": false,
                        "on": false,
                        "off": true,
                        "source": "experiment",
                        "experiment": experimentJSON,
                        "experimentResult": resultJSON,
                    ],
                ]]]],
            ]
            context.features = try ["feature": JSONDecoder().decode(
                Feature.self,
                from: JSONSerialization.data(withJSONObject: featureJSON)
            )]
            let evaluator = FeatureEvaluator(context: evaluationContext(context), featureKey: "feature")
            XCTAssertEqual(evaluator.evaluateFeature().value?.bool, false)
        }
        XCTAssertEqual(phases, ["0", "1"])
    }

    private func assignment(variationID: Int = 0, userID: String = "user", hashAttribute: String = "id") -> ExperimentResult {
        ExperimentResult(
            inExperiment: true,
            variationId: variationID,
            value: JSON(false),
            hashAttribute: hashAttribute,
            hashValue: userID,
            key: String(variationID)
        )
    }

    private func evaluationContext(_ context: Context) -> EvalContext {
        EvalContext(
            globalContext: GlobalContext(features: context.features),
            userContext: UserContext(attributes: context.attributes),
            stackContext: StackContext(),
            options: ClientOptions(isEnabled: true, isQaMode: false, trackingClosure: context.trackingClosure)
        )
    }

    private func makeContext(tracking: @escaping TrackingCallback) -> Context {
        Context(
            apiHost: nil,
            streamingHost: nil,
            clientKey: nil,
            encryptionKey: nil,
            isEnabled: true,
            attributes: JSON(["id": "user"]),
            forcedVariations: nil,
            isQaMode: false,
            trackingClosure: tracking
        )
    }
}
