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
final class SoundEngine: @unchecked Sendable {
    static let shared = SoundEngine()

    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var started = false
    private let lock = NSLock()

    // Control state (written on main, read in render callback under lock).
    private var enabled = true
    private var active = false
    private var speedFrac: Double = 0
    private var throttle: Double = 0
    private var sensorDistance: Double = .infinity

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

    private init() {}

    // MARK: Control

    func setEnabled(_ value: Bool) {
        lock.lock(); enabled = value; lock.unlock()
        if value && active { startIfNeeded() }
    }

    func setActive(_ value: Bool) {
        lock.lock(); active = value; lock.unlock()
        if value { startIfNeeded() }
    }

    /// Called every frame while playing. sensorDistance = nearest relevant
    /// sensor reading in metres (.infinity when out of range / disabled).
    func update(speedFrac: Double, throttle: Double, sensorDistance: Double) {
        lock.lock()
        self.speedFrac = min(1, max(0, speedFrac))
        self.throttle = throttle
        self.sensorDistance = sensorDistance
        lock.unlock()
    }

    /// Collision thud; intensity is impact speed in m/s (audio.js bump()).
    func bump(intensity: Double) {
        lock.lock()
        bumpVolume = min(0.7, 0.3 + intensity / 6)
        bumpTime = 0
        lock.unlock()
        startIfNeeded()
    }

    func success() {
        lock.lock(); chimeTime = 0; lock.unlock()
        startIfNeeded()
    }

    // MARK: Engine lifecycle

    private func startIfNeeded() {
        guard !started else {
            if !engine.isRunning { try? engine.start() }
            return
        }
        // Ambient + mix: never interrupt the user's music.
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)

        let format = engine.outputNode.inputFormat(forBus: 0)
        sampleRate = format.sampleRate > 0 ? format.sampleRate : 44100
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
        let on = enabled && active
        let rpm = 0.25 + speedFrac * 0.55 + throttle * 0.2
        let engFreq = 22 + rpm * 45
        let cutoff = 150 + rpm * 350 + throttle * 120
        let engGain = 0.0455 + rpm * 0.065 + throttle * 0.0325
        let level = Self.sensorLevel(sensorDistance)
        lock.unlock()

        let dt = 1.0 / sampleRate
        let lpAlpha = 1 - exp(-2 * Double.pi * cutoff * dt)
        let noiseAlpha = 1 - exp(-2 * Double.pi * 600 * dt)
        let periods = [0.0, 0.6, 0.32, 0.15]

        for frame in 0..<frameCount {
            var sample = 0.0
            if on {
                // Engine: triangle + sub sine -> one-pole low-pass -> AM.
                engPhase += engFreq * dt
                subPhase += (engFreq / 2) * dt
                lfoPhase += (engFreq / 2) * dt
                let tri = 2 * abs(2 * (engPhase - floor(engPhase + 0.5))) - 1
                let sub = sin(2 * Double.pi * subPhase) * 0.8
                lpState += lpAlpha * ((tri + sub) - lpState)
                let am = 0.7 + 0.2 * sin(2 * Double.pi * lfoPhase)
                sample += lpState * am * engGain

                // Parking sensor beeps.
                if level > 0 {
                    beepClock += dt
                    let gate: Double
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
                    beepPhase += 2100 * dt
                    sample += sin(2 * Double.pi * beepPhase) * 0.16 * gate
                } else {
                    beepClock = 1 // next beep starts immediately
                }

                // Collision thud + knock.
                if bumpTime < 0.3 {
                    bumpTime += dt
                    let f = 85 * pow(38.0 / 85.0, min(1, bumpTime / 0.2))
                    let env = exp(-bumpTime / 0.09)
                    sample += sin(2 * Double.pi * f * bumpTime) * 0.5 * bumpVolume * env
                    noiseLP += noiseAlpha * (nextNoise() - noiseLP)
                    sample += noiseLP * 0.18 * bumpVolume * exp(-bumpTime / 0.05)
                }

                // Success chime: E5 -> G#5 -> B5.
                if chimeTime < 0.9 {
                    chimeTime += dt
                    let notes: [(Double, Double)] = [(659.25, 0), (830.61, 0.14), (987.77, 0.28)]
                    for (freq, start) in notes where chimeTime >= start {
                        let t = chimeTime - start
                        sample += sin(2 * Double.pi * freq * t) * 0.14 * exp(-t / 0.22)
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

    /// Shared with SceneRenderer arcs (web sensorLevel()).
    static func sensorLevel(_ d: Double) -> Int {
        guard d < 1.5 else { return 0 }
        return d < 0.3 ? 4 : d < 0.6 ? 3 : d < 1.0 ? 2 : 1
    }
}
