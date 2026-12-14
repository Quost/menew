import AppKit
import SwiftUI

struct Snippet: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var text: String
    /// Digitar isto em qualquer app troca pelo texto (expansor de texto, opcional)
    var abbreviation: String? = nil
}

/// Textos prontos. Aparecem no ⌘⇧V pelo filtro "Snippets" e nunca entram no histórico.
@MainActor
final class SnippetStore: ObservableObject {
    @Published private(set) var snippets: [Snippet] = []
    private let url: URL?

    init(dir: URL?) {
        url = dir?.appendingPathComponent("snippets.json")
        if let url, let data = try? Data(contentsOf: url),
           let list = try? JSONDecoder().decode([Snippet].self, from: data) {
            snippets = list
        } else {
            // Exemplos na primeira vez, para mostrar como funciona
            snippets = [
                Snippet(title: L("Data de hoje"), text: "{date}", abbreviation: ";date"),
                Snippet(title: L("Assinatura de e-mail"), text: L("Abraços,\nSeu nome")),
            ]
            if url != nil { save() }
        }
    }

    func upsert(_ s: Snippet) {
        if let i = snippets.firstIndex(where: { $0.id == s.id }) { snippets[i] = s } else { snippets.insert(s, at: 0) }
        save()
    }

    func delete(_ s: Snippet) {
        snippets.removeAll { $0.id == s.id }
        save()
    }

    /// Snippets como itens da lista do ⌘⇧V
    func items(matching query: String) -> [ClipItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return snippets
            .filter { q.isEmpty || "\($0.title) \($0.text)".range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            .map { ClipItem(id: $0.id, kind: .text, text: $0.text, snippetTitle: $0.title) }
    }

    /// {date}, {time}, {weekday}, {tomorrow} e {clipboard} são preenchidos na hora de colar; {cursor} sai do texto
    /// (`expandWithCursor` diz onde o cursor fica) e {input:Nome} é perguntado antes (`fill`)
    static func expand(_ text: String) -> String {
        expandWithCursor(text).text
    }

    /// Texto pronto e quantos caracteres o cursor volta depois de colar, por causa do {cursor}
    static func expandWithCursor(_ text: String) -> (text: String, back: Int) {
        let now = Date()
        var out = text
        out = out.replacingOccurrences(of: "{date}", with: now.formatted(.dateTime.day().month().year().locale(L10n.locale)))
        out = out.replacingOccurrences(of: "{time}", with: now.formatted(.dateTime.hour().minute().locale(L10n.locale)))
        out = out.replacingOccurrences(of: "{weekday}", with: now.formatted(.dateTime.weekday(.wide).locale(L10n.locale)))
        if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now) {
            out = out.replacingOccurrences(of: "{tomorrow}", with: tomorrow.formatted(.dateTime.day().month().year().locale(L10n.locale)))
        }
        if out.contains("{clipboard}") {
            out = out.replacingOccurrences(of: "{clipboard}", with: NSPasteboard.general.string(forType: .string) ?? "")
        }
        guard let r = out.range(of: "{cursor}") else { return (out, 0) }
        let back = out[r.upperBound...].count
        out.removeSubrange(r)
        return (out.replacingOccurrences(of: "{cursor}", with: ""), back)
    }

    /// Campos {input:Nome} do snippet, na ordem e sem repetir
    static func fields(in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"\{input:([^}]+)\}"#) else { return [] }
        var seen: [String] = []
        for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            if let r = Range(m.range(at: 1), in: text) {
                let name = String(text[r]).trimmingCharacters(in: .whitespaces)
                if !seen.contains(name) { seen.append(name) }
            }
        }
        return seen
    }

    /// Pergunta os campos {input:Nome} numa janelinha e devolve o texto preenchido (nil = cancelou)
    @MainActor static func fill(_ text: String) -> String? {
        let names = fields(in: text)
        guard !names.isEmpty else { return text }
        let alert = NSAlert()
        alert.messageText = L("Preencha o snippet")
        alert.addButton(withTitle: L("Colar"))
        alert.addButton(withTitle: L("Cancelar"))
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        var inputs: [NSTextField] = []
        for name in names {
            stack.addArrangedSubview(NSTextField(labelWithString: name))
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
            field.widthAnchor.constraint(equalToConstant: 260).isActive = true
            stack.addArrangedSubview(field)
            inputs.append(field)
        }
        stack.frame = NSRect(x: 0, y: 0, width: 260, height: CGFloat(names.count) * 48)
        alert.accessoryView = stack
        alert.window.initialFirstResponder = inputs.first
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return apply(text, values: Dictionary(uniqueKeysWithValues: zip(names, inputs.map(\.stringValue))))
    }

    /// Troca cada {input:Nome} pelo valor digitado
    static func apply(_ text: String, values: [String: String]) -> String {
        var out = text
        for (name, value) in values {
            out = out.replacingOccurrences(of: #"\{input:\s*\#(NSRegularExpression.escapedPattern(for: name))\s*\}"#,
                                           with: NSRegularExpression.escapedTemplate(for: value), options: .regularExpression)
        }
        return out
    }

    /// Depois de colar, volta o cursor até onde estava o {cursor}
    @MainActor static func moveCursorBack(_ count: Int) {
        guard count > 0, AXIsProcessTrusted() else { return }
        let src = CGEventSource(stateID: .combinedSessionState)
        for _ in 0..<min(count, 2000) {
            CGEvent(keyboardEventSource: src, virtualKey: 0x7B, keyDown: true)?.post(tap: .cghidEventTap)
            CGEvent(keyboardEventSource: src, virtualKey: 0x7B, keyDown: false)?.post(tap: .cghidEventTap)
        }
    }

    private func save() {
        TextExpander.shared.refresh()
        guard let url, let data = try? JSONEncoder().encode(snippets) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

/// Lista e edição de snippets, dentro da aba Clipboard do menu
struct SnippetsView: View {
    @ObservedObject var store: SnippetStore
    @State private var editing: Snippet?
    @State private var isNew = false

    var body: some View {
        VStack(spacing: 10) {
            if let snippet = editing {
                SnippetEditor(snippet: snippet, isNew: isNew,
                              onSave: { store.upsert($0); editing = nil },
                              onCancel: { editing = nil })
            } else {
                HStack {
                    Text(L("Cole com ⌘⇧V → Snippets")).font(Theme.Typo.small).foregroundStyle(.secondary)
                    Spacer()
                    PillButton(title: L("Novo snippet"), icon: "plus", primary: true) {
                        isNew = true
                        editing = Snippet(title: "", text: "")
                    }
                }
                if store.snippets.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "text.badge.star").font(.system(size: 28, weight: .light)).foregroundStyle(.tertiary)
                        Text(L("Nenhum snippet ainda")).font(Theme.Typo.bodyLarge).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(store.snippets) { s in
                                HStack(spacing: 10) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.purple.gradient)
                                        Image(systemName: "text.badge.star").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                                    }
                                    .frame(width: 30, height: 30)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(s.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                                        Text(s.text.split(whereSeparator: \.isNewline).joined(separator: " "))
                                            .font(Theme.Typo.small).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    if let a = s.abbreviation { Keycap(text: a) }
                                    IconButton(icon: "pencil", help: L("Editar")) { isNew = false; editing = s }
                                    IconButton(icon: "trash", help: L("Apagar")) { store.delete(s) }
                                }
                                .card(padding: 8)
                            }
                        }
                    }
                    .noLiquidGlass()
                    .scrollIndicators(.never)
                }
            }
        }
    }
}

private struct SnippetEditor: View {
    @State var snippet: Snippet
    let isNew: Bool
    let onSave: (Snippet) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(isNew ? L("Novo snippet") : L("Editar snippet")).font(.system(size: 13, weight: .semibold))
            TextField(L("Título"), text: $snippet.title)
                .textFieldStyle(.plain)
                .font(Theme.Typo.bodyLarge)
                .glassField()
            TextField(L("Abreviação (ex.: ;email)"), text: Binding(
                get: { snippet.abbreviation ?? "" },
                set: { snippet.abbreviation = $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0.trimmingCharacters(in: .whitespacesAndNewlines) }))
                .textFieldStyle(.plain)
                .font(.system(size: 13, design: .monospaced))
                .glassField()
            TextEditor(text: $snippet.text)
                .font(Theme.Typo.bodyLarge)
                .scrollContentBackground(.hidden)
                .padding(8)
                .glass(cornerRadius: 14)
            Text(L("Use {date}, {time}, {weekday}, {tomorrow} e {clipboard} para preencher na hora, {cursor} para onde o cursor fica e {input:Nome} para perguntar antes de colar."))
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
            Text(UserDefaults.standard.bool(forKey: TextExpander.key)
                 ? L("Digite a abreviação em qualquer app e ela vira o texto. Comece com ; para não disparar sem querer.")
                 : L("Para a abreviação funcionar, ligue Expandir abreviações em Ajustes → Clipboard."))
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
            HStack {
                Spacer()
                PillButton(title: L("Cancelar"), action: onCancel)
                PillButton(title: L("Salvar"), icon: "checkmark", primary: true) {
                    var s = snippet
                    if s.title.trimmingCharacters(in: .whitespaces).isEmpty {
                        s.title = String(s.text.split(whereSeparator: \.isNewline).first ?? "Snippet")
                    }
                    onSave(s)
                }
                .disabled(snippet.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(snippet.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}
