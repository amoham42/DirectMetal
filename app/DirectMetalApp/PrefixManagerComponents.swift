import Foundation
import SwiftUI

// Display formatters and row subview extracted from PrefixManagerSheet.swift
// to keep every Swift UI module cleanly modular and easy to maintain.

enum PrefixDisplayFormat {
    static func logicalSize(_ bytes: UInt64) -> String {
        let mib = Double(bytes) / (1024.0 * 1024.0)
        if mib >= 1024.0 {
            return String(format: "%.2f GiB", mib / 1024.0)
        }
        if mib >= 10.0 {
            return String(format: "%.1f MiB", mib)
        }
        return String(format: "%.2f MiB", mib)
    }

    static func cowTime(_ ms: Double) -> String {
        String(format: "CoW %.2f ms", ms)
    }

    static func fileCount(_ count: Int) -> String {
        let formatted = NumberFormatter.localizedString(from: NSNumber(value: count), number: .decimal)
        return "\(formatted) file\(count == 1 ? "" : "s")"
    }

    static func executableBasename(_ gameExe: String?) -> String? {
        guard let raw = gameExe?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let name = URL(fileURLWithPath: raw).lastPathComponent
        return name.isEmpty ? nil : name
    }

    static func dxApiPill(_ raw: String?) -> (label: String, color: Color)? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        // API tags are metadata, not status: every tag renders in the same neutral ink.
        switch trimmed.lowercased() {
        case "d3d12", "dx12":
            return ("DX12", DMColor.inkMuted)
        case "d3d11", "dx11":
            return ("DX11", DMColor.inkMuted)
        case "d3d10", "dx10":
            return ("DX10", DMColor.inkMuted)
        case "d3d9", "dx9":
            return ("DX9", DMColor.inkMuted)
        case "vulkan", "vk":
            return ("Vulkan", DMColor.inkMuted)
        case "opengl", "gl":
            return ("OpenGL", DMColor.inkMuted)
        case "auto":
            return ("Auto", DMColor.inkFaint)
        default:
            return (trimmed.uppercased(), DMColor.inkMuted)
        }
    }
}

struct PrefixStatRow: View {
    let stat: PrefixManager.PrefixStat
    let isOrphaned: Bool
    let isBusy: Bool
    let busyLabel: String
    let mutationsDisabled: Bool
    let gameRunning: Bool
    let onReveal: () -> Void
    let onInspectRegistry: () -> Void
    let onClone: () -> Void
    let onExportSaves: () -> Void
    let onImportSaves: () -> Void
    let onReset: () -> Void
    let onDelete: () -> Void

    var body: some View {
        let exeName = PrefixDisplayFormat.executableBasename(stat.gameExe)
        let apiPill = PrefixDisplayFormat.dxApiPill(stat.dxApi)

        HStack(alignment: .center, spacing: 12) {
            Image(systemName: exeName == nil ? "folder" : "folder.fill")
                .font(.system(size: 16))
                .foregroundStyle(exeName == nil ? DMColor.inkFaint : DMColor.accent)
                .frame(width: 20, alignment: .center)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(stat.name)
                        .font(.callout.monospaced().bold())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)

                    if let apiPill {
                        DMPill(text: apiPill.label, tone: .neutral)
                    }

                    if let cowMs = stat.cowCloneMs {
                        DMPill(text: PrefixDisplayFormat.cowTime(cowMs), monospaced: true)
                            .help("APFS Copy-on-Write clone duration when this prefix was created")
                    }

                    if isOrphaned {
                        DMPill(text: "Orphaned", tone: .warning)
                            .help("Not referenced by any game currently in your library")
                    }
                }

                HStack(spacing: 6) {
                    Text(exeName ?? "Unassigned")
                        .font(.caption)
                        .foregroundStyle(exeName == nil ? DMColor.inkFaint : DMColor.inkMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(stat.gameExe ?? "No game executable recorded in directmetal_prefix.json")

                    Text("·")
                        .font(.caption)
                        .foregroundStyle(DMColor.inkFaint)

                    Text(PrefixDisplayFormat.fileCount(stat.fileCount))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(DMColor.inkMuted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(PrefixDisplayFormat.logicalSize(stat.sizeBytes))
                .font(DMFont.metric)
                .foregroundStyle(DMColor.ink)
                .frame(minWidth: 82, alignment: .trailing)
                .help("Logical size of files in this prefix (APFS CoW shares unchanged base blocks on disk)")

            if isBusy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(busyLabel)
                        .font(.caption)
                        .foregroundStyle(DMColor.inkMuted)
                }
                .frame(minWidth: 160, alignment: .trailing)
            } else {
                HStack(spacing: 6) {
                    Button {
                        onReveal()
                    } label: {
                        Image(systemName: "folder")
                    }
                    .controlSize(.small)
                    .help("Reveal “\(stat.name)” in Finder")

                    Button {
                        onInspectRegistry()
                    } label: {
                        Image(systemName: "doc.text.magnifyingglass")
                    }
                    .controlSize(.small)
                    .help("Inspect Wine registry hives (user.reg & system.reg) for “\(stat.name)”")

                    Button {
                        onClone()
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .controlSize(.small)
                    .disabled(mutationsDisabled)
                    .help(gameRunning
                          ? "Quit the running game before cloning a prefix"
                          : "Duplicate “\(stat.name)” instantaneously via APFS Copy-on-Write")

                    Menu {
                        Button {
                            onExportSaves()
                        } label: {
                            Label("Backup Saves (.tar.gz)…", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            onImportSaves()
                        } label: {
                            Label("Restore Saves (.tar.gz)…", systemImage: "square.and.arrow.down")
                        }
                    } label: {
                        Image(systemName: "externaldrive.badge.checkmark")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .disabled(mutationsDisabled)
                    .help(gameRunning
                          ? "Quit the running game before backing up or restoring saves"
                          : "Backup or restore SHA-256 verified Windows save files for “\(stat.name)”")

                    Button {
                        onReset()
                    } label: {
                        Label("Reset", systemImage: "arrow.counterclockwise")
                    }
                    .controlSize(.small)
                    .disabled(mutationsDisabled)
                    .help(gameRunning
                          ? "Quit the running game before resetting a prefix"
                          : "Wipe and re-clone “\(stat.name)” from the golden base prefix")

                    Button(role: .destructive) {
                        onDelete()
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .controlSize(.small)
                    .disabled(mutationsDisabled)
                    .help(gameRunning
                          ? "Quit the running game before deleting a prefix"
                          : "Permanently delete “\(stat.name)” from disk")
                }
            }
        }
        .padding(.horizontal, DMSpacing.md)
        .padding(.vertical, DMSpacing.md - 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DMColor.surface, in: RoundedRectangle(cornerRadius: DMRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DMRadius.md, style: .continuous)
                .strokeBorder(DMColor.hairline, lineWidth: 1)
        )
        .help(stat.path)
    }
}
