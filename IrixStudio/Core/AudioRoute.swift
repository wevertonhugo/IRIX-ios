import AVFoundation

/// Para onde vai o som. Sem isto, depois de usar a câmera ou o microfone a sessão ficava em "gravar e tocar" sem
/// permitir fone Bluetooth de música (A2DP), e o vídeo tocava no alto-falante do iPhone mesmo com o fone conectado.
enum AudioRoute {
    /// tocar vídeos e músicas: segue o fone (com fio, AirPods, Bluetooth) quando conectado
    static func playback() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .moviePlayback, options: [])
        try? s.setActive(true)
    }

    /// gravar com a câmera: microfone do iPhone (melhor que o do fone Bluetooth) e o som de volta no fone, se houver
    static func record() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker, .allowBluetoothA2DP, .allowAirPlay])
        try? s.setActive(true)
    }

    /// ditado por voz: aceita o microfone do fone e devolve o som para ele
    static func dictation() throws {
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP])
        try s.setActive(true, options: .notifyOthersOnDeactivation)
    }

    /// o fone foi conectado ou desconectado: se não estiver gravando, volta para o modo de tocar
    static func watch() {
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { n in
            let reason = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init) ?? .unknown
            guard reason == .newDeviceAvailable || reason == .oldDeviceUnavailable else { return }
            if AVAudioSession.sharedInstance().category != .playAndRecord { playback() }
        }
    }
}
