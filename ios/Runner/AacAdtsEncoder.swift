import AVFoundation
import Foundation

/// Streams PCM16 mono 16 kHz into an AAC-ADTS file via AudioConverter.
/// ADTS framing keeps the file byte-appendable across recording sessions —
/// one file per conversation; resumed sessions append frames with identical
/// headers (fixed sample rate / channels).
@objc final class AacAdtsEncoder: NSObject {
  private var converter: AudioConverterRef?
  private var handle: FileHandle?
  private var pending = Data()
  private var pendingOffset = 0
  private var flushing = false
  private var output = [UInt8](repeating: 0, count: 8192)
  private var packetDescs = [AudioStreamPacketDescription](
    repeating: AudioStreamPacketDescription(), count: 16)

  private enum Err: Error { case convert(OSStatus) }
  /// Custom sentinel returned by [inputCallback] when the current PCM chunk is
  /// exhausted mid-stream (not flushing), so AudioConverter pauses instead of
  /// treating 0 packets + noErr as end-of-stream.
  private static let noMoreDataErr: OSStatus = 1986619748 // 'vned'

  func begin(path: String) throws {
    var src = AudioStreamBasicDescription(
      mSampleRate: 16000, mFormatID: kAudioFormatLinearPCM,
      mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
      mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2,
      mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
    var dst = AudioStreamBasicDescription(
      mSampleRate: 16000, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0,
      mBytesPerPacket: 0, mFramesPerPacket: 0, mBytesPerFrame: 0,
      mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0)
    var ref: AudioConverterRef?
    let status = AudioConverterNew(&src, &dst, &ref)
    guard status == noErr, let c = ref else { throw Err.convert(status) }
    converter = c
    var bitrate: UInt32 = 48000
    AudioConverterSetProperty(
      c, kAudioConverterEncodeBitRate,
      UInt32(MemoryLayout<UInt32>.size), &bitrate)
    if !FileManager.default.fileExists(atPath: path) {
      FileManager.default.createFile(atPath: path, contents: nil)
    }
    handle = FileHandle(forWritingAtPath: path)
    handle?.seekToEndOfFile()  // resumed sessions append
    pending = Data()
    pendingOffset = 0
    flushing = false
  }

  func encode(pcm: Data) throws {
    guard let c = converter, handle != nil else { return }
    flushing = false
    pending = pcm
    pendingOffset = 0
    try drain(c)
  }

  func finish() {
    guard let c = converter else { return }
    flushing = true
    if handle != nil { try? drain(c) }
    AudioConverterDispose(c)
    converter = nil
    try? handle?.close()
    handle = nil
    pending = Data()
  }

  /// Feed [pending] to the converter and append every produced AAC packet,
  /// ADTS-framed, to the file.
  private func drain(_ c: AudioConverterRef) throws {
    guard let handle = handle else { return }
    while true {
      var produced: UInt32 = UInt32(packetDescs.count)
      var status: OSStatus = noErr
      output.withUnsafeMutableBytes { (ptr: UnsafeMutableRawBufferPointer) in
        var abl = AudioBufferList()
        abl.mNumberBuffers = 1
        abl.mBuffers[0].mNumberChannels = 1
        abl.mBuffers[0].mDataByteSize = UInt32(output.count)
        abl.mBuffers[0].mData = ptr.baseAddress
        withUnsafeMutablePointer(to: &abl) { ablp in
          packetDescs.withUnsafeMutableBufferPointer { descs in
            var descPtr: UnsafeMutablePointer<AudioStreamPacketDescription>? =
              descs.baseAddress
            status = AudioConverterFillComplexBuffer(
              c, AacAdtsEncoder.inputCallback,
              Unmanaged.passUnretained(self).toOpaque(),
              &produced, ablp, &descPtr)
          }
        }
      }
      if status != noErr && status != AacAdtsEncoder.noMoreDataErr {
        throw Err.convert(status)
      }
      if produced > 0 {
        for i in 0..<Int(produced) {
          let d = packetDescs[i]
          let size = Int(d.mDataByteSize)
          guard size > 0 else { continue }
          let start = Int(d.mStartOffset)
          handle.write(adtsHeader(size: size))
          handle.write(Data(output[start..<(start + size)]))
        }
      }
      if status == AacAdtsEncoder.noMoreDataErr || produced == 0 { break }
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

  private static let inputCallback:
    AudioConverterInputProcedure = {
      refCon, ioNumberDataPackets, ioData, _ in
      guard let refCon = refCon else {
        ioNumberDataPackets.pointee = 0
        return noErr
      }
      let encoder = Unmanaged<AacAdtsEncoder>.fromOpaque(refCon)
        .takeUnretainedValue()
      let available = encoder.pending.count - encoder.pendingOffset
      if available == 0 {
        ioNumberDataPackets.pointee = 0
        return encoder.flushing ? noErr : AacAdtsEncoder.noMoreDataErr
      }
      let capacity = Int(ioData.pointee.mBuffers[0].mDataByteSize)
      let n = min(available, capacity)
      if let dst = ioData.pointee.mBuffers[0].mData {
        encoder.pending.copyBytes(
          to: dst.assumingMemoryBound(to: UInt8.self),
          from: encoder.pendingOffset..<(encoder.pendingOffset + n))
      }
      ioData.pointee.mBuffers[0].mDataByteSize = UInt32(n)
      ioNumberDataPackets.pointee = UInt32(n / 2)  // 1 packet = 1 frame = 2 bytes
      encoder.pendingOffset += n
      return noErr
    }
}
