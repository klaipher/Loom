import XCTest
import AVFoundation
import simd
import LoomCompiler
import LoomCore
@testable import LoomAudio
import LoomAudioPayload
import LoomUI

final class AudioEngineTests: XCTestCase {
    lazy var engine = LoomAudioEngine(offline: true)
    lazy var session = LoomAudioSession(engine: engine)

    override func setUp() {
        engine = LoomAudioEngine(offline: true)
        session = LoomAudioSession(engine: engine)
    }

    override func tearDown() {
        session.close()
        engine.engine.stop()
    }

    func tone(_ seconds: Double, freq: Double = 440, amp: Float = 0.5) -> LoomAudioClip {
        let n = Int(seconds * 48000)
        return .mono(name: "tone\(freq)", samples: (0..<n).map { Float(sin(Double($0) * 2 * .pi * freq / 48000)) * amp })
    }

    func rms(_ b: AVAudioPCMBuffer, channel: Int, from: Int = 0, to: Int? = nil) throws -> Float {
        let data = try unsafe XCTUnwrap(b.floatChannelData)[channel]
        let end = min(to ?? Int(b.frameLength), Int(b.frameLength))
        guard end > from else { return 0 }
        var s: Float = 0
        for i in from..<end { unsafe s += data[i] * data[i] }
        return (s / Float(end - from)).squareRoot()
    }

    func render(_ seconds: Double) throws -> AVAudioPCMBuffer {
        let b = try XCTUnwrap(engine.render(frames: Int(seconds * 48000)))
        session.update()
        return b
    }

    @MainActor
    func testDurationReadsHostPayloadOnceAndReusesDecodedClip() throws {
        final class Source: LoomAudioAssetSource {
            let audioAssetScope = UUID().uuidString
            let payload = LoomAudioPayload(sampleRate: 48000, channels: 1, frames: 48000,
                                          samples: Array(repeating: 0, count: 48000)).encoded()
            var reads = 0
            var available = true

            func audioPayloadData(named name: String) -> Data? {
                reads += 1
                if name == "long" { return Data(count: LoomAudioLibrary.syncBuildBytes + 1) }
                return available ? payload : nil
            }
        }

        let source = Source()
        let document = try LoomCompiler.compile("Text(\"Sound\")")
        let view = LoomView(document: document, trust: .app)
        view.sounds = source
        let plugin = LoomAudioPlugin.attach(to: view, engine: engine)
        defer { plugin.detach(view) }

        XCTAssertEqual(plugin.query("audio.duration", [.string("chime")]), .double(1))
        XCTAssertEqual(source.reads, 1)
        XCTAssertEqual(plugin.query("audio.duration", [.string("chime")]), .double(1))
        XCTAssertEqual(source.reads, 1)

        XCTAssertEqual(plugin.query("audio.duration", [.string("long")]), .null)
        XCTAssertEqual(source.reads, 2)
        source.available = false
        XCTAssertEqual(plugin.query("audio.duration", [.string("late")]), .null)
        source.available = true
        XCTAssertEqual(plugin.query("audio.duration", [.string("late")]), .double(1))
        XCTAssertEqual(source.reads, 4)
    }

    @MainActor
    func testAudioConfigurationFollowsViewChangesWithAndWithoutEmitters() throws {
        for withEmitter in [false, true] {
            let emitter = withEmitter ? ".sound(\"builtin:coin\", trigger: hits, spatial: false)" : ""
            let source = """
            import audio
            state settingsVisible = true
            state hits = 0
            on hideSettings() { settingsVisible = false }
            on hit() { hits += 1 }
            VStack {
                if settingsVisible {
                    Text("Audio settings").audio(volume: 0.25)
                }
                Text("Room \\(hits)")\(emitter)
            }
            """
            let document = try Document(data: LoomCompiler.compile(source).encoded())
            let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 240, height: 160), trust: .app)
            let plugin = LoomAudioPlugin.attach(to: view, engine: engine)
            defer { plugin.detach(view) }
            view.updateNow()
            plugin.didRender(view)
            XCTAssertEqual(plugin.session.settings.master, 0.25)
            XCTAssertEqual(plugin.session.stats.plays, 0)

            XCTAssertTrue(view.handle("hit"))
            plugin.didRender(view)
            XCTAssertEqual(plugin.session.settings.master, 0.25)
            XCTAssertEqual(plugin.session.stats.plays, withEmitter ? 1 : 0)

            XCTAssertTrue(view.handle("hideSettings"))
            plugin.didRender(view)
            XCTAssertEqual(plugin.session.settings.master, 1)
            XCTAssertEqual(plugin.session.stats.plays, withEmitter ? 1 : 0)
        }
    }

    func testOfflineEngineIsAvailable() {
        XCTAssertTrue(engine.offline)
        XCTAssertFalse(engine.failed)
    }

    func testOneShotPlaysThenEnds() throws {
        XCTAssertTrue(session.play(tone(0.1)))
        let b = try render(0.08)
        XCTAssertGreaterThan(try rms(b, channel: 0), 0.05)
        XCTAssertEqual(session.activeVoices, 1)
        _ = try render(0.2)
        let after = try render(0.1)
        XCTAssertLessThan(try rms(after, channel: 0), 0.001)
        session.reapIdle()
        XCTAssertEqual(session.activeVoices, 0)
        XCTAssertFalse(session.hasActivity)
    }

    func testPolyphonyLimitStealsOldestCopy() {
        let clip = tone(1)
        for _ in 0..<10 { session.play(clip, limit: 3) }
        XCTAssertEqual(session.activeVoices, 3)
        XCTAssertEqual(session.stats.steals, 7)
        XCTAssertEqual(session.voices.count, 3)
        let other = tone(1, freq: 660)
        session.play(other, limit: 3)
        XCTAssertEqual(session.activeVoices, 4)
    }

    func testGlobalVoiceLimitDropsOrSteals() {
        var s = session.settings
        s.maxVoices = 4
        session.update(settings: s)
        for i in 0..<8 { session.play(tone(1, freq: 200 + Double(i) * 50), limit: 4) }
        XCTAssertEqual(session.voices.count, 4)
        XCTAssertEqual(session.activeVoices, 4)
        XCTAssertGreaterThanOrEqual(session.stats.steals, 4)
        for i in 0..<4 { session.play(tone(1, freq: 900 + Double(i)), key: "l\(i)", loop: true, limit: 4) }
        XCTAssertFalse(session.play(tone(1, freq: 2000), limit: 4))
        XCTAssertEqual(session.stats.drops, 1)
    }

    func testPanAndVolume() throws {
        session.play(tone(0.5), volume: 1, pan: -1)
        let left = try render(0.2)
        XCTAssertGreaterThan(try rms(left, channel: 0), try rms(left, channel: 1) * 8)
        session.stopAll(fade: 0)
        session.play(tone(0.5, freq: 330), volume: 1, pan: 1)
        let right = try render(0.2)
        XCTAssertGreaterThan(try rms(right, channel: 1, from: 4800), try rms(right, channel: 0, from: 4800) * 8)
        session.stopAll(fade: 0)
        session.play(tone(0.5, freq: 550), volume: 0.25, pan: 0)
        let quiet = try render(0.2)
        session.stopAll(fade: 0)
        session.play(tone(0.5, freq: 560), volume: 1, pan: 0)
        let loud = try render(0.2)
        XCTAssertEqual(try rms(quiet, channel: 0) / rms(loud, channel: 0), 0.25, accuracy: 0.06)
    }

    func testStereoClipsUseStereoVoicesAndPitchUsesSpatialVoices() throws {
        let n = 24000
        let stereo = LoomAudioClip.stereo(name: "st", left: (0..<n).map { Float(sin(Double($0) * 0.05)) * 0.5 }, right: [Float](repeating: 0, count: n))
        session.play(stereo)
        XCTAssertFalse(session.voices[0].spatial)
        let b = try render(0.2)
        XCTAssertGreaterThan(try rms(b, channel: 0), 0.1)
        XCTAssertLessThan(try rms(b, channel: 1), 0.01)
        session.play(stereo, pitch: 2)
        XCTAssertTrue(try XCTUnwrap(session.voices.last).spatial)
        XCTAssertEqual(try XCTUnwrap(session.voices.last).ends - engine.now, 0.5 / 2 + 0.05, accuracy: 0.01)
    }

    func testPitchShortensOneShot() throws {
        let clip = tone(0.4)
        session.play(clip, pitch: 2)
        _ = try render(0.15)
        XCTAssertEqual(session.activeVoices, 1)
        _ = try render(0.15)
        session.reapIdle()
        XCTAssertEqual(session.activeVoices, 0)
        let quiet = try render(0.1)
        XCTAssertLessThan(try rms(quiet, channel: 0), 0.001)
    }

    func testLoopKeepsPlayingAndStopFades() throws {
        let clip = tone(0.05)
        session.play(clip, key: "engine", loop: true)
        _ = try render(0.3)
        let b = try render(0.1)
        XCTAssertGreaterThan(try rms(b, channel: 0), 0.05)
        XCTAssertTrue(session.isPlaying("engine"))
        session.stop(key: "engine", fade: 0.1)
        XCTAssertTrue(session.needsUpdates)
        for _ in 0..<12 { _ = try render(0.01) }
        XCTAssertFalse(session.isPlaying("engine"))
        let after = try render(0.05)
        XCTAssertLessThan(try rms(after, channel: 0), 0.001)
    }

    func testSetChangesLoopVolume() throws {
        session.play(tone(0.05), key: "hum", volume: 1, loop: true)
        let a = try render(0.1)
        session.set(key: "hum", volume: 0.5, pitch: nil)
        _ = try render(0.02)
        let b = try render(0.1)
        XCTAssertEqual(try rms(b, channel: 0) / rms(a, channel: 0), 0.5, accuracy: 0.08)
    }

    func testMusicCrossfade() throws {
        let a = LoomAudioClip.mono(name: "a", samples: [Float](repeating: 0.25, count: 48000))
        let b = LoomAudioClip.mono(name: "b", samples: [Float](repeating: 0.25, count: 48000))
        session.playMusic(a, fade: 0)
        XCTAssertEqual(session.musicVolumes, [1, 0])
        XCTAssertEqual(session.currentMusic, "a")
        session.playMusic(a, fade: 1)
        XCTAssertNil(session.musicFade)
        session.playMusic(b, fade: 1)
        XCTAssertEqual(session.currentMusic, "b")
        _ = try render(0.5)
        let mid = session.musicVolumes
        XCTAssertEqual(mid[0], 0.5, accuracy: 0.06)
        XCTAssertEqual(mid[1], 0.5, accuracy: 0.06)
        _ = try render(0.6)
        XCTAssertEqual(session.musicVolumes, [0, 1])
        XCTAssertFalse(session.decks[0].active)
        let out = try render(0.1)
        XCTAssertGreaterThan(try rms(out, channel: 0), 0.1)
        session.stopMusic(fade: 0.2)
        _ = try render(0.1)
        _ = try render(0.15)
        XCTAssertEqual(session.currentMusic, "")
        XCTAssertEqual(session.musicVolumes, [0, 0])
    }

    func testMusicDisallowedWhenSettingsForbid() {
        var s = session.settings
        s.allowsMusic = false
        session.update(settings: s)
        session.playMusic(tone(1), fade: 0)
        XCTAssertEqual(session.currentMusic, "")
    }

    func testPauseHoldsVoicesAndShiftsTheirEnd() throws {
        session.play(tone(0.3))
        _ = try render(0.1)
        let ends = session.voices[0].ends
        session.setGamePaused(true)
        XCTAssertTrue(session.paused)
        let silent = try render(0.5)
        XCTAssertLessThan(try rms(silent, channel: 0), 0.001)
        XCTAssertEqual(session.activeVoices, 1)
        session.setGamePaused(false)
        XCTAssertEqual(session.voices[0].ends, ends + 0.5, accuracy: 0.02)
        let resumed = try render(0.1)
        XCTAssertGreaterThan(try rms(resumed, channel: 0), 0.05)
        session.setUserPaused(true)
        session.setHidden(true)
        session.setUserPaused(false)
        XCTAssertTrue(session.paused)
        session.setHidden(false)
        XCTAssertFalse(session.paused)
    }

    func testPositional2DPansAndAttenuates() throws {
        var s = session.settings
        s.range = 400
        session.update(settings: s)
        session.setListener2D(SIMD3(200, 200, 0))
        session.play(tone(1), at: SIMD3(380, 200, 0))
        let v = session.voices[0]
        let right = try render(0.2)
        XCTAssertGreaterThan(try rms(right, channel: 1), try rms(right, channel: 0) * 3)
        XCTAssertLessThan(v.player.volume, 1)
        session.stopAll(fade: 0)
        session.play(tone(1, freq: 300), at: SIMD3(200, 200, 0))
        XCTAssertEqual(try XCTUnwrap(session.voices.first { $0.active }).player.volume, 1, accuracy: 0.001)
        session.stopAll(fade: 0)
        session.play(tone(1, freq: 301), at: SIMD3(900, 200, 0))
        XCTAssertEqual(try XCTUnwrap(session.voices.first { $0.active }).player.volume, 0, accuracy: 0.001)
    }

    func testPositionalFollowsElementEveryUpdate() {
        final class Box {}
        let box = Box()
        var where_ = SIMD3<Float>(0, 0, 0)
        session.position = { _ in where_ }
        var s = session.settings
        s.range = 200
        session.update(settings: s)
        session.setListener2D(.zero)
        session.play(tone(1), key: "f", loop: true, element: box)
        XCTAssertTrue(session.needsUpdates)
        XCTAssertEqual(session.voices[0].player.volume, 1, accuracy: 0.001)
        where_ = SIMD3(150, 0, 0)
        session.update()
        XCTAssertLessThan(session.voices[0].player.volume, 0.3)
    }

    func testSpatial3DListener() throws {
        session.setListener3D(LoomAudioListener(position: .zero, forward: SIMD3(0, 0, -1), up: SIMD3(0, 1, 0)))
        session.play(tone(1), at: SIMD3(4, 0, 0), spatial3D: true)
        XCTAssertTrue(session.voices[0].is3D)
        XCTAssertNotNil(session.environment)
        let b = try render(0.2)
        XCTAssertGreaterThan(try rms(b, channel: 1), try rms(b, channel: 0) * 2)
        session.stopAll(fade: 0)
        session.play(tone(1), at: SIMD3(0, 0, -1), spatial3D: true)
        let near = try rms(try render(0.2), channel: 0)
        session.stopAll(fade: 0)
        session.play(tone(1), at: SIMD3(0, 0, -20), spatial3D: true)
        let far = try rms(try render(0.2), channel: 0)
        XCTAssertGreaterThan(far, 0)
        XCTAssertLessThan(far, near * 0.6)
        session.stopAll(fade: 0)
        session.setListener3D(LoomAudioListener(position: .zero, forward: SIMD3(0, 0, 1), up: SIMD3(0, 1, 0)))
        session.play(tone(1), at: SIMD3(4, 0, 0), spatial3D: true)
        let turned = try render(0.2)
        XCTAssertGreaterThan(try rms(turned, channel: 0), try rms(turned, channel: 1) * 2)
    }

    func testMoving2DEngineLoopDoesNotClick() throws {
        try checkMovingEngineLoop(spatial3D: false)
    }

    func testMoving3DEngineLoopDoesNotClick() throws {
        try checkMovingEngineLoop(spatial3D: true)
    }

    private func checkMovingEngineLoop(spatial3D: Bool) throws {
        final class Emitter {}
        let emitter = Emitter()
        let clip = try XCTUnwrap(LoomAudioSynth.make("builtin:engine"))
        var settings = session.settings
        settings.range = spatial3D ? 30 : 600
        session.update(settings: settings)
        if spatial3D {
            let eye = SIMD3<Float>(0, 6, 12)
            session.setListener3D(.init(position: eye, forward: simd_normalize(-eye), up: SIMD3(0, 1, 0)))
        }
        var source = SIMD3<Float>.zero
        session.position = { _ in source }
        func moveSource(frame: Int) {
            let time = Float(frame) / 60
            if spatial3D {
                let angle = time * 40 * .pi / 180
                source = SIMD3(5 * cos(angle), 0.4, -5 * sin(angle))
            } else {
                let angle = time * 2 * .pi / 3
                source = SIMD3(205 * cos(angle), 115 * sin(angle), 0)
            }
        }
        moveSource(frame: 0)
        XCTAssertTrue(session.play(clip, volume: spatial3D ? 0.8 : 0.6, pitch: spatial3D ? 1.1 : 1.4,
                                   loop: true, element: emitter, spatial3D: spatial3D))

        let framesPerUpdate = Int(LoomAudioEngine.sampleRate) / 60
        var previous = SIMD2<Float>.zero
        var peak: Float = 0
        var largestJump: Float = 0
        for frame in 0..<(9 * 60) {
            moveSource(frame: frame)
            session.update()
            let buffer = try XCTUnwrap(engine.render(frames: framesPerUpdate))
            XCTAssertEqual(Int(buffer.frameLength), framesPerUpdate)
            let channels = try unsafe XCTUnwrap(buffer.floatChannelData)
            for index in 0..<Int(buffer.frameLength) {
                let sample = unsafe SIMD2(channels[0][index], channels[1][index])
                if frame >= 15 {
                    let jump = sample - previous
                    largestJump = max(largestJump, abs(jump.x), abs(jump.y))
                    peak = max(peak, abs(sample.x), abs(sample.y))
                }
                previous = sample
            }
        }
        XCTAssertGreaterThan(peak, 0.01)
        XCTAssertLessThan(largestJump, 0.02)
    }

    func settledBlocks() -> Int {
        var last = Int.max
        for _ in 0..<40 {
            Thread.sleep(forTimeInterval: 0.1)
            var stats = malloc_statistics_t()
            unsafe malloc_zone_statistics(nil, &stats)
            let now = Int(stats.blocks_in_use)
            if now >= last - 2 { return min(now, last) }
            last = now
        }
        return last
    }

    func testUpdateIsAllocationFree() {
        final class Box {}
        let boxes = (0..<16).map { _ in Box() }
        var t: Float = 0
        session.position = { _ in SIMD3(t, 0, 0) }
        var s = session.settings
        s.range = 500
        session.update(settings: s)
        for (i, b) in boxes.enumerated() { session.play(tone(1, freq: 200 + Double(i) * 10), key: "k\(i)", loop: true, limit: 16, element: b) }
        session.playMusic(tone(1, freq: 100), fade: 0)
        session.playMusic(tone(1, freq: 120), fade: 100)
        for i in 0..<4000 {
            t = Float(i % 400)
            autoreleasepool {
                session.update()
                engine.pump(frames: 256)
            }
        }
        // The block count is process-wide: in a full package run, work left by earlier suites (renderers, timers,
        // caches) can grow it during one window. Growth caused by update shows in every window, so take the smallest.
        var growth = Int.max
        for _ in 0..<3 {
            let before = settledBlocks()
            for i in 0..<8000 {
                t = Float(i % 400)
                autoreleasepool {
                    session.update()
                    engine.pump(frames: 256)
                }
            }
            growth = min(growth, settledBlocks() - before)
        }
        XCTAssertLessThanOrEqual(growth, 256)
        XCTAssertLessThan(session.stats.lastUpdateMicros, 2000)
    }

    func testSessionsAddedWhileRunningReachTheOutput() throws {
        session.play(tone(1), pan: -1)
        _ = try render(0.05)
        XCTAssertTrue(engine.isRunning)
        let second = LoomAudioSession(engine: engine)
        second.playMusic(tone(1, freq: 330), fade: 0)
        let third = LoomAudioSession(engine: engine)
        third.play(tone(1, freq: 550), pitch: 1.5)
        session.stopAll(fade: 0)
        let both = try XCTUnwrap(engine.render(frames: 9600))
        XCTAssertGreaterThan(try rms(both, channel: 1, from: 2400), 0.1)
        second.close()
        third.close()
        let quiet = try XCTUnwrap(engine.render(frames: 4800))
        XCTAssertLessThan(try rms(quiet, channel: 1, from: 2400), 0.001)
        let fourth = LoomAudioSession(engine: engine)
        fourth.play(tone(1, freq: 700))
        let again = try XCTUnwrap(engine.render(frames: 4800))
        XCTAssertGreaterThan(try rms(again, channel: 1, from: 2400), 0.1)
        XCTAssertTrue([second.mainBus, third.mainBus].contains(fourth.mainBus))
        fourth.close()
    }

    func testClipResamplesToEngineRate() throws {
        let frames = 22050
        let payload = LoomAudioPayload(sampleRate: 22050, channels: 2, frames: frames, samples: [Float](repeating: 0.1, count: frames * 2))
        let clip = try LoomAudioClip(name: "r", payload: payload)
        XCTAssertEqual(clip.channels, 2)
        XCTAssertEqual(Double(clip.frames), 48000, accuracy: 200)
        XCTAssertEqual(clip.duration, 1, accuracy: 0.01)
        XCTAssertEqual(clip.sourceRate, 22050)
        XCTAssertEqual(clip.ownedByteCost, frames * 2 * 4)
        session.play(clip, pitch: 1.5)
        XCTAssertTrue(session.voices[0].spatial)
        let out = try render(0.4)
        XCTAssertEqual(try rms(out, channel: 0, from: 4800, to: 14400), 0.1 * 0.7071, accuracy: 0.03)
    }

    func testBuiltinsSynthesizeDeterministically() throws {
        for name in LoomAudioSynth.names {
            let full = "builtin:" + name
            if LoomAudioSynth.isLarge(full) { continue }
            let a = try XCTUnwrap(LoomAudioSynth.make(full))
            let b = try XCTUnwrap(LoomAudioSynth.make(full))
            XCTAssertGreaterThan(a.frames, 1000, name)
            XCTAssertGreaterThan(a.peak(), 0.05, name)
            XCTAssertLessThanOrEqual(a.peak(), 1.5, name)
            XCTAssertEqual(a.samples(channel: 0)[a.frames / 3], b.samples(channel: 0)[b.frames / 3], name)
        }
        XCTAssertNil(LoomAudioSynth.make("builtin:nope"))
        XCTAssertNil(LoomAudioSynth.make("coin"))
        let music = try XCTUnwrap(LoomAudioSynth.make("builtin:music1"))
        XCTAssertEqual(music.channels, 2)
        XCTAssertEqual(music.duration, 8, accuracy: 0.01)
    }
}
