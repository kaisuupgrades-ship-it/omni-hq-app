import UIKit

// Inline verification-code AutoFill bar shown above the chat composer when an agent's latest message asks for an email,
// SMS, or authenticator one-time code. A real `UITextField` with `textContentType = .oneTimeCode` and default
// autocorrection reliably surfaces iOS and macOS "From Messages" / "From Mail" AutoFill suggestions above the keyboard
// (or at the cursor on Mac) and sends the code directly into the chat on Send / Return.

@MainActor final class VerificationCodeBanner: UIView, UITextFieldDelegate {
    static let identifier = "composer.verificationCode"

    /// The assistant message this bar is answering (kept so refreshes don't disturb focus or typed input).
    let messageId: String
    /// That message's words: a dismissal is remembered by them too (`VerificationCodeDismissals`).
    var messageText = ""
    var onSend: ((String) -> Void)?
    var onDismiss: (() -> Void)?

    let codeField = UITextField()
    private let sendButton: UIButton
    private let dismissButton: UIButton
    private let glass: UIVisualEffectView = {
        let view = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
        view.cornerConfiguration = .capsule()
        return view
    }()
    private let veil = UIView()

    init(messageId: String) {
        self.messageId = messageId

        var sendConfig = UIButton.Configuration.plain()
        sendConfig.title = "Send"
        sendConfig.titleLineBreakMode = .byClipping
        sendConfig.baseForegroundColor = ChatPalette.tintText
        sendConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .menusFont(.footnote, weight: .semibold)
            return out
        }
        sendButton = UIButton(configuration: sendConfig).hqPad()

        var dismissConfig = UIButton.Configuration.plain()
        dismissConfig.image = UIImage(systemName: "xmark",
                                      withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium))
        dismissConfig.baseForegroundColor = ChatPalette.label2
        dismissButton = UIButton(configuration: dismissConfig).hqPad()

        super.init(frame: .zero)
        accessibilityIdentifier = Self.identifier

        if DeviceWord.isMac {
            veil.isUserInteractionEnabled = false
            veil.backgroundColor = ChatPalette.page
            veil.cornerConfiguration = .capsule()
            veil.translatesAutoresizingMaskIntoConstraints = false
            addSubview(veil)
            NSLayoutConstraint.activate([
                veil.topAnchor.constraint(equalTo: topAnchor, constant: 1),
                veil.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
                veil.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
                veil.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -1),
            ])
        }

        addSubview(glass)
        glass.translatesAutoresizingMaskIntoConstraints = false

        let icon = UIImageView(image: UIImage(systemName: "key.fill",
                                              withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)))
        icon.tintColor = ChatPalette.tintText
        icon.contentMode = .scaleAspectFit
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)

        codeField.font = HQFont.preferred(.subheadline)
        codeField.adjustsFontForContentSizeCategory = true
        codeField.textColor = ChatPalette.label
        codeField.tintColor = ChatPalette.caret
        codeField.textContentType = .oneTimeCode
        codeField.autocorrectionType = .default      // keep QuickType AutoFill bar enabled for Messages / Mail codes
        codeField.autocapitalizationType = .none
        codeField.smartQuotesType = .no
        codeField.smartDashesType = .no
        codeField.spellCheckingType = .no
        codeField.keyboardType = .asciiCapable
        codeField.returnKeyType = .send
        codeField.clearButtonMode = .never
        codeField.attributedPlaceholder = NSAttributedString(
            string: "Verification code",
            attributes: [.foregroundColor: ChatPalette.label2]
        )
        codeField.accessibilityLabel = "Verification code"
        codeField.accessibilityIdentifier = "\(Self.identifier).field"
        codeField.delegate = self
        codeField.addTarget(self, action: #selector(editingChanged), for: .editingChanged)
        codeField.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)
        codeField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        sendButton.accessibilityLabel = "Send Verification Code"
        sendButton.accessibilityIdentifier = "\(Self.identifier).send"
        sendButton.isEnabled = false
        sendButton.setContentHuggingPriority(.required, for: .horizontal)
        sendButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        sendButton.addAction(UIAction { [weak self] _ in self?.submit() }, for: .primaryActionTriggered)

        dismissButton.accessibilityLabel = "Dismiss Verification Code"
        dismissButton.accessibilityIdentifier = "\(Self.identifier).dismiss"
        dismissButton.setContentHuggingPriority(.required, for: .horizontal)
        dismissButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        dismissButton.addAction(UIAction { [weak self] _ in self?.dismiss() }, for: .primaryActionTriggered)

        let row = UIStackView(arrangedSubviews: [icon, codeField, sendButton, dismissButton])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = dp(6)
        row.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(row)

        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            row.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: dp(14)),
            row.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -dp(4)),
            heightAnchor.constraint(greaterThanOrEqualToConstant: dp(44)),
            codeField.heightAnchor.constraint(greaterThanOrEqualToConstant: dp(40)),
            sendButton.heightAnchor.constraint(greaterThanOrEqualToConstant: dp(44)),
            dismissButton.widthAnchor.constraint(greaterThanOrEqualToConstant: dp(44)),
            dismissButton.heightAnchor.constraint(greaterThanOrEqualToConstant: dp(44)),
        ])

        #if targetEnvironment(macCatalyst)
        PointerEffects.button(sendButton)
        PointerEffects.button(dismissButton)
        #endif
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var trimmedCode: String? {
        let cleaned = VerificationCodePrompt.normalize(codeField.text ?? "")
        return cleaned.isEmpty ? nil : cleaned
    }

    var isSendEnabled: Bool { sendButton.isEnabled }

    /// ✕: the bar goes and stays gone for this message.
    func dismiss() {
        Haptics.play(.selection)
        codeField.resignFirstResponder()
        onDismiss?()
    }

    /// The ✕ takes every touch in the bar's trailing end, the full bar height and a few points to its left: the glyph
    /// is small and sits near the capsule's edge, and touches there used to land on the glass or the field instead.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if isUserInteractionEnabled, !isHidden, alpha > 0.01, !dismissButton.isHidden, bounds.contains(point) {
            let dismissFrame = dismissButton.convert(dismissButton.bounds, to: self)
            if dismissFrame.width > 0, point.x >= dismissFrame.minX - dp(6) { return dismissButton }
        }
        return super.hitTest(point, with: event)
    }

    func submit() {
        guard let code = trimmedCode else { return }
        Haptics.play(.selection)
        codeField.text = nil
        updateSendState()
        codeField.resignFirstResponder()
        onSend?(code)
    }

    @objc private func editingChanged() {
        updateSendState()
    }

    private func updateSendState() {
        sendButton.isEnabled = trimmedCode != nil
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        submit()
        return false
    }
}
