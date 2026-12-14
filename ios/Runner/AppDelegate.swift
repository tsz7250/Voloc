import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let audioEncoder = AacAdtsEncoder()
  private let voiceRecorder = VoiceProcessingRecorder()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "VolocVoiceCapture") {
      voiceRecorder.register(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "VolocAudioEncoder") {
      FlutterMethodChannel(
        name: "voloc/audio_encoder",
        binaryMessenger: registrar.messenger()
      ).setMethodCallHandler { [weak self] call, result in
        guard let self = self else {
          result(FlutterError(code: "encode", message: "Encoder deallocated", details: nil))
          return
        }
        switch call.method {
        case "begin":
          do {
            let path = (call.arguments as? [String: Any])?["path"] as? String ?? ""
            try self.audioEncoder.begin(path: path)
            result(nil)
          } catch {
            result(FlutterError(code: "encode", message: "\(error)", details: nil))
          }
        case "encode":
          do {
            let pcm = (call.arguments as? FlutterStandardTypedData)?.data ?? Data()
            try self.audioEncoder.encode(pcm: pcm)
            result(nil)
          } catch {
            result(FlutterError(code: "encode", message: "\(error)", details: nil))
          }
        case "finish":
          self.audioEncoder.finish()
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }
}
