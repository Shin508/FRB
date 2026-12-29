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

/// Copre l'intera finestra anche durante la verifica iniziale e nel selettore delle app.
struct SchoolCover: View {
    var message: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        let compact = height == .compact
        let size: CGFloat = compact ? 64 : 104
        ZStack {
            FRBStyle.banner
                .overlay(alignment: .bottomTrailing) {
                    SchoolArcs().frame(maxWidth: 480, maxHeight: 420)
                }
                .overlay(alignment: .topLeading) {
                    SchoolArcs().frame(maxWidth: 350, maxHeight: 300).rotationEffect(.degrees(180))
                }
                .clipped().ignoresSafeArea()
            ScrollView {
                VStack(spacing: compact ? 12 : 20) {
                    Image("Brand").resizable().scaledToFit().padding(6)
                        .frame(width: size, height: size)
                        .background(.white, in: Circle())
                        .overlay { Circle().stroke(.white.opacity(0.4)).padding(-8) }
                        .accessibilityHidden(true)
                    Text("Francesco Redi").font(.largeTitle.bold())
                    SchoolTricolor().frame(width: 84, height: 4)
                    if let message {
                        Text(message).font(.body.weight(.medium))
                            .accessibilityIdentifier("frb.connection")
                        if !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled {
                            Capsule().fill(.white.opacity(0.28))
                                .frame(width: 150, height: 4)
                                .overlay {
                                    PhaseAnimator([false, true]) { end in
                                        Capsule().fill(.white).frame(width: 54, height: 4)
                                            .offset(x: end ? 48 : -48)
                                    } animation: { _ in .easeInOut(duration: 0.9) }
                                }
                                .accessibilityHidden(true)
                        }
                    }
                }
                .multilineTextAlignment(.center).foregroundStyle(.white)
                .padding(24).frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.center).scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// Testata comune alle pagine dell'account, con il modulo sovrapposto alla fascia blu.
struct AccessPage<Content: View>: View {
    let title: String
    let detail: String
    var step: Int? = nil
    var backTitle = "Torna ad Accedi"
    var back: (() -> Void)? = nil
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    if let back {
                        Button(action: back) {
                            Image(systemName: "chevron.left").font(.headline)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.accessibilityLabel(backTitle)
                    }
                    Image("Brand").resizable().scaledToFit().padding(2)
                        .frame(width: 44, height: 44).background(.white, in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Francesco Redi").font(.headline).foregroundStyle(FRBStyle.heading)
                        SchoolTricolor().frame(width: 72, height: 3)
                    }
                }
                .padding(.vertical, 10).frame(maxWidth: 512, alignment: .leading)
                .padding(.horizontal, 20).frame(maxWidth: .infinity)
                .background(FRBStyle.surface)

                VStack(alignment: .leading, spacing: 8) {
                    if let step {
                        HStack(spacing: 6) {
                            Text("Passaggio \(step) di 2").font(.subheadline.weight(.semibold))
                            Spacer(minLength: 4)
                            ForEach(1...2, id: \.self) { part in
                                Capsule().fill(.white.opacity(part <= step ? 1 : 0.35))
                                    .frame(width: 30, height: 4)
                            }
                        }
                    }
                    Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text(detail).font(.body).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: 512, alignment: .leading).padding(.horizontal, 24)
                .padding(.top, 24).padding(.bottom, 50)
                .frame(maxWidth: .infinity)
                .background {
                    FRBStyle.banner.overlay(alignment: .trailing) {
                        SchoolArcs().frame(width: 210)
                    }.clipped()
                }
                VStack(alignment: .leading, spacing: 16) { content() }
                    .textFieldStyle(.plain)
                    .padding(typeSize.isAccessibilitySize ? 14 : 20)
                    .frame(maxWidth: 528, alignment: .leading)
                    .modifier(HomeSurface())
                    .shadow(color: FRBStyle.navy.opacity(0.08), radius: 8, y: 4)
                    .padding(.horizontal, 16).padding(.top, -24).padding(.bottom, 28)
            }
        }
        .background(FRBStyle.canvas)
        .toolbar(.hidden, for: .navigationBar)
    }
}

struct AccessField<Content: View>: View {
    let title: String
    let symbol: String
    var focused = false
    var problem: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
                .foregroundStyle(FRBStyle.heading).accessibilityHidden(true)
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: 20).foregroundStyle(FRBStyle.blue)
                    .accessibilityHidden(true)
                content()
            }
            .padding(.horizontal, 12).frame(minHeight: 50)
            .background(FRBStyle.canvas.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(problem != nil ? FRBStyle.missing : focused ? FRBStyle.blue : FRBStyle.line,
                                  lineWidth: focused || problem != nil ? 2 : 1)
                    .allowsHitTesting(false)
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote).foregroundStyle(FRBStyle.missing)
            }
        }
    }
}
