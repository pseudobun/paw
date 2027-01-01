import AppKit
import PawCore

/// Reads and writes one part of a `PawConfig`.
struct Lens<T> {
    let get: (PawConfig) -> T
    let set: (inout PawConfig, T) -> Void

    init(get: @escaping (PawConfig) -> T, set: @escaping (inout PawConfig, T) -> Void) {
        self.get = get
        self.set = set
    }

    init(_ path: WritableKeyPath<PawConfig, T>) {
        get = { $0[keyPath: path] }
        set = { $0[keyPath: path] = $1 }
    }
}

/// One editable config key in the Settings window. `key` is its dotted path in `config.json5`
/// (for search); `value` reads and writes it as Bool, String, [String], Double or ARGB.
struct SettingsField {
    enum Kind {
        case toggle
        case text(placeholder: String = "")
        /// A long single line (a shell command, a path) across the row, under its label.
        case wide(placeholder: String = "")
        /// Comma-separated in the field, a JSON array in the file.
        case list(placeholder: String = "")
        /// A list of app names (or /regex/), with a picker beside the field.
        case apps(placeholder: String = "")
        case number(min: Double, max: Double, step: Double = 1, unit: String = "")
        case choice([(value: String, label: String)])
        case color
        /// A font family: typed, or picked from the installed ones.
        case font(placeholder: String = "")
    }

    let key: String
    let label: String
    var help: String?
    let kind: Kind
    let value: Lens<Any>
}

/// A row that is not a config value: a button, or a note.
struct SettingsInfo {
    let label: String
    var help: String?
    let button: String
    let action: SettingsAction
}

enum SettingsAction {
    case openConfig, revealConfig, reloadConfig, accessibility, screenRecording
    case open(String)
    case copy(String)
}

/// Config collections, edited in rows of their own.
enum SettingsEditor {
    /// Workspace presets: layout, axis, display and the tiles' apps, size, title and launch.
    case presets(Lens<[String: WorkspacePreset]>)
    case setups
    case rules
    /// Key → value text, e.g. bindings (`check` marks keys or values paw can't read).
    case map(Lens<[String: String]>, key: String, value: String, check: MapCheck = .none)
    case modes
    case gestures
    case iconColors

    enum MapCheck { case none, bindings }

    /// Search words for the rows it shows.
    var haystack: String {
        switch self {
        case .presets: "workspace preset tiles apps size title launch display layout axis"
        case .setups: "setups displays arrangement focus workspace presets automatic switch monitor quit unplaced"
        case .rules: "rules app title unless float ignore manage workspace always pin"
        case .map(_, let key, let value, _): "\(key) \(value)"
        case .modes: "modes mode keys"
        case .gestures: "gestures mouse button direction middle back forward click command"
        case .iconColors: "icon colours colors app"
        }
    }
}

enum SettingsRow {
    case field(SettingsField)
    case info(SettingsInfo)
    case note(String)
}

/// The About page's footer (`AuthorFooter`): the author's links, and the open-source line.
struct SettingsFooter {
    let app: String
    let repo: String
}

struct SettingsSection {
    enum Content {
        case rows([SettingsRow])
        case editor(SettingsEditor)
        case footer(SettingsFooter)
        /// The indicator themes, side by side.
        case themes
    }

    var title: String?
    var content: Content

    init(_ title: String, _ rows: [SettingsRow]) {
        self.title = title
        content = .rows(rows)
    }

    init(_ rows: [SettingsRow]) { content = .rows(rows) }

    init(_ title: String? = nil, editor: SettingsEditor) {
        self.title = title
        content = .editor(editor)
    }

    init(footer: SettingsFooter) { content = .footer(footer) }

    init(themes title: String) {
        self.title = title
        content = .themes
    }
}

struct SettingsPage {
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    let color: NSColor
    /// The page's `enabled` key: off greys out the rest of the page.
    var gate: String?
    /// Show every indicator around the window while the page is open, drawn from its values.
    var preview = false
    let sections: [SettingsSection]

    var fields: [SettingsField] {
        sections.flatMap { section -> [SettingsField] in
            guard case .rows(let rows) = section.content else { return [] }
            return rows.compactMap { if case .field(let f) = $0 { f } else { nil } }
        }
    }

    /// Search text: the page, its labels, help and keys.
    var haystack: String {
        var words = [title, subtitle]
        for section in sections {
            words.append(section.title ?? "")
            switch section.content {
            case .rows(let rows):
                for row in rows {
                    switch row {
                    case .field(let f): words += [f.label, f.help ?? "", f.key]
                    case .info(let i): words += [i.label, i.help ?? ""]
                    case .note(let n): words.append(n)
                    }
                }
            case .editor(let e): words.append(e.haystack)
            case .footer: words += ["pseudobun", "github", "website", "email", "open source"]
            case .themes: words += ["theme", "themes", "look"] + Themes.all.map(\.label)
            }
        }
        return words.joined(separator: " ").lowercased()
    }
}

struct SettingsGroup {
    let title: String
    let pages: [SettingsPage]
}

// MARK: - The pages

enum SettingsCatalog {
    private static func f<T>(_ path: WritableKeyPath<PawConfig, T>, _ key: String, _ label: String,
                             _ kind: SettingsField.Kind, _ help: String? = nil) -> SettingsRow {
        .field(SettingsField(key: key, label: label, help: help, kind: kind,
                             value: Lens(get: { $0[keyPath: path] }, set: { c, v in if let v = v as? T { c[keyPath: path] = v } })))
    }

    /// An Int key shown as a number.
    private static func f(_ path: WritableKeyPath<PawConfig, Int>, _ key: String, _ label: String,
                          _ kind: SettingsField.Kind, _ help: String? = nil) -> SettingsRow {
        .field(SettingsField(key: key, label: label, help: help, kind: kind,
                             value: Lens(get: { Double($0[keyPath: path]) },
                                         set: { c, v in if let v = v as? Double { c[keyPath: path] = Int(saturating: v) } })))
    }

    /// A String-backed enum key shown as a choice of its raw values.
    private static func e<E: RawRepresentable & CaseIterable>(_ path: WritableKeyPath<PawConfig, E>, _ key: String,
                                                              _ label: String, _ help: String? = nil) -> SettingsRow
        where E.RawValue == String {
        .field(SettingsField(key: key, label: label, help: help, kind: choices(E.allCases.map(\.rawValue)),
                             value: Lens(get: { $0[keyPath: path].rawValue },
                                         set: { c, v in if let v = v as? String, let e = E(rawValue: v) { c[keyPath: path] = e } })))
    }

    static func choices(_ values: [String]) -> SettingsField.Kind { .choice(options(values)) }

    /// Raw values, labelled with a capital first letter.
    static func options(_ values: [String]) -> [(value: String, label: String)] {
        values.map { (value: $0, label: $0.prefix(1).uppercased() + $0.dropFirst()) }
    }

    private static let modifiers = ["alt", "cmd", "ctrl", "shift"]

    static var groups: [SettingsGroup] {
        [
            SettingsGroup(title: "paw", pages: [general, layout, focus, animation]),
            SettingsGroup(title: "Workspaces", pages: [workspaces, setups, rules, initiate]),
            SettingsGroup(title: "Input", pages: [keys, mouse]),
            SettingsGroup(title: "Look", pages: [indicators, appearance, icons, border, overview]),
            SettingsGroup(title: "Advanced", pages: [hooks, about]),
        ]
    }

    static var pages: [SettingsPage] { groups.flatMap(\.pages) }

    static var about: SettingsPage {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? AppPaths.version
        let full = info["PawVersion"] as? String ?? AppPaths.version
        let build = info["CFBundleVersion"] as? String ?? "–"
        let commit = full.split(separator: "+").dropFirst().first.map { " · \($0)" } ?? ""
        return SettingsPage(id: "about", title: "About", subtitle: "A tiling window manager for macOS, by pseudobun.",
                            symbol: "pawprint.fill", color: Theme.neutral, sections: [
            SettingsSection("paw", [
                .info(SettingsInfo(label: "Version", help: "\(version) (build \(build)\(commit))", button: "Copy", action: .copy(full))),
                .info(SettingsInfo(label: "Source code", help: "github.com/pseudobun/paw", button: "Open",
                                   action: .open("https://github.com/pseudobun/paw"))),
                .info(SettingsInfo(label: "Report a problem", help: "Issues on GitHub", button: "Open",
                                   action: .open("https://github.com/pseudobun/paw/issues"))),
                .info(SettingsInfo(label: "Licence", help: "MIT", button: "Open",
                                   action: .open("https://github.com/pseudobun/paw/blob/main/LICENSE"))),
            ]),
            SettingsSection(footer: SettingsFooter(app: "paw", repo: "https://github.com/pseudobun/paw")),
        ])
    }

    static var general: SettingsPage {
        SettingsPage(id: "general", title: "General", subtitle: "Startup, permissions, updates and the config file.",
                     symbol: "gearshape.fill", color: Theme.neutral, sections: [
            SettingsSection("Startup", [
                f(\.openAtLogin, "openAtLogin", "Open at login", .toggle, "Only for the installed paw.app."),
                .info(SettingsInfo(label: "macOS desktops", help: SkyLight.nativeSpacesStatus,
                                   button: "Mission Control", action: .open("file:///System/Applications/Mission%20Control.app"))),
            ]),
            SettingsSection("Permissions", [
                .info(SettingsInfo(label: "Accessibility",
                                   help: AX.isTrusted ? "● Allowed: paw moves and resizes windows."
                                                      : "○ Not allowed: paw can't manage windows until you allow it.",
                                   button: AX.isTrusted ? "Open Settings" : "Request", action: .accessibility)),
                .info(SettingsInfo(label: "Screen Recording",
                                   help: CGPreflightScreenCaptureAccess() ? "● Allowed: the overview shows live window pictures."
                                                                          : "○ Not allowed (optional): the overview shows app icons instead of window pictures.",
                                   button: CGPreflightScreenCaptureAccess() ? "Open Settings" : "Request", action: .screenRecording)),
            ]),
            SettingsSection("Updates", [
                f(\.updates.check, "updates.check", "Check for updates", .toggle,
                  "Once a day, downloaded in the background; installs when paw quits, or from hop or paw update."),
                f(\.updates.automatic, "updates.automatic", "Install right away", .toggle, "As soon as it is downloaded; paw restarts."),
                // Only betas until 0.1.0; then: ("auto", "Automatic"), ("stable", "Stable"), ("beta", "Beta")
                // with "Beta also gets betas, ahead of stable versions. Automatic follows the paw you run."
                f(\.updates.channel, "updates.channel", "Channel", .choice([("auto", "Beta")]),
                  "Every version is a beta until 0.1.0; then you can pick Stable here."),
            ]),
            SettingsSection("Config file", [
                .info(SettingsInfo(label: "Open in editor", help: "Everything here is saved to config.json5 at once; edits there apply here too.",
                                   button: "Open Config", action: .openConfig)),
                .info(SettingsInfo(label: "Show in Finder", button: "Reveal", action: .revealConfig)),
                .info(SettingsInfo(label: "Read the file again", button: "Reload", action: .reloadConfig)),
            ]),
        ])
    }

    static var layout: SettingsPage {
        SettingsPage(id: "layout", title: "Layout", subtitle: "How tiles fill a workspace.",
                     symbol: "rectangle.split.3x1.fill", color: Theme.chart3, sections: [
            SettingsSection([
                e(\.layout.default, "layout.default", "New workspaces", "Layout of a workspace no preset sets."),
                f(\.layout.gap, "layout.gap", "Gap", .number(min: 0, max: 200, unit: "pt"), "Between tiles."),
                f(\.layout.workspaces, "layout.workspaces", "Workspaces", .number(min: 1, max: 20),
                  "Workspaces 1…N exist from the start; `workspace new` adds more."),
                f(\.layout.unassignedWorkspace, "layout.unassignedWorkspace", "Unplaced apps go to", .text(placeholder: "stay"),
                  "Where initiate and setup switches put windows no preset or rule places; empty leaves them."),
            ]),
            SettingsSection("Smallest tile", [
                f(\.layout.minTileWidth, "layout.minTileWidth", "Width", .number(min: 0, max: 10_000, step: 10, unit: "pt"),
                  "bsp: tiles never get smaller; the tree grows past the screen instead. 0: off."),
                f(\.layout.minTileHeight, "layout.minTileHeight", "Height", .number(min: 0, max: 10_000, step: 10, unit: "pt")),
            ]),
            SettingsSection("Windows that won't shrink", [
                f(\.layout.placeholders, "layout.placeholders", "Placeholders", .toggle,
                  "A placeholder takes the tile while the window waits out of sight. Off: the window sticks out over its neighbours."),
                f(\.layout.placeholderMinWidth, "layout.placeholderMinWidth", "Smallest width", .number(min: 0, max: 2_000, step: 10, unit: "pt"),
                  "Resizing stops before a tile, and so a placeholder, gets smaller."),
                f(\.layout.placeholderMinHeight, "layout.placeholderMinHeight", "Smallest height", .number(min: 0, max: 2_000, step: 10, unit: "pt")),
            ]),
            SettingsSection("Moving windows", [
                f(\.layout.windowServer, "layout.windowServer", "Through the window server", .toggle,
                  DockBridge.shared.statusLine),
            ]),
            SettingsSection("Padding", [
                f(\.layout.padding.top, "layout.padding.top", "Top", .number(min: 0, max: 1_000, unit: "pt")),
                f(\.layout.padding.bottom, "layout.padding.bottom", "Bottom", .number(min: 0, max: 1_000, unit: "pt")),
                f(\.layout.padding.left, "layout.padding.left", "Left", .number(min: 0, max: 1_000, unit: "pt")),
                f(\.layout.padding.right, "layout.padding.right", "Right", .number(min: 0, max: 1_000, unit: "pt")),
            ]),
            SettingsSection("Status bar", [
                f(\.layout.barTop, "layout.barTop", "Room at the top", .number(min: 0, max: 500, unit: "pt"),
                  "For a bar such as sketchybar (41 for a 40 pt bar); the menu bar and Dock are left out already."),
                f(\.layout.barBottom, "layout.barBottom", "Room at the bottom", .number(min: 0, max: 500, unit: "pt")),
            ]),
        ])
    }

    static var focus: SettingsPage {
        SettingsPage(id: "focus", title: "Focus", subtitle: "Where focus and the pointer go.",
                     symbol: "scope", color: Theme.info, sections: [
            SettingsSection([
                f(\.focus.mouseFollowsFocus, "focus.mouseFollowsFocus", "Mouse follows focus", .toggle,
                  "The pointer moves to the middle of a window focused from the keyboard."),
                f(\.focus.focusFollowsMouse, "focus.focusFollowsMouse", "Focus follows mouse", .toggle,
                  "Focus the window under the pointer when it moves."),
                f(\.focus.wrapStacks, "focus.wrapStacks", "Stacks wrap around", .toggle,
                  "focus stack.next/prev go from the last window to the first; off: they stop."),
                f(\.focus.wrapWorkspaces, "focus.wrapWorkspaces", "Workspaces wrap around", .toggle,
                  "workspace next/prev go from the last workspace to the first; off: they stop at either end."),
                f(\.focus.floatsOnTop, "focus.floatsOnTop", "Floating windows on top", .toggle,
                  "Floating windows stay in front of tiled ones. With the Dock helper loaded the window server keeps them there; otherwise paw raises them again when a tile takes focus."),
            ]),
        ])
    }

    static var animation: SettingsPage {
        SettingsPage(id: "animation", title: "Animation", subtitle: "Windows gliding into place.",
                     symbol: "sparkles", color: Theme.chart5, gate: "animation.enabled", sections: [
            SettingsSection([
                f(\.animation.enabled, "animation.enabled", "Animate window moves", .toggle),
                f(\.animation.durationMs, "animation.durationMs", "Duration", .number(min: 0, max: 2_000, step: 10, unit: "ms")),
                e(\.animation.curve, "animation.curve", "Curve"),
                f(\.animation.resize, "animation.resize", "Size changes", .choice([
                    ("start", "Start (smooth)"), ("animate", "Animate"), ("end", "End"),
                ]), "Start: final size first, then glide. Animate: every frame (apps redraw a lot). End: size at the end."),
                f(\.animation.maxWindows, "animation.maxWindows", "Animate at most", .number(min: 1, max: 50, unit: "windows"),
                  "More windows than this at once are just placed."),
            ]),
        ])
    }

    static var workspaces: SettingsPage {
        SettingsPage(id: "workspaces", title: "Workspaces", subtitle: "Presets: each workspace's layout and the apps in its tiles.",
                     symbol: "square.grid.2x2.fill", color: Theme.chart1, sections: [
            SettingsSection([
                .note("Used when no setup matches the displays. A tile stacks its apps (first on top); size is relative to the other tiles; title keeps only windows whose title matches; launch is the shell command `initiate` runs instead of opening the app. Display: main, secondary or a number."),
            ]),
            SettingsSection(editor: .presets(Lens(\.workspaces))),
        ])
    }

    static var setups: SettingsPage {
        SettingsPage(id: "setups", title: "Setups", subtitle: "Presets per display arrangement.",
                     symbol: "display.2", color: Theme.chart2, sections: [
            SettingsSection([
                .note("A setup whose displays match the connected ones replaces the default workspaces. Displays: builtin, external, main, secondary, or part of a name (DELL). Several setups for the same displays: paw takes the one you picked last for them (menu bar or `paw initiate <setup>`), else the first by name."),
                f(\.autoSwitchSetups, "autoSwitchSetups", "Switch automatically", .toggle,
                  "When displays come and go, switch to the setup that matches them. Off: the setup in use stays until you pick another. Each setup can override this."),
            ]),
            SettingsSection(editor: .setups),
        ])
    }

    static var rules: SettingsPage {
        SettingsPage(id: "rules", title: "Rules", subtitle: "Windows paw floats, ignores or sends to a workspace.",
                     symbol: "list.bullet.rectangle.fill", color: Theme.chart4, sections: [
            SettingsSection([
                .note("App: a name or /regex/. Title and unless title: a substring or /regex/. Workspace: where new windows of the app open. Always: its windows stay on that workspace (on open, at start, after a reload) and opening one shows it; ignored while the workspace doesn't exist. Ignore: paw never touches them. The app button picks from installed apps."),
            ]),
            SettingsSection(editor: .rules),
        ])
    }

    static var initiate: SettingsPage {
        SettingsPage(id: "initiate", title: "Initiate", subtitle: "`paw initiate`: open the preset apps and arrange every workspace.",
                     symbol: "play.rectangle.fill", color: Theme.good, sections: [
            SettingsSection([
                f(\.initiate.apps, "initiate.apps", "Apps to open", .apps(placeholder: "every app in the presets"),
                  "Names as in /Applications, comma-separated; empty: every plain app name in the presets."),
                f(\.initiate.focus, "initiate.focus", "Then show", .text(placeholder: "stay"), "Workspace to show when done; empty stays."),
                f(\.initiate.timeout, "initiate.timeout", "Wait for windows", .number(min: 0, max: 600, unit: "s"),
                  "Then arrange anyway."),
            ]),
        ])
    }

    static var keys: SettingsPage {
        SettingsPage(id: "keys", title: "Keys", subtitle: "Key bindings and modes.",
                     symbol: "command", color: Theme.info, sections: [
            SettingsSection([
                .note("Keys: cmd ctrl alt shift fn hyper meh, lalt/ralt…, then a key name (left, return, a, 1) or a 0x keycode. Commands are the same as `paw <command>`; chain them with ;."),
            ]),
            SettingsSection("Bindings", editor: .map(Lens(\.bindings), key: "keys", value: "command", check: .bindings)),
            SettingsSection(editor: .modes),
        ])
    }

    static var mouse: SettingsPage {
        SettingsPage(id: "mouse", title: "Mouse", subtitle: "Dragging windows, seams and mouse-button gestures.",
                     symbol: "computermouse.fill", color: Theme.chart3, sections: [
            SettingsSection("Dragging", [
                f(\.mouse.dropZones, "mouse.dropZones", "Drop zones", .toggle,
                  "Drop a dragged tiled window on a tile's edge to split, a seam to make room, the middle to swap."),
                f(\.mouse.stackModifier, "mouse.stackModifier", "Hold to stack", choices(modifiers),
                  "Held while dropping in a tile's middle: stack instead of swap."),
                f(\.mouse.seamHandles, "mouse.seamHandles", "Drag seams", .toggle,
                  "Drag the gap between tiles to resize both sides; double-click it to even them out."),
                f(\.mouse.zoomModifier, "mouse.zoomModifier", "Hold to zoom", choices(modifiers + ["off"]),
                  "Hold and scroll (or pinch) over a window to zoom through the tree towards it."),
            ]),
            SettingsSection("Gestures", editor: .gestures),
            SettingsSection([
                f(\.mouse.gestureIgnoreApps, "mouse.gestureIgnoreApps", "No gestures in", .apps(placeholder: "FreeCAD, /Fusion/"),
                  "Apps (name or /regex/) that keep their own middle-button drags."),
            ]),
        ])
    }

    static var indicators: SettingsPage {
        SettingsPage(id: "indicators", title: "Indicators", subtitle: "The islands that show a stack's windows.",
                     symbol: "square.stack.3d.up.fill", color: Theme.chart5, preview: true, sections: [
            SettingsSection([
                f(\.indicator.enabled, "indicator.enabled", "Show indicators", .toggle, "Islands beside stacks, one icon per window."),
                e(\.indicator.side, "indicator.side", "Side", "Auto: outside, on the side nearer the screen edge."),
                f(\.indicator.titles, "indicator.titles", "Titles", .choice([("hover", "On hover"), ("never", "Never")]),
                  "An island with the window's title next to the hovered icon."),
                f(\.indicator.clickToFocus, "indicator.clickToFocus", "Click to focus", .toggle),
                f(\.indicator.scrollToCycle, "indicator.scrollToCycle", "Scroll through the stack", .toggle),
            ]),
            SettingsSection("Size", [
                f(\.indicator.width, "indicator.width", "Width", .number(min: 1, max: 200, unit: "pt")),
                f(\.indicator.cellHeight, "indicator.cellHeight", "Cell height", .number(min: 1, max: 200, unit: "pt")),
                f(\.indicator.gap, "indicator.gap", "Gap", .number(min: 0, max: 50, unit: "pt")),
                f(\.indicator.padding, "indicator.padding", "Padding", .number(min: 0, max: 50, unit: "pt")),
                f(\.indicator.offsetX, "indicator.offsetX", "Offset x", .number(min: -200, max: 200, unit: "pt")),
                f(\.indicator.offsetY, "indicator.offsetY", "Offset y", .number(min: -200, max: 200, unit: "pt")),
            ]),
            SettingsSection("Fade", [
                f(\.indicator.unfocusedOpacity, "indicator.unfocusedOpacity", "Unfocused opacity", .number(min: 0, max: 1, step: 0.05),
                  "Of stacks that don't have focus."),
                f(\.indicator.fadeMs, "indicator.fadeMs", "Fade", .number(min: 0, max: 2_000, step: 10, unit: "ms")),
            ]),
        ])
    }

    static var appearance: SettingsPage {
        func color(_ path: WritableKeyPath<PawConfig.Colors, ARGB>, _ key: String, _ label: String, _ help: String? = nil) -> SettingsRow {
            f((\PawConfig.appearance.colors).appending(path: path), "appearance.colors.\(key)", label, .color, help)
        }
        let weights = SettingsField.Kind.choice(Themes.weights.map { (value: $0, label: $0.prefix(1).uppercased() + $0.dropFirst()) })
        return SettingsPage(id: "appearance", title: "Appearance", subtitle: "Theme, fonts, shape and colours of every indicator.",
                            symbol: "paintpalette.fill", color: Theme.chart2, preview: true, sections: [
            SettingsSection(themes: "Theme"),
            SettingsSection("Fonts", [
                f(\.appearance.font, "appearance.font", "Font", .font(placeholder: "GeistMono Nerd Font"),
                  "Titles and numbers. system, system-mono and system-rounded are SF; a missing font falls back to SF Mono."),
                f(\.appearance.fontSize, "appearance.fontSize", "Font size", .number(min: 6, max: 48, step: 0.5, unit: "pt")),
                f(\.appearance.fontWeight, "appearance.fontWeight", "Weight", weights),
                f(\.appearance.boldWeight, "appearance.boldWeight", "Bold weight", weights, "Workspace numbers and app names."),
                f(\.appearance.appFont, "appearance.appFont", "App icon font", .font(placeholder: "sketchybar-app-font"),
                  "Ligatures, like the bar; without it cells show the app's initial. Themes keep it."),
                f(\.appearance.appIconSize, "appearance.appIconSize", "Icon size", .number(min: 6, max: 48, unit: "pt")),
            ]),
            SettingsSection("Shape", [
                f(\.appearance.glass, "appearance.glass", "Liquid Glass", .toggle,
                  "macOS 26 and later: islands on glass, tinted with the island colour; border and shadow come from the glass. Off: the theme's flat fill. Themes keep it."),
                f(\.appearance.glassStyle, "appearance.glassStyle", "Glass", .choice([("regular", "Regular"), ("clear", "Clear")]),
                  "Regular is frosted like Spotlight; Clear is barely frosted and shows the most of what is behind."),
                f(\.appearance.glassTint, "appearance.glassTint", "Glass tint", .number(min: 0, max: 1, step: 0.05),
                  "How much of the island colour tints the glass. 0 is bare glass; 1 is the island colour at full strength."),
                f(\.appearance.radius, "appearance.radius", "Island radius", .number(min: 0, max: 40, unit: "pt")),
                f(\.appearance.cellRadius, "appearance.cellRadius", "Cell radius", .number(min: 0, max: 40, unit: "pt"),
                  "The highlighted window in a stack."),
                f(\.appearance.pills, "appearance.pills", "Pills", .toggle,
                  "Round ends on the workspace HUD, the move strip and the edge markers; off: the island radius."),
                f(\.appearance.islandHeight, "appearance.islandHeight", "Island height", .number(min: 12, max: 60, unit: "pt"),
                  "Title islands; the workspace HUD is 2 pt taller."),
                f(\.appearance.borderWidth, "appearance.borderWidth", "Border", .number(min: 0, max: 10, step: 0.5, unit: "pt")),
                f(\.appearance.shadow, "appearance.shadow", "Shadow", .toggle),
                f(\.appearance.shadowOpacity, "appearance.shadowOpacity", "Shadow strength", .number(min: 0, max: 1, step: 0.05)),
                f(\.appearance.shadowRadius, "appearance.shadowRadius", "Shadow blur", .number(min: 0, max: 40, unit: "pt")),
            ]),
            SettingsSection("Opacity", [
                f(\.appearance.hudOpacity, "appearance.hudOpacity", "Workspace HUD", .number(min: 0.1, max: 1, step: 0.05)),
                f(\.appearance.edgeOpacity, "appearance.edgeOpacity", "Edge markers", .number(min: 0.1, max: 1, step: 0.05),
                  "While the pointer isn't on them."),
                f(\.indicator.unfocusedOpacity, "indicator.unfocusedOpacity", "Unfocused stacks", .number(min: 0, max: 1, step: 0.05)),
            ]),
            SettingsSection("Colours", [
                color(\.island, "island", "Island"),
                color(\.islandHi, "islandHi", "Highlighted cell"),
                color(\.border, "border", "Border"),
                color(\.fg, "fg", "Text"),
                color(\.muted, "muted", "Muted"),
                color(\.dim, "dim", "Dim"),
                color(\.accent, "accent", "Accent", "The focused window's icon, workspace numbers."),
                color(\.wave, "wave", "Wave"),
                color(\.good, "good", "Good"),
                color(\.bad, "bad", "Bad"),
            ]),
        ])
    }

    static var icons: SettingsPage {
        SettingsPage(id: "icons", title: "Icons", subtitle: "App glyphs and their colours.",
                     symbol: "square.grid.3x3.fill", color: Theme.chart1, preview: true, sections: [
            SettingsSection([
                f(\.icons.brandColors, "icons.brandColors", "Brand colours", .toggle, "Each icon in its app's own colour, taken from its app icon."),
                f(\.icons.map, "icons.map", "Icon map", .wide(placeholder: "~/.config/sketchybar/helpers/app_icons.lua"),
                  "sketchybar's app_icons.lua; the copy built into paw is used when it is missing."),
            ]),
            SettingsSection("Colours", editor: .iconColors),
            SettingsSection("Glyphs", editor: .map(Lens(\.icons.overrides), key: "app", value: ":ligature:")),
        ])
    }

    static var border: SettingsPage {
        SettingsPage(id: "border", title: "Border", subtitle: "A line around the focused window.",
                     symbol: "square.dashed", color: Theme.chart1, gate: "border.enabled", preview: true, sections: [
            SettingsSection([
                f(\.border.enabled, "border.enabled", "Focus border", .toggle),
                f(\.border.color, "border.color", "Colour", .color),
                f(\.border.width, "border.width", "Width", .number(min: 0, max: 20, step: 0.5, unit: "pt")),
                f(\.border.autoRadius, "border.autoRadius", "Match window corners", .toggle, "Uses the window's radius on macOS 26 and later."),
                f(\.border.radius, "border.radius", "Radius", .number(min: 0, max: 60, unit: "pt"), "Used when matching is off or unavailable, and for placeholders."),
                f(\.border.offset, "border.offset", "Offset", .number(min: -20, max: 20, step: 0.5, unit: "pt"),
                  "How far outside the window the line sits."),
            ]),
        ])
    }

    static var overview: SettingsPage {
        SettingsPage(id: "overview", title: "Overview & HUD", subtitle: "The overview of every workspace and the workspace flash.",
                     symbol: "rectangle.grid.2x2.fill", color: Theme.chart4, preview: true, sections: [
            SettingsSection("Overview", [
                f(\.overview.thumbnails, "overview.thumbnails", "Window pictures", .choice([
                    ("auto", "When allowed"), ("on", "On"), ("off", "Off"),
                ]), "On asks for Screen Recording; off shows app icons only."),
            ]),
            SettingsSection("Workspace HUD", [
                f(\.hud.workspace, "hud.workspace", "Flash the workspace", .toggle, "Its number and apps, when it changes."),
                f(\.hud.durationMs, "hud.durationMs", "Show for", .number(min: 0, max: 10_000, step: 50, unit: "ms")),
                f(\.hud.edges, "hud.edges", "Neighbours at the edges", .toggle, "Islands on each display's sides: the previous and next workspace there."),
            ]),
        ])
    }

    static var hooks: SettingsPage {
        SettingsPage(id: "hooks", title: "Hooks", subtitle: "Shell commands paw runs on events.",
                     symbol: "terminal.fill", color: Theme.neutral, sections: [
            SettingsSection([
                .note("E.g. sketchybar --trigger paw_workspace_change. Variables: $PAW_WORKSPACE, $PAW_PREV_WORKSPACE, $PAW_APP, $PAW_WINDOW, $PAW_MODE, $PAW_DISPLAYS."),
            ]),
            SettingsSection([
                f(\.hooks.workspaceChanged, "hooks.workspaceChanged", "Workspace changed", .wide(), "$PAW_WORKSPACE, $PAW_PREV_WORKSPACE."),
                f(\.hooks.windowsChanged, "hooks.windowsChanged", "Windows changed", .wide(),
                  "Windows open, close or move, or workspaces come and go (debounced)."),
                f(\.hooks.windowFocused, "hooks.windowFocused", "Window focused", .wide(), "$PAW_APP, $PAW_WINDOW."),
                f(\.hooks.modeChanged, "hooks.modeChanged", "Mode changed", .wide(), "$PAW_MODE, empty when it's off."),
                f(\.hooks.displaysChanged, "hooks.displaysChanged", "Displays changed", .wide(), "After paw has retiled; $PAW_DISPLAYS."),
            ]),
        ])
    }
}
