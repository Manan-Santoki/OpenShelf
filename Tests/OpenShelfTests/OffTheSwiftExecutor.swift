import Foundation

/// Runs blocking work on a dispatch thread. Vision waits for Swift tasks of its
/// own, so calling it on Swift's executor can hang the whole test run on a
/// machine with few cores, such as GitHub's.
func offTheSwiftExecutor<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global().async { continuation.resume(with: Result(catching: work)) }
    }
}
