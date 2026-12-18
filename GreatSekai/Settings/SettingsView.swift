//===---*- Greatdori! -*---------------------------------------------------===//
//
// SettingsView.swift
//
// This source file is part of the Greatdori! open source project
//
// Copyright (c) 2025 the Greatdori! project authors
// Licensed under Apache License v2.0
//
// See https://greatdori.com/LICENSE.txt for license information
// See https://greatdori.com/CONTRIBUTORS.txt for the list of Greatdori! project authors
//
//===----------------------------------------------------------------------===//


import Combine
import EventKit
import SekaiKit
import SwiftUI
import UserNotifications
import WidgetKit

let showBirthdayDateDefaultValue = 1

struct SettingsView: View {
    @Environment(\.dismiss) var dismiss
    @Environment(\.horizontalSizeClass) var sizeClass
    @State var selectionItem: String = "locale"
    var usedAsSheet: Bool = false
    
    var body: some View {
        #if !os(macOS)
        NavigationStack {
            Form {
                ForEach(settingsTabs, id: \.self) { item in
                    if item.isDisplayable {
                        NavigationLink(destination: {
                            settingsDestination(forTab: item.destination, note: item.note ?? "")
                                .navigationBarTitleDisplayMode(.inline)
                        }, label: {
                            Label(item.name, systemImage: item.symbol)
                                .tag(item.destination)
                        })
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Settings")
            .wrapIf(usedAsSheet, in: { content in
                content
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            DismissButton(action: dismiss.callAsFunction) {
                                Image(systemName: "xmark")
                            }
                        }
                    }
            })
        }
        #else
        NavigationSplitView(sidebar: {
            List(selection: $selectionItem, content: {
                ForEach(settingsTabs, id: \.self) { item in
                    if item.isDisplayable {
                        Label(item.name, systemImage: item.symbol)
                            .tag(item.destination)
                    }
                }
            })
//            .toolbar(removing: .sidebarToggle)
        }, detail: {
            NavigationStack {
                settingsDestination(forTab: selectionItem, note: settingsTabs.first(where: { $0.destination == selectionItem })?.note ?? "")
            }
        })
        //        .toolbar(removing: .sidebarToggle)
        #endif
    }
    
    @ViewBuilder
    func settingsDestination(forTab tab: String, note: String) -> some View {
        Group {
            switch tab {
            case "locale":
                SettingsLocaleView()
            case "models":
                SettingsModelsView()
            case "offline-data":
                SettingsOfflineDataView()
            case "advanced":
                SettingsAdvancedView()
            case "about":
                SettingsAboutView()
            case "debug":
                SettingsDebugView()
            default:
                ProgressView()
            }
        }
        .wrapIf(note != "NO-FORM") { content in
            Form {
                content
            }
            .formStyle(.grouped)
        }
    }
}

@MainActor
private final class OfflineCatalogSettings: ObservableObject {
    static let shared = OfflineCatalogSettings()
    @Published var installed = false
    @Published var busy = false
    @Published var error: String?
    @Published var archiveBytes: Int64 = 0
    @Published var fraction = 0.0

    func refresh() async {
        installed = await OfflineCatalog.shared.installed
        archiveBytes = await OfflineCatalog.shared.archiveBytes
    }

    private func updateProgress(_ done: Int, _ total: Int) {
        fraction = Double(done) / Double(total)
    }

    func perform(download: Bool) {
        guard !busy else { return }
        busy = true
        fraction = 0
        error = nil
        Task {
            do {
                if download {
                    try await OfflineCatalog.shared.download { done, total in
                        await self.updateProgress(done, total)
                    }
                } else {
                    try await OfflineCatalog.shared.remove()
                }
            } catch {
                self.error = error.localizedDescription
            }
            await refresh()
            busy = false
        }
    }
}

struct SettingsOfflineDataView: View {
    @ObservedObject private var model = OfflineCatalogSettings.shared

    var body: some View {
        Section {
            LabeledContent("Settings.offline-data.archives", value: model.archiveBytes.formatted(.byteCount(style: .file)))
            if model.busy {
                ProgressView(value: model.fraction)
            } else if model.installed {
                Button("Settings.offline-data.update") { model.perform(download: true) }
                Button("Settings.offline-data.remove", role: .destructive) { model.perform(download: false) }
            } else {
                Button("Settings.offline-data.download") { model.perform(download: true) }
            }
            if let error = model.error { Text(verbatim: error) }
        } header: {
            Text("Settings.offline-data.information")
        } footer: {
            Text("Settings.offline-data.scope")
        }
        .task { await model.refresh() }

        OfflineMediaSection()
    }
}

enum DataSourcePreference: String, CaseIterable {
    case useInternet
    case hybrid
    case useLocal
}

struct SettingsTab: Hashable {
    var symbol: String
    var name: LocalizedStringResource
    var destination: String
    var note: String?
    
    var isDisplayable: Bool {
        switch note {
        case "DEBUG":
            return AppFlag["DEBUG"]
        case "HIDDEN":
            return false
        case "WIDGETKIT":
            if #available(visionOS 26.0, *) {
                return true
            } else {
                return false
            }
        default:
            return true
        }
    }
}

let settingsTabs: [SettingsTab] = [
    .init(symbol: "globe", name: "Settings.locale", destination: "locale"),
    .init(symbol: "arrow.down.circle", name: "Settings.offline-data", destination: "offline-data"),
    .init(symbol: "sparkles", name: "Settings.models", destination: "models", note: "NO-FORM"),
    .init(symbol: "rectangle.3.group", name: "Settings.home-edit", destination: "home"),
//    .init(symbol: "books.vertical", name: "Settings.story-viewer", destination: "story"),
//    .init(symbol: "bell.badge", name: "Settings.permissions", destination: "permission"),
//    .init(symbol: "widget.small", name: "Settings.widgets", destination: "widget", note: "WIDGETKIT"),
//    .init(symbol: "person.crop.circle", name: "Settings.account", destination: "account", note: "NO-FORM"),
//    .init(symbol: "textformat", name: "Settings.fonts", destination: "font", note: "NO-FORM"),
    .init(symbol: "hammer", name: "Settings.advanced", destination: "advanced"),
    .init(symbol: "info.circle", name: "Settings.about", destination: "about", note: "NO-FORM"),
    .init(symbol: "ant", name: "Settings.debug", destination: "debug", note: "DEBUG")
]
