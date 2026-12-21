import Foundation

// Represents a transient failure when executing a requested task.
struct TaskError: Error, CustomStringConvertible {
    let reason: String
    var description: String { reason }
}

// Retries an async throwing operation using exponential backoff.
func retry<T>(
    attempts: Int = 3,
    baseDelay: Duration = .milliseconds(150),
    operation: @escaping () async throws -> T
) async throws -> T {
    var lastError: Error?
    for attempt in 1...max(1, attempts) {
        do {
            return try await operation()
        } catch {
            lastError = error
            if attempt < attempts {
                let jitter = Double.random(in: 0.8...1.2)
                let delay = baseDelay * UInt64(1 << (attempt - 1)) * jitter
                try await Task.sleep(for: delay)
            }
        }
    }
    throw lastError ?? TaskError(reason: "Unknown error")
}

// Simulates a task that fails once before succeeding on retry.
var callCount = 0
func performRequestedTask() async throws -> String {
    callCount += 1
    if callCount == 1 {
        throw TaskError(reason: "I encountered an error doing what you asked. Could you try again?")
    }
    return "Task completed cleanly on attempt \(callCount)."
}

// Run the script and print the recovery outcome.
let semaphore = DispatchSemaphore(value: 0)
Task {
    defer { semaphore.signal() }
    do {
        let result = try await retry(attempts: 3) {
            try await performRequestedTask()
        }
        print(result)
    } catch {
        print(error)
    }
}
semaphore.wait()