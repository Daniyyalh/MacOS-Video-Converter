import AppKit
let size = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let rect = NSRect(x: 50, y: 50, width: 924, height: 924)
let path = NSBezierPath(roundedRect: rect, xRadius: 210, yRadius: 210)
NSGradient(starting: NSColor(srgbRed: 0.42, green: 0.46, blue: 1, alpha: 1), ending: NSColor(srgbRed: 0.22, green: 0.27, blue: 0.82, alpha: 1))!.draw(in: path, angle: -90)
let symbol = NSImage(systemSymbolName: "scissors", accessibilityDescription: nil)!
let configuration = NSImage.SymbolConfiguration(pointSize: 460, weight: .medium)
let configured = symbol.withSymbolConfiguration(configuration.applying(NSImage.SymbolConfiguration(paletteColors: [.white])))!
let symbolRect = NSRect(x: 220, y: 230, width: 584, height: 564)
configured.draw(in: symbolRect)
image.unlockFocus()
let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
