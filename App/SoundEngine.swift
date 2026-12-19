import AVFoundation
import Foundation

/// Synthesised audio, ported from web audio.js (no asset files):
/// - engine: triangle + sub-sine through a low-pass, AM "firing" rumble,
///   rpm = 0.25 + speedFrac*0.55 + throttle*0.2, f = 22 + rpm*45 Hz.
/// - parking sensor: 2100 Hz sine, 70 ms beeps, periods 0.6/0.32/0.15 s for
///   steps 1...3, continuous under 0.3 m (sensorLevel thresholds shared
///   with the on-screen arcs).
/// - bump: 85->38 Hz thud + low-passed noise knock, volume by impact speed.
/// - success: short three-note chime (native addition).
/// One AVAudioSourceNode renders everything sample by sample.
///
/// Lifecycle notes (two field bugs):
/// - "All sound gone after next level": levels swap via `.id(route)`, so a
///   new GameView's setActive(true) can run *before* the old view's
///   onDisappear setActive(false). Activation is therefore owned: each
///   GameSession has a token, sound is active while any owner holds it,
///   and a dying view can only release its own token.
/// - "Pop when pressing gas/reverse": throttle/rpm/gain used to step
///   instantly and the whole mix hard-cut on active toggles. Control
///   values are now smoothed per sample and the engine/sensor bus fades
///   in/out over ~12 ms; one-shots get short attacks too.
final class SoundEngine: @unchecked Sendable {
    static let shared = SoundEngine()

    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var started = false
    private let lock = NSLock()          // control + render state
    private let lifecycleLock = NSLock() // engine graph start/rebuild
    private var observers: [NSObjectProtocol] = []
    private var lastHealAttempt: TimeInterval = 0

    // Control state (written on main, read in render callback under lock).
    private var enabled = true
    private var activeOwners: Set<UUID> = []
    private var speedFrac: Double = 0
    private var pitchScale: Double = 1.0
    private var throttle: Double = 0
    private var warningLevel = 0

    // Commands are transferred once at the start of a render buffer. Only
    // the audio thread ever mutates the playback cursors and envelopes.
    private var pendingBump: Double?
    private var pendingChime = false
    private var activityRevision: UInt = 0

    // Render state.
    private var sampleRate: Double = 44100
    private var engPhase: Double = 0
    private var subPhase: Double = 0
    private var lfoPhase: Double = 0
    private var lpState: Double = 0
    private var beepPhase: Double = 0
    private var beepClock: Double = 0 // seconds since last beep start
    private var bumpTime: Double = 99
    private var bumpVolume: Double = 0
    private var noiseLP: Double = 0
    private var chimeTime: Double = 99
    private var rng: UInt64 = 0x2545F4914F6CDD1D
    // Smoothed controls / envelopes (anti-click).
    private var smoothSpeedFrac: Double = 0
    private var smoothThrottle: Double = 0
    private var busGain: Double = 0   // engine+sensor fade in/out
    private var smoothGate: Double = 0

    private init() {
        // Self-heal after interruptions (calls, Siri), route changes
        // (headphones in/out) and engine configuration changes (the
        // engine stops itself and the hardware format may change).
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            self?.healIfNeeded(force: true)
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] _ in
            self?.healIfNeeded(force: true)
        })
        observers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine, queue: .main) { [weak self] _ in
            self?.rebuildGraph()
        })
    }

    private var isActive: Bool { !activeOwners.isEmpty } // call under lock

    // MARK: Control

    func setEnabled(_ value: Bool) {
        lock.lock()
        enabled = value
        activityRevision &+= 1
        if !value { pendingBump = nil; pendingChime = false }
        let active = isActive
        lock.unlock()
        if value && active { startIfNeeded() }
        else { pauseWhenIdle() }
    }

    /// Owned activation: sound runs while at least one owner holds it.
    /// A level swap creates the new owner before the old view disappears,
    /// so the old view releasing its token can no longer silence the
    /// new level.
    func setActive(_ value: Bool, owner: UUID) {
        lock.lock()
        activityRevision &+= 1
        if value { activeOwners.insert(owner) } else { activeOwners.remove(owner) }
        let shouldStart = value && enabled
        if !isActive { warningLevel = 0; throttle = 0; speedFrac = 0 }
        lock.unlock()
        if shouldStart { startIfNeeded() }
        else { pauseWhenIdle() }
    }

    /// The simulation resolves direction, vehicle range and emergency override.
    func update(speedFrac: Double, throttle: Double, warningLevel: Int,
                pitchScale: Double = 1.0) {
        lock.lock()
        self.pitchScale = pitchScale
        self.speedFrac = min(1, max(0, speedFrac))
        self.throttle = throttle
        self.warningLevel = warningLevel
        let shouldRun = enabled && isActive
        lock.unlock()
        // Per-frame watchdog (throttled): if the engine died under us
        // (interruption without notification, media services reset…),
        // bring it back instead of staying silent for the whole level.
        if shouldRun && !engine.isRunning { healIfNeeded() }
    }

    /// Collision thud; intensity is impact speed in m/s (audio.js bump()).
    func bump(intensity: Double) {
        lock.lock()
        guard enabled else { lock.unlock(); return }
        pendingBump = min(0.7, 0.3 + intensity / 6)
        lock.unlock()
        startIfNeeded()
    }

    func success() {
        lock.lock()
        guard enabled else { lock.unlock(); return }
        pendingChime = true
        lock.unlock()
        startIfNeeded()
    }

    // MARK: Engine lifecycle

    /// Let the success chime (0.9 s) and fade finish before suspending the
    /// audio callback. A quick resume/level swap invalidates the old timer.
    private func pauseWhenIdle() {
        lock.lock()
        let revision = activityRevision
        let idle = !enabled || !isActive
        lock.unlock()
        guard idle else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [weak self] in
            guard let self else { return }
            self.lifecycleLock.lock()
            defer { self.lifecycleLock.unlock() }
            self.lock.lock()
            let stillIdle = self.activityRevision == revision && (!self.enabled || !self.isActive)
            self.lock.unlock()
            if stillIdle && self.engine.isRunning { self.engine.pause() }
        }
    }

    private func healIfNeeded(force: Bool = false) {
        lock.lock(); let shouldRun = enabled && isActive; lock.unlock()
        guard shouldRun else { return }
        let now = Date().timeIntervalSince1970
        guard force || now - lastHealAttempt > 1 else { return }
        lastHealAttempt = now
        startIfNeeded()
    }

    private func startIfNeeded() {
        lifecycleLock.lock(); defer { lifecycleLock.unlock() }
        if started && engine.isRunning { return }
        // Ambient + mix: never interrupt the user's music. Re-assert on
        // every heal: an interruption may have deactivated the session.
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)

        if started {
            if !engine.isRunning { try? engine.start() }
            return
        }
        buildGraphLocked()
    }

    /// Configuration change: engine has stopped and the output format may
    /// differ (e.g. headphones). Rebuild the source node at the new
    /// format, then restart if anyone still wants sound.
    private func rebuildGraph() {
        lifecycleLock.lock(); defer { lifecycleLock.unlock() }
        guard started else { return }
        engine.stop()
        if let node = sourceNode {
            engine.disconnectNodeOutput(node)
            engine.detach(node)
            sourceNode = nil
        }
        started = false
        lock.lock(); let shouldRun = enabled && isActive; lock.unlock()
        guard shouldRun else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)
        buildGraphLocked()
    }

    /// Caller holds lifecycleLock.
    private func buildGraphLocked() {
        let output = engine.outputNode.inputFormat(forBus: 0)
        guard output.sampleRate > 0, output.channelCount > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: output.sampleRate,
                                          channels: 1) else { return }
        lock.lock()
        sampleRate = format.sampleRate
        lock.unlock()
        let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, audioBufferList in
            guard let self else { return noErr }
            self.render(frameCount: Int(frameCount), bufferList: audioBufferList)
            return noErr
        }
        sourceNode = node
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0.9
        do {
            try engine.start()
            started = true
        } catch {
            engine.disconnectNodeOutput(node)
            engine.detach(node)
            sourceNode = nil
            started = false
        }
    }

    // MARK: Rendering

    private func nextNoise() -> Double {
        rng = rng &* 6364136223846793005 &+ 1442695040888963407
        return Double(rng >> 11) / Double(1 << 53) * 2 - 1
    }

    private func render(frameCount: Int, bufferList: UnsafeMutablePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        lock.lock()
        let on = enabled && isActive
        let oneShotsEnabled = enabled
        let targetSpeedFrac = speedFrac
        let targetThrottle = throttle
        let level = warningLevel
        let bump = pendingBump
        let chime = pendingChime
        pendingBump = nil
        pendingChime = false
        let sr = sampleRate
        let pitch = pitchScale
        lock.unlock()

        if let bump { bumpVolume = bump; bumpTime = 0 }
        if chime { chimeTime = 0 }
        if !oneShotsEnabled { bumpTime = 99; chimeTime = 99 }

        let dt = 1.0 / sr
        let noiseAlpha = 1 - exp(-2 * Double.pi * 600 * dt)
        let periods = [0.0, 0.6, 0.32, 0.15]
        // One-pole coefficients: controls ~40 ms (throttle steps become a
        // fast swell, not a click), bus fade ~12 ms, beep gate ~5 ms.
        let controlAlpha = 1 - exp(-dt / 0.040)
        let busAlpha = 1 - exp(-dt / 0.012)
        let gateAlpha = 1 - exp(-dt / 0.005)

        for frame in 0..<frameCount {
            var sample = 0.0

            // Engine + sensor bus, faded rather than hard-cut. Phases keep
            // advancing while fading out so re-entry is continuous.
            busGain += busAlpha * ((on ? 1.0 : 0.0) - busGain)
            if busGain > 0.0005 || on {
                smoothSpeedFrac += controlAlpha * (targetSpeedFrac - smoothSpeedFrac)
                smoothThrottle += controlAlpha * (targetThrottle - smoothThrottle)
                let rpm = 0.25 + smoothSpeedFrac * 0.55 + smoothThrottle * 0.2
                // Large diesel idles/revs lower than a car engine.
                let engFreq = (22 + rpm * 45) * pitch
                let cutoff = 150 + rpm * 350 + smoothThrottle * 120
                let engGain = 0.0455 + rpm * 0.065 + smoothThrottle * 0.0325
                let lpAlpha = 1 - exp(-2 * Double.pi * cutoff * dt)

                engPhase += engFreq * dt
                subPhase += (engFreq / 2) * dt
                lfoPhase += (engFreq / 2) * dt
                let tri = 2 * abs(2 * (engPhase - floor(engPhase + 0.5))) - 1
                let sub = sin(2 * Double.pi * subPhase) * 0.8
                lpState += lpAlpha * ((tri + sub) - lpState)
                let am = 0.7 + 0.2 * sin(2 * Double.pi * lfoPhase)
                sample += lpState * am * engGain * busGain

                // Parking sensor beeps.
                var gate = 0.0
                if level > 0 {
                    beepClock += dt
                    if level >= 4 {
                        gate = 1
                        beepClock = 0
                    } else {
                        let period = periods[level]
                        if beepClock >= period { beepClock = 0 }
                        // 5 ms attack, 70 ms hold, 10 ms release (audio.js).
                        if beepClock < 0.005 { gate = beepClock / 0.005 }
                        else if beepClock < 0.075 { gate = 1 }
                        else if beepClock < 0.085 { gate = 1 - (beepClock - 0.075) / 0.01 }
                        else { gate = 0 }
                    }
                } else {
                    beepClock = 1 // next beep starts immediately
                }
                // Smooth the gate so entering/leaving the continuous zone
                // (level 4) doesn't click either.
                smoothGate += gateAlpha * (gate - smoothGate)
                if smoothGate > 0.0005 {
                    beepPhase += 2100 * dt
                    sample += sin(2 * Double.pi * beepPhase) * 0.16 * smoothGate * busGain
                }
            }

            // One-shots play even while the bus is inactive (the success
            // chime starts in the same instant the level deactivates).
            if oneShotsEnabled {
                // Collision thud + knock (4 ms attack against the pop).
                if bumpTime < 0.3 {
                    bumpTime += dt
                    let f = 85 * pow(38.0 / 85.0, min(1, bumpTime / 0.2))
                    let attack = min(1, bumpTime / 0.004)
                    let env = exp(-bumpTime / 0.09) * attack
                    sample += sin(2 * Double.pi * f * bumpTime) * 0.5 * bumpVolume * env
                    noiseLP += noiseAlpha * (nextNoise() - noiseLP)
                    sample += noiseLP * 0.18 * bumpVolume * exp(-bumpTime / 0.05) * attack
                }

                // Success chime: E5 -> G#5 -> B5 (5 ms attack per note).
                if chimeTime < 0.9 {
                    chimeTime += dt
                    let notes: [(Double, Double)] = [(659.25, 0), (830.61, 0.14), (987.77, 0.28)]
                    for (freq, start) in notes where chimeTime >= start {
                        let t = chimeTime - start
                        let attack = min(1, t / 0.005)
                        sample += sin(2 * Double.pi * freq * t) * 0.14 * exp(-t / 0.22) * attack
                    }
                }
            }
            let value = Float(max(-1, min(1, sample)))
            for buffer in buffers {
                guard let data = buffer.mData else { continue }
                let ptr = data.assumingMemoryBound(to: Float.self)
                ptr[frame] = value
            }
        }
    }
}
