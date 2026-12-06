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
        switch trimmed.lowercased() {
        case "d3d12", "dx12":
            return ("DX12", .purple)
        case "d3d11", "dx11":
            return ("DX11", .blue)
        case "d3d10", "dx10":
            return ("DX10", .teal)
        case "d3d9", "dx9":
            return ("DX9", .orange)
        case "vulkan", "vk":
            return ("Vulkan", .red)
        case "opengl", "gl":
            return ("OpenGL", .cyan)
        case "auto":
            return ("Auto", .secondary)
        default:
            return (trimmed.uppercased(), .indigo)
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
                .foregroundStyle(exeName == nil ? Color.secondary : Color.accentColor.opacity(0.9))
                .frame(width: 20, alignment: .center)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(stat.name)
                        .font(.callout.monospaced().bold())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)

                    if let apiPill {
                        Text(apiPill.label)
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .foregroundStyle(apiPill.color)
                            .background(apiPill.color.opacity(0.15), in: Capsule())
                    }

                    if let cowMs = stat.cowCloneMs {
                        Text(PrefixDisplayFormat.cowTime(cowMs))
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .foregroundStyle(.secondary)
                            .background(Color.secondary.opacity(0.11), in: Capsule())
                            .help("APFS Copy-on-Write clone duration when this prefix was created")
                    }

                    if isOrphaned {
                        Text("Orphaned")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .foregroundStyle(.orange)
                            .background(Color.orange.opacity(0.15), in: Capsule())
                            .help("Not referenced by any game currently in your library")
                    }
                }

                HStack(spacing: 6) {
                    Text(exeName ?? "Unassigned")
                        .font(.caption)
                        .foregroundStyle(exeName == nil ? .tertiary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(stat.gameExe ?? "No game executable recorded in directmetal_prefix.json")

                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.quaternary)

                    Text(PrefixDisplayFormat.fileCount(stat.fileCount))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(PrefixDisplayFormat.logicalSize(stat.sizeBytes))
                .font(.callout.monospacedDigit().weight(.semibold))
                .foregroundStyle(.primary)
                .frame(minWidth: 82, alignment: .trailing)
                .help("Logical size of files in this prefix (APFS CoW shares unchanged base blocks on disk)")

            if isBusy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(busyLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.12))
        )
        .help(stat.path)
    }
}
