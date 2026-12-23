import Foundation

/// Правила «Уборки». Имя папки ещё ничего не доказывает: рядом должен лежать свидетель, а внутри — то, что положила сама программа.
enum Rules {
    struct Build {
        let note: String
        /// Что именно внутри принадлежит сборке; nil — вся папка целиком.
        var parts: [String]?
        /// Точных версий нигде не записано: восстановится, но может оказаться другим.
        var loose = false
    }
    /// В target, build и им подобных люди держат и своё: снимки, видео, выгрузки. Берём только то, что узнаём.
    static let cargo: Set<String> = ["deps", "build", "incremental", ".fingerprint", "examples"]
    static let swift: Set<String> = ["checkouts", "repositories", "artifacts", "index-build", "ModuleCache", "plugins", "prebuilts"]
    static let gradle: Set<String> = ["classes", "generated", "intermediates", "kotlin", "tmp", "resources", "reports", "test-results"]
    static let locks = ["package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lock", "bun.lockb", "npm-shrinkwrap.json"]

    /// Папка — выход cargo, если внутри есть его учётная книга.
    static func isCargoProfile(_ names: Set<String>) -> Bool { names.contains(".fingerprint") && (names.contains("deps") || names.contains("build")) }

    static func build(_ name: String, beside: (String) -> Bool, inside: () -> Set<String>) -> Build? {
        func any(_ n: String...) -> Bool { n.contains(where: beside) }
        switch name {
        case "node_modules":
            guard any("package.json") else { return nil }
            return Build(note: tr("Библиотеки проекта. Вернутся командой npm install", "Project libraries. npm install brings them back"), loose: !locks.contains(where: beside))
        case ".build":
            guard any("Package.swift") else { return nil }
            let own = inside().filter { swift.contains($0) || $0.hasSuffix("-apple-macosx") || $0.hasSuffix("-linux-gnu") }
            return own.isEmpty ? nil : Build(note: tr("Сборка Swift. Соберётся заново: swift build", "Swift build. Builds again: swift build"), parts: own.sorted())
        case "build":
            let names = inside()
            if any("build.gradle", "build.gradle.kts") { let own = names.intersection(gradle); return own.isEmpty ? nil : Build(note: tr("Сборка Gradle. Соберётся заново, готовые файлы из outputs остаются", "Gradle build. Builds again; finished files in outputs stay"), parts: own.sorted()) }
            if any("CMakeLists.txt"), names.contains("CMakeCache.txt") { return names.contains("CMakeFiles") ? Build(note: tr("Промежуточные файлы CMake. Создадутся заново", "CMake intermediate files. They will be made again"), parts: ["CMakeFiles"]) : nil }
            return nil
        case ".gradle": return any("build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts") ? Build(note: tr("Кэш сборки Gradle. Создастся заново", "Gradle build cache. It will be made again")) : nil
        case "Pods": return any("Podfile") ? Build(note: tr("Библиотеки iOS. Вернутся командой pod install", "iOS libraries. pod install brings them back"), loose: !any("Podfile.lock")) : nil
        case ".venv", "venv":
            guard any("requirements.txt", "pyproject.toml", "Pipfile", "setup.py", "uv.lock", "poetry.lock"), inside().contains("pyvenv.cfg") else { return nil }
            return Build(note: tr("Окружение Python. Ставится заново по списку рядом", "Python environment. Installs again from the list next to it"), loose: !any("uv.lock", "poetry.lock", "Pipfile.lock"))
        case ".next", ".nuxt", ".turbo", ".parcel-cache", ".svelte-kit", ".angular": return any("package.json") ? Build(note: tr("Кэш сборки сайта. Создастся заново", "Website build cache. It will be made again")) : nil
        case "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache": return Build(note: tr("Кэш Python. Создастся сам", "Python cache. It is made by itself"))
        default: return nil
        }
    }

    /// Кэши инструментов: путь от домашней папки и что это.
    static let tools: [(String, String)] = [
        (".npm/_cacache", tr("Скачанные пакеты npm. Скачаются снова, когда понадобятся", "Downloaded npm packages. They download again when needed")),
        (".npm/_npx", tr("Разовые запуски npx. Скачаются снова при следующем запуске", "One-time npx runs. They download again on the next run")),
        ("Library/pnpm/store", tr("Скачанные пакеты pnpm. Скачаются снова", "Downloaded pnpm packages. They download again")),
        (".pnpm-store", tr("Скачанные пакеты pnpm. Скачаются снова", "Downloaded pnpm packages. They download again")),
        (".bun/install/cache", tr("Скачанные пакеты Bun. Скачаются снова", "Downloaded Bun packages. They download again")),
        (".cargo/registry/cache", tr("Скачанные библиотеки Rust. Скачаются снова при сборке", "Downloaded Rust libraries. They download again when building")),
        (".cargo/registry/src", tr("Распакованные библиотеки Rust. Распакуются снова при сборке", "Unpacked Rust libraries. They unpack again when building")),
        (".cargo/git/checkouts", tr("Распакованные библиотеки Rust. Распакуются снова при сборке", "Unpacked Rust libraries. They unpack again when building")),
        ("go/pkg/mod", tr("Скачанные библиотеки Go. Скачаются снова при сборке", "Downloaded Go libraries. They download again when building")),
        (".gradle/caches", tr("Скачанные библиотеки Gradle. Скачаются снова", "Downloaded Gradle libraries. They download again")),
        (".m2/repository", tr("Скачанные библиотеки Maven. Скачаются снова", "Downloaded Maven libraries. They download again")),
        (".nvm/.cache", tr("Скачанные установщики Node. Скачаются снова", "Downloaded Node installers. They download again")),
        ("Library/Developer/Xcode/DerivedData", tr("Сборки Xcode. Соберутся заново", "Xcode builds. They build again")),
        ("Library/Developer/Xcode/iOS DeviceSupport", tr("Данные подключавшихся айфонов. Создадутся при подключении", "Data of iPhones that were connected. Made again on connection")),
        ("Library/Developer/CoreSimulator/Caches", tr("Кэш симулятора айфона. Создастся заново", "iPhone simulator cache. It will be made again")),
    ]
    /// Кэши, про которые точно известно, что это такое.
    static let caches: [String: String] = [
        "uv": tr("Скачанные пакеты Python (uv). Скачаются снова", "Downloaded Python packages (uv). They download again"), "pip": tr("Скачанные пакеты Python (pip). Скачаются снова", "Downloaded Python packages (pip). They download again"), "yarn": tr("Скачанные пакеты Yarn. Скачаются снова", "Downloaded Yarn packages. They download again"), "Yarn": tr("Скачанные пакеты Yarn. Скачаются снова", "Downloaded Yarn packages. They download again"),
        "pnpm": tr("Скачанные пакеты pnpm. Скачаются снова", "Downloaded pnpm packages. They download again"), "npm": tr("Скачанные пакеты npm. Скачаются снова", "Downloaded npm packages. They download again"),
        "go-build": tr("Промежуточные сборки Go. Соберутся заново", "Go intermediate builds. They build again"), "Homebrew": tr("Скачанные установщики Homebrew. Скачаются снова", "Downloaded Homebrew installers. They download again"), "node-gyp": tr("Заготовки для сборки пакетов npm. Скачаются снова", "Parts for building npm packages. They download again"),
        "ms-playwright": tr("Браузеры для Playwright. Вернутся командой npx playwright install", "Browsers for Playwright. npx playwright install brings them back"), "ms-playwright-go": tr("Браузеры для Playwright. Скачаются снова", "Browsers for Playwright. They download again"), "puppeteer": tr("Браузеры для Puppeteer. Скачаются снова", "Browsers for Puppeteer. They download again"),
        "typescript": tr("Описания типов для редактора. Скачаются снова", "Type descriptions for the editor. They download again"), "electron": tr("Скачанный Electron. Скачается снова", "Downloaded Electron. It downloads again"), "electron-builder": tr("Скачанный Electron. Скачается снова", "Downloaded Electron. It downloads again"), "pre-commit": tr("Проверки кода pre-commit. Скачаются снова", "pre-commit code checks. They download again"),
        "deno": tr("Скачанные пакеты Deno. Скачаются снова", "Downloaded Deno packages. They download again"), "org.swift.swiftpm": tr("Скачанные пакеты Swift. Скачаются снова", "Downloaded Swift packages. They download again"), "CocoaPods": tr("Скачанные библиотеки iOS. Скачаются снова", "Downloaded iOS libraries. They download again"), "zig": tr("Промежуточные сборки Zig. Соберутся заново", "Zig intermediate builds. They build again"),
        "act": tr("Кэш act. Создастся заново", "act cache. It will be made again"), "trunk": tr("Кэш trunk. Создастся заново", "trunk cache. It will be made again"),
    ]
    static let models: Set<String> = ["huggingface", "torch", "modelscope", "whisper", "lm-studio"]

    /// Кэши внутри программ на основе Chromium. Берём только эти имена: рядом лежат переписка, входы и настройки.
    static let chromium: Set<String> = ["Cache", "Cache_Data", "Code Cache", "GPUCache", "CachedData", "CachedExtensionVSIXs", "DawnCache", "DawnWebGPUCache", "DawnGraphiteCache", "GrShaderCache", "ShaderCache", "GraphiteDawnCache", "component_crx_cache", "extensions_crx_cache"]
    /// По чему видно, что это и правда такая программа, а не папка с похожим именем.
    static let chromiumSigns: Set<String> = ["Local Storage", "Local State", "Preferences", "Session Storage", "IndexedDB", "Network", "Cookies"]

    static let downloaded: Set<String> = ["crdownload", "part", "partial", "download", "aria2", "opdownload"]
    static let installer: Set<String> = ["dmg", "pkg", "mpkg", "iso", "xip"]
    static let archive: Set<String> = ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz"]
    /// Копии ищем среди своего. Библиотеки программ не трогаем: без них программа сломается.
    static let personal: Set<String> = ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "zst", "dmg", "pkg", "iso", "jpg", "jpeg", "png", "heic", "tif", "tiff", "raw", "dng", "cr2", "nef", "psd", "mp4", "mov", "mkv", "avi", "webm", "m4v",
                                       "mp3", "wav", "flac", "m4a", "aac", "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "key", "pages", "numbers", "epub", "csv", "json", "sql", "dump", "bak", "db", "sqlite", "gguf", "safetensors", "pt", "pth", "onnx", "ckpt", "blend", "fbx", "exe", "msi", "apk", "ipa"]
    /// Папки, которые сами по себе «заброшенными» не бывают: смотрим внутрь.
    static let anchors: Set<String> = ["Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music", "Public", "Applications", "Library"]
    /// Переписка и история помощников, почта, ключи: ни при каких условиях не хлам.
    static let personalData: Set<String> = [".ssh", ".gnupg", ".aws", ".kube", ".claude", ".codex", ".docker", ".config"]

    /// com.vendor.app — имя, по которому видно хозяина.
    static func isBundle(_ s: String) -> Bool {
        let p = s.split(separator: ".", omittingEmptySubsequences: false)
        return p.count >= 3 && p.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } } && p[0].count <= 6
    }
}
