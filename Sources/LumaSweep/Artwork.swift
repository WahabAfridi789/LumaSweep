import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255,
                  blue: Double(hex & 255) / 255, opacity: opacity)
    }
    static let berry = Color(hex: 0xb61e9e)
    static let ink = Color(hex: 0x292038)
}

// All artwork is drawn in points. The screen and sparkles share a 360 × 300 view box.
struct Beacon: View {
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 360, size.height / 300)
            context.translateBy(x: (size.width - scale * 360)/2, y: (size.height - scale * 300)/2)
            context.scaleBy(x: scale, y: scale)
            func gradient(_ colors: [UInt32], _ start: CGPoint, _ end: CGPoint) -> GraphicsContext.Shading {
                .linearGradient(Gradient(colors: colors.map { Color(hex: $0) }), startPoint: start, endPoint: end)
            }
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat) -> Path {
                Path(roundedRect: CGRect(x: x,y: y,width: w,height: h), cornerRadius: radius, style: .continuous)
            }
            func glint(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
                var shape = Path()
                shape.move(to: p(x,y-r))
                shape.addQuadCurve(to: p(x+r*0.82,y), control: p(x+1,y-1))
                shape.addQuadCurve(to: p(x,y+r), control: p(x+1,y+1))
                shape.addQuadCurve(to: p(x-r*0.82,y), control: p(x-1,y+1))
                shape.addQuadCurve(to: p(x,y-r), control: p(x-1,y-1))
                var shine = context
                shine.addFilter(.shadow(color: Color(hex: 0xffc3f2), radius: r*0.36))
                shine.fill(shape, with: gradient([0xffffff,0xfffaff,0xe6b3ff],p(x,y-r),p(x,y+r)))
            }
            var shadow = context
            shadow.addFilter(.blur(radius: 6))
            shadow.fill(Path(ellipseIn: CGRect(x: 34,y: 262,width: 292,height: 13)), with: .color(.black.opacity(0.55)))
            var stand = Path()
            stand.move(to: p(147,192))
            stand.addLine(to: p(213,192))
            stand.addCurve(to: p(232,261),control1:p(214,235),control2:p(216,255))
            stand.addLine(to:p(128,261))
            stand.addCurve(to:p(147,192),control1:p(144,255),control2:p(146,235))
            context.fill(stand, with: gradient([0x453267,0x8e6aad,0xe1befd,0xffedff,0xc2a9de],p(180,211),p(180,263)))
            context.fill(rect(120,259,120,7,3),with:gradient([0x927cb7,0xfffffc,0xd9c4ff,0x9977be],p(120,259),p(240,266)))
            context.fill(rect(22,28,316,201,24),with:gradient([0xffddfb,0xff9cdb,0x9964da,0x592d98],p(24,24),p(325,230)))
            context.fill(rect(22,25,316,201,24),with:gradient([0xfff6ff,0xf7bdff,0xbd83f4,0xf0b3ff,0x9d65d5],p(20,50),p(330,205)))
            let monitor = rect(26,29,308,181,20)
            context.fill(monitor, with: gradient([0xff99ce,0xf754b6,0x9e2bcd,0x34147a],p(140,24),p(170,213)))
            var screen = context
            screen.clip(to: monitor)
            screen.fill(monitor, with: .radialGradient(Gradient(colors:[Color(hex:0xffdfcf),.clear]),
                                                         center:p(113,25),startRadius:0,endRadius:155))
            var a = Path()
            a.move(to:p(0,168))
            a.addCurve(to:p(367,62),control1:p(116,7),control2:p(218,236))
            a.addLine(to:p(366,236)); a.addLine(to:p(0,236)); a.closeSubpath()
            screen.fill(a,with:gradient([0xffbedc,0xff56bb,0xc329c6,0x5120b4],p(0,111),p(292,233)))
            var b = Path()
            b.move(to:p(0,199))
            b.addCurve(to:p(363,50),control1:p(115,246),control2:p(206,29))
            b.addLine(to:p(362,240)); b.addLine(to:p(0,240)); b.closeSubpath()
            screen.fill(b, with: gradient([0xffcefd,0xe957c6,0xa63be0,0x431086],p(268,54),p(300,214)))
            var c = Path()
            c.move(to:p(0,206))
            c.addCurve(to:p(365,95),control1:p(134,142),control2:p(290,200))
            c.addLine(to:p(365,229)); c.addLine(to:p(0,229)); c.closeSubpath()
            screen.fill(c, with: gradient([0xff7ec6,0x9136f2,0x4323ad,0x251579],p(0,151),p(337,211)))
            screen.stroke(c,with:.color(.white.opacity(0.47)),lineWidth:1.2)
            screen.fill(rect(26,29,308,15,7),with:.linearGradient(Gradient(colors:[.white.opacity(0.3),.clear]),startPoint:p(130,29),endPoint:p(130,44)))
            context.stroke(monitor,with:.color(.white.opacity(0.55)),lineWidth:1.3)
            context.fill(Path(ellipseIn:CGRect(x:177,y:215,width:6,height:6)),with:.color(.white.opacity(0.86)))
            glint(235,91,51); glint(274,119,17); glint(196,60,14)
            glint(48,163,19); glint(72,182,7); glint(321,29,18)
        }.aspectRatio(1.2, contentMode: .fit).accessibilityHidden(true)
    }
}

struct Emblem: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 210, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex:0xfe79c6),Color(hex:0x9c32da),Color(hex:0x35159d)],startPoint:.topLeading,endPoint:.bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius:210,style:.continuous).stroke(.white.opacity(0.36),lineWidth:5))
            Beacon().padding(28).offset(y:12)
        }.frame(width:830,height:830).shadow(color:.black.opacity(0.28),radius:17,y:13)
            .frame(width:1024,height:1024)
    }
}
