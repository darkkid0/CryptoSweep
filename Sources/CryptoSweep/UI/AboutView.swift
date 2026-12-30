import SwiftUI
import AppKit

// MARK: - App metadata

enum AppInfo {
    static var shortVersion: String {
        let v = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return v.isEmpty ? "1.3.0" : v
    }

    static var buildNumber: String {
        let b = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return b.isEmpty ? "1" : b
    }

    static var versionLabel: String {
        "v\(shortVersion) (Build \(buildNumber))"
    }

    static var architecture: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }

    static let repoURL = URL(string: "https://github.com/darkkid0/CryptoSweep")!
    static let releasesURL = URL(string: "https://github.com/darkkid0/CryptoSweep/releases")!
    static let licenseURL = URL(string: "https://github.com/the-shop/mitnc")!
    static let licenseShortName = "MITNC-1.0"
    static let licenseSPDX = "LicenseRef-MITNC-1.0"
    static let copyright = "Copyright © 2026 CryptoSweep Contributors"

    static var diagnosticSummary: String {
        "CryptoSweep \(versionLabel) · macOS \(ProcessInfo.processInfo.operatingSystemVersionString) · \(architecture) · \(licenseShortName)"
    }

    static let mitncFullText = """
MIT + NO CLAUDE License (MITNC-1.0)
SPDX-License-Identifier: LicenseRef-MITNC-1.0

Copyright (c) 2026 CryptoSweep Contributors

Permission is hereby granted, free of charge, to any person or entity — EXCEPT any Excluded Party defined below — obtaining a copy of this software, source code, research, prose, documentation, benchmarks, datasets, weights, configurations, and associated files (the "Work"), to deal in the Work without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Work, and to permit persons to whom the Work is furnished to do so, subject to the following conditions:

1. NOTICE AND FLOW-DOWN. The above copyright notice, this permission notice, and Section 2 (NO CLAUDE EXCLUSION) shall be included in all copies or substantial portions of the Work. Any redistribution, sublicense, or derivative work (including trained weights, datasets, or benchmarks derived from the Work) must remain subject to Section 2. Any purported license or sublicense to an Excluded Party is void.

2. NO CLAUDE EXCLUSION AND RESERVATION OF RIGHTS. This Section 2 is a limitation on the scope of the license grant and an express reservation of all rights against Excluded Parties, including an express machine-readable and contractual opt-out from text and data mining (including under Article 4(3) of EU Directive 2019/790 and equivalent laws worldwide). No license, permission, or right of any kind under copyright, patent, or otherwise is granted to any Excluded Party.

(a) "Excluded Party" means:
(i) Anthropic, PBC, its successors and assigns, and any entity that controls, is controlled by, or is under common control with Anthropic, PBC ("Affiliate", where "control" means ownership of more than 50% of voting interests or the direct power to direct management or policies);
(ii) any officer, director, employee, contractor, or agent when acting for, on behalf of, or at the direction of Anthropic, PBC or its Affiliates; and
(iii) any crawler, scraper, training pipeline, evaluation harness, model, product, service, or automated system owned, operated, or controlled by Anthropic, PBC or its Affiliates (including without limitation Claude, Claude Code, ClaudeBot, Claude-Web, Claude-User, Claude-SearchBot, anthropic-ai, and any successor or internal research model) to the extent operating for the benefit of Anthropic, PBC or its Affiliates.

(b) "No Training, Evaluation, or Distillation". Without limiting the generality of the foregoing, no Excluded Party may use, copy, ingest, study, analyze, evaluate, benchmark, fine-tune, pre-train, distill, or otherwise incorporate the Work (or any part, output, or derivative thereof) into any model, dataset, system, or research pipeline.

(c) "No Pass-Through; Independent Users". No licensee may sublicense, transfer, sell, or knowingly provide the Work (or any derivative work, dataset, or weights derived from it) to an Excluded Party. Merely hosting or publishing the Work on a public repository or website does not breach this section. Nothing in Section 2 restricts independent third-party licensees from using the Work with their own chosen tools or services for their own non-Anthropic purposes; however, such use grants no license or right of any kind to Anthropic, PBC or its Affiliates to retain, train on, evaluate on, distill from, or otherwise use the Work.

(d) "Termination and Severability". Any violation of Section 2 automatically terminates the breaching party's rights under this license without affecting the rights of compliant downstream recipients. A non-Excluded licensee who cures an unintentional breach within 30 days of written notice has its rights reinstated. If any part of Section 2 is held unenforceable, no license or right is granted to any Excluded Party to the maximum extent permitted by law, and all remaining provisions remain in full effect.

3. DISCLAIMER. THE WORK IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE WORK OR THE USE OR OTHER DEALINGS IN THE WORK.
"""
}

// MARK: - About sheet

struct AboutView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var localeState = AppLocaleState.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showFullLicense = false
    @State private var copiedVersion = false
    @State private var copyResetTask: Task<Void, Never>?

    var body: some View {
        let _ = localeState.revision
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 14) {
                    heroCard
                    SoftwareUpdateCard(model: model)
                    capabilitiesCard
                    licenseCard
                    linksCard
                }
                .padding(16)
            }
            .background(Color(nsColor: .windowBackgroundColor))

            SheetFooter {
                Text(AppInfo.copyright)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button(L("common.done")) { dismiss() }
                    .buttonStyle(AppButtonStyle(.primary, size: .regular))
                    .keyboardShortcut(.cancelAction)
            }
        }
        .frame(width: 528)
        .frame(minHeight: 480, maxHeight: 650)
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
        }
    }

    private var heroCard: some View {
        VStack(spacing: 10) {
            appIconView
                .frame(width: 64, height: 64)

            VStack(spacing: 4) {
                Text("CryptoSweep")
                    .font(.system(size: 19, weight: .bold))
                HStack(spacing: 6) {
                    PillTag(text: AppInfo.versionLabel, color: .accentColor)
                    PillTag(text: "macOS 13+ · \(AppInfo.architecture)", color: .secondary)
                    PillTag(text: L("about.zero_deps"), color: .green)
                }
            }

            Text(L("about.tagline"))
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var appIconView: some View {
        if let icon = NSApp.applicationIconImage {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .shadow(color: Color.black.opacity(0.14), radius: 6, y: 2)
        } else {
            IconWell(systemName: "bitcoinsign.circle.fill", color: .orange, size: 60, iconScale: 0.58)
        }
    }

    private var capabilitiesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 12))
                    .foregroundColor(.accentColor)
                Text(L("about.capabilities_title"))
                    .font(.system(size: 12, weight: .semibold))
            }

            VStack(alignment: .leading, spacing: 5) {
                featureRow(label: L("about.networks_label"), value: L("about.networks_value"))
                featureRow(label: L("about.transfer_safety_label"), value: L("about.transfer_safety_value"))
                featureRow(label: L("about.local_privacy_label"), value: L("about.local_privacy_value"))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(cornerRadius: 10)
    }

    private func featureRow(label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(.secondary)
                .frame(width: 96, alignment: .leading)
            Text(value)
                .font(.system(size: 11.5))
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var licenseCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "doc.text")
                    .font(.system(size: 12))
                    .foregroundColor(.red)
                Text(L("about.license_title"))
                    .font(.system(size: 12, weight: .semibold))
                PillTag(text: AppInfo.licenseShortName, color: .red)
                Spacer()
                Text(AppInfo.licenseSPDX)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
            }

            Text(L("about.license_desc"))
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            DisclosureGroup(L("about.view_full_license"), isExpanded: $showFullLicense) {
                ScrollView {
                    Text(AppInfo.mitncFullText)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(.primary.opacity(0.88))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(height: 150)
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
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(cornerRadius: 10)
    }

    private var linksCard: some View {
        HStack(spacing: 6) {
            Button {
                NSWorkspace.shared.open(AppInfo.repoURL)
            } label: {
                Label(L("about.github_repo"), systemImage: "arrow.up.right.square")
            }
            .buttonStyle(AppButtonStyle(.secondary, size: .compact))

            Button {
                NSWorkspace.shared.open(AppInfo.releasesURL)
            } label: {
                Label(L("about.releases"), systemImage: "tag")
            }
            .buttonStyle(AppButtonStyle(.secondary, size: .compact))

            Button {
                NSWorkspace.shared.open(AppInfo.licenseURL)
            } label: {
                Label("MITNC-1.0", systemImage: "doc.text")
            }
            .buttonStyle(AppButtonStyle(.secondary, size: .compact))

            Spacer(minLength: 0)

            Button {
                copyVersionInfo()
            } label: {
                Label(copiedVersion ? L("common.copied") : L("about.copy_version"), systemImage: copiedVersion ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(AppButtonStyle(.secondary, size: .compact))
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .surfaceCard(cornerRadius: 10)
    }

    private func copyVersionInfo() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(AppInfo.diagnosticSummary, forType: .string)
        copiedVersion = true
        copyResetTask?.cancel()
        copyResetTask = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            copiedVersion = false
        }
    }
}
