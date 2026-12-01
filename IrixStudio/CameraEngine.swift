import Foundation
import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision
import Speech
import UIKit

/// Câmera do teleprompter: cada quadro passa por fundo (desfoque, cor, imagem), enquadramento e filtro
/// antes de ir para a tela e para o arquivo. Ou seja: o vídeo gravado sai exatamente como você vê.
final class CameraEngine: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    struct Look {
        var zoom: CGFloat = 1                 // 1 a 2.5
        var bg = "none"                       // none | blur | color | gradient | image
        var blur: Double = 0.6                // 0 a 1
        var color = CIColor(red: 0.13, green: 0.35, blue: 1)
        var gradient = (CIColor(red: 0.3, green: 1, blue: 0.7), CIColor(red: 0.3, green: 0.85, blue: 1))
        var image: CIImage? = nil
        var filter = "none"
    }

    let session = AVCaptureSession()
    let display = AVSampleBufferDisplayLayer()
    private let videoOut = AVCaptureVideoDataOutput()
    private let audioOut = AVCaptureAudioDataOutput()
    private let queue = DispatchQueue(label: "irix.capture", qos: .userInitiated)
    private let ctx = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private var _look = Look()
    var look: Look { get { lock.lock(); defer { lock.unlock() }; return _look } set { lock.lock(); _look = newValue; lock.unlock() } }

    @Published var ready = false
    @Published var recording = false
    @Published var error: String?
    @Published var finished: URL?
    @Published var front = true
    @Published var level: Double = 0
    @Published var heard: [String] = []

    // gravação
    private var writer: AVAssetWriter?
    private var vIn: AVAssetWriterInput?
    private var aIn: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var started = false
    private var wantRecord = false
    private var outURL: URL?
    private var pool: CVPixelBufferPool?
    private var lastMask: CIImage?
    private var rotator: AVCaptureDevice.RotationCoordinator?
    private var frameN = 0
    private var levelTick = 0

    // rolagem pela voz
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "pt-BR"))
    private var speechReq: SFSpeechAudioBufferRecognitionRequest?
    private var speechTask: SFSpeechRecognitionTask?
    private var voiceOn = false
    private var onDeviceOK = true
    private var gen = 0
    private var failures = 0
    private var taskStart = Date()
    private var lastResult = Date.distantPast
    private var lastLoud = Date.distantPast
    @Published var lastHeardAt = Date.distantPast
    /// palavras do roteiro: ajudam o reconhecimento a acertar exatamente o que você vai ler
    var hints: [String] = []

    func setup() {
        Task {
            let cam = await AVCaptureDevice.requestAccess(for: .video)
            let mic = await AVCaptureDevice.requestAccess(for: .audio)
            guard cam, mic else { await MainActor.run { self.error = "Sem acesso à câmera ou ao microfone. Libere em Ajustes do iPhone → Apps → IRIX." }; return }
            queue.async { self.configure() }
        }
    }

    private func configure() {
        session.beginConfiguration()
        session.sessionPreset = .hd1920x1080
        session.inputs.forEach { session.removeInput($0) }
        if let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: front ? .front : .back), let inp = try? AVCaptureDeviceInput(device: dev), session.canAddInput(inp) {
            session.addInput(inp)
            rotator = AVCaptureDevice.RotationCoordinator(device: dev, previewLayer: nil)
            try? dev.lockForConfiguration(); dev.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30); dev.unlockForConfiguration()
        }
        if let mic = AVCaptureDevice.default(for: .audio), let inp = try? AVCaptureDeviceInput(device: mic), session.canAddInput(inp) { session.addInput(inp) }
        if !session.outputs.contains(videoOut), session.canAddOutput(videoOut) {
            videoOut.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            videoOut.alwaysDiscardsLateVideoFrames = true
            videoOut.setSampleBufferDelegate(self, queue: queue)
            session.addOutput(videoOut)
        }
        if !session.outputs.contains(audioOut), session.canAddOutput(audioOut) {
            audioOut.setSampleBufferDelegate(self, queue: queue)
            session.addOutput(audioOut)
        }
        // os quadros chegam "deitados" do sensor; a rotação é feita aqui no processamento (sempre em pé, como a câmera do iPhone)
        if let c = videoOut.connection(with: .video) {
            if c.isVideoRotationAngleSupported(0) { c.videoRotationAngle = 0 }
            if c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = false }
        }
        session.commitConfiguration()
        if !session.isRunning { session.startRunning() }
        DispatchQueue.main.async { self.ready = true }
    }

    func flip() { front.toggle(); queue.async { self.lastMask = nil; self.pool = nil; self.configure() } }
    func shutdown() { stopVoice(); queue.async { if self.session.isRunning { self.session.stopRunning() } } }

    // MARK: gravação
    func start() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("gravacao_\(UUID().uuidString.prefix(6)).mov")
        queue.async {
            do {
                let w = try AVAssetWriter(outputURL: url, fileType: .mov)
                let vs: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1080, AVVideoHeightKey: 1920,
                                         AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 14_000_000, AVVideoExpectedSourceFrameRateKey: 30]]
                let vi = AVAssetWriterInput(mediaType: .video, outputSettings: vs); vi.expectsMediaDataInRealTime = true
                let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vi, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                                                                                                 kCVPixelBufferWidthKey as String: 1080, kCVPixelBufferHeightKey as String: 1920])
                let ai = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 1, AVSampleRateKey: 48000, AVEncoderBitRateKey: 128_000])
                ai.expectsMediaDataInRealTime = true
                if w.canAdd(vi) { w.add(vi) }
                if w.canAdd(ai) { w.add(ai) }
                self.writer = w; self.vIn = vi; self.aIn = ai; self.adaptor = ad; self.started = false; self.outURL = url
                self.wantRecord = true
                DispatchQueue.main.async { self.recording = true }
            } catch { DispatchQueue.main.async { self.error = "Não consegui começar a gravar: \(error.localizedDescription)" } }
        }
    }

    func stop() {
        queue.async {
            guard self.wantRecord, let w = self.writer else { return }
            self.wantRecord = false
            guard self.started else { w.cancelWriting(); self.writer = nil; DispatchQueue.main.async { self.recording = false }; return }
            self.vIn?.markAsFinished(); self.aIn?.markAsFinished()
            let url = self.outURL
            w.finishWriting {
                DispatchQueue.main.async {
                    self.recording = false
                    if w.status == .completed, let url { self.finished = url } else { self.error = "A gravação falhou: \(w.error?.localizedDescription ?? "")" }
                }
            }
            self.writer = nil
        }
    }

    // MARK: quadros
    func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOut { handleAudio(sb); return }
        guard let pb = CMSampleBufferGetImageBuffer(sb) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sb)
        let img = process(pb)
        guard let out = render(img) else { return }
        // tela
        var fmt: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: out, formatDescriptionOut: &fmt)
        if let fmt {
            var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: pts, decodeTimeStamp: .invalid)
            var sbuf: CMSampleBuffer?
            CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: out, formatDescription: fmt, sampleTiming: &timing, sampleBufferOut: &sbuf)
            if let sbuf {
                if let att = CMSampleBufferGetSampleAttachmentsArray(sbuf, createIfNecessary: true) as? [NSMutableDictionary] { att.first?[kCMSampleAttachmentKey_DisplayImmediately] = true }
                let r = display.sampleBufferRenderer
                if r.status == .failed { r.flush() }
                r.enqueue(sbuf)
            }
        }
        // arquivo
        if wantRecord, let w = writer, let vi = vIn, let ad = adaptor {
            if !started {
                w.startWriting(); w.startSession(atSourceTime: pts); started = true
            }
            if vi.isReadyForMoreMediaData { ad.append(out, withPresentationTime: pts) }
        }
    }

    private func handleAudio(_ sb: CMSampleBuffer) {
        if wantRecord && started, let ai = aIn, ai.isReadyForMoreMediaData { ai.append(sb) }
        if voiceOn { speechReq?.appendAudioSampleBuffer(sb) }
        levelTick += 1
        if levelTick % 3 == 0, let bb = CMSampleBufferGetDataBuffer(sb) {
            var len = 0; var ptr: UnsafeMutablePointer<Int8>?
            if CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr) == noErr, let ptr, len > 2 {
                let n = len / 2
                var acc = 0.0
                ptr.withMemoryRebound(to: Int16.self, capacity: n) { p in for i in stride(from: 0, to: n, by: 4) { let v = Double(p[i]) / 32768; acc += v * v } }
                let rms = sqrt(acc / Double(max(1, n / 4)))
                let db = 20 * log10(max(rms, 1e-5))
                let lv = max(0, min(1, (db + 55) / 50))
                DispatchQueue.main.async { self.level = lv }
                speechWatchdog(loud: lv > 0.3)
            }
        }
    }

    /// orientação para deixar o quadro em pé (telefone na vertical)
    private func uprightOrientation(_ pb: CVPixelBuffer) -> CGImagePropertyOrientation {
        var angle = rotator?.videoRotationAngleForHorizonLevelCapture ?? 90
        // o app é usado em pé: se o sensor entrega deitado e o ângulo veio 0/180 (telefone deitado na mesa), usa 90
        let landscape = CVPixelBufferGetWidth(pb) > CVPixelBufferGetHeight(pb)
        if landscape && (angle.truncatingRemainder(dividingBy: 180) == 0) { angle = 90 }
        if !landscape { angle = 0 }
        switch Int(angle.rounded()) % 360 {
        case 90: return .right
        case 180: return .down
        case 270: return .left
        default: return .up
        }
    }

    private func process(_ pb: CVPixelBuffer) -> CIImage {
        let L = look
        let orient = uprightOrientation(pb)
        var img = CIImage(cvPixelBuffer: pb).oriented(orient)
        img = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
        let ext = img.extent
        if L.bg != "none" {
            frameN += 1
            if lastMask == nil || frameN % 2 == 0, let m = segment(pb) {
                let r = m.oriented(orient); lastMask = r.transformed(by: CGAffineTransform(translationX: -r.extent.minX, y: -r.extent.minY))
            }
            if var mask = lastMask {
                mask = mask.transformed(by: CGAffineTransform(scaleX: ext.width / mask.extent.width, y: ext.height / mask.extent.height))
                let back: CIImage
                switch L.bg {
                case "blur": back = img.clampedToExtent().applyingGaussianBlur(sigma: 6 + 34 * L.blur).cropped(to: ext)
                case "color": back = CIImage(color: L.color).cropped(to: ext)
                case "gradient":
                    back = CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": CIVector(x: 0, y: 0), "inputColor0": L.gradient.0,
                                                                           "inputPoint1": CIVector(x: ext.width, y: ext.height), "inputColor1": L.gradient.1])!.outputImage!.cropped(to: ext)
                case "image":
                    if let bi = L.image {
                        let s = max(ext.width / bi.extent.width, ext.height / bi.extent.height)
                        var b = bi.transformed(by: CGAffineTransform(translationX: -bi.extent.minX, y: -bi.extent.minY)).transformed(by: CGAffineTransform(scaleX: s, y: s))
                        b = b.transformed(by: CGAffineTransform(translationX: (ext.width - b.extent.width) / 2, y: (ext.height - b.extent.height) / 2))
                        back = b.cropped(to: ext)
                    } else { back = img }
                default: back = img
                }
                img = img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: back, kCIInputMaskImageKey: mask])
            }
        }
        if L.zoom > 1.01 {
            let w = ext.width / L.zoom, h = ext.height / L.zoom
            img = img.cropped(to: CGRect(x: (ext.width - w) / 2, y: (ext.height - h) / 2, width: w, height: h))
                .transformed(by: CGAffineTransform(translationX: -(ext.width - w) / 2, y: -(ext.height - h) / 2))
                .transformed(by: CGAffineTransform(scaleX: L.zoom, y: L.zoom))
        }
        return Self.applyFilter(img, L.filter, ext)
    }

    static func applyFilter(_ input: CIImage, _ f: String, _ ext: CGRect) -> CIImage {
        var img = input
        switch f {
        case "retro":
            img = img.applyingFilter("CIPhotoEffectTransfer").applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 0.8, kCIInputRadiusKey: 2])
        case "suave":
            let soft = img.clampedToExtent().applyingGaussianBlur(sigma: 10).cropped(to: ext)
            img = soft.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.35)]).composited(over: img)
                .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: 0.02])
        case "cor":
            img = img.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.6]).applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.2, kCIInputContrastKey: 1.06])
        case "quente":
            img = img.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 5200, y: 0)])
        case "pb":
            img = img.applyingFilter("CIPhotoEffectNoir")
        case "espelho":
            img = img.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -ext.width, y: 0))
        case "grade", "mosaico":
            let n: CGFloat = f == "grade" ? 2 : 3
            let small = img.transformed(by: CGAffineTransform(scaleX: 1 / n, y: 1 / n))
            var out = CIImage(color: .black).cropped(to: ext)
            for i in 0..<Int(n) { for j in 0..<Int(n) {
                out = small.transformed(by: CGAffineTransform(translationX: CGFloat(i) * ext.width / n, y: CGFloat(j) * ext.height / n)).composited(over: out)
            } }
            img = out
        case "pixel":
            img = img.applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: 18, kCIInputCenterKey: CIVector(x: 0, y: 0)])
        default: break
        }
        return img.cropped(to: ext)
    }

    private func segment(_ pb: CVPixelBuffer) -> CIImage? {
        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = .balanced
        req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try? VNImageRequestHandler(cvPixelBuffer: pb, options: [:]).perform([req])
        guard let m = req.results?.first?.pixelBuffer else { return nil }
        return CIImage(cvPixelBuffer: m)
    }

    private func render(_ img: CIImage) -> CVPixelBuffer? {
        if pool == nil {
            let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 1080,
                                        kCVPixelBufferHeightKey as String: 1920, kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
        }
        guard let pool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let out else { return nil }
        let e = img.extent
        let s = max(1080 / e.width, 1920 / e.height)
        var i = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)).transformed(by: CGAffineTransform(scaleX: s, y: s))
        i = i.transformed(by: CGAffineTransform(translationX: (1080 - i.extent.width) / 2, y: (1920 - i.extent.height) / 2))
        ctx.render(i, to: out, bounds: CGRect(x: 0, y: 0, width: 1080, height: 1920), colorSpace: CGColorSpaceCreateDeviceRGB())
        return out
    }

    // MARK: rolagem pela voz
    func startVoice() {
        SFSpeechRecognizer.requestAuthorization { st in
            guard st == .authorized else { DispatchQueue.main.async { self.error = "Sem permissão de reconhecimento de fala para rolar pela voz. Libere em Ajustes do iPhone → IRIX." }; return }
            self.queue.async {
                guard !self.voiceOn else { return }
                self.voiceOn = true; self.failures = 0; self.newSpeechTask()
            }
        }
    }
    func stopVoice() {
        queue.async { self.voiceOn = false; self.gen += 1; self.speechReq?.endAudio(); self.speechTask?.cancel(); self.speechReq = nil; self.speechTask = nil }
    }
    /// reinicia o reconhecimento (chamado na fila da câmera)
    private func restartSpeech(after delay: Double) {
        gen += 1
        speechReq?.endAudio(); speechTask?.cancel(); speechReq = nil; speechTask = nil
        queue.asyncAfter(deadline: .now() + delay) { if self.voiceOn && self.speechReq == nil { self.newSpeechTask() } }
    }
    private func newSpeechTask() {
        guard voiceOn else { return }
        guard let rec = recognizer, rec.isAvailable else {
            // reconhecimento indisponível agora (rede/sistema): tenta de novo em 1 s em vez de desistir
            queue.asyncAfter(deadline: .now() + 1) { if self.voiceOn && self.speechReq == nil { self.newSpeechTask() } }
            return
        }
        gen += 1
        let myGen = gen
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.taskHint = .dictation
        if !hints.isEmpty { req.contextualStrings = Array(hints.prefix(50)) }
        let onDevice = rec.supportsOnDeviceRecognition && onDeviceOK
        req.requiresOnDeviceRecognition = onDevice
        speechReq = req
        taskStart = Date(); lastResult = .distantPast
        speechTask = rec.recognitionTask(with: req) { [weak self] res, err in
            guard let self else { return }
            self.queue.async {
                guard myGen == self.gen, self.voiceOn else { return }          // resposta de uma tarefa antiga: ignora
                if let res {
                    let words = res.bestTranscription.formattedString.split(separator: " ").suffix(8).map(String.init)
                    if !words.isEmpty {
                        self.lastResult = Date(); self.failures = 0
                        DispatchQueue.main.async { self.heard = words; self.lastHeardAt = Date() }
                    }
                }
                if err != nil || (res?.isFinal ?? false) {
                    if err != nil {
                        self.failures += 1
                        // falhou logo no começo no modo do aparelho (modelo pt-BR não baixado): passa para o normal
                        if onDevice && Date().timeIntervalSince(self.taskStart) < 3 { self.onDeviceOK = false }
                    }
                    self.restartSpeech(after: err != nil ? min(1.0, 0.1 * Double(self.failures)) : 0.05)
                }
            }
        }
    }
    /// vigia: se você está falando e o reconhecimento não devolve nada, ele travou; reinicia (e troca de modo)
    private func speechWatchdog(loud: Bool) {
        guard voiceOn, speechReq != nil else { return }
        if loud { lastLoud = Date() }
        let now = Date()
        let since = now.timeIntervalSince(max(lastResult, taskStart))
        if since > 3.5 && now.timeIntervalSince(lastLoud) < 1.0 {
            if recognizer?.supportsOnDeviceRecognition == true { onDeviceOK.toggle() }
            restartSpeech(after: 0.05)
        } else if now.timeIntervalSince(taskStart) > 50 && now.timeIntervalSince(lastLoud) > 0.6 {
            // o reconhecimento tem limite de ~1 min por tarefa: renova numa pausa da fala
            restartSpeech(after: 0.05)
        }
    }
}

final class CameraDisplayView: UIView {
    let layerRef: AVSampleBufferDisplayLayer
    init(_ l: AVSampleBufferDisplayLayer) { layerRef = l; super.init(frame: .zero); l.videoGravity = .resizeAspectFill; layer.addSublayer(l); backgroundColor = .black }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() { super.layoutSubviews(); CATransaction.begin(); CATransaction.setDisableActions(true); layerRef.frame = bounds; CATransaction.commit() }
}
