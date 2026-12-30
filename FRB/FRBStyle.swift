import SwiftUI

extension View {
    func frbNavigation(_ title: String, target: TourStep? = nil) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.automatic, for:.navigationBar)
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
            HStack(spacing: 7) {
                SchoolMark(size: 28)
                    .overlay { Circle().strokeBorder(FRBStyle.line, lineWidth: 0.75) }
                    .accessibilityHidden(true)
                Text(title)
            }.fixedSize()
            Text(title).minimumScaleFactor(0.8)
        }
        .font(.system(.headline, design: .rounded, weight: .bold)).lineLimit(1)
        .foregroundStyle(FRBStyle.heading)
        .accessibilityAddTraits(.isHeader)
    }
}

// Colori e illustrazioni della sola app. Il widget conserva il tema condiviso.
enum DeskStyle {
    static let ink = Color(red: 0.09, green: 0.17, blue: 0.40)
    static let iris = Color(red: 0.24, green: 0.31, blue: 0.79)
    static let ocean = Color(red: 0.0, green: 0.39, blue: 0.43)
    static let mint = Color(red: 0.43, green: 0.93, blue: 0.82)
    static let apricot = Color(red: 1.0, green: 0.72, blue: 0.45)
    static let cover = LinearGradient(colors: [ink, iris], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let title = Font.system(.title2, design: .rounded, weight: .bold)
    static let heading = Font.system(.headline, design: .rounded, weight: .bold)
}

/// Quaderno a spirale disegnato in punti, senza bitmap o asset esterni.
struct Notebook: View {
    let symbol: String
    var accent = DeskStyle.mint
    var size: CGFloat = 88

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9).fill(accent)
                .frame(width: 62, height: 74).rotationEffect(.degrees(-15)).offset(x: -6, y: 3)
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 8).fill(.white)
                VStack(spacing: 6) {
                    Image(systemName: symbol).font(.system(size: 23, weight: .bold))
                        .symbolRenderingMode(.hierarchical).foregroundStyle(DeskStyle.ink)
                        .frame(height: 27)
                    Capsule().fill(DeskStyle.iris.opacity(0.35)).frame(width: 38, height: 3)
                    Capsule().fill(DeskStyle.iris.opacity(0.20)).frame(width: 27, height: 3)
                }.padding(.top, 16)
                HStack(spacing: 6) {
                    ForEach(0..<5, id: \.self) { _ in
                        Capsule().fill(DeskStyle.ink).frame(width: 3, height: 11)
                    }
                }.offset(y: -5)
            }
            .frame(width: 60, height: 72)
            .shadow(color: DeskStyle.ink.opacity(0.20), radius: 6, y: 4)
            .rotationEffect(.degrees(9)).offset(x: 6, y: -2)
            Image(systemName: "sparkle").font(.system(size: 16)).foregroundStyle(accent).offset(x: -36, y: -36)
        }
        .frame(width: 96, height: 96)
        .scaleEffect(size / 96).frame(width: size, height: size)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct HomeSurface: ViewModifier {
    func body(content: Content) -> some View {
        let edge = RoundedRectangle(cornerRadius: 20, style: .continuous)
        content.background(FRBStyle.surface, in: edge)
            .overlay { edge.strokeBorder(FRBStyle.line.opacity(0.65), lineWidth: 0.75).allowsHitTesting(false) }
            .shadow(color: DeskStyle.ink.opacity(0.035), radius: 8, y: 4)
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
            .background(FRBStyle.blue.opacity(0.09),in:RoundedRectangle(cornerRadius:size * 0.32))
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
        DeskStyle.cover.overlay(alignment:.trailing) {
            SchoolArcs().frame(width:148)
        }.clipShape(RoundedRectangle(cornerRadius:20, style:.continuous))
    }
}

struct PrimaryAction: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.headline).frame(maxWidth:.infinity,minHeight:48)
            .foregroundStyle(.white).background(DeskStyle.iris,in:RoundedRectangle(cornerRadius:16, style:.continuous))
            .contentShape(Rectangle())
    }
}

/// Il PNG ha un fondo bianco opaco. Il ritaglio comprende sia il fondo sia l'immagine.
private struct SchoolMark: View {
    let size: CGFloat

    var body: some View {
        Image("Brand").renderingMode(.original).resizable().interpolation(.high)
            .scaledToFit().padding(size * 0.06)
            .frame(width: size, height: size)
            .background(.white).clipShape(Circle())
            .accessibilityHidden(true)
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
            AccessStyle.blue.ignoresSafeArea()
            ScrollView {
                VStack(spacing: compact ? 12 : 20) {
                    SchoolMark(size: size)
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

enum AccessStyle {
    static let blue = Color(red: 0, green: 0.4, blue: 0.8)
    static let subdued = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.72, green: 0.80, blue: 0.88, alpha: 1)
            : UIColor(red: 0.27, green: 0.36, blue: 0.44, alpha: 1)
    })
}

private struct AccessHeader: View {
    let backTitle: String
    let back: (() -> Void)?

    var body: some View {
        HStack(spacing: 0) {
            if let back {
                Button(action: back) {
                    Image(systemName: "arrow.left").font(.title3.weight(.semibold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(SchoolPressStyle()).accessibilityLabel(backTitle)
            }
            HStack(spacing: 12) {
                SchoolMark(size: 46)
                Text("Francesco Redi").font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            if back != nil { Color.clear.frame(width: 44, height: 1) }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 12)
        .frame(maxWidth: 560).frame(maxWidth: .infinity)
        .background(AccessStyle.blue.ignoresSafeArea(edges: [.top, .horizontal]))
    }
}

/// Pittogrammi decorativi. La tessera riprende i colori della scuola e il tricolore.
enum AccessIllustration: View {
    case identity, recovery, password, suspended, verification

    var body: some View {
        Group {
            switch self {
            case .identity:
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Image(systemName: "person.fill").font(.system(size: 26))
                        VStack(alignment: .leading, spacing: 6) {
                            Capsule().frame(width: 32, height: 3)
                            Capsule().frame(width: 23, height: 3).opacity(0.65)
                        }
                    }.frame(width: 92, height: 52)
                    SchoolTricolor().frame(width: 72, height: 4).padding(.bottom, 9)
                }
                .background(FRBStyle.blue.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(lineWidth: 2.5) }
            case .recovery: Image(systemName: "envelope.open.fill")
            case .password: Image(systemName: "key.fill")
            case .suspended: Image(systemName: "lock.fill").foregroundStyle(FRBStyle.missing)
            case .verification: Image(systemName: "envelope.badge.fill")
            }
        }
        .font(.system(size: 58, weight: .regular))
        .symbolRenderingMode(.hierarchical).foregroundStyle(FRBStyle.blue)
        .accessibilityHidden(true)
    }
}

/// La testata occupa spazio proprio. Tutto il modulo, compresi titolo e messaggi,
/// scorre in un'unica colonna e rimane raggiungibile con la tastiera aperta.
struct AccessPage<Content: View>: View {
    let title: String
    let detail: String
    var illustration: AccessIllustration? = nil
    var step: Int? = nil
    var backTitle = "Torna ad Accedi"
    var back: (() -> Void)? = nil
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var scheme
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let compact = height == .compact || typeSize.isAccessibilitySize
        VStack(spacing: 0) {
            AccessHeader(backTitle: backTitle, back: back)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(spacing: 10) {
                        if let step {
                            Text("Passaggio \(step) di 2").font(.subheadline.weight(.semibold))
                                .foregroundStyle(FRBStyle.blue)
                            HStack(spacing: 6) {
                                ForEach(1...2, id: \.self) { part in
                                    Capsule().fill(FRBStyle.blue.opacity(part <= step ? 1 : 0.18))
                                }
                            }.frame(width: 120, height: 4).accessibilityHidden(true)
                        }
                        if let illustration, !compact {
                            illustration.padding(.bottom, 8)
                        }
                        Text(title).font(.title.bold()).foregroundStyle(FRBStyle.heading)
                            .accessibilityAddTraits(.isHeader)
                        if !detail.isEmpty {
                            Text(detail).font(.body).foregroundStyle(AccessStyle.subdued)
                        }
                    }
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 20) { content() }
                        .textFieldStyle(.plain)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: 460, alignment: .leading)
                .padding(.horizontal, typeSize.isAccessibilitySize ? 16 : 24)
                .padding(.top, compact ? 16 : step == nil ? 36 : 24).padding(.bottom, 32)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .background(scheme == .dark ? FRBStyle.canvas : Color.white)
        .toolbar(.hidden, for: .navigationBar)
    }
}

struct AccessField<Content: View>: View {
    let title: String
    var focused = false
    var problem: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        let ink = problem != nil ? FRBStyle.missing : focused ? FRBStyle.blue : FRBStyle.heading
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.subheadline.weight(.semibold))
                .foregroundStyle(ink).accessibilityHidden(true)
            content().font(.body)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            Rectangle().fill(focused || problem != nil ? ink : AccessStyle.subdued.opacity(0.8))
                .frame(height: focused || problem != nil ? 2 : 1)
                .frame(height: 2)
            if let problem {
                Label(problem, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote).foregroundStyle(FRBStyle.missing)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            }
        }
    }
}

struct AccessButtonStyle: ButtonStyle {
    var outlined = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let fill = enabled ? AccessStyle.blue : Color(red: 0.31, green: 0.44, blue: 0.57)
        configuration.label
            .font(.headline).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 24).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(outlined ? FRBStyle.blue : Color.white)
            .background(outlined ? Color.clear : fill, in: Capsule())
            .overlay {
                if outlined { Capsule().strokeBorder(FRBStyle.blue, lineWidth: 1.5) }
            }
            .contentShape(Rectangle()).opacity(configuration.isPressed ? 0.72 : 1)
    }
}
