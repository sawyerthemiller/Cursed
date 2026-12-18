// Draws the app's icon into an .iconset folder for iconutil.
// Usage: make-icon <folder>.iconset

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func rgb(_ hex: UInt32) -> CGColor {
  CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
          blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

func drawIcon(size: Int) -> CGImage {
  let s = CGFloat(size)
  let space = CGColorSpaceCreateDeviceRGB()
  let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  // The tile: Apple's grid puts the artwork in 824 of 1024, with rounded corners.
  let inset = s * 100 / 1024
  let tile = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
  let radius = tile.width * 0.225
  let tilePath = CGPath(roundedRect: tile, cornerWidth: radius, cornerHeight: radius, transform: nil)
  let dark = rgb(0x1C1C1E)
  ctx.saveGState()
  ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.03, color: CGColor(gray: 0, alpha: 0.35))
  ctx.addPath(tilePath)
  ctx.setFillColor(dark)
  ctx.fillPath()
  ctx.restoreGState()

  // A mouse pointer with a devil's tail, in a 72 square, y down.
  let unit = tile.width / 72
  func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: tile.minX + x * unit, y: tile.maxY - y * unit) }
  let white = rgb(0xFFFFFF)
  ctx.setLineJoin(.round)
  ctx.setLineCap(.round)
  ctx.setFillColor(white)
  ctx.setStrokeColor(white)

  let pointer = CGMutablePath()
  pointer.move(to: at(19, 15))
  pointer.addLine(to: at(19, 46))
  pointer.addLine(to: at(27, 38.5))
  pointer.addLine(to: at(40, 37))
  pointer.closeSubpath()
  ctx.addPath(pointer)
  ctx.setLineWidth(3 * unit)
  ctx.drawPath(using: .fillStroke)

  ctx.move(to: at(29, 38))
  ctx.addCurve(to: at(45, 52), control1: at(32, 50), control2: at(37, 58))
  ctx.addCurve(to: at(52.5, 38), control1: at(51, 48), control2: at(45, 42))
  ctx.setLineWidth(4 * unit)
  ctx.strokePath()

  let barb = CGMutablePath()
  barb.move(to: at(59, 29))
  barb.addLine(to: at(47.5, 34))
  barb.addLine(to: at(56.5, 42))
  barb.closeSubpath()
  ctx.addPath(barb)
  ctx.setLineWidth(2 * unit)
  ctx.drawPath(using: .fillStroke)
  return ctx.makeImage()!
}

let folder = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
    let url = URL(fileURLWithPath: folder).appendingPathComponent(name) as CFURL
    let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, drawIcon(size: base * scale), nil)
    CGImageDestinationFinalize(dest)
  }
}
