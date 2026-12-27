import SwiftUI
import AppKit

// MARK: - Events

struct EventsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedFilter = "all"
    @State private var confirmClear = false

    private let filters: [(id: String, label: String, color: Color)] = [
        ("all", "全部", .accentColor),
        ("error", "错误", .red),
        ("warn", "警告", .orange),
        ("sweep", "转账", .blue),
        ("info", "信息", .secondary),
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
                HStack(spacing: 6) {
                    ForEach(filters, id: \.id) { filter in
                        let isSelected = selectedFilter == filter.id
                        Button {
                            withAnimation(.easeOut(duration: 0.14)) {
                                selectedFilter = filter.id
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(filter.label)
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                                Text("\(count(for: filter.id))")
                                    .font(.system(size: 10, weight: .medium, design: .rounded))
                                    .monospacedDigit()
                                    .opacity(isSelected ? 0.9 : 0.65)
                            }
                            .foregroundColor(isSelected ? .white : .primary.opacity(0.8))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(isSelected ? filter.color : Color.primary.opacity(0.06))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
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
            }

            SheetFooter {
                if !model.events.isEmpty {
                    Button {
                        model.exportEvents()
                    } label: {
                        Label("导出日志…", systemImage: "square.and.arrow.up")
                    }
                    Button(role: .destructive) {
                        confirmClear = true
                    } label: {
                        Label("清空", systemImage: "trash")
                    }
                }
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 560)
        .frame(minHeight: 360, maxHeight: 580)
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
