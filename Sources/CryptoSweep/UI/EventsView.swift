import SwiftUI
import AppKit

// MARK: - Events

struct EventsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedFilter = "all"
    @State private var confirmClear = false

    private let filters: [(id: String, label: String, icon: String, color: Color)] = [
        ("all", "全部", "tray.full", .accentColor),
        ("error", "错误", "xmark.octagon.fill", .red),
        ("warn", "警告", "exclamationmark.triangle.fill", .orange),
        ("sweep", "转账", "arrow.left.arrow.right.circle.fill", .blue),
        ("info", "信息", "info.circle.fill", .secondary),
    ]

    private var filteredEvents: [EventLog.Event] {
        guard selectedFilter != "all" else { return model.events }
        return model.events.filter { entry in
            switch selectedFilter {
            case "info":
                return entry.level != "error" && entry.level != "warn" && entry.level != "sweep"
            default:
                return entry.level == selectedFilter
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                icon: "list.bullet.rectangle.portrait.fill",
                tint: .accentColor,
                title: "最近事件",
                subtitle: "共 \(model.events.count) 条日志记录"
            )

            if !model.events.isEmpty {
                HStack(spacing: 8) {
                    AppSegmentedControl(
                        selection: $selectedFilter,
                        options: filters.map { filter in
                            .init(
                                value: filter.id,
                                label: "\(filter.label) \(count(for: filter.id))",
                                icon: filter.icon,
                                tint: filter.color
                            )
                        },
                        height: 30,
                        compact: true
                    )
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(Color(nsColor: .windowBackgroundColor))
                Divider()
            }

            if filteredEvents.isEmpty {
                VStack(spacing: 8) {
                    IconWell(
                        systemName: model.events.isEmpty ? "tray" : "line.3.horizontal.decrease.circle",
                        color: .secondary,
                        size: 40,
                        iconScale: 0.48
                    )
                    Text(model.events.isEmpty ? "暂无事件记录" : "当前筛选下无匹配事件")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, 36)
                .background(Color(nsColor: .windowBackgroundColor))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(filteredEvents.enumerated()), id: \.element.id) { idx, event in
                            HStack(alignment: .top, spacing: 10) {
                                Text(Format.dateTime(event.time))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .frame(width: 96, alignment: .leading)
                                    .padding(.top, 1)

                                PillTag(text: levelLabel(event.level), color: levelColor(event.level))
                                    .frame(width: 44, alignment: .center)

                                Text(event.message)
                                    .font(.system(size: 12))
                                    .foregroundColor(.primary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)

                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 8)
                            .background(idx.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.025))

                            if idx < filteredEvents.count - 1 {
                                Divider().padding(.leading, 20)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .background(Color(nsColor: .windowBackgroundColor))
            }

            SheetFooter {
                if !model.events.isEmpty {
                    Button {
                        model.exportEvents()
                    } label: {
                        Label("导出日志…", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                    Button(role: .destructive) {
                        confirmClear = true
                    } label: {
                        Label("清空", systemImage: "trash")
                    }
                    .buttonStyle(AppButtonStyle(.destructive, size: .regular))
                }
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(AppButtonStyle(.primary, size: .regular))
                    .keyboardShortcut(.cancelAction)
            }
        }
        .frame(width: 560)
        .frame(minHeight: 360, maxHeight: 580)
        .onChange(of: model.isLocked) { locked in
            if locked {
                confirmClear = false
                dismiss()
            }
        }
        .confirmationDialog("确认清空全部事件日志？", isPresented: $confirmClear) {
            Button("清空日志", role: .destructive) { model.clearEvents() }
            Button("取消", role: .cancel) {}
        }
    }

    private func count(for filterID: String) -> Int {
        switch filterID {
        case "all": return model.events.count
        case "info":
            return model.events.filter { $0.level != "error" && $0.level != "warn" && $0.level != "sweep" }.count
        default:
            return model.events.filter { $0.level == filterID }.count
        }
    }

    private func levelLabel(_ level: String) -> String {
        switch level {
        case "error": return "错误"
        case "warn": return "警告"
        case "sweep": return "转账"
        default: return "信息"
        }
    }

    private func levelColor(_ level: String) -> Color {
        switch level {
        case "error": return .red
        case "warn": return .orange
        case "sweep": return .blue
        default: return .secondary
        }
    }
}
