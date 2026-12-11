enum PlaybackMode: CaseIterable, Hashable {
    case preferFEL
    case dolbyVision81
    case hdr10BaseLayer

    var title: String {
        switch self {
        case .preferFEL: "杜比 P7"
        case .dolbyVision81: "杜比 8.1"
        case .hdr10BaseLayer: "HDR10"
        }
    }

    func options(for source: PlaybackSource) -> Options {
        let handling: Options.Handling
        if self == .hdr10BaseLayer, source.profile == 7 {
            handling = .profile7BaseLayer
        } else if self == .hdr10BaseLayer, source.supportsProfile81BaseLayer {
            handling = .baseLayerOnly
        } else {
            handling = .automatic
        }
        return Options(preferDualLayer: self == .preferFEL, handling: handling)
    }

    struct Options: Equatable {
        enum Handling: Equatable { case automatic, profile7BaseLayer, baseLayerOnly }

        let preferDualLayer: Bool
        let handling: Handling
        // 保证可比较完整 FEL、普通 8.1 和 HDR10，不让曲线折叠混入 8.1。
        let foldsFEL = false
    }
}

enum PlaybackDynamicRange: String, Equatable {
    case sdr = "SDR"
    case hdr10 = "HDR10"
    case hdr10Plus = "HDR10+"
    case dolbyVision = "杜比视界"
    case hlg = "HLG"
}

struct PlaybackSource: Equatable {
    let profile: Int?
    let compatibilityID: Int?
    let range: PlaybackDynamicRange?
    var baseLayerPresentable = false

    var supportsProfile81BaseLayer: Bool {
        profile == 8 && compatibilityID == 1 && baseLayerPresentable
    }

    func availableModes(on route: PlaybackRoute) -> [PlaybackMode] {
        if profile == 7 { return PlaybackMode.allCases }
        guard supportsProfile81BaseLayer else { return [] }
        switch route {
        case .loopback, .p81Native, .p81HDR10Base: return [.dolbyVision81, .hdr10BaseLayer]
        default: return []
        }
    }

    var label: String {
        switch (profile, compatibilityID) {
        case (8?, 1?): "杜比 8.1"
        case (8?, 2?): "杜比 8.2"
        case (8?, 4?): "杜比 8.4"
        case (let profile?, _): "杜比 P\(profile)"
        default: range?.rawValue ?? "待识别"
        }
    }
}

enum PlaybackPipeline: Equatable {
    case none, remoteHLS, loopback, software, audio
}

enum PlaybackRoute: String, Equatable {
    case pending = "待确认"
    case remoteHLS = "系统 HLS 直连"
    case loopback = "系统播放器"
    case software = "样本缓冲渲染"
    case audio = "音频"
    case p7FEL = "杜比 P7 FEL 双层"
    case p7To81 = "杜比 P7 转 8.1"
    case p7HDR10Base = "HDR10 基础层"
    case p7UncomposedBase = "P7 基础层（未合成）"
    case p81Native = "原生杜比 8.1"
    case p81HDR10Base = "杜比 8.1 的 HDR10 基础层"

    var currentMode: PlaybackMode? {
        switch self {
        case .p7FEL: .preferFEL
        case .p7To81, .p81Native: .dolbyVision81
        case .p7HDR10Base, .p81HDR10Base: .hdr10BaseLayer
        default: nil
        }
    }
}

enum PlaybackFallback: String, Equatable {
    case noDualLayerBuild = "核心未启用双层解码"
    case separateEnhancementLayer = "核心无法合并独立增强层"
    case sourceNotSeekable = "片源无法随机读取"
    case noHardwareDecoder = "设备无法硬解此片源"
    case externalPlayback = "外接播放占用输出"
    case mel = "片源为 P7 MEL"
    case unknownEnhancement = "增强层类型未确认"
    case unknownGeometry = "片源分辨率未确认"
    case decodeBudget = "超出双层实时解码预算"
    case composer = "Metal 合成器不可用"
    case enhancementDecoder = "增强层解码器启动失败"
    case composeStall = "GPU 合成暂时停滞"
    case unclassified = "未满足双层播放条件"

    var usesBaseLayer: Bool {
        switch self {
        case .composer, .enhancementDecoder, .composeStall: true
        default: false
        }
    }
}

/// 只采集固定 Aether 提交的事件；日志原文不进入播放记录。
enum PlaybackCoreSignal: Equatable {
    enum Category { case engine, session, software }

    case felEligible
    case felUnavailable(PlaybackFallback?)
    case felDecoderSelected
    case felFrameComposed
    case felBypassed(PlaybackFallback)
    case felResumed
    case hdr10BaseLayerMuxed
    case p81HDR10BaseLayerMuxed

    init?(line: String, category: Category) {
        switch category {
        case .engine:
            let prefix = "[AetherEngine] DV P7 dual-layer route: "
            guard line.hasPrefix(prefix) else { return nil }
            let decision = line.dropFirst(prefix.count)
            if decision.hasPrefix("taken (el_type=FEL,") {
                self = .felEligible
                return
            }
            let refusal = "not taken ("
            guard decision.hasPrefix(refusal) else { return nil }
            let reason = decision.dropFirst(refusal.count)
            if reason.hasPrefix("preferDualLayerDolbyVision is off)")
                || reason.hasPrefix("dolbyVisionHandling requests the base layer)") {
                self = .felUnavailable(nil)
            } else {
                self = .felUnavailable(Self.refusalReason(reason))
            }
        case .session:
            if line.hasPrefix("[HLSVideoEngine] DV Profile 7 compat="),
               line.hasSuffix(": presenting the PQ base layer only (dolbyVisionHandling=profile7BaseLayer), plain hvc1, dvcC stripped, no SUPPLEMENTAL-CODECS, no P7 -> P8.1 conversion") {
                self = .hdr10BaseLayerMuxed
            } else if line == "[HLSVideoEngine] DV Profile 8 compat=1: presenting the PQ base layer only (dolbyVisionHandling=baseLayerOnly), plain hvc1, dvcC stripped, no SUPPLEMENTAL-CODECS" {
                self = .p81HDR10BaseLayerMuxed
            } else {
                return nil
            }
        case .software:
            if line.hasPrefix("[SWHost] selected DualLayerVideoDecoder (Metal P7 FEL) for codec_id=") {
                self = .felDecoderSelected
            } else if line == "[SWHost] DV P7 dual-layer route: no Metal device for the composer, decoding the base layer alone"
                        || line == "[DualLayerVideoDecoder] No composer available; FEL composition disabled" {
                self = .felBypassed(.composer)
            } else if line.hasPrefix("[DualLayerVideoDecoder] failed to initialize EL decoder, continuing with the base layer only:") {
                self = .felBypassed(.enhancementDecoder)
            } else if line.hasPrefix("[DualLayerVideoDecoder] compose stalled: no GPU slot for") {
                self = .felBypassed(.composeStall)
            } else if line.hasPrefix("[DualLayerVideoDecoder] compose resumed after ") {
                self = .felResumed
            } else {
                let prefix = "[DualLayerVideoDecoder] totals: composed="
                guard line.hasPrefix(prefix),
                      let countText = line.dropFirst(prefix.count).split(separator: ",", maxSplits: 1).first,
                      let count = Int(countText), count > 0 else { return nil }
                self = .felFrameComposed
            }
        }
    }

    private static func refusalReason(_ reason: Substring) -> PlaybackFallback {
        let reasons: [(String, PlaybackFallback)] = [
            ("built without the DualLayerDolbyVision trait", .noDualLayerBuild),
            ("enhancement layer on its own PID or track", .separateEnhancementLayer),
            ("live or non-seekable source", .sourceNotSeekable),
            ("no hardware HEVC decoder", .noHardwareDecoder),
            ("an AirPlay video receiver", .externalPlayback),
            ("el_type=MEL", .mel),
            ("el_type unknown", .unknownEnhancement),
            ("base-layer size unknown", .unknownGeometry),
            ("over the real-time budget", .decodeBudget),
        ]
        return reasons.first(where: { reason.hasPrefix($0.0) })?.1 ?? .unclassified
    }
}

struct PlaybackCoreEvidence: Equatable {
    private var isFELEligible = false
    private var selectedFELDecoder = false
    private var muxedHDR10Base = false
    private var muxedProfile81HDR10Base = false
    private(set) var hasFELComposition = false
    private(set) var fallback: PlaybackFallback?

    mutating func observe(_ event: PlaybackCoreSignal) {
        switch event {
        case .felEligible:
            self = PlaybackCoreEvidence()
            isFELEligible = true
        case .felUnavailable(let reason):
            self = PlaybackCoreEvidence()
            fallback = reason
        case .felDecoderSelected:
            if isFELEligible { selectedFELDecoder = true }
        case .felFrameComposed:
            if selectedFELDecoder, fallback?.usesBaseLayer != true { hasFELComposition = true }
        case .felBypassed(let reason):
            if isFELEligible { fallback = reason }
        case .felResumed:
            if fallback == .composeStall { fallback = nil }
        case .hdr10BaseLayerMuxed:
            muxedHDR10Base = true
        case .p81HDR10BaseLayerMuxed:
            muxedProfile81HDR10Base = true
        }
    }

    func route(profile: Int?, pipeline: PlaybackPipeline, convertedTo81: Bool,
               compatibilityID: Int? = nil, reportedRange: PlaybackDynamicRange? = nil) -> PlaybackRoute {
        switch pipeline {
        case .none:
            return .pending
        case .audio:
            return .audio
        case .remoteHLS:
            return .remoteHLS
        case .loopback:
            if profile == 7, convertedTo81 { return .p7To81 }
            if profile == 7, muxedHDR10Base { return .p7HDR10Base }
            if profile == 8, compatibilityID == 1 {
                if muxedProfile81HDR10Base { return .p81HDR10Base }
                if reportedRange == .dolbyVision { return .p81Native }
            }
            return .loopback
        case .software:
            if profile == 7, fallback?.usesBaseLayer == true { return .p7UncomposedBase }
            if profile == 7, selectedFELDecoder { return .p7FEL }
            return .software
        }
    }
}

enum PlaybackSwitchStatus: String, Equatable {
    case unconfirmed = "未确认"
    case succeeded = "成功"
    case fellBack = "回落"

    static func assess(mode: PlaybackMode, route: PlaybackRoute, rendered: Bool,
                       composedFEL: Bool, fallbackObserved: Bool) -> PlaybackSwitchStatus {
        guard rendered else { return .unconfirmed }
        if route.currentMode == mode {
            return route != .p7FEL || composedFEL ? .succeeded : .unconfirmed
        }
        switch route {
        case .p7FEL, .p7To81, .p7HDR10Base, .p7UncomposedBase, .p81Native, .p81HDR10Base, .audio:
            return .fellBack
        case .loopback, .software:
            return fallbackObserved ? .fellBack : .unconfirmed
        case .pending, .remoteHLS:
            return .unconfirmed
        }
    }
}
