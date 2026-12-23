import Foundation

/// Язык программы. Берётся из настроек мака: кому русский ближе английского, тому по-русски, всем остальным по-английски.
/// В меню «Шмыг → Язык» его можно выбрать самому. Для проверок есть `--lang en`.
public enum Tongue {
    public static let isRussian: Bool = {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--lang"), i + 1 < a.count { return a[i + 1] == "ru" }
        // Проверки сверяют русские надписи, на каком бы маке их ни запустили.
        if a.contains(where: { $0.hasPrefix("--check-") }) || a[0].hasSuffix("ShmygCheck") { return true }
        for l in Locale.preferredLanguages { if l.hasPrefix("ru") { return true }; if l.hasPrefix("en") { return false } }
        return false
    }()
    /// Для чисел и дат, чтобы они не спорили с языком надписей.
    public static let locale = Locale(identifier: isRussian ? "ru_RU" : "en_US")
}

/// Одна надпись на двух языках. Пара стоит прямо в коде, поэтому забыть перевод нельзя: `texts.py` не даст собрать программу.
/// Обе строки считаются сразу, без @autoclosure: в свойствах класса, объявленных через запятую, компилятор путает такие замыкания
/// и вторая надпись становится копией первой.
public func tr(_ ru: String, _ en: String) -> String { Tongue.isRussian ? ru : en }

/// «5 файлов» и «5 files»: в русском три формы, в английском две.
public func count(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
    if !Tongue.isRussian { return "\(n) \(n == 1 ? one : many)" }
    let d = n % 10, h = n % 100
    return "\(n) " + (d == 1 && h != 11 ? one : (2...4).contains(d) && !(12...14).contains(h) ? few : many)
}
