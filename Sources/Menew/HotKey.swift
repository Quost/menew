import AppKit
import Carbon
import SwiftUI

/// Atalho global via Carbon: não precisa de permissão de Acessibilidade.
final class HotKey {
    nonisolated(unsafe) private static var handlers: [UInt32: () -> Void] = [:]
    nonisolated(unsafe) private static var installed = false

    private var ref: EventHotKeyRef?

    /// Ids dos atalhos que o macOS recusou (normalmente porque outro app já usa a combinação).
    /// Os Ajustes podem ler isto para avisar o usuário.
    nonisolated(unsafe) private(set) static var failedIDs: Set<UInt32> = []

    static func resetFailures() { failedIDs = [] }

    init(keyCode: UInt32, modifiers: UInt32, id: UInt32, handler: @escaping () -> Void) {
        Self.installHandlerOnce()
        Self.handlers[id] = handler
        let hkID = EventHotKeyID(signature: OSType(0x4D4D4E55), id: id) // 'MMNU'
        let status = RegisterEventHotKey(keyCode, modifiers, hkID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr {
            Self.failedIDs.remove(id)
        } else {
            Self.failedIDs.insert(id)
            Log.hotkey.error("shortcut \(id) was not registered (OSStatus \(status))")
        }
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
    }

    private static func installHandlerOnce() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            DispatchQueue.main.async { HotKey.handlers[id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

// MARK: Atalhos configuráveis

struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32   // máscara do Carbon (cmdKey, shiftKey…)
    var key: String         // como mostrar a tecla: "V", "Espaço", "F5"

    static let clipboardDefault = Shortcut(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(cmdKey | shiftKey), key: "V")
    static let menuDefault = Shortcut(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(cmdKey | optionKey), key: "M")
    static let micDefault = Shortcut(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(cmdKey | optionKey | controlKey), key: "M")
    static let ocrDefault = Shortcut(keyCode: UInt32(kVK_ANSI_T), modifiers: UInt32(cmdKey | optionKey | controlKey), key: "T")
    static let captureDefault = Shortcut(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(cmdKey | optionKey | controlKey), key: "S")
    static let recordingDefault = Shortcut(keyCode: UInt32(kVK_ANSI_G), modifiers: UInt32(cmdKey | optionKey | controlKey), key: "G")
    static let memoryDefault = Shortcut(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | optionKey | controlKey), key: "K")
    static let rewriteDefault = Shortcut(keyCode: UInt32(kVK_ANSI_R), modifiers: UInt32(cmdKey | optionKey | controlKey), key: "R")
    static let paletteDefault = Shortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey | controlKey), key: "Space")

    var display: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + key
    }

    init(keyCode: UInt32, modifiers: UInt32, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    /// nil quando não há ⌘, ⌥ ou ⌃ (um atalho global só com letra atrapalharia a digitação)
    init?(event: NSEvent) {
        let f = event.modifierFlags
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        guard m != 0 else { return nil }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        keyCode = UInt32(event.keyCode)
        modifiers = m
        key = Self.name(for: event)
    }

    private static func name(for e: NSEvent) -> String {
        let special: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        ]
        if let s = special[Int(e.keyCode)] { return s }
        return (e.charactersIgnoringModifiers ?? "?").uppercased()
    }

    // Persistência em UserDefaults
    static func load(_ name: String, default def: Shortcut) -> Shortcut {
        guard let data = UserDefaults.standard.data(forKey: name),
              let s = try? JSONDecoder().decode(Shortcut.self, from: data) else { return def }
        return s
    }

    func save(_ name: String) {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: name) }
    }
}

/// Registra os atalhos globais e permite pausá-los enquanto o usuário grava um novo
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()
    static let clipboardKey = "shortcutClipboard"
    static let menuKey = "shortcutMenu"
    static let micKey = "shortcutMic"
    static let paletteKey = "shortcutPalette"
    static let ocrKey = "shortcutOCR"
    static let rewriteKey = "shortcutRewrite"

    var onClipboard: (() -> Void)?
    var onMenu: (() -> Void)?
    var onMic: (() -> Void)?
    var onPalette: (() -> Void)?
    var onOCR: (() -> Void)?
    var onCapture: (() -> Void)?
    var onRewrite: (() -> Void)?
    var onMemory: (() -> Void)?
    var onRecording: (() -> Void)?
    private var hotKeys: [HotKey] = []

    /// O id do atalho global de cada chave de preferência (o mesmo usado em `HotKey(id:)`)
    static func hotKeyID(forKey key: String) -> UInt32? {
        switch key {
        case clipboardKey: 1
        case menuKey: 2
        case micKey: 3
        case paletteKey: 4
        case ocrKey: 5
        case ScreenCapture.key: 6
        case rewriteKey: 7
        case MemoryStore.shortcutKey: 8
        case RecordingStore.shortcutKey: 9
        default: nil
        }
    }

    func register() {
        hotKeys = []   // libera os anteriores
        HotKey.resetFailures()
        let clip = Shortcut.load(Self.clipboardKey, default: .clipboardDefault)
        let menu = Shortcut.load(Self.menuKey, default: .menuDefault)
        let mic = Shortcut.load(Self.micKey, default: .micDefault)
        let palette = Shortcut.load(Self.paletteKey, default: .paletteDefault)
        let ocr = Shortcut.load(Self.ocrKey, default: .ocrDefault)
        let capture = Shortcut.load(ScreenCapture.key, default: .captureDefault)
        let rewrite = Shortcut.load(Self.rewriteKey, default: .rewriteDefault)
        let memory = Shortcut.load(MemoryStore.shortcutKey, default: .memoryDefault)
        let recording = Shortcut.load(RecordingStore.shortcutKey, default: .recordingDefault)
        hotKeys = [
            HotKey(keyCode: clip.keyCode, modifiers: clip.modifiers, id: 1) { [weak self] in
                MainActor.assumeIsolated { self?.onClipboard?() }
            },
            HotKey(keyCode: menu.keyCode, modifiers: menu.modifiers, id: 2) { [weak self] in
                MainActor.assumeIsolated { self?.onMenu?() }
            },
            HotKey(keyCode: mic.keyCode, modifiers: mic.modifiers, id: 3) { [weak self] in
                MainActor.assumeIsolated { self?.onMic?() }
            },
            HotKey(keyCode: palette.keyCode, modifiers: palette.modifiers, id: 4) { [weak self] in
                MainActor.assumeIsolated { self?.onPalette?() }
            },
            HotKey(keyCode: ocr.keyCode, modifiers: ocr.modifiers, id: 5) { [weak self] in
                MainActor.assumeIsolated { self?.onOCR?() }
            },
            HotKey(keyCode: capture.keyCode, modifiers: capture.modifiers, id: 6) { [weak self] in
                MainActor.assumeIsolated { self?.onCapture?() }
            },
            HotKey(keyCode: memory.keyCode, modifiers: memory.modifiers, id: 8) { [weak self] in
                MainActor.assumeIsolated { self?.onMemory?() }
            },
            HotKey(keyCode: recording.keyCode, modifiers: recording.modifiers, id: 9) { [weak self] in
                MainActor.assumeIsolated { self?.onRecording?() }
            },
        ]
        if AIFeature.rewrite.isOn {
            hotKeys.append(HotKey(keyCode: rewrite.keyCode, modifiers: rewrite.modifiers, id: 7) { [weak self] in
                MainActor.assumeIsolated { self?.onRewrite?() }
            })
        }
        WindowManager.shared.registerHotKeys()
    }

    func suspend() {
        hotKeys = []
        WindowManager.shared.suspendHotKeys()
    }
}

/// Campo que grava um atalho: clique, pressione a combinação; esc cancela
struct ShortcutRecorder: View {
    let name: String
    let fallback: Shortcut
    @State private var shortcut: Shortcut
    @State private var recording = false
    @State private var monitor: Any?
    /// O macOS recusou esta combinação (normalmente outro app já a usa)
    @State private var refused = false

    init(name: String, fallback: Shortcut) {
        self.name = name
        self.fallback = fallback
        _shortcut = State(initialValue: Shortcut.load(name, default: fallback))
    }

    var body: some View {
        HStack(spacing: 6) {
            Button { recording ? stop() : start() } label: {
                Text(recording ? L("Pressione o atalho…") : shortcut.display)
                    .font(.system(size: 12, weight: .medium, design: recording ? .default : .rounded))
                    .frame(minWidth: 70)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .contentShape(Capsule())
                    .overlay(Capsule().strokeBorder(Color.accentColor, lineWidth: recording ? 1.5 : 0))
                    .glass(in: Capsule(), tint: recording ? Color.accentColor.opacity(0.18) : nil, interactive: true)
            }
            .buttonStyle(.plain)
            if refused && !recording {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help(L("Outro app já usa este atalho. Escolha outra combinação."))
                    .accessibilityLabel(L("Outro app já usa este atalho. Escolha outra combinação."))
            }
            if shortcut != fallback && !recording {
                Button { apply(fallback) } label: { Image(systemName: "arrow.uturn.backward") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help(L("Voltar ao padrão"))
            }
        }
        .onAppear(perform: refreshRefused)
        .onDisappear { if recording { stop() } }
    }

    private func refreshRefused() {
        refused = HotKeyCenter.hotKeyID(forKey: name).map { HotKey.failedIDs.contains($0) } ?? false
    }

    private func start() {
        recording = true
        HotKeyCenter.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            nonisolated(unsafe) let e = event
            MainActor.assumeIsolated {
                if e.keyCode == UInt16(kVK_Escape) { stop(); return }
                if let s = Shortcut(event: e) { apply(s) } else { NSSound.beep() }
            }
            return nil
        }
    }

    private func apply(_ s: Shortcut) {
        shortcut = s
        s.save(name)
        stop()
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        HotKeyCenter.shared.register()
        refreshRefused()
    }
}
