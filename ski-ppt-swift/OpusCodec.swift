import AVFoundation
import Opus

final class OpusCodec {

    static let shared = OpusCodec()

    private let encoder: Opus.Encoder
    private let decoder: Opus.Decoder

    private init() {
        // 48 kHz, mono — perfect for voice
        let format = AVAudioFormat(
            standardFormatWithSampleRate: 48_000,
            channels: 1
        )!

        do {
            encoder = try Opus.Encoder(format: format, application: .voip)
            decoder = try Opus.Decoder(format: format, application: .voip)
        } catch {
            fatalError("Failed to init Opus encoder/decoder: \(error)")
        }
    }

    /// Encode a PCM buffer into an Opus packet.
    func encode(_ buffer: AVAudioPCMBuffer) -> Data? {
        do {
            // Max size; we'll trim to the actual encoded length
            var out = Data(count: Int(buffer.frameLength) * MemoryLayout<Float32>.size)
            let actualBytes = try encoder.encode(buffer, to: &out)

            // trim trailing unused bytes
            out.removeSubrange(actualBytes..<out.count)
            return out
        } catch {
            print("❌ Opus encode failed: \(error)")
            return nil
        }
    }

    /// Decode an Opus packet into a PCM buffer.
    func decode(_ packet: Data) -> AVAudioPCMBuffer? {
        do {
            let buffer = try decoder.decode(packet)
            return buffer
        } catch {
            print("❌ Opus decode failed: \(error)")
            return nil
        }
    }
}
