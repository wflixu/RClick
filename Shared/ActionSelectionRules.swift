//
//  ActionSelectionRules.swift
//  RClick
//
//  动作对 Finder 当前选中项的要求。主程序与 Finder 扩展共用：
//  扩展据此过滤菜单，主程序在点击时再校验一次。
//

import Foundation

/// 内置动作对选中项的要求。
nonisolated enum ActionSelectionRequirement: Equatable, Sendable {
    /// 不限制选中项（历史动作保持全局可见）。
    case any
    /// 恰好选中一个文件夹。
    case singleFolder
    /// 恰好选中一个 .zip 文件。
    case singleZipFile
}

nonisolated enum ActionSelectionRules {
    /// 内置动作的选中项要求；未列出的动作对所有选中项可见。
    static func requirement(forActionID id: String) -> ActionSelectionRequirement {
        switch id {
        case "zip-compress":
            return .singleFolder
        case "zip-extract-here", "zip-extract-to":
            return .singleZipFile
        default:
            return .any
        }
    }

    /// 当前选中项是否满足动作要求。
    static func isSatisfied(_ requirement: ActionSelectionRequirement, by urls: [URL]) -> Bool {
        switch requirement {
        case .any:
            return true
        case .singleFolder:
            guard urls.count == 1, let url = urls.first else { return false }
            return isDirectory(url)
        case .singleZipFile:
            guard urls.count == 1, let url = urls.first else { return false }
            return url.pathExtension.lowercased() == "zip" && !isDirectory(url)
        }
    }

    /// 文件夹判断。优先用 stat；扩展沙盒读不到 metadata 时退回 URL 自带标记。
    static func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            return isDirectory.boolValue
        }
        if let values = try? url.resourceValues(forKeys: [.isDirectoryKey]),
           let flag = values.isDirectory {
            return flag
        }
        return url.hasDirectoryPath
    }
}
