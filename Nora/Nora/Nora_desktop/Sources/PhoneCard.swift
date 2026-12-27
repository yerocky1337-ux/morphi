import AppKit
import CoreImage

/// A one-way text card. No server, clipboard, or background access to notes.
@MainActor
final class PhoneCard: NSObject, NSWindowDelegate {
    static let shared = PhoneCard()
    private var panel: NSPanel?

    static func image(_ text: String) -> NSImage? {
        guard !text.isEmpty, text.utf8.count <= 1200, let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let padded = output.extent.insetBy(dx: -4, dy: -4)
        let white = CIImage(color: CIColor.white).cropped(to: padded)
        guard padded.width > 8, padded.width == padded.height else { return nil }
        // Render whole modules at a time. AppKit draws the representation at display scale.
        let module = max(1, floor(350 / padded.width))
        let qr = output.composited(over: white).transformed(by: CGAffineTransform(scaleX: module, y: module))
        let rep = NSCIImageRep(ciImage: qr)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }

    func show(_ title: String, _ text: String) {
        guard !AppLock.shared.isLocked else { return }
        close()
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { Monitor.shared.toast("Нет записей для передачи."); return }
        guard let code = Self.image(value) else {
            Monitor.shared.toast(value.utf8.count > 1200 ? "Текст слишком большой для QR. Выберите отрывок до 1 200 байт." : "Не удалось создать QR-код.")
            return
        }
        let box = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 438),
                          styleMask: [.titled,.closable,.utilityWindow], backing: .buffered, defer: false)
        box.isReleasedWhenClosed = false
        box.title = title
        box.delegate = self
        box.hidesOnDeactivate = false
        box.isFloatingPanel = true
        let image = NSImageView(image: code)
        image.frame = NSRect(x: 25, y: 74, width: 350, height: 350)
        image.setAccessibilityLabel("QR-код с текстом. Наведите камеру телефона.")
        let hint = NSTextField(wrappingLabelWithString: "Наведите камеру телефона. Текст увидит каждый, кто отсканирует код. Это копия без синхронизации.")
        hint.frame = NSRect(x: 22, y: 10, width: 356, height: 54)
        hint.alignment = .center
        box.contentView?.addSubview(image)
        box.contentView?.addSubview(hint)
        NotificationCenter.default.addObserver(self, selector: #selector(close), name: .init("noraWillLock"), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(close), name: .init("com.apple.screenIsLocked"), object: nil)
        panel = box
        box.center()
        box.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { reset() }
    private func reset() {
        panel?.delegate = nil
        panel = nil
        NotificationCenter.default.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
    }
    @objc func close() {
        let old = panel
        reset()
        old?.close()
    }
}
