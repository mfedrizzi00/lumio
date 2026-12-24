import SwiftUI

struct ThirdsGrid: View {
    var style = GridStyle.thirds

    var body: some View {
        GeometryReader { geo in
            Path { p in
                let lines = style.lines(width: Double(geo.size.width), height: Double(geo.size.height))
                for v in lines.x {
                    let x = geo.size.width * CGFloat(v)
                    p.move(to: CGPoint(x: x, y: 0))
                    p.addLine(to: CGPoint(x: x, y: geo.size.height))
                }
                for v in lines.y {
                    let y = geo.size.height * CGFloat(v)
                    p.move(to: CGPoint(x: 0, y: y))
                    p.addLine(to: CGPoint(x: geo.size.width, y: y))
                }
            }
            .stroke(.white.opacity(0.3), lineWidth: 0.7)
        }
        .allowsHitTesting(false)
    }
}
