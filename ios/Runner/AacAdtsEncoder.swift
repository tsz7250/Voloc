import AVFoundation
import Foundation

/// Streams PCM16 mono 16 kHz into an AAC-ADTS file via AVAudioConverter.
/// ADTS framing keeps the file byte-appendable across recording sessions —
/// one file per conversation; resumed sessions append frames with identical
/// headers (fixed sample rate / channels).
@objc final class AacAdtsEncoder: NSObject {
  private var converter: AVAudioConverter?
  private var compressed: AVAudioCompressedBuffer?
  private var handle: FileHandle?
  private var carry: UInt8?

  private let inputFormat = AVAudioFormat(
    commonFormat: .pcmFormatInt16,
    sampleRate: 16000,
    channels: 1,
    interleaved: true)!

  private enum Err: Error { case setup, convert(String) }

  func begin(path: String) throws {
    finish()
    guard let outputFormat = AVAudioFormat(settings: [
      AVFormatIDKey: kAudioFormatMPEG4AAC,
      AVSampleRateKey: 16000,
      AVNumberOfChannelsKey: 1,
    ]), let c = AVAudioConverter(from: inputFormat, to: outputFormat) else {
      throw Err.setup
    }
    c.bitRate = 48000
    let maxPacketSize = max(c.maximumOutputPacketSize, 1024)
    let out = AVAudioCompressedBuffer(
      format: outputFormat,
      packetCapacity: 16,
      maximumPacketSize: maxPacketSize)
    if !FileManager.default.fileExists(atPath: path) {
      FileManager.default.createFile(atPath: path, contents: nil)
    }
    guard let h = FileHandle(forWritingAtPath: path) else { throw Err.setup }
    h.seekToEndOfFile()  // resumed sessions append
    converter = c
    compressed = out
    handle = h
    carry = nil
  }

  func encode(pcm: Data) throws {
    guard let c = converter, let out = compressed, let h = handle else { return }
    var bytes: Data
    if let b = carry {
      bytes = Data([b])
      bytes.append(pcm)
      carry = nil
    } else {
      bytes = pcm
    }
    if bytes.count & 1 == 1 {
      carry = bytes.removeLast()
    }
    guard !bytes.isEmpty else { return }
    try drain(c, output: out, handle: h, pcm: bytes, flushing: false)
  }

  func finish() {
    if let c = converter, let out = compressed, let h = handle {
      try? drain(c, output: out, handle: h, pcm: Data(), flushing: true)
    }
    converter = nil
    compressed = nil
    try? handle?.close()
    handle = nil
    carry = nil
  }

  /// Feed [pcm] to the converter and append every produced AAC packet,
  /// ADTS-framed, to the file.
  private func drain(
    _ c: AVAudioConverter,
    output: AVAudioCompressedBuffer,
    handle: FileHandle,
    pcm: Data,
    flushing: Bool
  ) throws {
    let totalFrames = pcm.count / 2
    var frameOffset = 0
    while true {
      output.packetCount = 0
      output.byteLength = 0
      var error: NSError?
      let status = c.convert(to: output, error: &error) { inNumPackets, outStatus in
        let remaining = totalFrames - frameOffset
        guard remaining > 0 else {
          outStatus.pointee = flushing ? .endOfStream : .noDataNow
          return nil
        }
        let count = inNumPackets > 0 ? min(remaining, Int(inNumPackets)) : remaining
        guard let buf = AVAudioPCMBuffer(
          pcmFormat: self.inputFormat,
          frameCapacity: AVAudioFrameCount(count)),
          let dst = buf.int16ChannelData?[0]
        else {
          outStatus.pointee = .noDataNow
          return nil
        }
        let byteStart = frameOffset * 2
        let byteCount = count * 2
        pcm.withUnsafeBytes { raw in
          if let base = raw.baseAddress {
            memcpy(dst, base.advanced(by: byteStart), byteCount)
          }
        }
        buf.frameLength = AVAudioFrameCount(count)
        frameOffset += count
        outStatus.pointee = .haveData
        return buf
      }
      if status == .error {
        throw Err.convert(error?.localizedDescription ?? "AAC conversion failed")
      }
      if output.packetCount > 0, let descs = output.packetDescriptions {
        for i in 0..<Int(output.packetCount) {
          let d = descs[i]
          let size = Int(d.mDataByteSize)
          guard size > 0 else { continue }
          let start = Int(d.mStartOffset)
          try handle.write(contentsOf: adtsHeader(size: size))
          try handle.write(contentsOf: Data(bytes: output.data.advanced(by: start), count: size))
        }
      }
      if status != .haveData || (output.packetCount == 0 && frameOffset >= totalFrames) {
        break
      }
    }
  }

  /// 7-byte ADTS header for one raw AAC frame of [size] bytes
  /// (MPEG-4, AAC-LC, 16 kHz = frequency index 8, mono, VBR fullness).
  private func adtsHeader(size: Int) -> Data {
    let frameLen = size + 7
    let h: [UInt8] = [
      0xFF,
      0xF1,  // MPEG-4, layer 0, no CRC
      UInt8((1 << 6) | (8 << 2)),  // profile LC, 16 kHz, channel high bit
      UInt8(0x40 | ((frameLen >> 11) & 0x03)),
      UInt8((frameLen >> 3) & 0xFF),
      UInt8(((frameLen & 0x07) << 5) | 0x1F),  // fullness 0x7FF high bits
      0xFC,  // fullness low bits, one frame per ADTS packet
    ]
    return Data(h)
  }
}
