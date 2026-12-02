import Foundation

/// 安全的单次异步等待器：
/// 解决 Swift CheckedContinuation 在超时或被新请求覆盖时可能导致的“死等不退出”或“二次 resume 闪退”问题。
@MainActor
final class SafeAsyncWaiter<T> {
    private var continuation: CheckedContinuation<T, Error>?
    private var timeoutTask: Task<Void, Never>?
    private var settled = false

    func wait(
        timeoutSeconds: TimeInterval,
        timeoutError: @escaping () -> Error,
        onStart: () -> Void
    ) async throws -> T {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<T, Error>) in
            self.continuation = cont
            self.timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.fail(timeoutError())
            }
            onStart()
        }
    }

    func succeed(_ value: T) {
        guard !settled else { return }
        settled = true
        timeoutTask?.cancel()
        timeoutTask = nil
        let cont = continuation
        continuation = nil
        cont?.resume(returning: value)
    }

    func fail(_ error: Error) {
        guard !settled else { return }
        settled = true
        timeoutTask?.cancel()
        timeoutTask = nil
        let cont = continuation
        continuation = nil
        cont?.resume(throwing: error)
    }
}
