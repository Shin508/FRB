import SwiftUI

enum FRBStyle {
    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    static let blue = adaptive(0x005CB8, 0x80C3FF)
    static let heading = adaptive(0x003764, 0xE2F1FF)
    static let canvas = adaptive(0xF0F5FA, 0x0C1521)
    static let surface = adaptive(0xFFFFFF, 0x162334)
    static let line = adaptive(0xCFDEEB, 0x314860)
    static let success = adaptive(0x006442, 0x71E5BA)
    static let missing = adaptive(0xA81324, 0xFF969C)
    static let navy = Color(red:0.01, green:0.19, blue:0.38)
    static let action = Color(red:0, green:0.34, blue:0.69)
    static let wine = Color(red:0.51, green:0.08, blue:0.20)
    static let banner = LinearGradient(colors:[navy, action], startPoint:.leading, endPoint:.trailing)
    static let arrival = Animation.timingCurve(0.23,1,0.32,1,duration:0.25)
}

struct SchoolArcs: View {
    var body: some View {
        Canvas { context, size in
            let scale = size.width / 148
            for index in 0..<12 {
                let inset = CGFloat(index) * 7 * scale
                let bounds = CGRect(x:size.width - 128 * scale + inset, y:size.height * 0.42 - inset,
                                    width:220 * scale, height:220 * scale)
                context.stroke(Path(ellipseIn:bounds),with:.color(.white.opacity(0.12)),lineWidth:1)
            }
        }.accessibilityHidden(true)
    }
}

struct SchoolTricolor: View {
    var body: some View {
        HStack(spacing:0) {
            Color(red:0,green:0.60,blue:0.31)
            Color.white
            FRBStyle.wine
        }.clipShape(Capsule()).accessibilityHidden(true)
    }
}
