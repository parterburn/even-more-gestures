import SwiftUI
import GestureCore

/// Apps tab panel: copy a prompt for an AI assistant, then import its reply.
struct AIEditPanel: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Paste the prompt into an AI assistant, like Claude or ChatGPT. It asks what you want to change, then gives you a reply to import. You review every change before it’s applied.")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack(spacing:10) {
                Button("Copy Prompt for AI") { model.copyAIPrompt() }
                Button("Import from Clipboard…") { model.importFromClipboard() }
                Spacer()
            }
            ConfigNoticeRow(model:model)
            Text("This app sends nothing anywhere. The prompt includes your gesture settings and the apps in your list, with their bundle IDs and when you last opened them.")
                .font(.system(size:12)).foregroundStyle(.primary.opacity(0.68)).fixedSize(horizontal:false,vertical:true)
        }
    }
}

/// General tab card: back up settings to a file or restore them.
struct BackupCard: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(alignment:.firstTextBaseline,spacing:10) {
                VStack(alignment:.leading,spacing:3) {
                    Text("Backup")
                    Text("Save your settings to a file, or load them on another Mac.").font(.system(size:12)).foregroundStyle(.primary.opacity(0.68))
                }
                Spacer()
                Button("Export…") { model.exportSettings() }
                Button("Import File…") { model.importFromFile() }
            }
            ConfigNoticeRow(model:model)
        }
    }
}

private struct ConfigNoticeRow: View {
    @ObservedObject var model: AppModel
    var body: some View {
        if let notice = model.configNotice {
            HStack(spacing:8) {
                Image(systemName:"checkmark.circle.fill").foregroundStyle(.green)
                Text(notice).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:0)
                if model.importUndo != nil { Button("Undo Import") { model.undoImport() } }
            }
        }
    }
}

struct ImportReviewView: View {
    @ObservedObject var model: AppModel
    let review: ImportReview
    @Environment(\.dismiss) private var dismiss
    private var sections: [(String, [GestureConfigChange])] {
        var order: [String] = []; var groups: [String: [GestureConfigChange]] = [:]
        for change in review.changes {
            if groups[change.section] == nil { order.append(change.section) }
            groups[change.section, default: []].append(change)
        }
        return order.map { ($0, groups[$0]!) }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text(title).font(.title3.weight(.semibold))
            if !review.errors.isEmpty {
                Text("Nothing changed. Fix these in the chat, then import the new reply.").foregroundStyle(.secondary)
                list(review.errors, icon:"xmark.octagon.fill", color:.red)
            } else if review.changes.isEmpty {
                Text("Already matches your settings.").foregroundStyle(.secondary)
            } else {
                if !review.warnings.isEmpty { list(review.warnings, icon:"exclamationmark.triangle.fill", color:.orange) }
                ScrollView {
                    VStack(alignment:.leading,spacing:14) {
                        ForEach(sections, id:\.0) { section, changes in
                            VStack(alignment:.leading,spacing:6) {
                                Text(section).font(.system(size:12,weight:.semibold))
                                ForEach(changes) { change in
                                    HStack(alignment:.firstTextBaseline,spacing:6) {
                                        Text(change.field).frame(width:250,alignment:.leading)
                                        Text(change.from).foregroundStyle(.secondary).strikethrough(change.from != "Default", color:.secondary.opacity(0.6))
                                        Image(systemName:"arrow.right").font(.system(size:9)).foregroundStyle(.secondary)
                                        Text(change.to).fontWeight(.medium)
                                        Spacer(minLength:0)
                                    }.font(.system(size:13))
                                }
                            }
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(14)
                }.frame(minHeight:120,maxHeight:340).card()
            }
            HStack {
                if !review.errors.isEmpty { Button("Copy Errors for AI") { model.copyImportErrors(review) } }
                Spacer()
                if review.errors.isEmpty && !review.changes.isEmpty {
                    Button("Cancel") { model.importReview = nil; dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Apply \(review.changes.count) \(review.changes.count == 1 ? "Change" : "Changes")") { model.applyImport(review); dismiss() }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Close") { model.importReview = nil; dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
        }.padding(24).frame(width:620)
    }
    private var title: String {
        if !review.errors.isEmpty { return "These settings can’t be imported" }
        if review.changes.isEmpty { return "No changes" }
        return "Review \(review.changes.count == 1 ? "1 change" : "\(review.changes.count) changes")"
    }
    private func list(_ items: [String], icon: String, color: Color) -> some View {
        VStack(alignment:.leading,spacing:6) {
            ForEach(Array(items.enumerated()), id:\.offset) { _, item in
                HStack(alignment:.firstTextBaseline,spacing:8) {
                    Image(systemName:icon).foregroundStyle(color).font(.system(size:11))
                    Text(item).font(.system(size:13)).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                }
            }
        }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(color.opacity(0.07),in:RoundedRectangle(cornerRadius:8))
    }
}
