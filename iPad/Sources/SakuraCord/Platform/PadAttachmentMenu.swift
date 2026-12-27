import SakuraCordModels
import SwiftUI

/// Staged files need visible actions even when there is no pointer.
struct PadAttachmentMenu: View {
    let attachment: StagedAttachment
    let anonymisesFileNames: Bool
    let toggleSpoiler: (UUID) -> Void
    let toggleFilenamePrivacy: (StagedAttachment) -> Void
    let edit: (UUID) -> Void
    let remove: (UUID) -> Void

    var body: some View {
        HStack(spacing: 0) {
            Menu {
                Section(attachment.filename) {
                    Button("Edit Attachment", systemImage: "pencil") { edit(attachment.id) }
                    Button(attachment.isSpoiler ? "Remove Spoiler" : "Mark as Spoiler",
                           systemImage: attachment.isSpoiler ? "eye" : "eye.slash") {
                        toggleSpoiler(attachment.id)
                    }
                    if anonymisesFileNames {
                        Button(attachment.isFilenameAnonymised ? "Restore File Name" : "Randomize File Name",
                               systemImage: "shuffle") { toggleFilenamePrivacy(attachment) }
                    }
                }
            } label: {
                icon("ellipsis")
            }
            .accessibilityLabel("Actions for \(attachment.filename)")

            Button { remove(attachment.id) } label: {
                icon("xmark")
            }
            .accessibilityLabel("Remove Attachment")
            .accessibilityHint(attachment.filename)
        }
        .buttonStyle(.plain)
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.subheadline.weight(.semibold))
            .frame(width: 32, height: 32)
            .glassEffect(.regular.interactive(), in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}
