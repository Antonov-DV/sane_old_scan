import AppKit

// Генератор иконки SaneOldScan: сканер сверху (корпус, стекло, лист,
// линия сканирования) на скруглённом фоне в стиле macOS.
// Запуск: swift scripts/gen_icon.swift <выходной png 1024x1024>

let outPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "icon_1024.png"

let size = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()

let ctx = NSGraphicsContext.current!.cgContext

// Фон-«сквиркл» (скруглённый квадрат) как у современных иконок macOS.
let contentRect = CGRect(x: 100, y: 100, width: 824, height: 824)
let cornerRadius: CGFloat = 185
let background = NSBezierPath(roundedRect: contentRect,
                              xRadius: cornerRadius, yRadius: cornerRadius)
NSColor(calibratedRed: 0.93, green: 0.94, blue: 0.96, alpha: 1).setFill()
background.fill()

// Лёгкая вертикальная градиентная подсветка фона.
if let gradient = NSGradient(starting: NSColor(calibratedWhite: 1.0, alpha: 0.55),
                             ending: NSColor(calibratedWhite: 0.55, alpha: 0.25)) {
    gradient.draw(in: background, angle: -90)
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
}

// Корпус сканера (вид сверху).
let bodyRect = CGRect(x: 172, y: 262, width: 680, height: 500)
let body = rounded(bodyRect, 56)
NSColor(calibratedRed: 0.78, green: 0.81, blue: 0.86, alpha: 1).setFill()
body.fill()
if let bodyShade = NSGradient(starting: NSColor(calibratedWhite: 1.0, alpha: 0.7),
                              ending: NSColor(calibratedWhite: 0.35, alpha: 0.2)) {
    bodyShade.draw(in: body, angle: -90)
}
NSColor(calibratedRed: 0.55, green: 0.59, blue: 0.66, alpha: 1).setStroke()
body.lineWidth = 6
body.stroke()

// Крышка сверху.
let lidRect = CGRect(x: 172, y: 640, width: 680, height: 122)
let lid = rounded(lidRect, 40)
NSColor(calibratedRed: 0.72, green: 0.75, blue: 0.81, alpha: 1).setFill()
lid.fill()
// Ручка-выемка на крышке.
NSColor(calibratedRed: 0.60, green: 0.63, blue: 0.70, alpha: 1).setFill()
rounded(CGRect(x: 382, y: 668, width: 260, height: 44), 22).fill()

// Стекло (тёмное окно).
let glassRect = CGRect(x: 222, y: 322, width: 580, height: 290)
let glass = rounded(glassRect, 28)
NSColor(calibratedRed: 0.11, green: 0.14, blue: 0.19, alpha: 1).setFill()
glass.fill()

// Лист бумаги на стекле.
let paperRect = CGRect(x: 386, y: 352, width: 380, height: 230)
let paper = rounded(paperRect, 12)
NSColor(calibratedRed: 0.98, green: 0.99, blue: 1.0, alpha: 1).setFill()
paper.fill()
// «Текст» на листе — серые полоски.
NSColor(calibratedRed: 0.72, green: 0.76, blue: 0.82, alpha: 1).setFill()
for row in 0..<5 {
    let lineRect = CGRect(x: 418, y: 508 - CGFloat(row) * 34, width: 316 - CGFloat(row % 2) * 60, height: 14)
    rounded(lineRect, 7).fill()
}

// Линия сканирования: ярко-зелёная полоса со свечением.
let scanY: CGFloat = 392
NSColor(calibratedRed: 0.20, green: 0.95, blue: 0.55, alpha: 0.22).setFill()
let glowRect = CGRect(x: glassRect.minX + 8, y: scanY - 14, width: glassRect.width - 16, height: 28)
let glow = rounded(glowRect, 14)
glow.fill()
NSColor(calibratedRed: 0.15, green: 0.90, blue: 0.45, alpha: 1).setFill()
let lineRect = CGRect(x: glassRect.minX + 8, y: scanY - 4, width: glassRect.width - 16, height: 8)
rounded(lineRect, 4).fill()

// Индикатор готовности на корпусе.
NSColor(calibratedRed: 0.15, green: 0.85, blue: 0.45, alpha: 1).setFill()
let ledRect = CGRect(x: 788, y: 296, width: 30, height: 30)
NSBezierPath(ovalIn: ledRect).fill()

image.unlockFocus()

// Сохранение в PNG.
guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    fatalError("cannot encode PNG")
}
try! png.write(to: URL(fileURLWithPath: outPath))
print("сохранено: \(outPath)")
