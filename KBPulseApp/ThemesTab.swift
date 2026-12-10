//
//  ThemesTab.swift
//  KBPulseApp
//
//  Themes tab of the Settings window: edit, duplicate, import and export
//  theme JSON files. Form fields map 1:1 to the Theme/ReactiveMode
//  schema (Name, Description, Brightness, Fade Duration, Delay, Reactive);
//  unknown keys in the file are preserved verbatim through saves.
//

import SwiftUI
import UniformTypeIdentifiers

struct ThemesTab: View {
    @ObservedObject var state: AppState
    @StateObject private var session: ThemeEditorSession
    @ObservedObject private var preview: PreviewSession
    @State private var newName = ""
    @State private var showNewSheet = false
    @State private var showBundled = false
    @State private var showDuplicate = false
    @State private var deleteTarget: String?
    @State private var detailSection: DetailSection = .design
    @Environment(\.undoManager) private var undoManager
    @State private var searchText = ""
    @State private var isDropTargeted = false

    init(state: AppState) {
        self.state = state
        _session = StateObject(wrappedValue: ThemeEditorSession(
            catalog: state.themeCatalog,
            onSaved: { name, oldName in
                if let oldName {
                    state.themeRenamed(from: oldName, to: name)
                } else {
                    state.themeEdited(name)
                }
            },
            onFilesChanged: { state.themeFilesChanged() }
        ))
        _preview = ObservedObject(wrappedValue: state.preview)
    }

    var body: some View {
        HSplitView {
            sidebar
                .frame(minWidth: 180, idealWidth: 200, maxWidth: 240)
            detail
                .frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 760, minHeight: 520)
        .onAppear {
            state.refreshThemes()
            session.activate(initial: state.selectedTheme)
        }
        .onDisappear { state.cancelPreview() }
        .sheet(isPresented: $showNewSheet) {
            NewThemeSheet { name, template in
                session.create(named: name, template: template)
                showNewSheet = false
            } onCancel: {
                showNewSheet = false
            }
        }
        .sheet(isPresented: $showBundled) {
            BundledThemesSheet(session: session)
        }
        .alert("Duplicate theme", isPresented: $showDuplicate) {
            TextField("New theme name", text: $newName)
            Button("Duplicate") { session.duplicate(as: newName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Creates a copy of \"\(session.selection).json\" named \"\(newName).json\".")
        }
        .alert("Delete theme", isPresented: Binding(
            get: { deleteTarget != nil },
            set: { if !$0 { deleteTarget = nil } }
        )) {
            Button("Move to Trash", role: .destructive) {
                if let target = deleteTarget {
                    session.deleteTheme(named: target, undoManager: undoManager)
                }
                deleteTarget = nil
            }
            Button("Cancel", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("Move \"\(deleteTarget ?? "").json\" to the Trash? This cannot be undone from KBPulse.")
        }
        .alert("KBPulse", isPresented: Binding(
            get: { session.message != nil },
            set: { if !$0 { session.message = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(session.message ?? "")
        }
        .alert("Unsaved changes", isPresented: Binding(
            get: { session.pendingSelection != nil },
            set: { if !$0 { session.cancelPending() } }
        )) {
            Button("Discard Changes", role: .destructive) {
                session.discardPending()
            }
            Button("Cancel", role: .cancel) {
                session.cancelPending()
            }
        } message: {
            Text("You have unsaved edits in \(session.selection). Save or discard them before switching themes.")
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search themes", text: $searchText)
                    .textFieldStyle(.plain)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Clear search")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            if session.themes.isEmpty {
                ContentUnavailableView(
                    "No Themes",
                    systemImage: "paintpalette",
                    description: Text("Create or import a theme to start editing.")
                )
            } else if visibleThemes.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else {
                List(selection: selectionBinding) {
                    ForEach(visibleThemes, id: \.self) { name in
                        HStack(spacing: 6) {
                            Image(systemName: "paintpalette")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(session.displayName(for: name))
                                    .lineLimit(1)
                                if session.displayName(for: name) != name {
                                    Text(name)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 4)
                            if name == state.selectedTheme {
                                Image(systemName: "keyboard")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .help("Active theme")
                            }
                            if name == session.selection && session.isDirty {
                                Circle()
                                    .fill(.orange)
                                    .frame(width: 6, height: 6)
                                    .help("Unsaved changes")
                            }
                        }
                        .tag(name)
                        .contextMenu {
                            Button("Activate") { state.selectTheme(name) }
                            Button("Reveal in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([
                                    session.library.url(for: name),
                                ])
                            }
                            Divider()
                            Button("Duplicate") { session.duplicateTheme(named: name) }
                            Button("Delete…", role: .destructive) { deleteTarget = name }
                        }
                    }
                }
                .listStyle(.sidebar)
            }
            Divider()
            HStack {
                Menu {
                    Button("New Theme…") { beginNew() }
                    Button("Import Theme…") { importPanel() }
                    Button("Browse Bundled Themes…") { showBundled = true }
                } label: {
                    Label("Add Theme", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .background(isDropTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
        .dropDestination(for: URL.self) { urls, _ in
            importDropped(urls)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }

    private var visibleThemes: [String] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return session.themes }
        return session.themes.filter { name in
            session.displayName(for: name).localizedCaseInsensitiveContains(query)
                || name.localizedCaseInsensitiveContains(query)
        }
    }

    private func importDropped(_ urls: [URL]) -> Bool {
        let files = urls.filter { $0.pathExtension.lowercased() == "json" }
        guard !files.isEmpty else { return false }
        for file in files {
            session.importTheme(from: file)
        }
        return true
    }

    private var selectionBinding: Binding<String?> {
        Binding(
            get: { session.selection.isEmpty ? nil : session.selection },
            set: { name in
                guard let name, name != session.selection else { return }
                session.requestSelection(name)
            }
        )
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        if session.selection.isEmpty {
            ContentUnavailableView(
                "Choose a Theme",
                systemImage: "paintpalette",
                description: Text("Select a theme in the sidebar, or add a new one.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Form {
                Section {
                    Picker("Section", selection: $detailSection) {
                        ForEach(DetailSection.allCases) { section in
                            Text(section.rawValue).tag(section)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                switch detailSection {
                case .info:
                    Section {
                        ThemeIdentityCard(theme: session.theme)
                    }
                    Section("Details") {
                        TextField("Name", text: $session.theme.name)
                        if let issue = session.issues(for: .name).first { InlineIssue(issue: issue) }
                        TextField("Description", text: Binding(
                            get: { session.theme.comment ?? "" },
                            set: { session.theme.comment = $0.isEmpty ? nil : $0 }
                        ), axis: .vertical)
                            .lineLimit(3...8)
                        TextField("Author", text: Binding(
                            get: { session.theme.author ?? "" },
                            set: { session.theme.author = $0.isEmpty ? nil : $0 }
                        ))
                        TextField("Version", text: Binding(
                            get: { session.theme.version ?? "" },
                            set: { session.theme.version = $0.isEmpty ? nil : $0 }
                        ))
                        TextField("Homepage", text: Binding(
                            get: { session.theme.homepage ?? "" },
                            set: { session.theme.homepage = $0.isEmpty ? nil : $0 }
                        ))
                        if let issue = session.issues(for: .homepage).first { InlineIssue(issue: issue) }
                        TextField("Preview Image URL", text: Binding(
                            get: { session.theme.previewImageURL ?? "" },
                            set: { session.theme.previewImageURL = $0.isEmpty ? nil : $0 }
                        ))
                        if let issue = session.issues(for: .previewImageURL).first { InlineIssue(issue: issue) }
                    }
                case .design:
                    Section("Animations") {
                        if let issue = session.issues(for: .animations).first { InlineIssue(issue: issue) }
                        if session.theme.animations.isEmpty {
                            Text("This theme has no animations.")
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(Array(session.theme.animations.enumerated()), id: \.element.id) { index, animation in
                            AnimationEditorCard(
                                animation: $session.theme.animations[index],
                                canMoveUp: index > 0,
                                canMoveDown: index < session.theme.animations.count - 1,
                                onMoveUp: { moveAnimation(index, by: -1) },
                                onMoveDown: { moveAnimation(index, by: 1) },
                                onDuplicate: { duplicateAnimation(index) },
                                onInsertAfter: { insertAnimation(after: index) },
                                onDelete: {
                                    session.performStructuralEdit(named: "Delete Animation", undoManager: undoManager) {
                                        session.theme.animations.remove(at: index)
                                    }
                                },
                                issues: session.issues(forAnimationID: animation.id),
                                onDropAnimation: { id in
                                    moveAnimation(id: id, onto: index)
                                    return true
                                }
                            )
                        }
                        Button("Add Animation") {
                            session.performStructuralEdit(named: "Add Animation", undoManager: undoManager) {
                                session.theme.animations.append(Theme.Animation(
                                    name: "New Animation", comment: "", brightness: 0.5,
                                    fadeDuration: 500, delay: 0
                                ))
                            }
                        }
                        .kbGlassButtonStyle()
                        .help("Adds a new animation to the end of the list")
                    }
                    Section("Haptics") {
                        Toggle("Haptics for this theme", isOn: $session.theme.haptics)
                        Text("Taps the trackpad at each animation beat or typing bump. Only plays when the global Trackpad haptics switch is on.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Section("Live Preview") {
                        if !session.validationIssues.isEmpty {
                            Text("Preview is blocked until the highlighted issues are fixed.")
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if isPreviewing {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Playing preview…")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Cancel") { state.cancelPreview() }
                                    .kbGlassButtonStyle()
                            }
                        }
                        if case .failed(let message) = preview.state {
                            Text(message)
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if session.theme.reactive != nil && session.theme.animations.isEmpty {
                            Text("Reactive themes have no fixed timeline.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else {
                            BrightnessCurveView(animations: session.theme.animations)
                                .frame(height: 150)
                                .padding(.vertical, 4)
                        }
                        Text("Preview plays the current editor contents, including unsaved edits, then returns to the active theme. Animation themes play their full timeline; reactive themes play for 10 seconds.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                case .reactions:
                    Section("Typing Reactions") {
                        Toggle("Typing reactions", isOn: Binding(
                            get: { session.theme.reactive != nil },
                            set: { enabled in
                                if enabled {
                                    // Re-enabling restores the values stored in
                                    // a preserved disabled section, when present.
                                    if session.theme.reactive == nil,
                                       session.theme.disabledReactiveRaw != nil {
                                        session.theme.reactive =
                                            session.theme.restoredReactiveMode() ?? ReactiveMode()
                                        session.theme.disabledReactiveRaw = nil
                                    } else {
                                        session.theme.reactive = session.theme.reactive ?? ReactiveMode()
                                    }
                                } else if let mode = session.theme.reactive {
                                    // Snapshot current values first, so saving a
                                    // disabled theme does not emit stale settings
                                    // captured when the file was loaded.
                                    var raw = mode.dictionary()
                                    raw["Enabled"] = false
                                    session.theme.disabledReactiveRaw = raw
                                    session.theme.reactive = nil
                                }
                            }
                        ))
                        if session.theme.reactive != nil {
                            UnitSlider(label: "Bump", value: Binding(get: { session.theme.reactive?.bump ?? 0.7 }, set: { session.theme.reactive?.bump = $0 }))
                            UnitSlider(label: "Resting brightness", value: Binding(get: { session.theme.reactive?.floor ?? 0 }, set: { session.theme.reactive?.floor = $0 }))
                            MillisecondSlider(label: "Decay duration", value: Binding(get: { session.theme.reactive?.decay ?? 400 }, set: { session.theme.reactive?.decay = $0 }))
                            DisclosureGroup("Key amounts") {
                                UnitSlider(label: "Space", value: Binding(get: { session.theme.reactive?.spaceBump ?? 0.9 }, set: { session.theme.reactive?.spaceBump = $0 }))
                                UnitSlider(label: "Enter", value: Binding(get: { session.theme.reactive?.enterBump ?? 0.9 }, set: { session.theme.reactive?.enterBump = $0 }))
                                UnitSlider(label: "Modifier", value: Binding(get: { session.theme.reactive?.modifierBump ?? 0.5 }, set: { session.theme.reactive?.modifierBump = $0 }))
                                UnitSlider(label: "Tab", value: Binding(get: { session.theme.reactive?.tabBump ?? 0.5 }, set: { session.theme.reactive?.tabBump = $0 }))
                                UnitSlider(label: "Escape", value: Binding(get: { session.theme.reactive?.escapeBump ?? 0.6 }, set: { session.theme.reactive?.escapeBump = $0 }))
                                UnitSlider(label: "Delete", value: Binding(get: { session.theme.reactive?.deleteBump ?? 0.5 }, set: { session.theme.reactive?.deleteBump = $0 }))
                                UnitSlider(label: "Navigation", value: Binding(get: { session.theme.reactive?.navigationBump ?? 0.5 }, set: { session.theme.reactive?.navigationBump = $0 }))
                            }
                            Toggle("Blend with animation loop", isOn: Binding(get: { session.theme.reactive?.blend ?? false }, set: { session.theme.reactive?.blend = $0 }))
                            MillisecondSlider(label: "Idle dim after", value: Binding(get: { session.theme.reactive?.idleDim ?? 0 }, set: { session.theme.reactive?.idleDim = $0 }))
                            Text("Idle dim: 0 keeps the resting brightness. Above 0 fades to off after that much inactivity.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            ReactionCurveView(reactive: Binding(
                                get: { session.theme.reactive ?? ReactiveMode() },
                                set: { session.theme.reactive = $0 }
                            ))
                            ForEach(session.issues(for: .reactive), id: \.description) { issue in
                                InlineIssue(issue: issue)
                            }
                            Text("While enabled, this theme reacts to keystrokes instead of running its animation loop.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text("Reacts to keystrokes instead of running the animation loop. Turning this off keeps the stored settings in the file; re-enabling restores them.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if session.theme.reactive != nil {
                        Section("Accessibility permission") {
                            HStack {
                                Text("Keystroke access")
                                Spacer()
                                Text(state.isAccessibilityGranted ? "Granted" : "Required")
                                    .foregroundStyle(state.isAccessibilityGranted ? Color.secondary : Color.yellow)
                            }
                            if !state.isAccessibilityGranted {
                                Button("Enable typing reactions") { state.openAccessibilitySettings() }
                                    .kbGlassButtonStyle()
                                Text("Typing-reactive themes need Accessibility permission to observe keystrokes. Without it they rest at zero brightness.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .safeAreaInset(edge: .top, spacing: 0) { detailHeader }
        }
    }

    private var detailHeader: some View {
        let displayName = session.displayName(for: session.selection)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(displayName)
                    .font(.headline)
                    .lineLimit(1)
                if displayName != session.selection {
                    Text(session.selection)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            if session.isDirty {
                Text("Edited")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if !session.validationIssues.isEmpty {
                Text("\(session.validationIssues.count) issue\(session.validationIssues.count == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            Spacer()
            Button {
                previewTheme()
            } label: {
                Label("Preview", systemImage: "play.fill")
            }
            .disabled(session.validationError != nil || isPreviewing)
            .kbGlassButtonStyle()
            Menu {
                Button("Undo") { undoManager?.undo() }
                    .disabled(!(undoManager?.canUndo ?? false))
                Button("Redo") { undoManager?.redo() }
                    .disabled(!(undoManager?.canRedo ?? false))
                Divider()
                Button("Duplicate…") { beginDuplicate() }
                Button("Export…") { exportPanel() }
                Divider()
                Button("Delete…", role: .destructive) { deleteTarget = session.selection }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .help("Theme actions")
            Button("Save") { save() }
                .disabled(!session.isDirty)
                .keyboardShortcut("s", modifiers: .command)
                .kbGlassButtonStyle(prominent: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - Actions

    private func beginNew() {
        showNewSheet = true
    }

    private func beginDuplicate() {
        newName = "\(session.selection) Copy"
        showDuplicate = true
    }

    private func moveAnimation(_ index: Int, by offset: Int) {
        let target = index + offset
        guard session.theme.animations.indices.contains(index),
              session.theme.animations.indices.contains(target) else { return }
        session.performStructuralEdit(named: "Move Animation", undoManager: undoManager) {
            session.theme.animations.swapAt(index, target)
        }
    }

    private func duplicateAnimation(_ index: Int) {
        guard session.theme.animations.indices.contains(index) else { return }
        let source = session.theme.animations[index]
        var copy = source.duplicated()
        copy.name = source.name.isEmpty ? "Animation Copy" : "\(source.name) Copy"
        session.performStructuralEdit(named: "Duplicate Animation", undoManager: undoManager) {
            session.theme.animations.insert(copy, at: index + 1)
        }
    }

    private func insertAnimation(after index: Int) {
        guard session.theme.animations.indices.contains(index) else { return }
        session.performStructuralEdit(named: "Insert Animation", undoManager: undoManager) {
            session.theme.animations.insert(
                Theme.Animation(name: "New Animation", comment: "", brightness: 0.5,
                                fadeDuration: 500, delay: 0),
                at: index + 1
            )
        }
    }

    private func moveAnimation(id: UUID, onto index: Int) {
        guard let source = session.theme.animations.firstIndex(where: { $0.id == id }),
              source != index else { return }
        session.performStructuralEdit(named: "Move Animation", undoManager: undoManager) {
            let animation = session.theme.animations.remove(at: source)
            let target = source < index ? index - 1 : index
            session.theme.animations.insert(animation, at: max(0, min(target, session.theme.animations.count)))
        }
    }

    private func save() {
        // Issues are already shown inline; surface the failure without
        // moving focus away from the field being fixed.
        if session.validationError != nil {
            session.save()
            return
        }
        // End editing first so the focused field writes its latest text into
        // the document before validation and the write.
        NSApp.keyWindow?.makeFirstResponder(nil)
        DispatchQueue.main.async { [self] in
            session.save()
        }
    }

    // MARK: - File panels

    private func importPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let src = panel.url else { return }
        session.importTheme(from: src)
    }

    private func exportPanel() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = session.selection.isEmpty ? session.theme.name : session.selection
        panel.directoryURL = AppState.themesDir
        guard panel.runModal() == .OK, let url = panel.url else { return }
        session.export(to: url)
    }

    private var isPreviewing: Bool { preview.isPlaying }

    private func previewTheme() {
        if let validationError = session.validationError {
            session.message = validationError
            return
        }
        state.previewTheme(session.theme)
    }

}
