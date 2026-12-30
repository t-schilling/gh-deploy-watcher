import Foundation

// The edits Settings makes to a draft config.

/// The workflows of `repo` that can still be added: a usable file name that `config` does not have.
public func offerableWorkflows(_ workflows: [WorkflowInfo], repo: String, config: Config) -> [WorkflowInfo] {
    workflows.filter { validWorkflowFile($0.file) && config.workflow($0.file, in: repo) == nil }
}

extension WorkflowInfo {
    /// The basename stored in the config.
    public var file: String { (path as NSString).lastPathComponent }
}

extension Config {
    public func workflow(_ file: String, in repo: String) -> Workflow? {
        repos.lazy.filter { $0.repo == repo }.flatMap(\.workflows).first { $0.file == file }
    }

    /// Adds to the repo's entry, creating it at the end if needed. Files it already has are skipped.
    public mutating func add(_ workflows: [Workflow], to repo: String) {
        let new = workflows.filter { workflow($0.file, in: repo) == nil }
        guard !new.isEmpty else { return }
        if let index = repos.firstIndex(where: { $0.repo == repo }) {
            repos[index].workflows += new
        } else {
            repos.append(RepoConfig(repo: repo, workflows: new))
        }
    }

    /// Replaces the workflow of `repo` with the same file; nothing happens if there is none.
    public mutating func setWorkflow(_ new: Workflow, in repo: String) {
        for r in repos.indices where repos[r].repo == repo {
            if let w = repos[r].workflows.firstIndex(where: { $0.file == new.file }) {
                repos[r].workflows[w] = new
            }
        }
    }

    /// A repo entry left without workflows is removed too.
    public mutating func removeWorkflow(_ file: String, from repo: String) {
        for r in repos.indices.reversed() where repos[r].repo == repo {
            let count = repos[r].workflows.count
            repos[r].workflows.removeAll { $0.file == file }
            if count > 0 && repos[r].workflows.isEmpty { repos.remove(at: r) }
        }
    }

    /// Labels as they are stored: cleaned, or the file's stem when nothing is left.
    public func cleaningLabels() -> Config {
        var result = self
        for r in result.repos.indices {
            for w in result.repos[r].workflows.indices {
                let workflow = result.repos[r].workflows[w]
                let label = clean(workflow.label)
                result.repos[r].workflows[w].label = label.isEmpty
                    ? clean((workflow.file as NSString).deletingPathExtension) : label
            }
        }
        return result
    }
}
