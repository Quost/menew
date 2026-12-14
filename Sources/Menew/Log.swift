import Foundation
import os

/// Logs locais (Console.app, `log show --predicate 'subsystem == "com.matheusquost.menew"'`).
/// Ficam só no Mac: nada é enviado. Nunca registre texto copiado, notas, transcrições nem chaves.
enum Log {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.matheusquost.menew"

    static let app = Logger(subsystem: subsystem, category: "app")
    static let hotkey = Logger(subsystem: subsystem, category: "hotkey")
    static let persistence = Logger(subsystem: subsystem, category: "persistence")
    static let clipboard = Logger(subsystem: subsystem, category: "clipboard")
    static let agents = Logger(subsystem: subsystem, category: "agents")
}
