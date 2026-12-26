// Writes DynamicNotch/Resources/TimerDone.caf: a synthesized bell in the manner of
// the Apple Watch timer. No recorded audio is used.
// usage: swift scripts/make-timer-sound.swift
import AVFoundation

let rate = 44_100.0, length = 2.4
// Frequency in Hz, level, decay time in seconds.
let partials: [(Double, Double, Double)] = [(1579.1, 0.70, 0.279), (4306.8, 0.255, 0.23), (8343, 0.03, 0.16)]

guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate * length)),
      let samples = buffer.floatChannelData?[0] else { fatalError("no audio buffer") }
buffer.frameLength = buffer.frameCapacity
let count = Int(buffer.frameLength)
for index in 0..<count {
    let time = Double(index) / rate
    var value = partials.reduce(0) { $0 + $1.1 * exp(-time / $1.2) * sin(2 * .pi * $1.0 * time) }
    // The clapper: a click of about a millisecond.
    value += 0.35 * exp(-time / 0.0006) * sin(2 * .pi * 5200 * time)
    let fadeOut = min(1, Double(count - index) / (rate * 0.05))
    samples[index] = Float(value * 0.8 * fadeOut)
}
let url = URL(filePath: "DynamicNotch/Resources/TimerDone.caf")
let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false])
try file.write(from: buffer)
print("wrote", url.lastPathComponent)
