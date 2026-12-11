import AetherEngine
import Combine
import Foundation

@MainActor
final class PlaybackSession: ObservableObject {
    enum FirstFrame: Equatable {
        case waiting, ready, rendered
    }

    enum VersionStatus {
        case ready, unchecked, checking, failed
    }

    struct Report: Equatable {
        var source = PlaybackSource(profile: nil, compatibilityID: nil, range: nil)
        var route = PlaybackRoute.pending
        var frame = FirstFrame.waiting
        var reportedRange: PlaybackDynamicRange?
        var hasFELComposition = false
        var fallback: PlaybackFallback?
    }

    @Published private(set) var engine: AetherEngine?
    @Published private(set) var mode = PlaybackMode.preferFEL
    @Published private(set) var report = Report()
    @Published private(set) var activity: String? = "正在准备播放"
    @Published private(set) var problem: String?
    @Published private(set) var notice: String?
    @Published private(set) var selectedVersionID: String?

    @Published private(set) var versions: [PlaybackVersion]
    @Published private(set) var versionStatus: VersionStatus

    private enum Change {
        case mode(PlaybackMode)
        case version(PlaybackVersion)
    }

    private struct ResumePoint {
        var position: Double?
        var autoplay = true
    }

    private let initialVersionID: String?
    private let loadOtherVersions: CloudVideo.VersionLookup?
    private let log: PlaybackLog
    private let coreLog = PlaybackCoreLog()
    private var restoreLogHandler: (() -> Void)?
    private var registeredSecrets: Set<String> = []
    private var operation: Task<Void, Never>?
    private var observations: Task<Void, Never>?
    private var versionLookupTask: Task<Void, Never>?
    @Published private var seekTask: Task<Void, Never>?
    private var generation = 0
    private var started = false
    private var tracksSwitch = false
    private var lastSwitchStatus: PlaybackSwitchStatus?
    private var resume = ResumePoint()

    init(video: CloudVideo, log: PlaybackLog) {
        versions = video.versions
        loadOtherVersions = video.loadOtherVersions
        versionStatus = video.loadOtherVersions == nil ? .ready : .unchecked
        let initialVersion = video.versions.first { $0.id == video.selectedVersionID } ?? video.versions.first
        initialVersionID = initialVersion?.id
        self.log = log
        selectedVersionID = initialVersion?.id
    }

    var availableModes: [PlaybackMode] {
        report.source.availableModes(on: report.route)
    }

    var currentMode: PlaybackMode? {
        report.route.currentMode
    }

    var qualityTitle: String {
        if report.route == .p7UncomposedBase { return "P7 基础层" }
        if report.route == .loopback, report.source.supportsProfile81BaseLayer {
            return report.reportedRange?.rawValue ?? "画质"
        }
        if let currentMode { return currentMode.title }
        if report.route == .audio { return "音频" }
        if report.source.profile == 7 { return "画质" }
        if report.source.profile != nil || report.source.range != nil { return report.source.label }
        return "画质"
    }

    var canSwitchMode: Bool {
        !availableModes.isEmpty && canReopen
    }

    var canSwitchVersion: Bool {
        versions.count > 1 && canReopen
    }

    var activeVersionID: String? {
        guard problem == nil, report.frame == .rendered else { return nil }
        return selectedVersionID
    }

    private var canReopen: Bool {
        guard started, activity == nil, seekTask == nil else { return false }
        if problem != nil { return true }
        return engine.map(isSeekablePlayback) ?? false
    }

    private func isSeekablePlayback(_ core: AetherEngine) -> Bool {
        core.canSeek && !core.isSeeking && (core.state == .playing || core.state == .paused)
    }

    func start() {
        guard !started else { return }
        started = true
        mode = .preferFEL
        selectedVersionID = initialVersionID
        resume = ResumePoint()
        let previous = EngineLog.structuredHandler
        EngineLog.structuredHandler = coreLog.handler(forwarding: previous)
        restoreLogHandler = { EngineLog.structuredHandler = previous }
        load()
    }

    func close() {
        guard started else { return }
        started = false
        generation += 1
        tracksSwitch = false
        lastSwitchStatus = nil
        operation?.cancel()
        observations?.cancel()
        versionLookupTask?.cancel()
        seekTask?.cancel()
        operation = nil
        observations = nil
        versionLookupTask = nil
        seekTask = nil
        engine?.stop()
        engine = nil
        restoreLogHandler?()
        restoreLogHandler = nil
        for secret in registeredSecrets {
            EngineLog.unregisterSecret(secret)
        }
        registeredSecrets.removeAll()
        report = Report()
    }

    func retry() {
        guard started, activity == nil else { return }
        load()
    }

    func togglePlayback() {
        guard let engine, activity == nil, problem == nil else { return }
        if engine.state == .ended {
            resume = ResumePoint()
            load()
        } else {
            engine.togglePlayPause()
        }
    }

    func seek(to seconds: Double) {
        guard let engine, activity == nil, problem == nil, seekTask == nil,
              engine.canSeek, !engine.isSeeking, seconds.isFinite else { return }
        let id = generation
        seekTask = Task { [weak self] in
            await engine.seek(to: seconds, exact: true)
            guard let self, generation == id else { return }
            seekTask = nil
        }
    }

    func switchMode(to requested: PlaybackMode) {
        guard canSwitchMode, availableModes.contains(requested), requested != currentMode else { return }
        load(switchingTo: .mode(requested))
    }

    func switchVersion(to versionID: String) {
        guard canSwitchVersion,
              let version = versions.first(where: { $0.id == versionID }) else { return }
        if versionID == selectedVersionID {
            if problem != nil { retry() }
            return
        }
        load(switchingTo: .version(version))
    }

    func checkOtherVersions() {
        guard started, let loadOtherVersions, versionStatus == .unchecked || versionStatus == .failed else { return }
        let id = generation
        versionStatus = .checking
        versionLookupTask = Task { [weak self] in
            do {
                let found = try await loadOtherVersions()
                guard let self, isCurrent(id) else { return }
                if found.contains(where: { $0.id == selectedVersionID }) { versions = found }
                versionStatus = .ready
                versionLookupTask = nil
            } catch {
                guard let self, isCurrent(id) else { return }
                versionStatus = .failed
                versionLookupTask = nil
            }
        }
    }

    private func load(switchingTo change: Change? = nil) {
        let version: PlaybackVersion
        let requested: PlaybackMode
        let replacesVersion: Bool
        switch change {
        case .version(let target):
            version = target
            requested = .preferFEL
            replacesVersion = true
        case .mode, nil:
            guard let current = versions.first(where: { $0.id == selectedVersionID }) else {
                activity = nil
                problem = "没有可播放的片源。"
                return
            }
            version = current
            if case .mode(let requestedMode) = change {
                requested = requestedMode
            } else {
                requested = mode
            }
            replacesVersion = false
        }

        let id = generation
        let previousProblem = problem
        problem = nil
        notice = nil
        switch change {
        case .version:
            activity = "正在取得新版本地址"
            log.record("片源版本切换请求")
        case .mode:
            activity = "正在取得新播放地址"
            log.record("切换请求 · \(requested.title)")
        case nil:
            activity = "正在取得原视频地址"
            let title = availableModes.contains(mode) ? mode.title : "自动，符合条件时使用 FEL 双层"
            log.record("播放请求 · \(title)")
        }

        operation = Task { [weak self] in
            guard let self else { return }
            defer { endOperation(id) }
            let ticket: (url: URL, headers: [String: String])
            do {
                ticket = try await version.resolve()
            } catch {
                guard isCurrent(id) else { return }
                showAddressFailure(for: change, previousProblem: previousProblem)
                return
            }
            guard isCurrent(id) else { return }

            if change != nil, previousProblem == nil, problem == nil {
                guard let engine, isSeekablePlayback(engine) else {
                    notice = replacesVersion ? "当前会话已无法切换片源版本。" : "当前会话已无法切换画质。"
                    log.record("切换结果 · 失败 · 当前会话已无法切换")
                    return
                }
                // 取票期间旧会话继续运行，以重开前的时间和播放意图为准。
                rememberPosition(engine)
            }
            let point = resume
            mode = requested
            if replacesVersion { selectedVersionID = version.id }
            preparePresentation(for: change)
            registerTicketSecrets(url: ticket.url, headers: ticket.headers)

            let core: AetherEngine
            do {
                if let engine {
                    core = engine
                } else {
                    core = try AetherEngine()
                    core.nativeAudioSessionActivationEnabled = true
                    core.deactivatesAudioSessionOnStop = true
                    core.backgroundPlaybackEnabled = false
                    engine = core
                }
            } catch {
                problem = "播放核心初始化失败。"
                log.record("播放核心初始化失败")
                return
            }

            var options = LoadOptions()
            Self.apply(requested.options(for: report.source), to: &options)
            options.autoplay = point.autoplay
            options.httpHeaders = ticket.headers
            do {
                try await core.load(url: ticket.url, startPosition: point.position, options: options)
                guard isCurrent(id) else { return }
                if replacesVersion { log.record("片源版本切换 · 播放核心已打开") }
                observePlayback(core, id: id)
            } catch {
                guard isCurrent(id) else { return }
                let message: String
                switch change {
                case .version: message = "无法播放选中的片源版本，请重试。"
                case .mode: message = "画质切换失败，请重试。"
                case nil: message = "无法播放此视频，请重试。"
                }
                showEngineFailure(core, fallback: message)
            }
        }
    }

    private func showAddressFailure(for change: Change?, previousProblem: String?) {
        switch change {
        case .version:
            problem = problem ?? previousProblem
            notice = problem == nil ? "无法取得新版本地址，仍使用原片源。" : "无法取得新版本地址，可重新选择片源。"
            log.record("片源版本切换 · 无法取得新版本地址")
        case .mode(let requested):
            problem = problem ?? previousProblem
            notice = problem == nil ? "无法取得新播放地址，仍使用原模式。" : "无法取得新播放地址，可再次选择画质。"
            log.record("切换结果 · \(requested.title) · 失败 · 无法取得新播放地址 · 原路线 \(report.route.rawValue)")
        case nil:
            let message = "无法取得原视频地址，请重试。"
            problem = message
            log.record(message)
        }
    }

    private static func apply(_ policy: PlaybackMode.Options, to options: inout LoadOptions) {
        options.preferDualLayerDolbyVision = policy.preferDualLayer
        options.dualLayerRoute = .softwareHost
        switch policy.handling {
        case .automatic: options.dolbyVisionHandling = .automatic
        case .profile7BaseLayer: options.dolbyVisionHandling = .profile7BaseLayer
        case .baseLayerOnly: options.dolbyVisionHandling = .baseLayerOnly
        }
        options.foldsDolbyVisionFEL = policy.foldsFEL
    }

    private func preparePresentation(for change: Change?) {
        observations?.cancel()
        observations = nil
        coreLog.replace(with: PlaybackCoreEvidence())
        switch change {
        case .version:
            report = Report()
            activity = "正在切换片源版本"
            tracksSwitch = false
        case .mode:
            report = Report(source: report.source)
            activity = "正在切换画质"
            tracksSwitch = true
        case nil:
            report = Report(source: report.source)
            activity = "正在解析片源"
            tracksSwitch = false
        }
        problem = nil
        lastSwitchStatus = nil
    }

    private func endOperation(_ id: Int) {
        guard generation == id else { return }
        activity = nil
        operation = nil
    }

    private func isCurrent(_ id: Int) -> Bool {
        started && generation == id && !Task.isCancelled
    }

    private func observePlayback(_ core: AetherEngine, id: Int) {
        observations = Task { [weak self] in
            var engineGeneration = core.startupProgress?.generation
            while let self, self.isCurrent(id) {
                if case .error = core.state {
                    showEngineFailure(core, fallback: "播放中断，请重试。")
                    return
                }
                rememberPosition(core)
                let sampledGeneration = core.startupProgress?.generation
                var frame = sampledGeneration == engineGeneration ? report.frame : .waiting
                engineGeneration = sampledGeneration
                if frame != .rendered, core.videoRoute != .audio {
                    if await core.hasRenderedVideoFrame() {
                        frame = .rendered
                    } else if core.hasFirstFrameReadyForDisplay {
                        frame = .ready
                    }
                }
                guard isCurrent(id) else { return }
                guard core.startupProgress?.generation == sampledGeneration else { continue }
                updateReport(for: core, frame: frame)
                if core.state == .ended { return }
                do {
                    try await Task.sleep(for: .milliseconds(frame == .rendered || core.videoRoute == .audio ? 750 : 250))
                } catch {
                    return
                }
            }
        }
    }

    private func updateReport(for core: AetherEngine, frame: FirstFrame) {
        let evidence = coreLog.snapshot()
        let profile = core.sourceDVProfile
        let source = PlaybackSource(profile: profile, compatibilityID: core.sourceDVBLCompatID,
                                    range: core.sourceVideoCodecName == nil ? nil : core.sourceVideoFormat.playbackRange,
                                    baseLayerPresentable: core.sourceDolbyVisionBaseLayerPresentable)
        let reportedRange = frame == .waiting ? nil : core.videoFormat.playbackRange
        let route = evidence.route(profile: profile, pipeline: core.videoRoute.playbackPipeline,
                                   convertedTo81: core.dolbyVisionConversion == .profile7ToProfile81,
                                   compatibilityID: source.compatibilityID, reportedRange: reportedRange)
        let next = Report(source: source, route: route, frame: frame,
                          reportedRange: reportedRange,
                          hasFELComposition: route == .p7FEL && evidence.hasFELComposition,
                          fallback: profile == 7 ? evidence.fallback : nil)
        guard next != report else { return }

        if next.source != report.source { log.record("探测片源 · \(next.source.label)") }
        if next.route != report.route, next.route != .pending {
            log.record("核心选路 · \(next.route.rawValue)")
        }
        if let reason = next.fallback, reason != report.fallback {
            log.record("FEL 回落 · \(reason.rawValue) · 当前路线 \(next.route.rawValue)")
        }
        if next.hasFELComposition, !report.hasFELComposition {
            log.record("FEL 合成 · 核心报告已完成 GPU 合成帧")
        }
        if next.frame != report.frame {
            switch next.frame {
            case .waiting: break
            case .ready: log.record("首帧 · 引擎报告就绪")
            case .rendered: log.record("首帧 · 本地渲染器确认已出帧")
            }
        }
        recordSwitchResult(for: next)
        report = next
    }

    private func recordSwitchResult(for next: Report) {
        guard tracksSwitch, next.route != .pending else { return }
        let result = PlaybackSwitchStatus.assess(mode: mode, route: next.route,
                                                 rendered: next.frame == .rendered,
                                                 composedFEL: next.hasFELComposition,
                                                 fallbackObserved: next.fallback != nil)
        let justRendered = next.frame == .rendered && report.frame != .rendered
        guard result != lastSwitchStatus || next.route != report.route || justRendered else { return }
        lastSwitchStatus = result
        let detail: String
        switch result {
        case .unconfirmed where next.frame != .rendered:
            detail = " · 等待本地渲染证据"
        case .unconfirmed where next.route == .p7FEL:
            detail = " · 等待 FEL 合成证据"
        case .unconfirmed:
            detail = " · 请求的路线尚待核实"
        case .fellBack, .succeeded:
            detail = " · 本地已出帧"
        }
        log.record("切换结果 · \(mode.title) · \(result.rawValue) · \(next.route.rawValue)\(detail)")
    }

    private func rememberPosition(_ core: AetherEngine) {
        guard core.state == .playing || core.state == .paused, !core.isSeeking else { return }
        if core.canSeek, core.currentTime.isFinite {
            resume.position = max(0, core.currentTime)
        }
        resume.autoplay = core.state == .playing
    }

    private func showEngineFailure(_ core: AetherEngine, fallback: String) {
        if core.sourceDVProfile != nil || core.sourceVideoCodecName != nil {
            updateReport(for: core, frame: report.frame)
        }
        if tracksSwitch, lastSwitchStatus != .succeeded, lastSwitchStatus != .fellBack {
            log.record("切换结果 · 失败")
        }
        tracksSwitch = false
        let info = core.errorInfo
        if info?.kind == .sourceRefused, let code = info?.underlyingCode {
            problem = "视频源拒绝了请求（HTTP \(code)），可重试获取地址。"
        } else if info?.kind == .dolbyVisionRequiresHardware {
            problem = "此杜比视界片源需要设备支持的硬件解码路线。"
        } else {
            problem = fallback
        }
        if let info {
            let code = info.underlyingCode.map { " · \($0)" } ?? ""
            log.record("播放失败 · \(info.kind.rawValue)\(code)")
        } else {
            log.record(fallback)
        }
    }

    private func registerTicketSecrets(url: URL, headers: [String: String]) {
        var values = [url.absoluteString] + Array(headers.values)
        if let parts = URLComponents(url: url, resolvingAgainstBaseURL: true) {
            values += [parts.user, parts.password, parts.percentEncodedQuery].compactMap { $0 }
            values += (parts.queryItems ?? []).compactMap(\.value)
            if let query = parts.percentEncodedQuery {
                values.append(parts.percentEncodedPath + "?" + query)
            }
        }
        for secret in Set(values) where !registeredSecrets.contains(secret) {
            if EngineLog.registerSecret(secret) { registeredSecrets.insert(secret) }
        }
    }
}

// Aether 从解码线程调用日志处理器。锁只保护白名单事件生成的状态。
private final class PlaybackCoreLog: @unchecked Sendable {
    typealias Handler = (String, EngineLog.Category, EngineLog.Level) -> Void

    private let lock = NSLock()
    private var evidence = PlaybackCoreEvidence()

    func snapshot() -> PlaybackCoreEvidence {
        lock.withLock { evidence }
    }

    func replace(with evidence: PlaybackCoreEvidence) {
        lock.withLock { self.evidence = evidence }
    }

    func handler(forwarding previous: Handler?) -> Handler {
        { [weak self] line, category, level in
            self?.receive(line, category: category)
            previous?(line, category, level)
        }
    }

    private func receive(_ line: String, category: EngineLog.Category) {
        let area: PlaybackCoreSignal.Category
        switch category {
        case .engine: area = .engine
        case .session: area = .session
        case .swPlayback: area = .software
        default: return
        }
        guard let signal = PlaybackCoreSignal(line: line, category: area) else { return }
        lock.withLock { evidence.observe(signal) }
    }
}

private extension VideoRoute {
    var playbackPipeline: PlaybackPipeline {
        switch self {
        case .none: .none
        case .remoteBypass: .remoteHLS
        case .loopback: .loopback
        case .software: .software
        case .audio: .audio
        }
    }
}

private extension VideoFormat {
    var playbackRange: PlaybackDynamicRange {
        switch self {
        case .sdr: .sdr
        case .hdr10: .hdr10
        case .hdr10Plus: .hdr10Plus
        case .dolbyVision: .dolbyVision
        case .hlg: .hlg
        }
    }
}
