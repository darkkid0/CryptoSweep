import SwiftUI
import AppKit

// MARK: - Chain & Token Visual Identity

struct ChainStyle {
    let color: Color
    let monogram: String
    let shortLabel: String
    let displayName: String

    static func forChain(_ chain: Chain) -> ChainStyle {
        switch chain {
        case .btc:
            return ChainStyle(
                color: Color(red: 0.96, green: 0.56, blue: 0.11),
                monogram: "₿",
                shortLabel: "BTC",
                displayName: "Bitcoin"
            )
        case .eth:
            return ChainStyle(
                color: Color(red: 0.36, green: 0.44, blue: 0.89),
                monogram: "Ξ",
                shortLabel: "ETH",
                displayName: "Ethereum"
            )
        case .erc20:
            return ChainStyle(
                color: Color(red: 0.22, green: 0.54, blue: 0.88),
                monogram: "E",
                shortLabel: "ERC20",
                displayName: L("common.chain_eth_token")
            )
        case .tron:
            return ChainStyle(
                color: Color(red: 0.89, green: 0.22, blue: 0.27),
                monogram: "T",
                shortLabel: "TRX",
                displayName: "TRON"
            )
        case .trc20:
            return ChainStyle(
                color: Color(red: 0.11, green: 0.63, blue: 0.49),
                monogram: "₮",
                shortLabel: "TRC20",
                displayName: L("common.chain_tron_token")
            )
        }
    }

    static func tokenColor(symbol: String, fallback: Color) -> Color {
        switch symbol.uppercased() {
        case "BTC", "WBTC":
            return Color(red: 0.96, green: 0.56, blue: 0.11)
        case "ETH", "WETH":
            return Color(red: 0.36, green: 0.44, blue: 0.89)
        case "TRX", "WTRX":
            return Color(red: 0.89, green: 0.22, blue: 0.27)
        case "USDT":
            return Color(red: 0.15, green: 0.63, blue: 0.48)
        case "USDC", "TUSD":
            return Color(red: 0.16, green: 0.46, blue: 0.82)
        case "DAI", "USDD":
            return Color(red: 0.90, green: 0.65, blue: 0.15)
        case "LINK":
            return Color(red: 0.22, green: 0.37, blue: 0.84)
        case "UNI":
            return Color(red: 0.95, green: 0.25, blue: 0.52)
        case "AAVE":
            return Color(red: 0.56, green: 0.38, blue: 0.78)
        case "SHIB":
            return Color(red: 0.93, green: 0.39, blue: 0.16)
        default:
            return fallback
        }
    }

    static func tokenMonogram(symbol: String, fallbackChain: Chain) -> String {
        switch symbol.uppercased() {
        case "BTC", "WBTC": return "₿"
        case "ETH", "WETH": return "Ξ"
        case "USDT": return "₮"
        case "USDC": return "$"
        default:
            let upper = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if let first = upper.first { return String(first) }
            return forChain(fallbackChain).monogram
        }
    }
}

// MARK: - Badges & Pills

struct ChainBadge: View {
    let color: Color
    let monogram: String
    var size: CGFloat = 30
    var statusColor: Color? = nil

    init(chain: Chain, symbol: String? = nil, size: CGFloat = 30, statusColor: Color? = nil) {
        let style = ChainStyle.forChain(chain)
        if let symbol, !symbol.isEmpty {
            self.color = ChainStyle.tokenColor(symbol: symbol, fallback: style.color)
            self.monogram = ChainStyle.tokenMonogram(symbol: symbol, fallbackChain: chain)
        } else {
            self.color = style.color
            self.monogram = style.monogram
        }
        self.size = size
        self.statusColor = statusColor
    }

    init(symbol: String, chain: Chain, size: CGFloat = 24) {
        let style = ChainStyle.forChain(chain)
        self.color = ChainStyle.tokenColor(symbol: symbol, fallback: style.color)
        self.monogram = ChainStyle.tokenMonogram(symbol: symbol, fallbackChain: chain)
        self.size = size
        self.statusColor = nil
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [color.opacity(0.22), color.opacity(0.11)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    Circle()
                        .strokeBorder(color.opacity(0.32), lineWidth: 0.75)
                )
                .overlay(
                    Text(monogram)
                        .font(.system(size: size * 0.48, weight: .semibold, design: .rounded))
                        .foregroundColor(color)
                )
                .frame(width: size, height: size)

            if let statusColor {
                Circle()
                    .fill(statusColor)
                    .frame(width: max(8, size * 0.28), height: max(8, size * 0.28))
                    .overlay(
                        Circle()
                            .strokeBorder(Color(nsColor: .controlBackgroundColor), lineWidth: 1.5)
                    )
                    .offset(x: 1, y: 1)
            }
        }
        .frame(width: size, height: size)
    }
}

struct PillTag: View {
    let text: String
    var color: Color = .secondary
    var icon: String? = nil
    var filled: Bool = false

    var body: some View {
        HStack(spacing: 3) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 8.5, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
        .foregroundColor(filled ? .white : color)
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2.5)
        .background(
            Capsule()
                .fill(filled ? color : color.opacity(0.12))
        )
        .overlay(
            Capsule()
                .strokeBorder(filled ? Color.clear : color.opacity(0.20), lineWidth: 0.5)
        )
    }
}

// MARK: - Surface Cards & Visual Gauges

struct SurfaceCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 11
    var fillOpacity: Double = 0.82
    var tint: Color? = nil
    var borderColor: Color = Color.primary.opacity(0.08)
    var borderWidth: CGFloat = 0.75
    var elevated: Bool = false

    func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(fillOpacity))
                    if let tint {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(tint)
                    }
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: borderWidth)
            )
            .shadow(color: elevated ? Color.black.opacity(0.06) : Color.black.opacity(0.025), radius: elevated ? 5 : 2, x: 0, y: elevated ? 2 : 1)
    }
}

extension View {
    func surfaceCard(
        cornerRadius: CGFloat = 11,
        fillOpacity: Double = 0.82,
        tint: Color? = nil,
        borderColor: Color = Color.primary.opacity(0.08),
        borderWidth: CGFloat = 0.75,
        elevated: Bool = false
    ) -> some View {
        modifier(SurfaceCardModifier(
            cornerRadius: cornerRadius,
            fillOpacity: fillOpacity,
            tint: tint,
            borderColor: borderColor,
            borderWidth: borderWidth,
            elevated: elevated
        ))
    }
}

/// Multi-segment portfolio allocation bar (razor-thin native macOS style).
struct AllocationBar: View {
    struct Segment: Identifiable {
        let id: String
        let symbol: String
        let share: Double
        let color: Color
    }

    let segments: [Segment]

    var body: some View {
        if !segments.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                GeometryReader { proxy in
                    let gap: CGFloat = segments.count > 1 ? 2 : 0
                    let usableWidth = max(0, proxy.size.width - gap * CGFloat(max(0, segments.count - 1)))
                    let rawWidths = segments.map { max(3.0, usableWidth * CGFloat(max(0, $0.share))) }
                    let rawSum = rawWidths.reduce(0, +)
                    let scale: CGFloat = (rawSum > usableWidth && rawSum > 0) ? (usableWidth / rawSum) : 1.0
                    HStack(spacing: gap) {
                        ForEach(Array(segments.enumerated()), id: \.element.id) { idx, seg in
                            Capsule()
                                .fill(seg.color.opacity(0.85))
                                .frame(width: max(1, rawWidths[idx] * scale))
                        }
                    }
                    .frame(maxWidth: proxy.size.width, alignment: .leading)
                    .clipped()
                }
                .frame(height: 4.5)

                HStack(spacing: 10) {
                    ForEach(segments.prefix(4)) { seg in
                        HStack(spacing: 4) {
                            Circle()
                                .fill(seg.color)
                                .frame(width: 6, height: 6)
                            Text(seg.symbol)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.primary.opacity(0.82))
                            Text(String(format: "%.0f%%", seg.share * 100))
                                .font(.system(size: 10, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

/// Single-metric capsule gauge (e.g. TRON Energy ratio or holding share).
struct MetricBar: View {
    let ratio: Double
    let color: Color
    var height: CGFloat = 4

    var body: some View {
        let clamped = min(max(ratio, 0), 1)
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.07))
                if clamped > 0 {
                    Capsule()
                        .fill(color.opacity(0.80))
                        .frame(width: max(4, proxy.size.width * CGFloat(clamped)))
                }
            }
        }
        .frame(height: height)
    }
}

struct IconWell: View {
    let systemName: String
    var color: Color = .accentColor
    var size: CGFloat = 34
    var iconScale: CGFloat = 0.48

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [color.opacity(0.20), color.opacity(0.10)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .strokeBorder(color.opacity(0.28), lineWidth: 0.75)
            )
            .overlay(
                Image(systemName: systemName)
                    .font(.system(size: size * iconScale, weight: .semibold))
                    .foregroundColor(color)
            )
            .frame(width: size, height: size)
    }
}

// MARK: - Buttons & Feedback

struct ToolbarIconButton: View {
    let systemName: String
    let help: String
    var tint: Color = .secondary
    var hoverTint: Color = .primary
    var size: CGFloat = 26
    var isActive: Bool = false
    var isDisabled: Bool = false
    var isSpinning: Bool = false
    let action: () -> Void

    @State private var isHovered = false
    @State private var rotation: Double = 0

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(foregroundColor)
                .rotationEffect(.degrees(isSpinning ? rotation : 0))
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(backgroundFill)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .help(help)
        .accessibilityLabel(help)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .onAppear {
            if isSpinning {
                rotation = 0
                withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                    rotation = 360
                }
            }
        }
        .onChange(of: isSpinning) { spinning in
            if spinning {
                rotation = 0
                withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                    rotation = 360
                }
            } else {
                withAnimation(.easeOut(duration: 0.15)) {
                    rotation = 0
                }
            }
        }
    }

    private var foregroundColor: Color {
        if isDisabled { return .secondary.opacity(0.45) }
        if isActive { return .accentColor }
        return isHovered ? hoverTint : tint
    }

    private var backgroundFill: Color {
        if isActive { return Color.accentColor.opacity(0.14) }
        if isHovered && !isDisabled { return Color.primary.opacity(0.08) }
        return .clear
    }
}

struct FooterActionButton: View {
    let title: String
    let systemName: String
    var tint: Color = .primary
    var isSubtle: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemName)
                    .font(.system(size: 11.5, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: isSubtle ? .regular : .medium))
                    .lineLimit(1)
            }
            .foregroundColor(isSubtle ? (isHovered ? .primary : .secondary) : (isHovered ? tint : tint.opacity(0.88)))
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.08) : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}

struct CopyAddressPill: View {
    let textToCopy: String
    let displayText: String
    var showIcon: Bool = true
    var font: Font = .system(size: 11, design: .monospaced)
    var copiedText: String? = nil
    var helpText: String? = nil

    @ObservedObject private var localeState = AppLocaleState.shared
    @State private var copied = false
    @State private var isHovered = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        let _ = localeState.revision
        let resolvedCopied = copiedText ?? L("common.copied_address")
        let resolvedHelp = helpText ?? L("common.click_copy_full_address")
        Button {
            guard !textToCopy.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(textToCopy, forType: .string)
            resetTask?.cancel()
            withAnimation(.easeOut(duration: 0.15)) {
                copied = true
            }
            resetTask = Task {
                try? await Task.sleep(nanoseconds: 1_300_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    withAnimation(.easeOut(duration: 0.2)) {
                        copied = false
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(copied ? resolvedCopied : displayText)
                    .font(copied ? .system(size: 10.5, weight: .medium) : font)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if showIcon {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 9.5, weight: .medium))
                }
            }
            .foregroundColor(copied ? .green : (isHovered ? .primary : .secondary))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(copied ? Color.green.opacity(0.12) : (isHovered ? Color.primary.opacity(0.07) : .clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(resolvedHelp)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .onDisappear {
            resetTask?.cancel()
        }
    }
}

struct CopyIconButton: View {
    let textToCopy: String
    var help: String? = nil

    @ObservedObject private var localeState = AppLocaleState.shared
    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        let _ = localeState.revision
        let resolvedHelp = help ?? L("common.copy")
        Button {
            guard !textToCopy.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(textToCopy, forType: .string)
            resetTask?.cancel()
            withAnimation(.easeOut(duration: 0.15)) {
                copied = true
            }
            resetTask = Task {
                try? await Task.sleep(nanoseconds: 1_300_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    withAnimation(.easeOut(duration: 0.2)) {
                        copied = false
                    }
                }
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(copied ? .green : .secondary)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(copied ? L("common.copied") : resolvedHelp)
        .accessibilityLabel(resolvedHelp)
        .onDisappear {
            resetTask?.cancel()
        }
    }
}

struct ExplorerLinkButton: View {
    let url: URL?
    var help: String? = nil

    @ObservedObject private var localeState = AppLocaleState.shared
    @State private var isHovered = false

    var body: some View {
        let _ = localeState.revision
        let resolvedHelp = help ?? L("common.view_explorer")
        if let url {
            Button {
                NSWorkspace.shared.open(url)
            } label: {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(isHovered ? .accentColor : .secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(resolvedHelp)
            .accessibilityLabel(resolvedHelp)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovered = hovering
                }
            }
        }
    }
}

struct ToastPill: View {
    let message: String
    var systemName: String = "clock.badge.exclamationmark"
    var color: Color = .orange

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(color)
            Text(message)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(color.opacity(0.13))
        )
        .overlay(
            Capsule()
                .strokeBorder(color.opacity(0.28), lineWidth: 0.75)
        )
    }
}

// MARK: - Banners

enum BannerStyle {
    case info
    case success
    case warning
    case error

    var color: Color {
        switch self {
        case .info: return .accentColor
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }

    var icon: String {
        switch self {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }
}

struct BannerCard<Trailing: View>: View {
    let style: BannerStyle
    let title: String?
    let message: String
    var selectable: Bool = true
    @ViewBuilder var trailing: () -> Trailing

    init(
        style: BannerStyle,
        title: String? = nil,
        message: String,
        selectable: Bool = true,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.style = style
        self.title = title
        self.message = message
        self.selectable = selectable
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: style.icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(style.color)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                if let title {
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(style.color)
                }
                if !message.isEmpty {
                    if selectable {
                        Text(message)
                            .font(.system(size: 11.5))
                            .foregroundColor(style == .error ? .primary : .secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(message)
                            .font(.system(size: 11.5))
                            .foregroundColor(style == .error ? .primary : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Spacer(minLength: 4)
            trailing()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(style.color.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(style.color.opacity(0.24), lineWidth: 0.75)
        )
    }
}

// MARK: - Sheet Chrome

struct SheetHeader<Trailing: View>: View {
    let icon: String
    var tint: Color = .accentColor
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    init(
        icon: String,
        tint: Color = .accentColor,
        title: String,
        subtitle: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.icon = icon
        self.tint = tint
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                IconWell(systemName: icon, color: tint, size: 34, iconScale: 0.48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.primary)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(.ultraThinMaterial)
            Divider()
        }
    }
}

struct SheetFooter<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                content()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial)
        }
    }
}

// MARK: - Refined macOS Form Controls (Unified Sizing & Proportions)

struct AppButtonStyle: ButtonStyle {
    enum Variant {
        case primary
        case secondary
        case destructive
        case subtle
    }

    enum Size {
        case regular  // 30pt height — primary & footer actions
        case compact  // 28pt height — inline card & toolbar actions
        case mini     // 24pt height — preset chips & dense inline tags

        var height: CGFloat {
            switch self {
            case .regular: return 30
            case .compact: return 28
            case .mini: return 24
            }
        }

        var horizontalPadding: CGFloat {
            switch self {
            case .regular: return 14
            case .compact: return 11
            case .mini: return 9
            }
        }

        var minWidth: CGFloat {
            switch self {
            case .regular: return 68
            case .compact: return 0
            case .mini: return 0
            }
        }

        var fontSize: CGFloat {
            switch self {
            case .regular: return 12.5
            case .compact: return 12
            case .mini: return 11
            }
        }

        var cornerRadius: CGFloat {
            switch self {
            case .regular: return 7.5
            case .compact: return 6.5
            case .mini: return 6
            }
        }
    }

    let variant: Variant
    var size: Size = .regular
    var fullWidth: Bool = false
    var accent: Color = .accentColor

    init(_ variant: Variant = .secondary, size: Size = .regular, fullWidth: Bool = false, accent: Color = .accentColor) {
        self.variant = variant
        self.size = size
        self.fullWidth = fullWidth
        self.accent = accent
    }

    func makeBody(configuration: Configuration) -> some View {
        AppButtonBody(
            configuration: configuration,
            variant: variant,
            size: size,
            fullWidth: fullWidth,
            accent: accent
        )
    }

    private struct AppButtonBody: View {
        let configuration: Configuration
        let variant: Variant
        let size: Size
        let fullWidth: Bool
        let accent: Color

        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(.system(size: size.fontSize, weight: variant == .primary ? .semibold : .medium))
                .lineLimit(1)
                .foregroundColor(foregroundColor)
                .padding(.horizontal, size.horizontalPadding)
                .frame(minWidth: fullWidth ? nil : size.minWidth, maxWidth: fullWidth ? .infinity : nil)
                .frame(height: size.height)
                .fixedSize(horizontal: !fullWidth, vertical: false)
                .background(backgroundView)
                .overlay(borderOverlay)
                .shadow(color: shadowColor, radius: variant == .primary ? 2.5 : 1, x: 0, y: 0.75)
                .opacity(isEnabled ? 1.0 : 0.45)
                .scaleEffect(configuration.isPressed && isEnabled ? 0.985 : 1.0)
                .contentShape(RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous))
                .animation(.easeOut(duration: 0.12), value: isHovered)
                .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
                .onHover { hovering in
                    isHovered = hovering
                }
        }

        private var foregroundColor: Color {
            switch variant {
            case .primary:
                return .white
            case .secondary:
                return .primary
            case .destructive:
                return .red
            case .subtle:
                return isHovered ? .primary : .secondary
            }
        }

        @ViewBuilder
        private var backgroundView: some View {
            let shape = RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
            switch variant {
            case .primary:
                shape.fill(
                    LinearGradient(
                        colors: [
                            accent.opacity(configuration.isPressed ? 0.85 : (isHovered ? 1.0 : 0.96)),
                            accent.opacity(configuration.isPressed ? 0.78 : (isHovered ? 0.92 : 0.86))
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            case .secondary:
                shape.fill(
                    Color(nsColor: .controlBackgroundColor)
                        .opacity(configuration.isPressed ? 0.7 : 1.0)
                )
                .overlay(
                    shape.fill(
                        configuration.isPressed
                            ? Color.primary.opacity(0.08)
                            : (isHovered && isEnabled ? Color.primary.opacity(0.045) : Color.clear)
                    )
                )
            case .destructive:
                shape.fill(
                    Color.red.opacity(configuration.isPressed ? 0.20 : (isHovered && isEnabled ? 0.15 : 0.09))
                )
            case .subtle:
                shape.fill(
                    configuration.isPressed
                        ? Color.primary.opacity(0.10)
                        : (isHovered && isEnabled ? Color.primary.opacity(0.065) : Color.clear)
                )
            }
        }

        @ViewBuilder
        private var borderOverlay: some View {
            let shape = RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
            switch variant {
            case .primary:
                shape.strokeBorder(Color.white.opacity(0.20), lineWidth: 0.75)
            case .secondary:
                shape.strokeBorder(
                    Color.primary.opacity(isHovered && isEnabled ? 0.22 : 0.14),
                    lineWidth: 0.75
                )
            case .destructive:
                shape.strokeBorder(Color.red.opacity(0.28), lineWidth: 0.75)
            case .subtle:
                EmptyView()
            }
        }

        private var shadowColor: Color {
            guard isEnabled else { return .clear }
            switch variant {
            case .primary: return accent.opacity(0.22)
            case .secondary: return Color.black.opacity(0.05)
            case .destructive, .subtle: return .clear
            }
        }
    }
}

struct AppSwitchStyle: ToggleStyle {
    var compact: Bool = false
    var expand: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        AppSwitchBody(configuration: configuration, compact: compact, expand: expand)
    }

    private struct AppSwitchBody: View {
        let configuration: Configuration
        let compact: Bool
        let expand: Bool

        @Environment(\.isEnabled) private var isEnabled
        @ObservedObject private var localeState = AppLocaleState.shared

        var body: some View {
            let _ = localeState.revision
            HStack(spacing: compact ? 6 : 10) {
                configuration.label
                    .font(.system(size: compact ? 11 : 12.5))
                    .foregroundColor(isEnabled ? .primary : .secondary)
                if expand {
                    Spacer(minLength: 8)
                }
                Button {
                    guard isEnabled else { return }
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
                        configuration.isOn.toggle()
                    }
                } label: {
                    switchTrack(isOn: configuration.isOn)
                }
                .buttonStyle(.plain)
                .disabled(!isEnabled)
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(configuration.isOn ? L("common.on") : L("common.off"))
            .accessibilityAction {
                guard isEnabled else { return }
                withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
                    configuration.isOn.toggle()
                }
            }
        }

        private func switchTrack(isOn: Bool) -> some View {
            let trackW: CGFloat = compact ? 30 : 34
            let trackH: CGFloat = compact ? 17 : 19
            let thumbD: CGFloat = compact ? 13 : 15
            return ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule(style: .continuous)
                    .fill(isOn ? Color.accentColor : Color.primary.opacity(0.15))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                isOn ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.14),
                                lineWidth: 0.75
                            )
                    )
                    .frame(width: trackW, height: trackH)

                Circle()
                    .fill(Color.white)
                    .shadow(color: Color.black.opacity(0.18), radius: 1.5, x: 0, y: 0.75)
                    .frame(width: thumbD, height: thumbD)
                    .padding(2)
            }
            .opacity(isEnabled ? 1.0 : 0.45)
        }
    }
}

struct AppInputChromeModifier: ViewModifier {
    let isFocused: Bool
    var height: CGFloat = 30
    var cornerRadius: CGFloat = 7

    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .font(.system(size: 12.5))
            .padding(.horizontal, 10)
            .frame(height: height)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        isFocused ? Color.accentColor.opacity(0.80) : Color.primary.opacity(0.15),
                        lineWidth: isFocused ? 1.4 : 0.75
                    )
            )
            .shadow(
                color: isFocused ? Color.accentColor.opacity(0.14) : Color.black.opacity(0.03),
                radius: isFocused ? 2.5 : 0.8,
                x: 0,
                y: 0.5
            )
            .opacity(isEnabled ? 1.0 : 0.55)
    }
}

extension View {
    func appInputChrome(focused: Bool, height: CGFloat = 30, cornerRadius: CGFloat = 7) -> some View {
        modifier(AppInputChromeModifier(isFocused: focused, height: height, cornerRadius: cornerRadius))
    }
}

struct AppTextField: View {
    let placeholder: String
    @Binding var text: String
    var prefix: String? = nil
    var suffix: String? = nil
    var monospaced: Bool = false
    var alignment: TextAlignment = .leading
    var height: CGFloat = 30
    var onSubmit: (() -> Void)? = nil

    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            if let prefix {
                Text(prefix)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
            }
            TextField("", text: $text, prompt: Text(placeholder))
                .labelsHidden()
                .textFieldStyle(.plain)
                .font(monospaced ? .system(size: 12, design: .monospaced) : .system(size: 12.5))
                .monospacedDigit()
                .multilineTextAlignment(alignment)
                .focused($isFocused)
                .onSubmit {
                    onSubmit?()
                }
            if let suffix {
                Text(suffix)
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }
        }
        .appInputChrome(focused: isFocused, height: height)
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onTapGesture {
            if isEnabled && !isFocused { isFocused = true }
        }
    }
}

struct AppSecureField: View {
    let placeholder: String
    @Binding var text: String
    var height: CGFloat = 30
    var onSubmit: (() -> Void)? = nil

    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var isFocused: Bool

    var body: some View {
        SecureField("", text: $text, prompt: Text(placeholder))
            .labelsHidden()
            .textFieldStyle(.plain)
            .focused($isFocused)
            .onSubmit {
                onSubmit?()
            }
            .appInputChrome(focused: isFocused, height: height)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .onTapGesture {
                if isEnabled && !isFocused { isFocused = true }
            }
    }
}

struct AppMultilineTextField: View {
    let placeholder: String
    @Binding var text: String
    var monospaced: Bool = false
    var minLines: Int = 2
    var maxLines: Int = 4
    var minHeight: CGFloat = 64

    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var isFocused: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextField("", text: $text, prompt: Text(placeholder), axis: .vertical)
                .labelsHidden()
                .textFieldStyle(.plain)
                .font(monospaced ? .system(size: 12.5, design: .monospaced) : .system(size: 12.5))
                .lineLimit(minLines...maxLines)
                .focused($isFocused)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isFocused ? Color.accentColor.opacity(0.80) : Color.primary.opacity(0.15),
                    lineWidth: isFocused ? 1.4 : 0.75
                )
        )
        .shadow(
            color: isFocused ? Color.accentColor.opacity(0.14) : Color.black.opacity(0.03),
            radius: isFocused ? 2.5 : 0.8,
            x: 0,
            y: 0.5
        )
        .opacity(isEnabled ? 1.0 : 0.55)
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onTapGesture {
            if isEnabled && !isFocused { isFocused = true }
        }
    }
}

/// Sleek horizontal segmented control with optional SF Symbol icons or colored chain monograms.
/// Ideal for 2–5 choices so users can scan & switch in a single click without opening a dropdown.
struct AppSegmentedControl<T: Hashable>: View {
    struct Option: Identifiable {
        let value: T
        let label: String
        var icon: String? = nil
        var monogram: String? = nil
        var tint: Color? = nil
        var id: T { value }
    }

    @Binding var selection: T
    let options: [Option]
    var height: CGFloat = 30
    var compact: Bool = false

    @Environment(\.isEnabled) private var isEnabled
    @State private var hoveredValue: T?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { opt in
                segmentButton(opt)
            }
        }
        .padding(3)
        .frame(height: height)
        .fixedSize(horizontal: true, vertical: false)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.065))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
        )
        .opacity(isEnabled ? 1.0 : 0.48)
    }

    private func segmentButton(_ opt: Option) -> some View {
        let isSelected = selection == opt.value
        let isHovered = hoveredValue == opt.value
        let activeTint = opt.tint ?? Color.accentColor
        let innerHeight = max(20, height - 6)

        return Button {
            guard isEnabled else { return }
            withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                selection = opt.value
            }
        } label: {
            HStack(spacing: compact ? 4 : 5) {
                if let icon = opt.icon {
                    Image(systemName: icon)
                        .font(.system(size: compact ? 10.5 : 11.5, weight: .semibold))
                        .foregroundColor(isSelected ? activeTint : (opt.tint?.opacity(0.70) ?? .secondary))
                } else if let mono = opt.monogram {
                    Text(mono)
                        .font(.system(size: compact ? 10.5 : 11.5, weight: .bold, design: .rounded))
                        .foregroundColor(isSelected ? activeTint : (opt.tint?.opacity(0.75) ?? .secondary))
                }
                Text(opt.label)
                    .font(.system(size: compact ? 11.5 : 12, weight: isSelected ? .semibold : .medium))
                    .foregroundColor(isSelected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, compact ? 8.5 : 11)
            .frame(height: innerHeight)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isSelected
                            ? Color(nsColor: .controlBackgroundColor)
                            : (isHovered && isEnabled ? Color.primary.opacity(0.045) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isSelected ? Color.primary.opacity(0.11) : Color.clear, lineWidth: 0.6)
            )
            .shadow(
                color: isSelected ? Color.black.opacity(0.09) : Color.clear,
                radius: isSelected ? 2 : 0,
                x: 0,
                y: isSelected ? 0.8 : 0
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { hovering in
            hoveredValue = hovering ? opt.value : (hoveredValue == opt.value ? nil : hoveredValue)
        }
    }
}

private final class MenuAnchorBox: ObservableObject {
    weak var view: NSView?
}

private struct MenuAnchorRepresentable: NSViewRepresentable {
    let box: MenuAnchorBox

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        box.view = nsView
    }
}

private final class ClosureMenuTarget: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func invoke() { action() }
}

/// Native `NSMenu`-backed dropdown picker with genuine `30pt` bordered SwiftUI chrome
/// (bypasses macOS SwiftUI `Menu`'s stripping of custom borders & left-side chevron quirk).
struct AppMenuPicker<T: Hashable>: View {
    struct Option: Identifiable {
        let value: T
        let label: String
        var id: T { value }
    }

    @Binding var selection: T
    let options: [Option]
    var icon: String? = nil
    var width: CGFloat? = nil
    var height: CGFloat = 30

    @Environment(\.isEnabled) private var isEnabled
    @StateObject private var anchorBox = MenuAnchorBox()
    @State private var isHovered = false

    private var selectedLabel: String {
        options.first(where: { $0.value == selection })?.label ?? String(describing: selection)
    }

    var body: some View {
        Button {
            presentMenu()
        } label: {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                }
                Text(selectedLabel)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(width: width, height: height)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isHovered && isEnabled ? Color.primary.opacity(0.045) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        Color.primary.opacity(isHovered && isEnabled ? 0.22 : 0.14),
                        lineWidth: 0.75
                    )
            )
            .shadow(color: Color.black.opacity(0.045), radius: 1, x: 0, y: 0.5)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .background(MenuAnchorRepresentable(box: anchorBox))
        .opacity(isEnabled ? 1.0 : 0.45)
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private func presentMenu() {
        guard isEnabled, !options.isEmpty, let anchorView = anchorBox.view, anchorView.window != nil else { return }
        let menu = NSMenu()
        menu.minimumWidth = max(anchorView.bounds.width, 120)
        var targets: [ClosureMenuTarget] = []

        for opt in options {
            let target = ClosureMenuTarget {
                selection = opt.value
            }
            targets.append(target)
            let item = NSMenuItem(title: opt.label, action: #selector(ClosureMenuTarget.invoke), keyEquivalent: "")
            item.target = target
            if opt.value == selection {
                item.state = .on
            }
            menu.addItem(item)
        }

        let origin = NSPoint(x: 0, y: anchorView.isFlipped ? anchorView.bounds.height + 4 : -4)
        withExtendedLifetime(targets) {
            _ = menu.popUp(positioning: nil, at: origin, in: anchorView)
        }
        isHovered = false
    }
}

/// Native `NSMenu`-backed action button with crisp `28pt` bordered chrome and trailing chevron.
struct AppActionMenuButton: View {
    struct Item: Identifiable {
        let id: String
        let title: String
        let action: () -> Void
    }

    let title: String
    var icon: String? = nil
    let items: [Item]
    var height: CGFloat = 28

    @Environment(\.isEnabled) private var isEnabled
    @StateObject private var anchorBox = MenuAnchorBox()
    @State private var isHovered = false

    var body: some View {
        Button {
            presentMenu()
        } label: {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                }
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: height)
            .background(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .fill(isHovered && isEnabled ? Color.primary.opacity(0.045) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .strokeBorder(
                        Color.primary.opacity(isHovered && isEnabled ? 0.22 : 0.14),
                        lineWidth: 0.75
                    )
            )
            .shadow(color: Color.black.opacity(0.045), radius: 1, x: 0, y: 0.5)
            .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .background(MenuAnchorRepresentable(box: anchorBox))
        .opacity(isEnabled ? 1.0 : 0.45)
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private func presentMenu() {
        guard isEnabled, !items.isEmpty, let anchorView = anchorBox.view, anchorView.window != nil else { return }
        let menu = NSMenu()
        menu.minimumWidth = max(anchorView.bounds.width, 180)
        var targets: [ClosureMenuTarget] = []
        for itemData in items {
            let target = ClosureMenuTarget(itemData.action)
            targets.append(target)
            let menuItem = NSMenuItem(title: itemData.title, action: #selector(ClosureMenuTarget.invoke), keyEquivalent: "")
            menuItem.target = target
            menu.addItem(menuItem)
        }
        let origin = NSPoint(x: 0, y: anchorView.isFlipped ? anchorView.bounds.height + 4 : -4)
        withExtendedLifetime(targets) {
            _ = menu.popUp(positioning: nil, at: origin, in: anchorView)
        }
        isHovered = false
    }
}

struct AppStepperField: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step: Int = 1
    var suffix: String
    var valueWidth: CGFloat = 82
    var height: CGFloat = 28

    @Environment(\.isEnabled) private var isEnabled
    @ObservedObject private var localeState = AppLocaleState.shared
    @State private var hoverMinus = false
    @State private var hoverPlus = false

    private var canDecrement: Bool { value > range.lowerBound }
    private var canIncrement: Bool { value < range.upperBound }

    var body: some View {
        let _ = localeState.revision
        HStack(spacing: 0) {
            Button {
                value = max(range.lowerBound, value - step)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(canDecrement ? .primary : .secondary.opacity(0.4))
                    .frame(width: 28, height: height)
                    .background(hoverMinus && canDecrement && isEnabled ? Color.primary.opacity(0.06) : Color.clear)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canDecrement)
            .accessibilityLabel(L("common.decrease"))
            .onHover { hoverMinus = $0 }

            Divider()
                .frame(height: height - 10)

            Text("\(value)\(suffix)")
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .foregroundColor(.primary)
                .frame(minWidth: valueWidth)
                .padding(.horizontal, 8)

            Divider()
                .frame(height: height - 10)

            Button {
                value = min(range.upperBound, value + step)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(canIncrement ? .primary : .secondary.opacity(0.4))
                    .frame(width: 28, height: height)
                    .background(hoverPlus && canIncrement && isEnabled ? Color.primary.opacity(0.06) : Color.clear)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canIncrement)
            .accessibilityLabel(L("common.increase"))
            .onHover { hoverPlus = $0 }
        }
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .shadow(color: Color.black.opacity(0.04), radius: 1, x: 0, y: 0.5)
        .opacity(isEnabled ? 1.0 : 0.45)
    }
}

struct SettingsSectionCard<Content: View>: View {
    let title: String?
    @ViewBuilder let content: () -> Content

    init(_ title: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary)
                    .padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .surfaceCard(cornerRadius: 10, fillOpacity: 0.90)
        }
    }
}

struct SettingsRow<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var subtitleColor: Color = .secondary
    @ViewBuilder let trailing: () -> Trailing

    init(
        _ title: String,
        subtitle: String? = nil,
        subtitleColor: Color = .secondary,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.subtitleColor = subtitleColor
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundColor(subtitleColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 10)
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 46)
    }
}

struct SettingsDivider: View {
    var body: some View {
        Divider()
            .padding(.leading, 14)
    }
}

// MARK: - Height Measurement Helper

struct ContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

// MARK: - Reusable GitHub Software Update Card

struct SoftwareUpdateCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var localeState = AppLocaleState.shared
    @State private var showReleaseNotes = false
    @State private var cachedEligibility: UpdateService.InstallEligibility? = nil

    var body: some View {
        let _ = localeState.revision
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: headerIcon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(headerTint)
                Text(L("update.section_title"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                PillTag(text: "v\(AppInfo.shortVersion)", color: .secondary)
                Spacer(minLength: 6)
                headerTrailingAction
            }

            statusContent
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(cornerRadius: 10)
        .onAppear {
            cachedEligibility = UpdateService.evaluateInstallTarget()
        }
        .onChange(of: localeState.revision) { _ in
            cachedEligibility = UpdateService.evaluateInstallTarget()
        }
        .onChange(of: model.updateState) { nextState in
            switch nextState {
            case .available, .failed:
                cachedEligibility = UpdateService.evaluateInstallTarget()
            default:
                break
            }
        }
    }

    private var headerIcon: String {
        switch model.updateState {
        case .available: return "arrow.down.circle.fill"
        case .upToDate: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        default: return "arrow.triangle.2.circlepath.circle.fill"
        }
    }

    private var headerTint: Color {
        switch model.updateState {
        case .available: return .accentColor
        case .upToDate: return .green
        case .failed: return .orange
        default: return .accentColor
        }
    }

    @ViewBuilder
    private var headerTrailingAction: some View {
        switch model.updateState {
        case .checking, .installing:
            ProgressView().controlSize(.mini)
        case .downloading, .verifying:
            Button(L("common.cancel")) {
                model.cancelUpdate()
            }
            .buttonStyle(AppButtonStyle(.secondary, size: .compact))
        default:
            Button {
                model.checkForUpdates(manual: true)
            } label: {
                Label(L("update.check_now"), systemImage: "arrow.clockwise")
            }
            .buttonStyle(AppButtonStyle(.secondary, size: .compact))
        }
    }

    @ViewBuilder
    private var statusContent: some View {
        switch model.updateState {
        case .idle:
            VStack(alignment: .leading, spacing: 4) {
                if let checked = model.lastUpdateCheckAt {
                    Text(L("update.last_checked", Format.timeAgo(checked)))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Text(L("update.clean_note"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

        case .checking:
            Text(L("update.checking"))
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)

        case .upToDate(let checkedAt):
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    PillTag(text: L("update.up_to_date"), color: .green, icon: "checkmark")
                    Text(L("update.last_checked", Format.timeAgo(checkedAt)))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Text(L("update.clean_note"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

        case .available(let release):
            availableReleaseBody(release)

        case .downloading(let release, let progress):
            VStack(alignment: .leading, spacing: 6) {
                let pct = min(100, max(0, Int((progress * 100).rounded())))
                Text(L("update.downloading", release.tagName, pct))
                    .font(.system(size: 11.5, weight: .medium))
                MetricBar(ratio: progress, color: .accentColor, height: 6)
            }

        case .verifying:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("update.verifying"))
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }

        case .installing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("update.installing"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.accentColor)
            }

        case .failed(let message, let canRetryInstall):
            VStack(alignment: .leading, spacing: 8) {
                BannerCard(style: .error, message: message.text, selectable: false)
                HStack(spacing: 8) {
                    if canRetryInstall,
                       let release = model.availableUpdate,
                       release.canOneClickInstall,
                       let eligibility = cachedEligibility,
                       case .eligible = eligibility {
                        Button {
                            model.startOneClickUpdate()
                        } label: {
                            Label(L("common.retry"), systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(AppButtonStyle(.primary, size: .compact))
                        .disabled(model.isTransferBusy || model.isVaultMutationBusy || model.isSyncingCloud)
                    } else if !canRetryInstall {
                        Button {
                            model.checkForUpdates(manual: true)
                        } label: {
                            Label(L("common.retry"), systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(AppButtonStyle(.primary, size: .compact))
                    }
                    Button {
                        model.openReleasePage()
                    } label: {
                        Label(L("update.open_releases"), systemImage: "arrow.up.right.square")
                    }
                    .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                }
            }
        }
    }

    @ViewBuilder
    private func availableReleaseBody(_ release: UpdateService.ReleaseInfo) -> some View {
        let eligibility = cachedEligibility
        let isBusyOther = model.isTransferBusy || model.isVaultMutationBusy || model.isSyncingCloud

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                PillTag(text: L("update.available_title", release.tagName), color: .accentColor, icon: "sparkles", filled: true)
                if release.zipSizeBytes > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: release.zipSizeBytes, countStyle: .file))
                        .font(.system(size: 10.5, design: .rounded))
                        .foregroundColor(.secondary)
                }
                Spacer(minLength: 4)
                if model.ignoredUpdateTag != release.tagName {
                    Button(L("update.ignore_version")) {
                        model.ignoreAvailableUpdate()
                    }
                    .buttonStyle(AppButtonStyle(.subtle, size: .mini))
                }
            }

            if !release.releaseNotes.isEmpty {
                DisclosureGroup(L("update.release_notes"), isExpanded: $showReleaseNotes) {
                    ScrollView {
                        Text(release.releaseNotes)
                            .font(.system(size: 11))
                            .foregroundColor(.primary.opacity(0.9))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    }
                    .frame(maxHeight: 130)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(0.035))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                    )
                    .padding(.top, 4)
                }
                .font(.system(size: 11.5, weight: .medium))
            }

            HStack(spacing: 8) {
                if release.canOneClickInstall, let eligibility, case .eligible = eligibility {
                    Button {
                        model.startOneClickUpdate()
                    } label: {
                        Label(L("update.install_now"), systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(AppButtonStyle(.primary, size: .compact))
                    .disabled(isBusyOther)
                }

                Button {
                    model.openReleasePage()
                } label: {
                    Label(L("update.open_releases"), systemImage: "arrow.up.right.square")
                }
                .buttonStyle(AppButtonStyle(.secondary, size: .compact))
            }

            if isBusyOther {
                BannerCard(style: .warning, message: L("update.busy_guard"), selectable: false)
            } else if let eligibility, case .ineligible(let reason) = eligibility {
                BannerCard(style: .info, message: reason.text, selectable: false)
            } else if !release.canOneClickInstall {
                BannerCard(style: .info, message: L("update.error.missing_assets"), selectable: false)
            } else {
                Text(L("update.clean_note"))
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
