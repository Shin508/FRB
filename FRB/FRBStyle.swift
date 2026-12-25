import SwiftUI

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
