import Foundation

@MainActor
final class SettingsFileRepository {
    var onIssues: (([SettingsFileIssue]) -> Void)?

    private let fileURL: URL
    private let bindings: [SettingsFileBinding]
    private let commit: () -> [SettingsFileIssue]

    init(
        fileURL: URL, bindings: [SettingsFileBinding],
        commit: @escaping () -> [SettingsFileIssue] = { [] }
    ) {
        self.fileURL = fileURL
        self.bindings = bindings
        self.commit = commit
    }

    @discardableResult
    func reload(reportMissing: Bool = true) -> Bool {
        guard let data = try? Data(contentsOf: fileURL) else {
            if reportMissing || FileManager.default.fileExists(atPath: fileURL.path) {
                onIssues?([.unreadable])
            }
            return false
        }

        let issues: [SettingsFileIssue]
        do {
            let parsed = try SettingsFileFormat.parse(data, fileExtension: fileURL.pathExtension)
            let bindingIssues = bindings.flatMap { binding in
                if let value = parsed.values[binding.key] { return binding.write(value) }
                if binding.key == .applications, !parsed.issues.contains(.notAnObject("applications")) {
                    return binding.write(.object([]))
                }
                return []
            }
            issues = parsed.issues + bindingIssues + commit()
        } catch {
            issues = [error]
        }
        if !issues.isEmpty { onIssues?(issues) }
        return issues.isEmpty
    }
}
