@main
struct PlaybackRouteTests {
    static func main() {
        modesUseDistinctCoreOptions()
        classifiesNativeProfiles()
        offersModesOnlyForCompatibleSources()
        softwareAndEligibilityAreInsufficientToClaimFEL()
        onlyPositiveCompositionCountsConfirmFELWork()
        recognizesFallbackAndKeepsTheActualRoute()
        onlyRecognizesConfirmedHDR10BaseLayer()
        distinguishesNativeProfile81AndItsHDR10BaseLayer()
        switchResultNeedsCurrentRouteAndRendering()
        rejectsUnrelatedAndMalformedEngineLines()
        print("播放选路用例通过")
    }

    static func modesUseDistinctCoreOptions() {
        let p7 = PlaybackSource(profile: 7, compatibilityID: 6, range: .dolbyVision)
        let p81 = PlaybackSource(profile: 8, compatibilityID: 1, range: .dolbyVision, baseLayerPresentable: true)
        let p5 = PlaybackSource(profile: 5, compatibilityID: 0, range: .dolbyVision)
        let fel = PlaybackMode.preferFEL.options(for: p7)
        expect(fel.preferDualLayer && fel.handling == .automatic && !fel.foldsFEL,
               "默认优先双层，回退仍保留单层 8.1 选路")

        let dv81 = PlaybackMode.dolbyVision81.options(for: p7)
        expect(!dv81.preferDualLayer && dv81.handling == .automatic && !dv81.foldsFEL,
               "单层 8.1 关闭双层和 FEL 曲线折叠")

        let hdr10 = PlaybackMode.hdr10BaseLayer.options(for: p7)
        expect(!hdr10.preferDualLayer && hdr10.handling == .profile7BaseLayer && !hdr10.foldsFEL,
               "P7 HDR10 沿用原有基础层策略")
        expect(PlaybackMode.hdr10BaseLayer.options(for: p81).handling == .baseLayerOnly,
               "原生 8.1 的 HDR10 选项使用通用基础层策略")
        expect(PlaybackMode.hdr10BaseLayer.options(for: p5).handling == .automatic,
               "独立 HDR10 版本通过文件切换，P5 自身保留自动处理")
    }

    static func offersModesOnlyForCompatibleSources() {
        let p7 = PlaybackSource(profile: 7, compatibilityID: 6, range: .dolbyVision)
        let p81 = PlaybackSource(profile: 8, compatibilityID: 1, range: .dolbyVision, baseLayerPresentable: true)
        let unconfirmed81 = PlaybackSource(profile: 8, compatibilityID: 1, range: .dolbyVision)
        let p84 = PlaybackSource(profile: 8, compatibilityID: 4, range: .dolbyVision, baseLayerPresentable: true)
        let p5 = PlaybackSource(profile: 5, compatibilityID: 0, range: .dolbyVision)
        let hdr10 = PlaybackSource(profile: nil, compatibilityID: nil, range: .hdr10)
        expect(p7.availableModes(on: .p7FEL) == [.preferFEL, .dolbyVision81, .hdr10BaseLayer],
               "P7 保留全部三条播放路线")
        expect(p81.availableModes(on: .loopback) == [.dolbyVision81, .hdr10BaseLayer],
               "已核实兼容基础层的 8.1 可从本地复用路线切换")
        expect(p81.availableModes(on: .p81HDR10Base) == [.dolbyVision81, .hdr10BaseLayer],
               "8.1 播放基础层时仍可切回杜比")
        expect(p81.availableModes(on: .remoteHLS).isEmpty,
               "直连 HLS 无法用本地复用器移除杜比信令")
        expect(unconfirmed81.availableModes(on: .loopback).isEmpty,
               "8.1 需要核心确认基础层能力")
        expect(p84.availableModes(on: .loopback).isEmpty && p5.availableModes(on: .loopback).isEmpty,
               "HLG 兼容的 8.4 和普通 P5 均不提供 HDR10 模式")
        expect(hdr10.availableModes(on: .loopback).isEmpty, "独立 HDR10 文件只展示其当前模式")
    }

    static func classifiesNativeProfiles() {
        expect(PlaybackSource(profile: 5, compatibilityID: 0, range: .dolbyVision).label == "杜比 P5",
               "P5 片源保持自己的档案")
        expect(PlaybackSource(profile: 8, compatibilityID: 1, range: .dolbyVision).label == "杜比 8.1",
               "8.1 只使用经过核实的兼容 ID")
        expect(PlaybackSource(profile: 8, compatibilityID: nil, range: .dolbyVision).label == "杜比 P8",
               "兼容 ID 未知时仅报告档案")
        expect(PlaybackSource(profile: 8, compatibilityID: 4, range: .dolbyVision).label == "杜比 8.4",
               "HLG 基础层的 8.4 保持自己的档案")

        var evidence = PlaybackCoreEvidence()
        evidence.observe(.felEligible)
        evidence.observe(.felDecoderSelected)
        expect(evidence.route(profile: 5, pipeline: .software, convertedTo81: false) == .software,
               "P5 不会被双层日志误标")
        expect(evidence.route(profile: 8, pipeline: .loopback, convertedTo81: true) == .loopback,
               "原生 8.1 不会被标成 P7 转换")
    }

    static func softwareAndEligibilityAreInsufficientToClaimFEL() {
        var evidence = PlaybackCoreEvidence()
        evidence.observe(.felEligible)
        expect(evidence.route(profile: 7, pipeline: .software, convertedTo81: false) == .software,
               "通过资格检查和使用软件宿主仍未证实双层解码器")

        evidence.observe(.felDecoderSelected)
        expect(evidence.route(profile: 7, pipeline: .software, convertedTo81: false) == .p7FEL,
               "有实际双层解码器选用证据才显示 FEL 路线")
        expect(!evidence.hasFELComposition, "选用解码器未证明有帧完成合成")
        expect(evidence.route(profile: 7, pipeline: .loopback, convertedTo81: true) == .p7To81,
               "当前原生管线优先于旧双层选路信号")
    }

    static func onlyPositiveCompositionCountsConfirmFELWork() {
        let summary = "[DualLayerVideoDecoder] totals: composed=7, bypassDeadline=2, bypassHeldWall=0, bypassBackstop=0"
        guard let composed = PlaybackCoreSignal(line: summary, category: .software) else {
            fatalError("应读取实际正合成计数")
        }
        var evidence = PlaybackCoreEvidence()
        evidence.observe(composed)
        expect(!evidence.hasFELComposition, "没有当前解码器证据时忽略合成统计")

        evidence.observe(.felEligible)
        evidence.observe(.felDecoderSelected)
        expect(PlaybackCoreSignal(line: "[DualLayerVideoDecoder] totals: composed=0, bypassDeadline=3",
                                  category: .software) == nil,
               "0 个合成帧不能证明有合成")
        evidence.observe(composed)
        expect(evidence.hasFELComposition, "解码器的正计数提供 GPU 合成证据")

        evidence.observe(.felEligible)
        expect(!evidence.hasFELComposition, "新一轮选路应清除上轮合成统计")
    }

    static func recognizesFallbackAndKeepsTheActualRoute() {
        let mel = "[AetherEngine] DV P7 dual-layer route: not taken (el_type=MEL, nothing to compose), keeps the native route (8.1 where the display takes Dolby Vision)"
        var evidence = PlaybackCoreEvidence()
        if let signal = PlaybackCoreSignal(line: mel, category: .engine) {
            evidence.observe(signal)
        }
        expect(evidence.fallback == .mel, "MEL 的资格回退应有独立标记")
        expect(evidence.route(profile: 7, pipeline: .loopback, convertedTo81: true) == .p7To81,
               "MEL 回退后以核心 8.1 转换事实为准")

        evidence.observe(.felEligible)
        evidence.observe(.felDecoderSelected)
        evidence.observe(.felFrameComposed)
        evidence.observe(.felBypassed(.enhancementDecoder))
        expect(evidence.route(profile: 7, pipeline: .software, convertedTo81: false) == .p7UncomposedBase,
               "增强层解码器失败优先于历史已合成帧")
    }

    static func onlyRecognizesConfirmedHDR10BaseLayer() {
        var evidence = PlaybackCoreEvidence()
        expect(evidence.route(profile: 7, pipeline: .loopback, convertedTo81: false) == .loopback,
               "缺少 8.1 转换标记不能反推已经切到 HDR10")
        let base = "[HLSVideoEngine] DV Profile 7 compat=6: presenting the PQ base layer only (dolbyVisionHandling=profile7BaseLayer), plain hvc1, dvcC stripped, no SUPPLEMENTAL-CODECS, no P7 -> P8.1 conversion"
        if let signal = PlaybackCoreSignal(line: base, category: .session) {
            evidence.observe(signal)
        }
        expect(evidence.route(profile: 7, pipeline: .loopback, convertedTo81: false) == .p7HDR10Base,
               "复用器独立确认 P7 HDR10 基础层")
        expect(evidence.route(profile: 7, pipeline: .remoteHLS, convertedTo81: false) == .remoteHLS,
               "HLS 直连不能沿用本地复用器的报告")
    }

    static func switchResultNeedsCurrentRouteAndRendering() {
        expect(PlaybackSwitchStatus.assess(mode: .preferFEL, route: .p7FEL,
                                           rendered: true, composedFEL: false, fallbackObserved: false) == .unconfirmed,
               "FEL 有画面且解码器已选仍需要正合成证据")
        expect(PlaybackSwitchStatus.assess(mode: .preferFEL, route: .p7FEL,
                                           rendered: false, composedFEL: true, fallbackObserved: false) == .unconfirmed,
               "FEL 有合成计数仍需要本地渲染证据")
        expect(PlaybackSwitchStatus.assess(mode: .preferFEL, route: .p7FEL,
                                           rendered: true, composedFEL: true, fallbackObserved: false) == .succeeded,
               "当前 FEL 路线、合成与渲染都得到确认")
        expect(PlaybackSwitchStatus.assess(mode: .dolbyVision81, route: .p7To81,
                                           rendered: true, composedFEL: false, fallbackObserved: false) == .succeeded,
               "核心确认转 8.1 且本地出帧才报告成功")
        expect(PlaybackSwitchStatus.assess(mode: .hdr10BaseLayer, route: .p7To81,
                                           rendered: false, composedFEL: false, fallbackObserved: false) == .unconfirmed,
               "替代路线也应等到本地出帧才报告回落")
        expect(PlaybackSwitchStatus.assess(mode: .hdr10BaseLayer, route: .p7To81,
                                           rendered: true, composedFEL: false, fallbackObserved: false) == .fellBack,
               "请求 HDR10 而实际转 8.1 时明确报告回落")
        expect(PlaybackSwitchStatus.assess(mode: .hdr10BaseLayer, route: .loopback,
                                           rendered: true, composedFEL: false, fallbackObserved: false) == .unconfirmed,
               "通用的系统播放器路线不足以确认 HDR10")
    }

    static func distinguishesNativeProfile81AndItsHDR10BaseLayer() {
        let line = "[HLSVideoEngine] DV Profile 8 compat=1: presenting the PQ base layer only (dolbyVisionHandling=baseLayerOnly), plain hvc1, dvcC stripped, no SUPPLEMENTAL-CODECS"
        guard let baseLayer = PlaybackCoreSignal(line: line, category: .session) else {
            fatalError("应识别固定核心的 P8.1 HDR10 复用证据")
        }
        let source = PlaybackSource(profile: 8, compatibilityID: 1, range: .dolbyVision, baseLayerPresentable: true)
        var evidence = PlaybackCoreEvidence()
        expect(evidence.route(profile: 8, pipeline: .loopback, convertedTo81: false,
                              compatibilityID: 1, reportedRange: .dolbyVision) == .p81Native,
               "核心报告杜比视界时可识别原生 8.1 输出")
        expect(evidence.route(profile: 8, pipeline: .loopback, convertedTo81: false,
                              compatibilityID: 1, reportedRange: .hdr10) == .loopback,
               "仅有 HDR10 输出范围不足以确认使用基础层策略")
        evidence.observe(baseLayer)
        let route = evidence.route(profile: source.profile, pipeline: .loopback, convertedTo81: false,
                                   compatibilityID: source.compatibilityID, reportedRange: .hdr10)
        expect(route == .p81HDR10Base && route.currentMode == .hdr10BaseLayer,
               "匹配当前 8.1 信令并确认复用后选中 HDR10")
        expect(evidence.route(profile: 8, pipeline: .loopback, convertedTo81: false,
                              compatibilityID: 4, reportedRange: .hlg) == .loopback,
               "HDR10 复用证据不能用于其他兼容档案")
        expect(PlaybackSwitchStatus.assess(mode: .hdr10BaseLayer, route: route,
                                           rendered: true, composedFEL: false, fallbackObserved: false) == .succeeded,
               "8.1 HDR10 路线由复用器和本地呈现共同确认")
        expect(PlaybackSwitchStatus.assess(mode: .dolbyVision81, route: .p81Native,
                                           rendered: true, composedFEL: false, fallbackObserved: false) == .succeeded,
               "从基础层回到已确认的原生 8.1 可报告成功")
    }

    static func rejectsUnrelatedAndMalformedEngineLines() {
        let decoder = "[SWHost] selected DualLayerVideoDecoder (Metal P7 FEL) for codec_id=173"
        expect(PlaybackCoreSignal(line: decoder, category: .software) == .felDecoderSelected,
               "识别固定提交的双层解码器启动事件")
        expect(PlaybackCoreSignal(line: decoder, category: .engine) == nil,
               "要求诊断的原始分类匹配")
        expect(PlaybackCoreSignal(line: "[DualLayerVideoDecoder] totals: composed=25oops, bypassDeadline=1",
                                  category: .software) == nil,
               "格式异常的计数不应确认合成")
        expect(PlaybackCoreSignal(line: "[AetherEngine] load url=https://example.invalid/?unrelated=value",
                                  category: .engine) == nil,
               "普通网络日志不会进入播放器日志")
    }

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { fatalError(message) }
    }
}
