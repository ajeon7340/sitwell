import AVFAudio
import Foundation
import os

/// Decides when Focus Sound should be lowered for another app's audio. Pure: the caller
/// passes in what it hears and the current (monotonic) time.
struct OtherAudioDucker {
    /// How long other audio must stay quiet before restoring, so the sound doesn't bounce
    /// in the gap between two tracks or videos.
    static let restoreDelay: TimeInterval = 2.0

    private(set) var isDucked = false
    private var quietSince: TimeInterval?

    mutating func update(otherAudioPlaying: Bool, isActive: Bool, now: TimeInterval) -> Bool {
        guard isActive else {
            reset()
            return false
        }
        if otherAudioPlaying {
            isDucked = true
            quietSince = nil
        } else if isDucked {
            let since = quietSince ?? now
            quietSince = since
            if now - since >= Self.restoreDelay {
                reset()
            }
        }
        return isDucked
    }

    mutating func reset() {
        isDucked = false
        quietSince = nil
    }
}

/// Pure, allocation-free DSP synthesizer for Focus Sound ambient soundscapes and the
/// gentle posture chime. Shared across real-time audio rendering and unit tests.
final class FocusSoundSynthesizer {
    struct Parameters: Equatable {
        var kind: FocusSoundKind = .brownNoise
        var volume: Double = PostureSettings.defaultFocusSoundVolume
    }

    private struct ChannelState {
        var rng: UInt64
        var brown: Float = 0
        var lowPass: Float = 0
        var pink0: Float = 0
        var pink1: Float = 0
        var pink2: Float = 0
        var dropEnergy: Float = 0
        var dropPhase: Float = 0
        var dropFreq: Float = 1_400
        var lfoPhase: Float

        mutating func nextWhite() -> Float {
            // Fast xorshift64* PRNG: deterministic, zero allocation, real-time safe.
            rng ^= rng >> 12
            rng ^= rng << 25
            rng ^= rng >> 27
            let value = rng &* 2_685_821_657_736_338_717
            let unit = Float(value >> 40) / Float(1 << 24)
            return unit * 2 - 1
        }
    }

    /// One channel's filter state for each soundscape, so switching never hands one
    /// sound's filter values to another and the two can overlap during a crossfade.
    private struct ChannelVoices {
        var brownNoise: ChannelState
        var softRain: ChannelState
        var meadowBreeze: ChannelState

        init(seed: UInt64, lfoPhase: Float) {
            brownNoise = ChannelState(rng: seed, lfoPhase: lfoPhase)
            softRain = ChannelState(rng: seed ^ 0xA5A5_5A5A_0F0F_F0F0, lfoPhase: lfoPhase)
            meadowBreeze = ChannelState(rng: seed ^ 0x3C3C_C3C3_6969_9696, lfoPhase: lfoPhase)
        }
    }

    /// Per-sound gain that makes the three equally loud (K-weighted, ITU-R BS.1770) at any
    /// slider position. Brown Noise, the default sound, is the reference; the others are
    /// only ever lowered to it: Soft Rain by 9.7 dB, Meadow Breeze by 0.6 dB.
    /// Re-measure (`FocusSoundTests`) after changing any synthesis below.
    static func loudnessTrim(_ kind: FocusSoundKind) -> Float {
        switch kind {
        case .brownNoise: return 1
        case .softRain: return 0.327
        case .meadowBreeze: return 0.934
        }
    }

    static let switchFadeSeconds: Float = 0.25

    /// Share of the normal ambient output gain kept while another app plays audio.
    static let duckedGainRatio: Float = 0.05
    static let duckFadeSeconds: Float = 0.4
    static let restoreFadeSeconds: Float = 1.5

    private var lock = os_unfair_lock()
    private var targetParameters = Parameters()
    private var chimeTriggerRequested = false
    private var targetDuckGain: Float = 1

    // Render-thread-only DSP state (accessed sequentially inside the audio callback).
    private var left = ChannelVoices(seed: 0x517_C0DE_1234_5678, lfoPhase: 0.0)
    private var right = ChannelVoices(seed: 0x9E3_779B_97F4_A7C1, lfoPhase: 1.8)
    /// The soundscape being rendered, and the one still fading out while `switchProgress < 1`.
    private var currentKind: FocusSoundKind
    private var previousKind: FocusSoundKind
    private var switchProgress: Float = 1
    private var smoothedGain: Float = 0
    /// Scales the ambient sound only; the chime follows the un-ducked gain.
    private var duckGain: Float = 1
    private var chimeRemainingSamples: Int = 0
    private var chimeElapsedSamples: Int = 0
    private var chimeTotalSamples: Int = 0
    private var chimePhase1: Float = 0
    private var chimePhase2: Float = 0

    init(kind: FocusSoundKind = .brownNoise, volume: Double = PostureSettings.defaultFocusSoundVolume) {
        targetParameters = Parameters(
            kind: kind,
            volume: PostureSettings.clampedFocusSoundVolume(volume)
        )
        currentKind = kind
        previousKind = kind
    }

    func update(kind: FocusSoundKind, volume: Double) {
        let clamped = PostureSettings.clampedFocusSoundVolume(volume)
        os_unfair_lock_lock(&lock)
        targetParameters = Parameters(kind: kind, volume: clamped)
        os_unfair_lock_unlock(&lock)
    }

    func setDucked(_ ducked: Bool) {
        os_unfair_lock_lock(&lock)
        targetDuckGain = ducked ? Self.duckedGainRatio : 1
        os_unfair_lock_unlock(&lock)
    }

    /// Jumps to the current ducking level without a fade. Call only while not rendering,
    /// so playback that starts over other audio is quiet from the first frame.
    func snapDucking() {
        os_unfair_lock_lock(&lock)
        duckGain = targetDuckGain
        os_unfair_lock_unlock(&lock)
    }

    func triggerPostureChime() {
        os_unfair_lock_lock(&lock)
        chimeTriggerRequested = true
        os_unfair_lock_unlock(&lock)
    }

    /// Call only while not rendering.
    func resetFadeIn() {
        os_unfair_lock_lock(&lock)
        currentKind = targetParameters.kind
        os_unfair_lock_unlock(&lock)
        previousKind = currentKind
        switchProgress = 1
        smoothedGain = 0
        chimeRemainingSamples = 0
        chimeElapsedSamples = 0
    }

    /// Renders `frameCount` frames into mono or stereo float buffers.
    func render(sampleRate: Double, frameCount: Int, leftBuffer: UnsafeMutablePointer<Float>,
                rightBuffer: UnsafeMutablePointer<Float>?) {
        guard frameCount > 0, sampleRate > 0 else { return }

        os_unfair_lock_lock(&lock)
        let params = targetParameters
        let startChime = chimeTriggerRequested
        chimeTriggerRequested = false
        let duckTarget = targetDuckGain
        os_unfair_lock_unlock(&lock)

        let sr = Float(sampleRate)
        if startChime {
            chimeTotalSamples = max(1, Int(sr * 0.44))
            chimeRemainingSamples = chimeTotalSamples
            chimeElapsedSamples = 0
            chimePhase1 = 0
            chimePhase2 = 0
        }

        // Never silent, even at the bottom of the slider, so Focus Sound is always genuine
        // ambient audio while active.
        let targetGain = Float(PostureSettings.focusSoundGain(params.volume))
        let gainSlew = min(1, 1.0 / max(1, sr * 0.18))   // ~180 ms click-free fade

        // Linear ducking ramps: quick on the way down, gentler on the way back.
        let duckRange = 1 - Self.duckedGainRatio
        let duckDownStep = duckRange / (sr * Self.duckFadeSeconds)
        let duckUpStep = duckRange / (sr * Self.restoreFadeSeconds)

        let switchStep = 1 / max(1, sr * Self.switchFadeSeconds)

        for frame in 0..<frameCount {
            smoothedGain += (targetGain - smoothedGain) * gainSlew
            if duckGain > duckTarget {
                duckGain = max(duckTarget, duckGain - duckDownStep)
            } else if duckGain < duckTarget {
                duckGain = min(duckTarget, duckGain + duckUpStep)
            }
            let ambientGain = smoothedGain * duckGain

            // A change of sound starts once any earlier crossfade has finished.
            if switchProgress >= 1, params.kind != currentKind {
                previousKind = currentKind
                currentKind = params.kind
                switchProgress = 0
            }
            var sampleL = nextTrimmedSample(voices: &left, kind: currentKind, sampleRate: sr, lfoRate: 0.11)
            var sampleR = nextTrimmedSample(voices: &right, kind: currentKind, sampleRate: sr, lfoRate: 0.15)
            if switchProgress < 1 {
                // Equal-power crossfade: the two noises are independent, so loudness holds.
                let fadeIn = sinf(switchProgress * .pi / 2)
                let fadeOut = cosf(switchProgress * .pi / 2)
                sampleL = sampleL * fadeIn + fadeOut
                    * nextTrimmedSample(voices: &left, kind: previousKind, sampleRate: sr, lfoRate: 0.11)
                sampleR = sampleR * fadeIn + fadeOut
                    * nextTrimmedSample(voices: &right, kind: previousKind, sampleRate: sr, lfoRate: 0.15)
                switchProgress = min(1, switchProgress + switchStep)
            }
            let chime = nextChimeSample(sampleRate: sr, ambientGain: smoothedGain)

            let outL = tanhf(sampleL * ambientGain + chime)
            leftBuffer[frame] = outL
            if let rightBuffer {
                let outR = tanhf(sampleR * ambientGain + chime)
                rightBuffer[frame] = outR
            }
        }
    }

    private func nextTrimmedSample(voices: inout ChannelVoices, kind: FocusSoundKind,
                                   sampleRate: Float, lfoRate: Float) -> Float {
        let sample: Float
        switch kind {
        case .brownNoise:
            sample = nextAmbientSample(state: &voices.brownNoise, kind: kind, sampleRate: sampleRate, lfoRate: lfoRate)
        case .softRain:
            sample = nextAmbientSample(state: &voices.softRain, kind: kind, sampleRate: sampleRate, lfoRate: lfoRate)
        case .meadowBreeze:
            sample = nextAmbientSample(state: &voices.meadowBreeze, kind: kind, sampleRate: sampleRate, lfoRate: lfoRate)
        }
        return sample * Self.loudnessTrim(kind)
    }

    private func nextAmbientSample(state: inout ChannelState, kind: FocusSoundKind,
                                   sampleRate: Float, lfoRate: Float) -> Float {
        let white = state.nextWhite()
        switch kind {
        case .brownNoise:
            // Leaky integrator + warm one-pole smoothing for deep, non-fatiguing brown noise.
            state.brown = (state.brown + 0.025 * white) / 1.025
            state.lowPass += (state.brown - state.lowPass) * 0.10
            return state.lowPass * 2.4

        case .softRain:
            // 3-stage pink approximation + gentle raindrop shimmer impulses.
            state.pink0 = 0.997 * state.pink0 + white * 0.029
            state.pink1 = 0.985 * state.pink1 + white * 0.032
            state.pink2 = 0.950 * state.pink2 + white * 0.048
            let pink = state.pink0 + state.pink1 + state.pink2 + white * 0.028
            state.lowPass += (pink - state.lowPass) * 0.24

            if state.dropEnergy < 0.001, abs(white) > 0.9992 {
                state.dropEnergy = 0.18
                state.dropFreq = 1_150 + abs(state.pink1) * 1_600
                state.dropPhase = 0
            }
            var drop: Float = 0
            if state.dropEnergy > 0.0005 {
                state.dropPhase += 2 * .pi * state.dropFreq / sampleRate
                if state.dropPhase > 2 * .pi { state.dropPhase -= 2 * .pi }
                drop = sinf(state.dropPhase) * state.dropEnergy
                state.dropEnergy *= 0.993
            }
            return state.lowPass * 1.45 + drop * 0.65

        case .meadowBreeze:
            // Slow organic LFO sweeping both filter warmth and gentle air swell.
            state.lfoPhase += 2 * .pi * lfoRate / sampleRate
            if state.lfoPhase > 2 * .pi { state.lfoPhase -= 2 * .pi }
            let swell = 0.5 + 0.5 * sinf(state.lfoPhase)
            state.brown = (state.brown + 0.04 * white) / 1.04
            let cutoff = 0.025 + swell * 0.065
            state.lowPass += (state.brown - state.lowPass) * cutoff
            return state.lowPass * (1.7 + swell * 1.1)
        }
    }

    /// Warm two-note ascending chime (A4 -> E5) that feels like a calm posture reminder.
    private func nextChimeSample(sampleRate: Float, ambientGain: Float) -> Float {
        guard chimeRemainingSamples > 0, chimeTotalSamples > 0 else { return 0 }
        let t = Float(chimeElapsedSamples) / sampleRate
        chimeElapsedSamples += 1
        chimeRemainingSamples -= 1

        let splitTime: Float = 0.15
        let chimeLevel = max(0.16, min(0.32, ambientGain * 1.35))

        var value: Float = 0
        // Note 1: A4 (440 Hz)
        if t < 0.30 {
            let env = min(1, t / 0.015) * expf(-t * 11.5)
            chimePhase1 += 2 * .pi * 440.0 / sampleRate
            value += (sinf(chimePhase1) + 0.12 * sinf(chimePhase1 * 2)) * env
        }
        // Note 2: E5 (659.25 Hz)
        if t >= splitTime {
            let localT = t - splitTime
            let env = min(1, localT / 0.015) * expf(-localT * 9.5)
            chimePhase2 += 2 * .pi * 659.25 / sampleRate
            value += (sinf(chimePhase2) + 0.10 * sinf(chimePhase2 * 2)) * env
        }
        return value * chimeLevel
    }
}

/// Manages real-time Focus Sound playback via `AVAudioEngine` and `AVAudioSession` so users
/// can listen to calm ambient audio while keeping AirPods posture tracking active in the
/// background and when the screen locks.
@MainActor
final class FocusSoundEngine: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var isInterrupted = false
    @Published private(set) var lastError: String?
    /// True while the ambient sound is lowered for another app's audio.
    @Published private(set) var isDucked = false

    /// Invoked when the active audio output route drops (e.g. AirPods pulled out) so we
    /// never unexpectedly blast ambient sound through the iPhone speaker.
    var onOutputRouteDropped: (() -> Void)?

    private var engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private let synthesizer = FocusSoundSynthesizer()

    private var wantsPlayback = false
    private var hasActivatedSession = false
    private var activeKind: FocusSoundKind = .brownNoise
    private var activeVolume: Double = PostureSettings.defaultFocusSoundVolume
    private var activeMixWithOthers = true
    private var observers: [NSObjectProtocol] = []

    /// Where the sound was last playing, and the output it lost. Only the same headphones
    /// bring it back, so it never restarts on the iPhone speaker or a car.
    private var playingOutputs: Set<String> = []
    private var lostOutputs: Set<String> = []
    private let currentOutputs: () -> Set<String>

    private var ducker = OtherAudioDucker()
    private var duckMonitor: Timer?
    private let isOtherAudioPlaying: () -> Bool
    private let now: () -> TimeInterval
    /// The silence-secondary-audio notification only reaches foreground apps, so this
    /// check is what notices other audio in the background and on the lock screen.
    private static let duckCheckInterval: TimeInterval = 0.5

    init(isOtherAudioPlaying: @escaping () -> Bool = {
             let session = AVAudioSession.sharedInstance()
             return session.isOtherAudioPlaying || session.secondaryAudioShouldBeSilencedHint
         },
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         currentOutputs: @escaping () -> Set<String> = {
             Set(AVAudioSession.sharedInstance().currentRoute.outputs.map(\.uid))
         }) {
        self.currentOutputs = currentOutputs
        self.isOtherAudioPlaying = isOtherAudioPlaying
        self.now = now
        registerObservers()
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        duckMonitor?.invalidate()
        engine.stop()
    }

    func start(kind: FocusSoundKind, volume: Double, mixWithOthers: Bool) {
        let clampedVolume = PostureSettings.clampedFocusSoundVolume(volume)
        activeKind = kind
        activeVolume = clampedVolume
        activeMixWithOthers = mixWithOthers
        wantsPlayback = true
        lostOutputs = []
        synthesizer.update(kind: kind, volume: clampedVolume)

        if isPlaying {
            configureAudioSession(mixWithOthers: mixWithOthers)
            refreshDucking()
            return
        }

        synthesizer.resetFadeIn()
        startEngineIfNeeded()
    }

    func update(kind: FocusSoundKind, volume: Double, mixWithOthers: Bool) {
        let clampedVolume = PostureSettings.clampedFocusSoundVolume(volume)
        let mixChanged = mixWithOthers != activeMixWithOthers
        activeKind = kind
        activeVolume = clampedVolume
        activeMixWithOthers = mixWithOthers
        synthesizer.update(kind: kind, volume: clampedVolume)

        guard wantsPlayback else { return }
        if mixChanged {
            configureAudioSession(mixWithOthers: mixWithOthers)
            refreshDucking()
        }
        if !isPlaying && !isInterrupted {
            startEngineIfNeeded()
        }
    }

    func stop() {
        wantsPlayback = false
        lostOutputs = []
        isInterrupted = false
        teardownEngine(deactivateSession: true)
    }

    /// iOS does not promise that an interruption ever ends, so coming back to the app
    /// tries again.
    func resumeOnForeground() {
        guard isInterrupted else { return resumeIfNeeded() }
        // Without mixing, starting would stop whatever is playing now.
        guard activeMixWithOthers || !isOtherAudioPlaying() else { return }
        resumeIfNeeded()
        // Still not ours, a call for example: keep waiting.
        if !isPlaying { isInterrupted = true }
    }

    /// The headphones that dropped are back: play again.
    private func reclaimLostOutput() {
        guard !lostOutputs.isDisjoint(with: currentOutputs()) else { return }
        TrackingLog.note("audio output back")
        lostOutputs = []
        wantsPlayback = true
        synthesizer.resetFadeIn()
    }

    func resumeIfNeeded() {
        reclaimLostOutput()
        refreshDucking()
        guard wantsPlayback, !isPlaying else { return }
        isInterrupted = false
        startEngineIfNeeded()
    }

    @discardableResult
    func playPostureChime() -> Bool {
        guard isPlaying else { return false }
        synthesizer.triggerPostureChime()
        return true
    }

    // MARK: - Ducking for other apps' audio

    /// Changes only the output gain; never touches the engine, the session or the
    /// user's volume. Without mixing, other audio interrupts ours instead.
    func refreshDucking() {
        let active = isPlaying && activeMixWithOthers
        let ducked = ducker.update(otherAudioPlaying: active && isOtherAudioPlaying(),
                                   isActive: active, now: now())
        synthesizer.setDucked(ducked)
        if ducked != isDucked { isDucked = ducked }
    }

    private func startDuckMonitor() {
        guard duckMonitor == nil else { return }
        let timer = Timer(timeInterval: Self.duckCheckInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshDucking() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        duckMonitor = timer
    }

    /// Stops checking and forgets any ducking, so a later start is evaluated afresh.
    private func stopDuckMonitor() {
        duckMonitor?.invalidate()
        duckMonitor = nil
        ducker.reset()
        synthesizer.setDucked(false)
        if isDucked { isDucked = false }
    }

    // MARK: - AVAudioSession / AVAudioEngine lifecycle

    @discardableResult
    private func configureAudioSession(mixWithOthers: Bool) -> Bool {
        let session = AVAudioSession.sharedInstance()
        let options: AVAudioSession.CategoryOptions = mixWithOthers ? [.mixWithOthers] : []
        do {
            try session.setCategory(.playback, mode: .default, options: options)
            try session.setActive(true)
            hasActivatedSession = true
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    private func startEngineIfNeeded() {
        guard configureAudioSession(mixWithOthers: activeMixWithOthers) else {
            isPlaying = false
            stopDuckMonitor()
            return
        }

        let isFreshStart = !isPlaying
        rebuildGraphIfNeeded()

        do {
            if isFreshStart {
                // Decide before the first frame so we never start loud over other audio.
                ducker.reset()
                let ducked = ducker.update(otherAudioPlaying: activeMixWithOthers && isOtherAudioPlaying(),
                                           isActive: activeMixWithOthers, now: now())
                synthesizer.setDucked(ducked)
                synthesizer.snapDucking()
            }
            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }
            isPlaying = true
            isInterrupted = false
            playingOutputs = currentOutputs()
            lastError = nil
            refreshDucking()
            startDuckMonitor()
        } catch {
            isPlaying = false
            lastError = error.localizedDescription
            stopDuckMonitor()
        }
    }

    private func rebuildGraphIfNeeded() {
        if let existing = sourceNode {
            engine.detach(existing)
            sourceNode = nil
        }

        let hardwareFormat = engine.outputNode.outputFormat(forBus: 0)
        let sampleRate = hardwareFormat.sampleRate > 0 ? hardwareFormat.sampleRate : 44_100
        let channels: AVAudioChannelCount = hardwareFormat.channelCount >= 2 ? 2 : 1
        guard let renderFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels) else {
            return
        }

        let synth = synthesizer
        let node = AVAudioSourceNode(format: renderFormat) { _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard let leftPtr = buffers.first?.mData?.assumingMemoryBound(to: Float.self) else {
                return noErr
            }
            let rightPtr: UnsafeMutablePointer<Float>? = buffers.count > 1
                ? buffers[1].mData?.assumingMemoryBound(to: Float.self)
                : nil
            synth.render(sampleRate: sampleRate, frameCount: Int(frameCount),
                         leftBuffer: leftPtr, rightBuffer: rightPtr)
            return noErr
        }

        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: renderFormat)
        engine.mainMixerNode.outputVolume = 1.0
        sourceNode = node
    }

    private func teardownEngine(deactivateSession: Bool) {
        if engine.isRunning {
            engine.stop()
        }
        if let existing = sourceNode {
            engine.detach(existing)
            sourceNode = nil
        }
        isPlaying = false
        stopDuckMonitor()
        if deactivateSession && hasActivatedSession {
            hasActivatedSession = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    // MARK: - System audio notifications

    private func registerObservers() {
        let center = NotificationCenter.default

        observers.append(
            center.addObserver(forName: AVAudioSession.interruptionNotification,
                               object: nil, queue: .main) { [weak self] note in
                Task { @MainActor in self?.handleInterruption(note) }
            }
        )

        observers.append(
            center.addObserver(forName: AVAudioSession.routeChangeNotification,
                               object: nil, queue: .main) { [weak self] note in
                Task { @MainActor in self?.handleRouteChange(note) }
            }
        )

        observers.append(
            center.addObserver(forName: AVAudioSession.silenceSecondaryAudioHintNotification,
                               object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshDucking() }
            }
        )

        observers.append(
            center.addObserver(forName: .AVAudioEngineConfigurationChange,
                               object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.handleConfigurationChange() }
            }
        )

        observers.append(
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                               object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.handleMediaServicesReset() }
            }
        )
    }

    private func handleInterruption(_ notification: Notification) {
        guard let info = notification.userInfo,
              let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }

        switch type {
        case .began:
            TrackingLog.note("audio interruption began")
            if wantsPlayback {
                engine.pause()
                isPlaying = false
                isInterrupted = true
                stopDuckMonitor()
            }
        case .ended:
            guard wantsPlayback else {
                isInterrupted = false
                return
            }
            let rawOptions = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
            TrackingLog.note("audio interruption ended resume=\(options.contains(.shouldResume))")
            if options.contains(.shouldResume) {
                synthesizer.resetFadeIn()
                startEngineIfNeeded()
            } else {
                isInterrupted = false
                isPlaying = false
            }
        @unknown default:
            break
        }
    }

    private func handleRouteChange(_ notification: Notification) {
        defer { refreshDucking() }
        guard let rawReason = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue,
              let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else { return }
        if reason == .newDeviceAvailable { reclaimLostOutput() }
        guard wantsPlayback else { return }

        switch reason {
        case .oldDeviceUnavailable:
            // Headphones disconnected: stop ambient audio immediately so sound doesn't
            // unexpectedly play from the iPhone speaker.
            TrackingLog.note("audio output lost")
            teardownEngine(deactivateSession: true)
            wantsPlayback = false
            lostOutputs = playingOutputs
            onOutputRouteDropped?()
        case .newDeviceAvailable, .categoryChange:
            if !isInterrupted {
                startEngineIfNeeded()
                if isPlaying { playingOutputs = currentOutputs() }
            }
        default:
            break
        }
    }

    private func handleConfigurationChange() {
        guard wantsPlayback, !isInterrupted else { return }
        startEngineIfNeeded()
    }

    private func handleMediaServicesReset() {
        teardownEngine(deactivateSession: false)
        engine = AVAudioEngine()
        if wantsPlayback && !isInterrupted {
            startEngineIfNeeded()
        }
    }
}
