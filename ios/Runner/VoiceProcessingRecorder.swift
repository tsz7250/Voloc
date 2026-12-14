import AVFoundation
import Flutter

/// Both experiments share session settings, resampling and PCM delivery.
final class VoiceProcessingRecorder: NSObject, FlutterStreamHandler {
  private var engine: AVAudioEngine?
  private var converter: AVAudioConverter?
  private var sink: FlutterEventSink?
  private var observers: [NSObjectProtocol] = []
  private let processing = DispatchQueue(label: "voloc.voice_capture.convert")
  private let outputFormat = AVAudioFormat(commonFormat: .pcmFormatInt16,
    sampleRate: 16000, channels: 1, interleaved: true)!

  func register(messenger: FlutterBinaryMessenger) {
    FlutterEventChannel(name: "voloc/voice_capture/pcm", binaryMessenger: messenger)
      .setStreamHandler(self)
    FlutterMethodChannel(name: "voloc/voice_capture", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard call.method == "stop" else { result(FlutterMethodNotImplemented); return }
        self?.stop(result: result)
      }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    guard sink == nil else { return FlutterError(code: "busy", message: "Capture already active", details: nil) }
    sink = events
    do {
      let session = AVAudioSession.sharedInstance()
      guard session.recordPermission == .granted else {
        throw NSError(domain: "VoiceCapture", code: 1,
          userInfo: [NSLocalizedDescriptionKey: "Microphone permission required"])
      }
      try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
      try session.setPreferredSampleRate(16000)
      try session.setActive(true)
      let audioEngine = AVAudioEngine()
      engine = audioEngine
      let input = audioEngine.inputNode
      let enabled = (arguments as? [String: Any])?["voiceProcessing"] as? Bool ?? false
      if input.isVoiceProcessingEnabled != enabled {
        try input.setVoiceProcessingEnabled(enabled)
      }
      guard input.isVoiceProcessingEnabled == enabled else {
        throw NSError(domain: "VoiceCapture", code: 3,
          userInfo: [NSLocalizedDescriptionKey: "Requested voice processing mode unavailable"])
      }
      let format = input.outputFormat(forBus: 0)
      guard format.sampleRate > 0, format.channelCount > 0,
            let conversion = AVAudioConverter(from: format, to: outputFormat) else {
        throw NSError(domain: "VoiceCapture", code: 2,
          userInfo: [NSLocalizedDescriptionKey: "Unsupported microphone format"])
      }
      converter = conversion
      input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
        guard let self = self,
              buffer.frameLength > 0,
              let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { return }
        copy.frameLength = buffer.frameLength
        let source = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        let target = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for i in source.indices {
          guard let src = source[i].mData, let dst = target[i].mData else { return }
          memcpy(dst, src, Int(source[i].mDataByteSize))
        }
        self.processing.async { self.convert(copy, using: conversion, events: events) }
      }
      audioEngine.prepare()
      try audioEngine.start()
      for name in [AVAudioSession.interruptionNotification, AVAudioSession.routeChangeNotification,
                   AVAudioSession.mediaServicesWereResetNotification] {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
          [weak self] notification in
          // End safely; restarting could silently change the experiment's input route.
          if notification.name == AVAudioSession.interruptionNotification,
             (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) != AVAudioSession.InterruptionType.began.rawValue { return }
          if notification.name == AVAudioSession.routeChangeNotification,
             let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
             let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
             reason == .categoryChange || reason == .override || reason == .routeConfigurationChange { return }
          self?.stop(error: "Audio interruption or route change")
        })
      }
      events(["ready": true, "voiceProcessing": input.isVoiceProcessingEnabled,
              "inputRate": format.sampleRate])
      return nil
    } catch {
      // A tap may not have been installed yet; reset the engine instead of removing it.
      engine?.stop()
      engine = nil
      converter = nil
      sink = nil
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
      return FlutterError(code: "capture", message: error.localizedDescription, details: nil)
    }
  }

  private func convert(_ input: AVAudioPCMBuffer?, using converter: AVAudioConverter,
                       events: @escaping FlutterEventSink) {
    var supplied = false
    repeat {
      let capacity = AVAudioFrameCount(ceil(Double(input?.frameLength ?? 1024)
        * 16000 / converter.inputFormat.sampleRate)) + 1024
      guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return }
      var error: NSError?
      let status = converter.convert(to: output, error: &error) { _, state in
        if let input = input, !supplied {
          supplied = true
          state.pointee = .haveData
          return input
        }
        state.pointee = input == nil ? .endOfStream : .noDataNow
        return nil
      }
      if status == .error {
        DispatchQueue.main.async { [weak self] in self?.stop(error: error?.localizedDescription ?? "PCM conversion failed") }
        return
      }
      if output.frameLength > 0, let data = output.int16ChannelData {
        let bytes = Data(bytes: data[0], count: Int(output.frameLength) * 2)
        DispatchQueue.main.async { events(FlutterStandardTypedData(bytes: bytes)) }
      }
      if status != .haveData { break }
    } while true
  }

  private func stop(error: String? = nil, result: FlutterResult? = nil) {
    guard let audioEngine = engine, let events = sink else { result?(nil); return }
    engine = nil
    observers.forEach { NotificationCenter.default.removeObserver($0) }
    observers.removeAll()
    audioEngine.stop()
    audioEngine.inputNode.removeTap(onBus: 0)
    let conversion = converter
    converter = nil
    processing.async {
      if let conversion = conversion { self.convert(nil, using: conversion, events: events) }
      DispatchQueue.main.async {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        if let error = error { events(FlutterError(code: "capture", message: error, details: nil)) }
        events(FlutterEndOfEventStream)
        self.sink = nil
        result?(nil)
      }
    }
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    stop()
    return nil
  }
}
