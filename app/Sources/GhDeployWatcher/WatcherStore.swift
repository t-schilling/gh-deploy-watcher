import AppKit
import Observation
import WatcherCore

private let minimumInterval = 60
private let pollConcurrency = 4
/// Listing every repo is one paginated call, which takes far longer than a poll's calls.
private let listTimeout: TimeInterval = 120

/// The app's single source of truth: config, engine state and everything that triggers a poll.
@MainActor @Observable
final class WatcherStore {
    /// The last config that loaded; kept while the file is broken.
    private(set) var config = Config()
    private(set) var configError: String?
    private(set) var engine: Engine
    private(set) var globalError: String?
    /// A pass is running.
    private(set) var isPolling = false
    /// Why `gh` cannot be used at all, from the last check of it.
    private(set) var ghProblem: String?

    @ObservationIgnored private let runner: GhRunner
    /// Only for the lists Settings asks for.
    @ObservationIgnored private let listRunner: GhRunner
    @ObservationIgnored private let notifier: Notifying
    @ObservationIgnored let configURL: URL
    @ObservationIgnored private let stateURL: URL
    @ObservationIgnored private let gate = PassGate()
    /// Repos re-run or newly configured while a pass was running, to poll once it ends.
    @ObservationIgnored private var followUps: Set<String> = []
    /// What `app-state.json` holds, so unchanged state is not written again.
    @ObservationIgnored private var savedState: AppState
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private var configWatcher: ConfigWatcher?

    init(runner: GhRunner = ProcessGhRunner(),
         listRunner: GhRunner = ProcessGhRunner(timeout: listTimeout),
         notifier: Notifying = UserNotifier(), directory: URL = configDir()) {
        self.runner = runner
        self.listRunner = listRunner
        self.notifier = notifier
        configURL = directory.appendingPathComponent("config.json")
        stateURL = directory.appendingPathComponent("app-state.json")
        let state = loadAppState(at: stateURL)
        savedState = state
        engine = Engine(state: state)

        // Not `reloadConfig`: the launch pass below covers every workflow.
        loadConfigFile()
        configWatcher = ConfigWatcher(file: configURL) { [weak self] in self?.reloadConfig() }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.woke() }
        }
        Task { _ = await checkGh() }
        if state.polling {
            startTimer()
            pollNow()
        }
    }

    /// Start polling: whatever is already failing is recorded without notifying.
    func start() {
        reloadConfig()
        engine.state.polling = true
        // Makes every workflow's next first result a silent baseline, even if the pass below is
        // dropped because another one is running.
        engine.state.seen = []
        persist()
        notifier.requestAuthorization()
        recheckGh()
        startTimer()
        runPass(engine.visibleRefs(config), baseline: true)
    }

    func stop() {
        engine.state.polling = false
        followUps = []
        persist()
        timer?.cancel()
        timer = nil
    }

    func pollNow() {
        runPass(engine.visibleRefs(config))
    }

    func setFilter(_ filter: Filter) {
        let newlyVisible = engine.setFilter(filter, config: config)
        persist()
        if newlyVisible && engine.state.polling { pollNow() }
    }

    func toggle(_ repo: String) {
        engine.toggle(repo, config: config)
        persist()
    }

    func setInterval(_ seconds: Int) {
        engine.state.interval = max(minimumInterval, seconds)
        persist()
        if engine.state.polling { startTimer() }
    }

    /// Re-runs the failed jobs of `run`; a production re-run is confirmed first.
    func rerun(_ ref: WorkflowRef, _ run: Run) {
        let repo = ref.repo
        let runId = run.id
        guard validRepoName(repo), runId > 0 else {
            notifier.rerunFailed("invalid repo or run id")
            return
        }
        if ref.env == .prd {
            let detail = rerunDetail(label: ref.label, run: run, now: Date())
            if !confirmProductionRerun(repo: repo, runId: runId, detail: detail) { return }
        }
        let runner = runner
        Task {
            do {
                try await offMain { try rerunFailed(repo: repo, runId: runId, runner: runner) }
                pollOrQueue([repo])
            } catch {
                let message = (error as? GhError)?.message ?? error.localizedDescription
                notifier.rerunFailed(message)
            }
        }
    }

    func fetchRepos() async throws -> [String] {
        let runner = listRunner
        return try await offMain { try listRepos(runner: runner) }
    }

    func fetchWorkflows(of repo: String) async throws -> [WorkflowInfo] {
        let runner = listRunner
        return try await offMain { try listWorkflows(repo: repo, runner: runner) }
    }

    func checkGh() async -> GhStatus {
        let runner = runner
        let status = (try? await offMain { ghStatus(runner: runner) }) ?? .unknown("cannot run gh")
        ghProblem = status.problem
        return status
    }

    /// Looks again after a problem, which the user may have fixed meanwhile.
    func recheckGh() {
        guard ghProblem != nil else { return }
        Task { _ = await checkGh() }
    }

    func open(_ run: Run) {
        openWebURL(run.url)
    }

    /// Reloads the file and, while polling, polls at once if it added workflows to watch.
    func reloadConfig() {
        let old = config
        loadConfigFile()
        let added = engine.newlyVisibleRepos(from: old, to: config)
        guard engine.state.polling, !added.isEmpty else { return }
        if !runPass(engine.visibleRefs(config)) { followUps.formUnion(added) }
    }

    private func loadConfigFile() {
        do {
            let loaded = try loadConfig(at: configURL)
            configError = nil
            if loaded != config { config = loaded }
            var next = engine
            next.configChanged(loaded)
            // Only on a change: a failed write also wakes the directory watcher, which calls this.
            if next.state != engine.state {
                engine = next
                persist()
            }
        } catch {
            configError = (error as? ConfigError)?.message ?? error.localizedDescription
        }
    }

    /// Writes `config.json` if `c` is valid. A broken file is only overwritten with `force` (the Settings reset).
    func save(_ c: Config, force: Bool = false) throws {
        // The file may have broken since the watcher last reported.
        reloadConfig()
        if let configError, !force { throw ConfigError(message: configError) }
        try saveConfig(c, at: configURL)
        reloadConfig()
    }

    /// Unlike other triggers, this one is not lost to a running pass: that pass may have asked
    /// GitHub before the re-run.
    private func pollOrQueue(_ repos: Set<String>) {
        if !runPass(engine.visibleRefs(config).filter { repos.contains($0.repo) }) {
            followUps.formUnion(repos)
        }
    }

    /// Runs one poll of `refs`. False, and nothing happens, if a pass is already running.
    @discardableResult
    private func runPass(_ refs: [WorkflowRef], baseline: Bool = false) -> Bool {
        guard gate.tryBegin() else { return false }
        isPolling = true
        let runner = runner
        Task {
            let pass = await poll(refs, runner: runner, concurrency: pollConcurrency)
            finish(pass, baseline: baseline)
            isPolling = false
            gate.end()
            if !followUps.isEmpty {
                let repos = followUps
                followUps = []
                pollOrQueue(repos)
            }
        }
        return true
    }

    private func finish(_ pass: PollPass, baseline: Bool) {
        let notices = engine.apply(pass, config: config, now: Date().timeIntervalSince1970,
                                   baseline: baseline)
        globalError = pass.globalError
        // Only after the save, so a failure is announced at most once, even across launches.
        if persist() { notices.forEach(notifier.deployFailed) }
        // An answer from GitHub means `gh` works again.
        if !pass.results.isEmpty { ghProblem = nil }
    }

    /// Saves `app-state.json` if the state changed. False if it could not be written.
    @discardableResult
    private func persist() -> Bool {
        guard engine.state != savedState else { return true }
        do {
            try saveAppState(engine.state, at: stateURL)
            savedState = engine.state
            return true
        } catch {
            NSLog("cannot save %@: %@", stateURL.path, error.localizedDescription)
            return false
        }
    }

    private func startTimer() {
        timer?.cancel()
        let interval = engine.state.interval
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                if Task.isCancelled { return }
                self?.pollNow()
            }
        }
    }

    private func woke() {
        guard engine.state.polling else { return }
        startTimer()
        pollNow()
    }
}

/// Runs a blocking `gh` call away from the main actor and the cooperative pool.
private func offMain<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            continuation.resume(with: Result { try body() })
        }
    }
}

/// Calls `onChange` on the main actor when `config.json` may have changed. The directory watch
/// catches files being replaced, the file watch catches edits in place.
@MainActor
private final class ConfigWatcher {
    private let file: URL
    private let onChange: @MainActor () -> Void
    private var directorySource: DispatchSourceFileSystemObject?
    private var fileSource: DispatchSourceFileSystemObject?

    init(file: URL, onChange: @escaping @MainActor () -> Void) {
        self.file = file
        self.onChange = onChange
        let directory = file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        directorySource = watch(directory)
        fileSource = watch(file)
    }

    private func watch(_ url: URL) -> DispatchSourceFileSystemObject? {
        let descriptor = Darwin.open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.changed() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }

    private func changed() {
        // The file may be a new one since the last event.
        fileSource?.cancel()
        fileSource = watch(file)
        onChange()
    }
}
