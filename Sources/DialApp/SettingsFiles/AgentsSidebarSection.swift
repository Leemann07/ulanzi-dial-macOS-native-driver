import AppKit
import SwiftUI

enum AgentSetupHelp: String {
    case mcp = "mcp-setup"
    case acp = "agent-edit-setup"

    @MainActor
    func open() {
        let book = Bundle.main.object(forInfoDictionaryKey: "CFBundleHelpBookName") as? String
        NSHelpManager.shared.openHelpAnchor(rawValue, inBook: book)
    }
}

struct AgentsSidebarSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Agents are the most powerful and effective way to manage settings without editing each mapping by hand.")
            Text("MCP (Model Context Protocol) lets agents inspect presets, find shortcuts, and validate backups.")
            Text("ACP (Agent Client Protocol) lets you review and approve proposed edits. Drafting in ACP requires Apple Intelligence.")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { setupButtons }
                VStack(alignment: .leading, spacing: 6) { setupButtons }
            }
            .controlSize(.small)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }

    @ViewBuilder
    private var setupButtons: some View {
        Button("MCP Setup") { AgentSetupHelp.mcp.open() }
        Button("ACP and Command Line") { AgentSetupHelp.acp.open() }
    }
}
