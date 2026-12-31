import AppKit

// Reproducible threefold reactor chassis, with recessed light and machined bevels.
let sizes = [16, 32, 64, 128, 256, 512, 1024]
let output = CommandLine.arguments.dropFirst().first ?? "Mote/Assets.xcassets/AppIcon.appiconset"
try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    // A shared restrained palette keeps even fine highlights in the same alloy family.
    let gray = r * 0.2126 + g * 0.7152 + b * 0.0722
    let chroma: CGFloat = 0.48
    return NSColor(calibratedRed: gray + (r-gray)*chroma,
                   green: gray + (g-gray)*chroma,
                   blue: gray + (b-gray)*chroma, alpha: a)
}
let center = NSPoint(x: 512, y: 512)
func polar(_ r: CGFloat, _ a: CGFloat) -> NSPoint {
    NSPoint(x: 512 + r * cos(a * .pi / 180), y: 512 + r * sin(a * .pi / 180))
}
func circle(_ r: CGFloat) -> NSBezierPath {
    NSBezierPath(ovalIn: NSRect(x: 512-r, y: 512-r, width: r*2, height: r*2))
}
func line(_ a: NSPoint, _ b: NSPoint) -> NSBezierPath {
    let p = NSBezierPath(); p.move(to: a); p.line(to: b); return p
}
func stroke(_ p: NSBezierPath, _ c: NSColor, _ w: CGFloat) {
    p.lineWidth = w; p.lineJoinStyle = .round; p.lineCapStyle = .round
    c.setStroke(); p.stroke()
}
func gradient(_ p: NSBezierPath, _ colors: [NSColor]) {
    NSGradient(colors: colors)!.draw(in: p, angle: 90)
}
// Equilateral geometry with tangent-rounded corners and a shared centroid.
func triangle(_ radius: CGFloat, _ rounding: CGFloat) -> NSBezierPath {
    let vertices = [polar(radius,150), polar(radius,30), polar(radius,270)]
    func toward(_ a: NSPoint, _ b: NSPoint) -> NSPoint {
        let t = rounding / hypot(b.x-a.x,b.y-a.y)
        return NSPoint(x: a.x+(b.x-a.x)*t, y: a.y+(b.y-a.y)*t)
    }
    let p = NSBezierPath()
    for i in 0..<3 {
        let v = vertices[i]
        let incoming = toward(v,vertices[(i+2)%3])
        let outgoing = toward(v,vertices[(i+1)%3])
        if i == 0 { p.move(to: incoming) } else { p.line(to: incoming) }
        p.curve(to: outgoing,
            controlPoint1: NSPoint(x: incoming.x+(v.x-incoming.x)*2/3, y: incoming.y+(v.y-incoming.y)*2/3),
            controlPoint2: NSPoint(x: outgoing.x+(v.x-outgoing.x)*2/3, y: outgoing.y+(v.y-outgoing.y)*2/3))
    }
    p.close(); return p
}
for pixels in sizes {
    // Supersampling preserves smooth bevels at the smallest icon sizes.
    let renderSize = max(pixels,256)
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: renderSize, pixelsHigh: renderSize,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)!
    let cg = NSGraphicsContext.current!.cgContext
    cg.scaleBy(x: CGFloat(renderSize)/1024, y: CGFloat(renderSize)/1024)
    cg.setShouldAntialias(true)
    let tile = NSBezierPath(roundedRect: NSRect(x:60,y:60,width:904,height:904), xRadius:204,yRadius:204)
    gradient(tile,[rgb(0.025,0.035,0.055),rgb(0.075,0.10,0.14)])
    stroke(tile,rgb(0.20,0.25,0.32,0.45),2)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowOffset = .zero; shadow.shadowBlurRadius = 28
    shadow.shadowColor = rgb(0.16,0.30,0.42,0.28); shadow.set()
    gradient(circle(356),[rgb(0.065,0.08,0.095),rgb(0.23,0.27,0.30),rgb(0.36,0.40,0.42)])
    NSGraphicsContext.restoreGraphicsState()
    stroke(circle(354),rgb(0.31,0.42,0.50),3)
    stroke(circle(344),rgb(0.01,0.025,0.045),13)
    stroke(circle(332),rgb(0.07,0.14,0.20),13)
    stroke(circle(324),rgb(0.29,0.44,0.50),3)
    // Continuous light disk, carved into curved windows by recessed separators.
    gradient(circle(308),[rgb(0.07,0.16,0.23),rgb(0.19,0.35,0.43),rgb(0.37,0.54,0.60)])
    stroke(circle(310),rgb(0.005,0.035,0.065),13)
    stroke(circle(299),rgb(0.46,0.63,0.69,0.65),3)
    if pixels >= 128 {
        // Subtle etched lamellae follow the circular chamber wall.
        for base in [CGFloat(90),210,330] {
            for radius in [CGFloat(275),282,289] {
                let arc = NSBezierPath()
                arc.appendArc(withCenter:center,radius:radius,startAngle:base-17,endAngle:base+17)
                stroke(arc,rgb(0.04,0.09,0.12,0.52),2)
                let edge = NSBezierPath()
                edge.appendArc(withCenter:center,radius:radius+1.5,startAngle:base-17,endAngle:base+17)
                stroke(edge,rgb(0.57,0.66,0.68,0.18),1)
            }
        }
        NSGraphicsContext.saveGraphicsState()
        circle(294).addClip()
        for y in stride(from:CGFloat(218),through:806,by:6) {
            stroke(line(NSPoint(x:210,y:y),NSPoint(x:814,y:y)),
                   rgb(0.57,0.64,0.67,0.045),1)
        }
        NSGraphicsContext.restoreGraphicsState()
    }
    for base in [CGFloat(90),210,330] {
        for delta in [CGFloat(-22),22] {
            let a = base+delta
            stroke(line(polar(172,a),polar(306,a)),rgb(0.015,0.045,0.075),18)
            stroke(line(polar(177,a+1.4),polar(295,a+1.4)),rgb(0.18,0.47,0.56),3)
        }
    }
    // Full-size triangular chassis physically meets the three outer mounts.
    let chassis = triangle(302,19)
    gradient(chassis,[rgb(0.035,0.045,0.055),rgb(0.16,0.19,0.21),rgb(0.37,0.40,0.42)])
    stroke(chassis,rgb(0.005,0.02,0.04),14)
    stroke(triangle(286,16),rgb(0.30,0.48,0.55),3)
    let channel = triangle(262,16)
    gradient(channel,[rgb(0.13,0.24,0.30),rgb(0.36,0.51,0.56),rgb(0.66,0.75,0.77)])
    stroke(channel,rgb(0.005,0.03,0.055),6)
    let cavity = triangle(204,14)
    gradient(cavity,[rgb(0.005,0.02,0.035),rgb(0.035,0.08,0.12)])
    stroke(cavity,rgb(0.09,0.31,0.40),5)
    gradient(triangle(128,14),[rgb(0.005,0.08,0.13),rgb(0.23,0.39,0.44)])
    stroke(triangle(128,14),rgb(0.01,0.025,0.045),6)
    NSGraphicsContext.saveGraphicsState()
    shadow.shadowBlurRadius = 12; shadow.shadowColor = rgb(0.26,0.57,0.68,0.40); shadow.set()
    gradient(triangle(106,14),[rgb(0.22,0.46,0.55),rgb(0.55,0.73,0.78),rgb(0.82,0.88,0.90)])
    NSGraphicsContext.restoreGraphicsState()
    stroke(triangle(106,14),rgb(0.70,0.81,0.84),3)
    if pixels >= 128 {
        // Flush hex fasteners sit on the triangle's three machined edges.
        let vertices = [polar(280,150),polar(280,30),polar(280,270)]
        for i in 0..<3 {
            let a = vertices[i], b = vertices[(i+1)%3]
            for t in [CGFloat(0.20),0.80] {
                let p = NSPoint(x:a.x+(b.x-a.x)*t,y:a.y+(b.y-a.y)*t)
                let socket = NSBezierPath()
                for j in 0..<6 {
                    let theta = CGFloat(j) * .pi / 3
                    let q = NSPoint(x:p.x+5*cos(theta),y:p.y+5*sin(theta))
                    if j == 0 { socket.move(to:q) } else { socket.line(to:q) }
                }
                socket.close()
                rgb(0.02,0.035,0.045).setFill(); socket.fill()
                stroke(socket,rgb(0.43,0.49,0.52),1.2)
            }
        }
        // Three narrow witness marks indicate assembly alignment.
        for a in [CGFloat(90),210,330] {
            stroke(line(polar(315,a-1),polar(323,a-1)),rgb(0.53,0.45,0.31),3)
            stroke(line(polar(315,a+1),polar(323,a+1)),rgb(0.53,0.45,0.31),3)
        }
    }
    if pixels >= 64 {
        // Scale-aware tooling marks and three locking collars.
        for i in 0..<72 {
            let a = CGFloat(i)*5
            let major = i%6 == 0
            stroke(line(polar(major ? 334:338,a),polar(346,a)),
                rgb(0.42,0.58,0.65,major ? 0.8:0.4),major ? 3:2)
        }
        for a in [CGFloat(30),150,270] {
            let mount = NSBezierPath()
            mount.appendArc(withCenter:center,radius:327,startAngle:a-7,endAngle:a+7)
            stroke(mount,rgb(0.005,0.025,0.04),23)
            stroke(mount,rgb(0.22,0.34,0.40),14)
            let p = polar(327,a)
            let screw = NSBezierPath(ovalIn:NSRect(x:p.x-5,y:p.y-5,width:10,height:10))
            rgb(0.015,0.04,0.06).setFill(); screw.fill()
            stroke(line(NSPoint(x:p.x-3,y:p.y),NSPoint(x:p.x+3,y:p.y)),rgb(0.45,0.63,0.70),1.5)
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    let finalBitmap: NSBitmapImageRep
    if renderSize == pixels { finalBitmap = bitmap } else {
        finalBitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,
            bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,
            colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:finalBitmap)!
        NSGraphicsContext.current!.imageInterpolation = .high
        let source = NSImage(size:NSSize(width:renderSize,height:renderSize))
        source.addRepresentation(bitmap)
        source.draw(in:NSRect(x:0,y:0,width:pixels,height:pixels))
        NSGraphicsContext.restoreGraphicsState()
    }
    try finalBitmap.representation(using:.png,properties:[:])!.write(
        to:URL(fileURLWithPath:output).appendingPathComponent("icon-\(pixels).png"))
}
