import AppKit

let rich = NSMutableAttributedString(string: "Заголовок\nТекст\n", attributes: [.font: NSFont.systemFont(ofSize: 15)])
rich.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 25), range: NSRange(location: 0, length: 9))
let file = FileWrapper(regularFileWithContents: Data("Файл заметки".utf8))
file.preferredFilename = "example.txt"
rich.append(NSAttributedString(attachment: NSTextAttachment(fileWrapper: file)))
let data = try rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
let restored = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtfd], documentAttributes: nil)
guard restored.string == rich.string,
      let font = restored.attribute(.font, at: 0, effectiveRange: nil) as? NSFont,
      NSFontManager.shared.traits(of: font).contains(.boldFontMask),
      let attachment = restored.attribute(.attachment, at: restored.length - 1, effectiveRange: nil) as? NSTextAttachment,
      attachment.fileWrapper?.regularFileContents == file.regularFileContents else {
    fatalError("Rich text or attachment lost during save")
}
print("PASS: formatting and attachment survive RTFD roundtrip")
