import SwiftUI
import AppKit

// MARK: - Events

struct EventsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var localeState = AppLocaleState.shared
    @Environment(\.dismiss) private var dismiss
    @State private var selectedFilter = "all"
    @State private var confirmClear = false

    private var filters: [(id: String, label: String, icon: String, color: Color)] {
        [
            ("all", L("events.filter.all"), "tray.full", .accentColor),
            ("error", L("events.filter.error"), "xmark.octagon.fill", .red),
            ("warn", L("events.filter.warn"), "exclamationmark.triangle.fill", .orange),
            ("sweep", L("events.filter.sweep"), "arrow.left.arrow.right.circle.fill", .blue),
            ("info", L("events.filter.info"), "info.circle.fill", .secondary),
        ]
    }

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
        let _ = localeState.revision
        VStack(spacing: 0) {
            SheetHeader(
                icon: "list.bullet.rectangle.portrait.fill",
                tint: .accentColor,
                title: L("events.title"),
                subtitle: L("events.subtitle", model.events.count)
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
                    Text(model.events.isEmpty ? L("events.empty") : L("events.empty_filtered"))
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
                                    .frame(minWidth: 58, alignment: .center)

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
                        Label(L("events.export"), systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                    Button(role: .destructive) {
                        confirmClear = true
                    } label: {
                        Label(L("common.clear"), systemImage: "trash")
                    }
                    .buttonStyle(AppButtonStyle(.destructive, size: .regular))
                }
                Spacer()
                Button(L("common.close")) { dismiss() }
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
        .confirmationDialog(L("events.clear_confirm_title"), isPresented: $confirmClear) {
            Button(L("events.clear_confirm_btn"), role: .destructive) { model.clearEvents() }
            Button(L("common.cancel"), role: .cancel) {}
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
        case "error": return L("events.level.error")
        case "warn": return L("events.level.warn")
        case "sweep": return L("events.level.sweep")
        default: return L("events.level.info")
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
