import Foundation

await runAsyncTests("Dial MCP", [
    ("Negotiates both supported MCP handshakes", testMCPHandshake),
    ("Returns a native schema example with a combination", testSchemaExample),
    ("Exports blank and inherited portable profiles", testStartingPoints),
    ("Validates a backup and previews copies without saving", testBackupTools),
])
