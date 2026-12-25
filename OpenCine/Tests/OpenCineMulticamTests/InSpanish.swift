import OpenCineCore
import Testing

/// These tests read the operator's words in Spanish, whatever the machine speaks.
struct InSpanish: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(
        for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void
    ) async throws {
        try await OperatorWords.$spanish.withValue(true) { try await function() }
    }
}

extension Trait where Self == InSpanish {
    static var inSpanish: Self { Self() }
}
