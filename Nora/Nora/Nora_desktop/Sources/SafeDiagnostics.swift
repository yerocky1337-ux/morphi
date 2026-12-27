import Foundation

/// Принимает флаги, никогда не получает текст команд, ошибок и содержимое файлов.
enum SafeDiagnostics {
    static func report(version: String, os: String, previousCrash: Bool,
                       exception: Bool, notesError: Bool, mediaError: Bool) -> String {
        func number(_ string: String) -> String {
            string.range(of: #"^[0-9]{1,5}(\.[0-9]{1,5}){0,3}$"#, options: .regularExpression) == nil ? "—" : string
        }
        let status = [(previousCrash,"NORA-01 · системный отчёт о сбое"),
                      (exception,"NORA-02 · необработанное исключение"),
                      (notesError,"NORA-03 · запись заметок"),
                      (mediaError,"NORA-04 · загрузка прогноза")].filter { $0.0 }.map { $0.1 }
        return (["Nora Desktop " + number(version), "macOS " + number(os), ""] +
                (status.isEmpty ? ["Ошибок в проверенных категориях нет."] : status)).joined(separator: "\n")
    }
}
