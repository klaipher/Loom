import LoomSupport
import AVFoundation

enum LoomAudioBufferWriter {
    static func store(_ samples: [Float], count: Int, into buffer: AVAudioPCMBuffer, channel: Int, offset: Int = 0) {
        guard let data = unsafe buffer.floatChannelData, channel >= 0, channel < Int(buffer.format.channelCount),
              count >= 0, offset >= 0, count <= samples.count, offset <= Int(buffer.frameCapacity) - count else { return }
        let out = unsafe data[channel]
        for index in 0..<count { unsafe out[offset + index] = samples[index] }
    }
}

final class LoomAudioStream {
    static let chunkFrames: AVAudioFrameCount = 4096
    static let slots = 3
    static let queue = DispatchQueue(label: "loom.audio.stream", qos: .userInteractive)

    let player: AVAudioPlayerNode
    let format: AVAudioFormat
    let offline: Bool
    private var ring: [AVAudioPCMBuffer] = []
    private var slotEnds: [AVAudioFramePosition] = []
    private var scheduledEnd: AVAudioFramePosition = 0
    private var generation = 0
    private var refills: [any DispatchSourceUserDataAdd] = []
    private var clip: LoomAudioClip?
    private var loop = false
    private var cursor = 0
    private var ended = true
    private var converter: AVAudioConverter?
    private var input: AVAudioPCMBuffer?
    private var scratch: [Float] = []

    init(player: AVAudioPlayerNode, format: AVAudioFormat, offline: Bool) {
        self.player = player
        self.format = format
        self.offline = offline
    }

    var bufferBytes: Int {
        let ringBytes = ring.reduce(0) { $0 + Int($1.frameCapacity) * Int($1.format.channelCount) * 4 }
        let inputBytes = input.map { Int($0.frameCapacity) * Int($0.format.channelCount) * 4 } ?? 0
        return ringBytes + inputBytes + scratch.count * 4
    }

    private func serial(_ work: () -> Void) {
        if offline { work() } else { Self.queue.sync(execute: work) }
    }

    func start(_ clip: LoomAudioClip, loop: Bool) {
        serial { cancelRefills() }
        player.stop()
        serial {
            prepare(for: clip)
            self.clip = clip
            self.loop = loop
            cursor = 0
            ended = false
            scheduledEnd = 0
            for slot in 0..<ring.count {
                slotEnds[slot] = -1
                if !offline {
                    let ticket = generation
                    let source = DispatchSource.makeUserDataAddSource(queue: Self.queue)
                    source.setEventHandler { [weak self] in self?.consumed(slot, ticket) }
                    refills.append(source)
                    source.resume()
                }
                schedule(slot)
            }
        }
    }

    func stop() {
        serial {
            cancelRefills()
            clip = nil
            ended = true
        }
        player.stop()
    }

    func service() {
        guard offline, !ended, player.isPlaying, let now = player.lastRenderTime, let time = player.playerTime(forNodeTime: now) else { return }
        let played = time.sampleTime
        for slot in 0..<ring.count where slotEnds[slot] >= 0 && slotEnds[slot] <= played {
            slotEnds[slot] = -1
            scheduledEnd = max(scheduledEnd, played)
            schedule(slot)
            if ended { break }
        }
    }

    private func cancelRefills() {
        generation += 1
        for source in refills { source.cancel() }
        refills.removeAll(keepingCapacity: true)
    }

    private func consumed(_ slot: Int, _ ticket: Int) {
        guard ticket == generation, !ended else { return }
        schedule(slot)
    }

    private func prepare(for clip: LoomAudioClip) {
        if ring.isEmpty {
            for _ in 0..<Self.slots {
                if let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: Self.chunkFrames) { ring.append(buffer) }
            }
            slotEnds = [AVAudioFramePosition](repeating: -1, count: ring.count)
        }
        if let converter, let input, Int(saturating: converter.inputFormat.sampleRate) == clip.sourceRate, Int(input.format.channelCount) == clip.channels {
            converter.reset()
            return
        }
        guard let source = AVAudioFormat(standardFormatWithSampleRate: Double(clip.sourceRate), channels: AVAudioChannelCount(clamping: clip.channels)),
              let made = AVAudioConverter(from: source, to: format),
              let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: Self.chunkFrames) else {
            converter = nil
            input = nil
            return
        }
        made.sampleRateConverterQuality = AVAudioQuality.high.rawValue
        made.downmix = clip.channels > Int(format.channelCount)
        converter = made
        input = buffer
        if scratch.count < Int(Self.chunkFrames) { scratch = [Float](repeating: 0, count: Int(Self.chunkFrames)) }
    }

    private func schedule(_ slot: Int) {
        guard slot < ring.count, !ended else { return }
        let buffer = ring[slot]
        guard fill(buffer), buffer.frameLength > 0 else {
            ended = true
            return
        }
        if offline {
            scheduledEnd += AVAudioFramePosition(buffer.frameLength)
            slotEnds[slot] = scheduledEnd
            player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
            return
        }
        // One outstanding buffer per slot. A late callback signals the retired
        // generation's source and never enters the player's mutable state.
        let refill = refills[slot]
        player.scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: .dataConsumed) { _ in
            refill.add(data: 1)
        }
    }

    private func fill(_ out: AVAudioPCMBuffer) -> Bool {
        out.frameLength = 0
        guard let converter, let input else { return false }
        var error: NSError?
        var finished = false
        let status = unsafe converter.convert(to: out, error: &error) { requested, state in
            let n = self.read(into: input, max: Int(requested))
            if n == 0 {
                finished = true
                unsafe state.pointee = .endOfStream
                return nil
            }
            unsafe state.pointee = .haveData
            return input
        }
        if status == .error || status == .endOfStream || finished { ended = true }
        return status != .error && out.frameLength > 0
    }

    private func read(into buffer: AVAudioPCMBuffer, max wanted: Int) -> Int {
        guard let clip, clip.sourceFrames > 0 else { return 0 }
        let capacity = min(Int(buffer.frameCapacity), scratch.count, Swift.max(0, wanted))
        var filled = 0
        var position = cursor
        while filled < capacity {
            if position >= clip.sourceFrames {
                guard loop else { break }
                position = 0
            }
            let n = min(capacity - filled, clip.sourceFrames - position)
            for channel in 0..<clip.channels {
                clip.read(channel: channel, from: position, count: n, into: &scratch, at: 0)
                LoomAudioBufferWriter.store(scratch, count: n, into: buffer, channel: channel, offset: filled)
            }
            filled += n
            position += n
        }
        cursor = position
        buffer.frameLength = AVAudioFrameCount(clamping: filled)
        return filled
    }
}
