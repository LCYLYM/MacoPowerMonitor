import Foundation

enum CommandRunner {
    static func run(executable: String, arguments: [String]) throws -> Data {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments
        let output = Pipe()
        let errors = Pipe()
        task.standardOutput = output
        task.standardError = errors
        try task.run()
        // Drain both streams while the child can still be writing.
        let errorReader = DispatchQueue(label: "com.codex.MacoPowerMonitor.stderr", qos: .utility)
        let errorData = DispatchWorkItem {
            _ = errors.fileHandleForReading.readDataToEndOfFile()
        }
        errorReader.async(execute: errorData)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        errorData.wait()
        guard task.terminationStatus == 0 else {
            throw NSError(domain: "CommandRunner", code: Int(task.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: "\(URL(fileURLWithPath: executable).lastPathComponent) 执行失败（\(task.terminationStatus)）"])
        }
        return data
    }
}
