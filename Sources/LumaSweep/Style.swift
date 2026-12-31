import SwiftUI

struct Surface: View {
    let page: Page
    var colors: [UInt32] {
        switch page {
        case .cleanup: return [0x28602d,0x112b0f,0x467e37,0x899a21]
        case .files: return [0x247a79,0x08212b,0x34968a,0x18675a]
        case .apps: return [0x1d3981,0x090f36,0x3556d8,0x3d2591]
        case .space: return [0x180d40,0x1b093d,0x361887,0x6414ab]
        case .login: return [0x742b45,0x351120,0xb85231,0xb35c25]
        default: return [0x171636,0x0D0D29,0x3E4095,0x542693]
        }
    }
    var body: some View {
        GeometryReader { g in
            ZStack {
                LinearGradient(colors:[Color(hex:colors[0]),Color(hex:colors[1])],
                               startPoint:.leading,endPoint:.trailing)
                RadialGradient(colors:[Color(hex:colors[2],opacity:0.88),.clear],
                               center:.init(x:0.36,y:0.12),startRadius:0,endRadius:g.size.width*0.53)
                RadialGradient(colors:[Color(hex:colors[3],opacity:0.68),.clear],
                               center:.init(x:page == .cleanup ? 0.85 : (page == .space ? 0.91 : 0.33),
                                            y:page == .cleanup ? 0.06 : 0.95),startRadius:0,endRadius:g.size.width*0.48)
            }
        }.ignoresSafeArea()
    }
}

private struct MonitorShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width, h = rect.height
        p.move(to:CGPoint(x:54,y:0))
        p.addLine(to:CGPoint(x:w-54,y:0))
        p.addQuadCurve(to:CGPoint(x:w-31,y:19),control:CGPoint(x:w-34,y:0))
        p.addLine(to:CGPoint(x:w-2,y:h-27))
        p.addQuadCurve(to:CGPoint(x:w-23,y:h),control:CGPoint(x:w+4,y:h))
        p.addLine(to:CGPoint(x:23,y:h))
        p.addQuadCurve(to:CGPoint(x:2,y:h-27),control:CGPoint(x:-4,y:h))
        p.addLine(to:CGPoint(x:31,y:19))
        p.addQuadCurve(to:CGPoint(x:54,y:0),control:CGPoint(x:34,y:0))
        return p
    }
}

private struct WiperBlade: View {
    var body: some View {
        ZStack(alignment:.leading) {
            Capsule().fill(.linearGradient(colors:[.white,Color(hex:0xd4b9f5),Color(hex:0x9169b7)],startPoint:.top,endPoint:.bottom)).frame(width:118,height:12)
            Capsule().fill(.linearGradient(colors:[.white,Color(hex:0xc5adf5)],startPoint:.leading,endPoint:.trailing))
                .frame(width:13,height:123).rotationEffect(.degrees(-43)).offset(x:104,y:12)
            ForEach([0,105],id:\.self) { x in
                Circle().fill(.linearGradient(colors:[.white,Color(hex:0xab89d8)],startPoint:.top,endPoint:.bottom))
                    .overlay(Circle().stroke(.purple.opacity(0.25),lineWidth:2)).frame(width:14,height:14).offset(x:CGFloat(x))
            }
        }.frame(width:124,height:124)
            .shadow(color:.black.opacity(0.29),radius:2,y:6)
    }
}

// Render the same artwork once per display scale. Core Animation rotates the
// cached blade without asking SwiftUI to redraw the scan screen every frame.
private struct SweepingBlade: NSViewRepresentable {
    @Environment(\.displayScale) private var scale

    final class Host: NSView {
        let blade = CALayer()
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            blade.position = CGPoint(x:bounds.midX, y:bounds.midY + 111)
            CATransaction.commit()
        }
    }

    func makeNSView(context: Context) -> Host {
        let host = Host()
        host.wantsLayer = true
        let blade = host.blade
        blade.bounds = CGRect(x:0, y:0, width:252, height:252)
        blade.anchorPoint = CGPoint(x:64.0/252.0, y:0.5)
        host.layer?.addSublayer(blade)
        let motion = CABasicAnimation(keyPath:"transform.rotation.z")
        // AppKit's unflipped coordinate system has positive y upwards.
        motion.fromValue = -22 * Double.pi / 180
        motion.toValue = -142 * Double.pi / 180
        motion.duration = 1.35
        motion.timingFunction = CAMediaTimingFunction(name:.easeInEaseOut)
        motion.autoreverses = true
        motion.repeatCount = .infinity
        blade.add(motion, forKey:"sweep")
        return host
    }

    func updateNSView(_ host: Host, context: Context) {
        let blade = host.blade
        guard blade.contents == nil || blade.contentsScale != scale else { return }
        let renderer = ImageRenderer(content: WiperBlade().padding(64))
        renderer.scale = scale
        blade.contentsScale = scale
        blade.contents = renderer.cgImage
    }

    static func dismantleNSView(_ host: Host, coordinator: ()) {
        host.blade.removeAnimation(forKey:"sweep")
    }
}

struct WiperDisplay: View {
    var scanning: Bool
    var body: some View {
        ZStack {
            Ellipse().fill(.black.opacity(0.39)).frame(width:252,height:10).blur(radius:5).offset(y:114)
            RoundedRectangle(cornerRadius:6).fill(.linearGradient(colors:[Color(hex:0x7a548d),Color(hex:0xdbc9ff),.white],startPoint:.top,endPoint:.bottom)).frame(width:108,height:85).offset(y:67)
            Capsule().fill(.linearGradient(colors:[.white,Color(hex:0xc9aff3),.white],startPoint:.top,endPoint:.bottom)).frame(width:128,height:9).offset(y:112)
            Image(systemName:"sparkle").font(.system(size:23,weight:.heavy)).foregroundStyle(.purple.opacity(0.3)).offset(y:84)
            ZStack {
                MonitorShape()
                    .fill(.linearGradient(colors:[Color(hex:0xf7b7de),Color(hex:0xcb41a6),Color(hex:0xf189e7)],startPoint:.top,endPoint:.bottom))
                    .offset(y:6)
                MonitorShape()
                    .fill(.linearGradient(colors:[Color(hex:0xffcce4),Color(hex:0xf69acb),Color(hex:0xe23caa),Color(hex:0xae1888),Color(hex:0xe748bf)],startPoint:.top,endPoint:.bottom))
                    .overlay {
                        ZStack {
                            Ellipse().fill(.white.opacity(0.12)).frame(width:446,height:187).offset(y:-42)
                            Ellipse().fill(.white.opacity(0.45)).frame(width:180,height:27).blur(radius:15).offset(y:-61)
                            Ellipse().fill(.purple.opacity(0.16)).frame(width:185,height:18).rotationEffect(.degrees(24)).offset(x:71,y:-42)
                        }.frame(width:301,height:150).clipShape(MonitorShape())
                    }
                    .overlay(MonitorShape().stroke(.white.opacity(0.3),lineWidth:1.3))
            }.frame(width:301,height:150).offset(y:-32)
                .shadow(color:.black.opacity(0.26),radius:9,y:11)
            if scanning {
                SweepingBlade().frame(width:347,height:275)
            } else {
                WiperBlade().padding(64).drawingGroup().padding(-64)
                    .rotationEffect(.degrees(22),anchor:.leading)
                    .offset(x:62,y:-111)
            }
        }.frame(width:347,height:275)
            .accessibilityHidden(true)
    }
}

struct Sculpture: View {
    let page: Page
    var running = false
    @Environment(\.accessibilityReduceMotion) var reduce
    @EnvironmentObject var store: Store
    @State private var pulse = false
    var body: some View {
        let animated = running && store.animations && !reduce
        ZStack {
            if page == .home {
                WiperDisplay(scanning:animated).id(animated)
            } else {
                Ellipse().fill(.black.opacity(0.32)).frame(width:214,height:17).blur(radius:8).offset(y:117)
                Circle()
                    .fill(RadialGradient(colors:[page.hue.opacity(0.25),.black.opacity(0.23),page.hue.opacity(0.82),.white.opacity(0.52)],center:.init(x:0.48,y:0.65),startRadius:55,endRadius:167))
                    .overlay(Circle().stroke(.linearGradient(colors:[.white.opacity(0.8),page.hue,.black.opacity(0.7)],startPoint:.top,endPoint:.bottom),lineWidth:3))
                    .overlay(Circle().inset(by:9).stroke(.white.opacity(0.42),lineWidth:9).blur(radius:7))
                    .frame(width:241,height:241)
                    .rotation3DEffect(.degrees(page == .cleanup ? 30 : 15),axis:(1,0,0))
                    .shadow(color:page.hue,radius:24)
                    .scaleEffect(pulse ? 1.025 : 1)
                if page == .cleanup {
                    ZStack {
                        Ellipse().fill(.linearGradient(colors:[.white, Color(hex:0x9bdaa0)],startPoint:.top,endPoint:.bottom))
                            .frame(width:116,height:103).shadow(color:.black.opacity(0.39),radius:14,y:18)
                        Circle().fill(Color(hex:0x7db765)).frame(width:24,height:24).offset(y:-26)
                        Capsule().fill(Color(hex:0x56995f)).frame(width:27,height:9).offset(y:28)
                    }.offset(y:-18)
                } else {
                Image(systemName:page.symbol)
                    .font(.system(size:102,weight:.medium))
                    .foregroundStyle(.linearGradient(colors:[.white,page.tint],startPoint:.top,endPoint:.bottom))
                    .shadow(color:.black.opacity(0.34),radius:10,y:14).rotationEffect(.degrees(pulse ? 6 : -6))
                }
            }
        }.frame(width:355,height:285)
            .onChange(of:animated,initial:true) { _, enabled in
                guard page != .home else { return }
                if enabled { withAnimation(.easeInOut(duration:1.45).repeatForever(autoreverses:true)) { pulse = true } }
                else { withTransaction(Transaction(animation:nil)) { pulse = false } }
            }
    }
}

struct ScanButton: View {
    @EnvironmentObject var store: Store
    let text: String
    var action: () -> Void
    @State private var over = false
    @Environment(\.accessibilityReduceMotion) var reduce
    var body: some View {
        let hue = store.page.hue
        Button(action:action) {
            Text(text).font(.system(size:14,weight:.medium)).foregroundStyle(.white)
                .frame(width:78,height:78)
                .background(RadialGradient(colors:[.black.opacity(0.59),hue.opacity(0.61),hue,.white.opacity(0.72)],center:.init(x:0.5,y:0.58),startRadius:8,endRadius:46),in:Circle())
                .background(hue,in:Circle())
                .overlay(Circle().stroke(.white.opacity(0.87),lineWidth:1.3))
                .shadow(color:hue.opacity(over ? 0.88 : 0.63),radius:18)
                .scaleEffect(over && !reduce && store.animations ? 1.06 : 1)
        }.buttonStyle(.plain).onHover { over = $0 }.animation(reduce || !store.animations ? nil : .easeOut(duration:0.16),value:over)
    }
}
