import UIKit
import AVFoundation
import Speech

/// Microfone em todos os campos de texto: quando qualquer campo abre o teclado, aparece uma barra
/// com o botão de microfone em cima dele. Toque, fale e o texto entra onde está o cursor.
/// Funciona em todas as telas e janelas sem mexer em cada campo.
@MainActor
final class VoiceKeys: NSObject {
    static let shared = VoiceKeys()
    private var installed = false
    private weak var field: UIResponder?
    private let bar = VoiceBar()
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var partial = ""
    private var silence: Timer?
    private(set) var listening = false
    /// botão extra da tela atual (ex.: "Gerar roteiro"), mostrado ao lado do Guardar
    var extra: (title: String, icon: String, action: () -> Void)? { didSet { bar.setExtra(extra.map { ($0.title, $0.icon) }) } }

    func install() {
        guard !installed else { return }
        installed = true
        bar.onMic = { [weak self] in self?.toggle() }
        bar.onDone = { [weak self] in self?.done() }
        bar.onExtra = { [weak self] in
            guard let self, let a = self.extra?.action else { return }
            self.done(); a()
        }
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(began(_:)), name: UITextField.textDidBeginEditingNotification, object: nil)
        nc.addObserver(self, selector: #selector(began(_:)), name: UITextView.textDidBeginEditingNotification, object: nil)
        nc.addObserver(self, selector: #selector(ended(_:)), name: UITextField.textDidEndEditingNotification, object: nil)
        nc.addObserver(self, selector: #selector(ended(_:)), name: UITextView.textDidEndEditingNotification, object: nil)
    }

    @objc private func began(_ n: Notification) {
        if let tf = n.object as? UITextField {
            guard !tf.isSecureTextEntry else { return }  // campos de senha/chave ficam sem microfone
            field = tf
            if tf.inputAccessoryView !== bar { tf.inputAccessoryView = bar; tf.reloadInputViews() }
        } else if let tv = n.object as? UITextView, tv.isEditable {
            field = tv
            if tv.inputAccessoryView !== bar { tv.inputAccessoryView = bar; tv.reloadInputViews() }
        }
        bar.set(listening: listening, text: "")
    }

    @objc private func ended(_ n: Notification) {
        if (n.object as? UIResponder) === field, listening { stop(insert: true) }
    }

    /// guarda o que foi digitado (o texto fica no campo) e fecha o teclado
    private func done() {
        if listening { stop(insert: true) }
        (field as? UIView)?.endEditing(true)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func toggle() {
        if listening { stop(insert: true) } else { start() }
    }

    private func start() {
        SFSpeechRecognizer.requestAuthorization { st in
            DispatchQueue.main.async {
                guard st == .authorized else { self.bar.set(listening: false, text: "Permita o reconhecimento de fala em Ajustes › Editto"); return }
                AVAudioApplication.requestRecordPermission { ok in
                    DispatchQueue.main.async {
                        if ok { self.begin() } else { self.bar.set(listening: false, text: "Permita o microfone em Ajustes › Editto") }
                    }
                }
            }
        }
    }

    private func begin() {
        guard let rec = SFSpeechRecognizer(locale: Locale(identifier: "pt-BR")), rec.isAvailable else {
            bar.set(listening: false, text: "Reconhecimento de fala indisponível agora"); return
        }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch { bar.set(listening: false, text: "Não consegui abrir o microfone"); return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        if rec.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = false }
        request = req
        partial = ""
        let input = engine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        guard fmt.sampleRate > 0 else { bar.set(listening: false, text: "Microfone ocupado"); return }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak req] buf, _ in req?.append(buf) }
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); bar.set(listening: false, text: "Não consegui abrir o microfone"); return }
        listening = true
        bar.set(listening: true, text: "Ouvindo… fale agora")
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        task = rec.recognitionTask(with: req) { [weak self] res, err in
            let text = res?.bestTranscription.formattedString
            let final = res?.isFinal ?? false
            DispatchQueue.main.async {
                guard let self, self.listening else { return }
                if let text, !text.isEmpty {
                    self.partial = text
                    self.bar.set(listening: true, text: text)
                    self.armSilence()
                }
                if final || err != nil { self.stop(insert: true) }
            }
        }
        armSilence(first: true)
    }

    /// para sozinho depois de uma pausa na fala
    private func armSilence(first: Bool = false) {
        silence?.invalidate()
        silence = Timer.scheduledTimer(withTimeInterval: first ? 6 : 2.2, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.stop(insert: true) }
        }
    }

    private func stop(insert: Bool) {
        guard listening else { return }
        listening = false
        silence?.invalidate(); silence = nil
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        task = nil; request = nil
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let text = partial.trimmingCharacters(in: .whitespacesAndNewlines)
        partial = ""
        if insert, !text.isEmpty, let f = field as? (UIResponder & UITextInput) {
            // espaço antes quando já tem texto colado no cursor
            var piece = text
            if let r = f.selectedTextRange, let before = f.position(from: r.start, offset: -1),
               let prevRange = f.textRange(from: before, to: r.start), let prev = f.text(in: prevRange), let ch = prev.last, !ch.isWhitespace {
                piece = " " + piece
            }
            f.insertText(piece)
        }
        bar.set(listening: false, text: text.isEmpty ? "" : "Pronto. Fale mais ou toque em Guardar")
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}

/// barra em cima do teclado com o microfone
final class VoiceBar: UIInputView {
    var onMic: (() -> Void)?
    var onDone: (() -> Void)?
    var onExtra: (() -> Void)?
    private let button = UIButton(type: .system)
    private let label = UILabel()
    private let doneButton = UIButton(type: .system)
    private let extraButton = UIButton(type: .system)

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 50), inputViewStyle: .keyboard)
        autoresizingMask = .flexibleHeight
        allowsSelfSizing = true
        var cfg = UIButton.Configuration.filled()
        cfg.cornerStyle = .capsule
        cfg.baseBackgroundColor = UIColor(red: 0.55, green: 0.33, blue: 1.0, alpha: 1)
        cfg.image = UIImage(systemName: "mic.fill")
        cfg.title = "Falar"
        cfg.imagePadding = 6
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
        button.configuration = cfg
        button.addAction(UIAction { [weak self] _ in self?.onMic?() }, for: .touchUpInside)
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .secondaryLabel
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingHead
        label.text = "Ditar com a voz"
        var dc = UIButton.Configuration.gray()
        dc.cornerStyle = .capsule
        dc.image = UIImage(systemName: "checkmark")
        dc.title = "Guardar"
        dc.imagePadding = 5
        dc.baseForegroundColor = .white
        dc.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        doneButton.configuration = dc
        doneButton.addAction(UIAction { [weak self] _ in self?.onDone?() }, for: .touchUpInside)
        var ec = UIButton.Configuration.filled()
        ec.cornerStyle = .capsule
        ec.baseBackgroundColor = UIColor(red: 1.0, green: 0.45, blue: 0.2, alpha: 1)
        ec.imagePadding = 5
        ec.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        extraButton.configuration = ec
        extraButton.isHidden = true
        extraButton.addAction(UIAction { [weak self] _ in self?.onExtra?() }, for: .touchUpInside)
        backgroundColor = UIColor(red: 0.09, green: 0.08, blue: 0.13, alpha: 1)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stack = UIStackView(arrangedSubviews: [button, label, extraButton, doneButton])
        stack.spacing = 8
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 50),
        ])
        for b in [button, doneButton, extraButton] {
            b.setContentHuggingPriority(.required, for: .horizontal)
            b.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
    }

    func setExtra(_ e: (String, String)?) {
        extraButton.isHidden = e == nil
        var c = extraButton.configuration
        c?.title = e?.0
        c?.image = e.map { UIImage(systemName: $0.1) } ?? nil
        extraButton.configuration = c
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(listening: Bool, text: String) {
        var cfg = button.configuration
        cfg?.title = listening ? "Parar" : "Falar"
        cfg?.image = UIImage(systemName: listening ? "stop.fill" : "mic.fill")
        cfg?.baseBackgroundColor = listening ? .systemRed : UIColor(red: 0.55, green: 0.33, blue: 1.0, alpha: 1)
        button.configuration = cfg
        label.text = text.isEmpty ? "Ditar com a voz" : text
        label.textColor = listening ? .label : .secondaryLabel
    }
}
