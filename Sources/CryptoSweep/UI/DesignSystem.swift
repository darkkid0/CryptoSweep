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
                displayName: "Ethereum 代币"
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
                displayName: "TRON 代币"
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
            }
            .foregroundColor(isSubtle ? (isHovered ? .primary : .secondary) : (isHovered ? tint : tint.opacity(0.88)))
            .padding(.horizontal, 8)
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
    var copiedText: String = "已复制地址"
    var helpText: String = "点击复制完整地址"

    @State private var copied = false
    @State private var isHovered = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        Button {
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
                Text(copied ? copiedText : displayText)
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
        .help(helpText)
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
    var help: String = "复制"

    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        Button {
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
        .help(copied ? "已复制" : help)
        .accessibilityLabel(help)
        .onDisappear {
            resetTask?.cancel()
        }
    }
}

struct ExplorerLinkButton: View {
    let url: URL?
    var help: String = "在区块浏览器中查看"

    @State private var isHovered = false

    var body: some View {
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
            .help(help)
            .accessibilityLabel(help)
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

// MARK: - Height Measurement Helper

struct ContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}
