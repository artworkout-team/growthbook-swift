import Foundation

class ExperimentHelper {
    static let shared = ExperimentHelper()

    private struct Assignment: Hashable {
        let hashAttribute: String
        let hashValue: String
        let experimentKey: String
        let variationId: Int
        let phase: String
    }

    private var trackedExperiments = Set<Assignment>()
    private let queue = DispatchQueue(label: "experimentHelper.queue")

    func isTracked(_ experiment: Experiment, _ result: ExperimentResult) -> Bool {
        // A new phase needs its own exposure even when the assigned variation is unchanged.
        let assignment = Assignment(
            hashAttribute: result.hashAttribute ?? "",
            hashValue: result.valueHash ?? "",
            experimentKey: experiment.key,
            variationId: result.variationId,
            phase: experiment.phase ?? ""
        )

        return queue.sync {
            !trackedExperiments.insert(assignment).inserted
        }
    }
}
