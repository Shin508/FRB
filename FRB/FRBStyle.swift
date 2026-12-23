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

extension View {
    func frbNavigation(_ title: String, target: TourStep? = nil) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.regularMaterial, for:.navigationBar)
            .toolbarBackground(.visible, for:.navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    if let target {
                        SchoolTitle(title: title).tourTarget(target)
                    } else {
                        SchoolTitle(title: title)
                    }
                }
            }
    }
}

struct SchoolTitle: View {
    let title: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Image("Brand").resizable().scaledToFit().padding(2)
                    .frame(width: 32, height: 32)
                    .background(.white, in: Circle())
                    .clipShape(Circle())
                    .overlay { Circle().strokeBorder(FRBStyle.line, lineWidth: 0.75) }
                    .shadow(color: .black.opacity(0.10), radius: 3, y: 1)
                    .accessibilityHidden(true)
                Text(title)
            }.fixedSize()
            Text(title).minimumScaleFactor(0.8)
        }
        .font(.headline).lineLimit(1)
        .foregroundStyle(FRBStyle.heading)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A single weight and optical size keep unlike symbols aligned in service lists.
struct ServiceIcon: View {
    let name: String
    var size: CGFloat = 44
    var body: some View {
        Image(systemName:name)
            .font(.system(size:size * 0.50,weight:.medium))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(FRBStyle.blue)
            .frame(width:size,height:size)
            .background(FRBStyle.blue.opacity(0.09),in:RoundedRectangle(cornerRadius:size * 0.22))
            .accessibilityHidden(true)
    }
}

struct ServiceBanner: View {
    let symbol: String
    let title: String
    let detail: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing:16) {
            if !typeSize.isAccessibilitySize {
                Image(systemName:symbol).font(.system(size:28,weight:.medium))
                    .frame(width:48,height:48).accessibilityHidden(true)
            }
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Text(detail).font(.subheadline).fixedSize(horizontal:false,vertical:true)
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
        .foregroundStyle(.white).padding(18)
        .background { BannerBackground() }
    }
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

struct BannerBackground: View {
    var body: some View {
        FRBStyle.banner.overlay(alignment:.trailing) {
            SchoolArcs().frame(width:148)
        }.clipShape(RoundedRectangle(cornerRadius:12))
    }
}

struct PrimaryAction: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.headline).frame(maxWidth:.infinity,minHeight:48)
            .foregroundStyle(.white).background(FRBStyle.action,in:RoundedRectangle(cornerRadius:9))
            .contentShape(Rectangle())
    }
}
