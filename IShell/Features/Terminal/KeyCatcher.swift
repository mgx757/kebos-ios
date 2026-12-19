import UIKit

/// Takes what the user types and hands the bytes on, with a row of the keys a
/// phone keyboard lacks.
///
/// This is not SwiftTerm's own keyboard path on purpose. That path also sends
/// the answers the emulator makes to a program's queries (cursor position,
/// device attributes), and the PC's terminal has already answered them: the
/// second answer would land in the program's input as stray characters.
final class KeyCatcher: UIView, UIKeyInput {
    /// Bytes to send, in order.
    var onBytes: (([UInt8]) -> Void)?

    private let bar = KeyBar()

    override init(frame: CGRect) {
        super.init(frame: frame)
        alpha = 0
        isUserInteractionEnabled = false
        bar.send = { [weak self] bytes in self?.onBytes?(bytes) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var canBecomeFirstResponder: Bool { true }
    override var inputAccessoryView: UIView? { bar }

    // UITextInputTraits: a terminal wants exactly what is typed.
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var keyboardType: UIKeyboardType = .default
    var returnKeyType: UIReturnKeyType = .default

    var hasText: Bool { true }

    func insertText(_ text: String) {
        // Return is a carriage return, as on a terminal.
        let text = text.replacingOccurrences(of: "\n", with: "\r")
        if bar.control, let byte = KeyBar.control(text) {
            bar.control = false
            onBytes?([byte])
            return
        }
        onBytes?(Array(text.utf8))
    }

    func deleteBackward() {
        onBytes?([0x7F])
    }
}

/// Esc, Tab, Ctrl, ^C and the arrows, above the keyboard.
private final class KeyBar: UIView {
    var send: (([UInt8]) -> Void)?
    var control = false { didSet { ctrlButton?.isSelected = control } }
    private weak var ctrlButton: UIButton?

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 44))
        autoresizingMask = .flexibleWidth
        backgroundColor = UIColor.secondarySystemBackground
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 6
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerYAnchor),
        ])
        let keys: [(String, String, [UInt8]?)] = [
            ("esc", "terminal.key.escape", [0x1B]),
            ("tab", "terminal.key.tab", [0x09]),
            ("ctrl", "terminal.key.control", nil),
            ("^C", "terminal.key.interrupt", [0x03]),
            ("↑", "terminal.key.up", [0x1B, 0x5B, 0x41]),
            ("↓", "terminal.key.down", [0x1B, 0x5B, 0x42]),
            ("←", "terminal.key.left", [0x1B, 0x5B, 0x44]),
            ("→", "terminal.key.right", [0x1B, 0x5B, 0x43]),
            ("/", "terminal.key.slash", [0x2F]),
            ("-", "terminal.key.dash", [0x2D]),
            ("|", "terminal.key.pipe", [0x7C]),
            ("~", "terminal.key.tilde", [0x7E]),
        ]
        for (title, label, bytes) in keys {
            var configuration = UIButton.Configuration.gray()
            configuration.title = title
            configuration.baseForegroundColor = .label
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
            let button = UIButton(configuration: configuration)
            button.accessibilityLabel = String(localized: String.LocalizationValue(label))
            if let bytes {
                button.addAction(UIAction { [weak self] _ in
                    self?.control = false
                    self?.send?(bytes)
                }, for: .touchUpInside)
            } else {
                button.changesSelectionAsPrimaryAction = false
                button.addAction(UIAction { [weak self] _ in
                    self?.control.toggle()
                }, for: .touchUpInside)
                ctrlButton = button
            }
            stack.addArrangedSubview(button)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 44) }

    /// Ctrl and a letter: the character's value without its top bits.
    static func control(_ text: String) -> UInt8? {
        guard text.unicodeScalars.count == 1, let scalar = text.unicodeScalars.first,
              scalar.isASCII, let ascii = UInt8(exactly: scalar.value) else { return nil }
        switch ascii {
        case 0x40 ... 0x5F: return ascii & 0x1F          // @ A-Z [ \ ] ^ _
        case 0x61 ... 0x7A: return ascii & 0x1F          // a-z
        default: return nil
        }
    }
}
