// swift scripts/set-icon.swift <file> <icon-source-app-or-icns>
import AppKit
let args = CommandLine.arguments
let src = args[2]
let icon = src.hasSuffix(".icns") ? NSImage(contentsOfFile: src)! : NSWorkspace.shared.icon(forFile: src)
print(NSWorkspace.shared.setIcon(icon, forFile: args[1], options: []) ? "icon set" : "icon failed")
