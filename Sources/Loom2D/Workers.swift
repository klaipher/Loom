import Foundation
import Loom2DAtomics
import Synchronization

final class P2WorkerPool: Sendable {
    static let shared = P2WorkerPool(maxWorkers: max(1, min(6, ProcessInfo.processInfo.activeProcessorCount / 2)))

    /// The running step's closure: written by the caller of `run` (under `gate`) before it wakes the workers, read by them after
    /// the wake, and cleared after all of them have counted themselves out. The semaphores and `exited` order every access.
    // Sendable: the wake semaphores and `exited` order every write and read of `body`.
    private final class Job: @unchecked Sendable {
        var body: ((Int) -> Void)?
        let exited = Atomic<Int32>(0)
    }

    let maxWorkers: Int
    /// The workers' wake semaphores; held for a whole `run`, so one step drives the team at a time.
    private let gate = Mutex<[DispatchSemaphore]>([])
    private let job = Job()

    init(maxWorkers: Int) {
        self.maxWorkers = maxWorkers
    }

    private func startIfNeeded(_ wake: inout [DispatchSemaphore]) {
        guard wake.isEmpty, maxWorkers > 1 else { return }
        for i in 1..<maxWorkers {
            let semaphore = DispatchSemaphore(value: 0)
            wake.append(semaphore)
            let thread = Thread { [job] in
                while true {
                    semaphore.wait()
                    job.body?(i)
                    job.exited.add(1, ordering: .acquiringAndReleasing)
                }
            }
            thread.name = "Loom2D worker \(i)"
            thread.qualityOfService = .userInteractive
            thread.stackSize = 1 << 20
            thread.start()
        }
    }

    func run(workers requested: Int, _ body: (Int) -> Void) {
        let workers = min(requested, maxWorkers)
        if workers <= 1 {
            body(0)
            return
        }
        withoutActuallyEscaping(body) { b in
            gate.withLock { wake in
                startIfNeeded(&wake)
                job.body = b
                job.exited.store(0, ordering: .releasing)
                for i in 1..<workers { wake[i - 1].signal() }
                b(0)
                var spins = 0
                while job.exited.load(ordering: .acquiring) < Int32(clamping: workers - 1) {
                    spins += 1
                    if spins < 256 { l2d_pause() } else { sched_yield() }
                }
                job.body = nil
            }
        }
    }
}

@safe let p2MaxStages = 4 + 16 * (2 + 3 * (p2ColorCount + 1)) + p2ColorCount + 1

@safe struct P2StageSync {
    let claim: UnsafeMutablePointer<Int32>
    let done: UnsafeMutablePointer<Int32>
    let capacity: Int
}

struct P2StageRunner {
    let sync: P2StageSync
    let worker: Int
    let workers: Int
    var index = 0

    @inline(__always) mutating func parallel(_ n: Int, block: Int, _ work: (Int, Int) -> Void) {
        if workers == 1 {
            if n > 0 { work(0, n) }
            return
        }
        let s = index
        index += 1
        let blocks = (n + block - 1) / block
        while true {
            let b = unsafe Int(l2d_fetch_add(sync.claim + s, 1))
            if b >= blocks { break }
            work(b * block, min(n, (b + 1) * block))
        }
        barrier(s)
    }

    @inline(__always) mutating func serial(_ work: () -> Void) {
        if workers == 1 {
            work()
            return
        }
        let s = index
        index += 1
        if worker == 0 { work() }
        barrier(s)
    }

    @inline(__always) func barrier(_ s: Int) {
        unsafe l2d_fetch_add(sync.done + s, 1)
        var spins = 0
        let target = Int32(clamping: workers)
        while unsafe l2d_load(sync.done + s) < target {
            spins += 1
            if spins < 256 { l2d_pause() } else { sched_yield() }
        }
    }
}
