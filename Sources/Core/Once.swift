import Foundation

// Risponde una volta sola: la conferma o, se non arriva mai, il tempo massimo
final class Once<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?
    init(_ c: CheckedContinuation<T, Never>) { continuation = c }

    func answer(_ value: T) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(returning: value)
    }

    // `work` parte sulla coda data; se non risponde entro `seconds` vale `late`
    static func wait(on queue: DispatchQueue, within seconds: Double, else late: T, _ work: @escaping @Sendable (Once<T>) -> Void) async -> T {
        await withCheckedContinuation { c in
            let once = Once(c)
            queue.async { work(once) }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { once.answer(late) }
        }
    }
}
