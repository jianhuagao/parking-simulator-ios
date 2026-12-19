import Foundation

// Deterministic replay over every campaign map. Loading, engine construction
// and rendering are intentionally outside the timing window.
let frames = 360
let repeats = 5
let dt = 1.0 / 60.0
let moving = (0..<frames).map { frame -> DriveInput in
    let forward = frame % 180 < 90
    return DriveInput(throttle: forward ? 1 : 0, brake: forward ? 0 : 1,
                      steerTarget: sin(Double(frame) / 45) * 0.24)
}
let stationary = [DriveInput](repeating: .none, count: frames)

func measure(_ file: String, vehicle: Vehicle, inputs: [DriveInput], mode: String) throws {
    let url = URL(fileURLWithPath: "Resources/Levels/\(file).json")
    let levels = try JSONDecoder().decode([Level].self, from: Data(contentsOf: url))
    let engines = levels.map { GameEngine(scenario: ScenarioBuilder.build($0, vehicle: vehicle),
                                           vehicle: vehicle) }
    precondition(!engines.isEmpty)
    var samples: [Double] = []
    var checksum = 0.0
    for iteration in 0...repeats {
        engines.forEach { $0.reset() }
        let start = DispatchTime.now().uptimeNanoseconds
        for engine in engines {
            for input in inputs {
                engine.step(input: input, dt: dt)
            }
        }
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        if iteration > 0 {
            samples.append(Double(elapsed) / Double(engines.count * inputs.count) / 1_000)
        }
        for engine in engines {
            precondition(!engine.finished, "Replay ended early")
            checksum += engine.pose.x + engine.pose.y + Double(engine.crashes)
        }
    }
    let median = samples.sorted()[repeats / 2]
    print("BENCH \(vehicle.id) \(mode) " + String(format: "%.3f us/step, checksum %.6f", median, checksum))
}

for (file, id) in [("builtin", "hatchback"), ("large", "bus12")] {
    let vehicle = Vehicles.byId(id)
    try measure(file, vehicle: vehicle, inputs: stationary, mode: "idle")
    try measure(file, vehicle: vehicle, inputs: moving, mode: "drive")
}
