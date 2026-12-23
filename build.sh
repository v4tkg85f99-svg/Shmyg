#!/bin/bash
# Собирает «Шмыг.app» рядом с собой.
set -euo pipefail
cd "$(dirname "$0")"
# Русская надпись без английской пары — сборки не будет.
python3 texts.py
swift build -c release
# Значок рисует сама программа: контур берётся из Art.harePath.
rm -rf .build/Shmyg.iconset
.build/release/Shmyg --icon .build/Shmyg.iconset
iconutil -c icns .build/Shmyg.iconset -o .build/Shmyg.icns
new=.build/Шмыг.app
rm -rf "$new"
mkdir -p "$new/Contents/MacOS" "$new/Contents/Resources"
cp .build/release/Shmyg "$new/Contents/MacOS/"
cp .build/Shmyg.icns "$new/Contents/Resources/"
cat > "$new/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.shmyg.app</string>
<key>CFBundleName</key><string>Шмыг</string>
<key>CFBundleDisplayName</key><string>Шмыг</string>
<key>CFBundleExecutable</key><string>Shmyg</string>
<key>CFBundleIconFile</key><string>Shmyg</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>NUMBER</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>ru</string></array>
<key>LSHasLocalizedDisplayName</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>To delete files on network disks quickly, Shmyg talks to the router directly.</string>
<key>NSBonjourServices</key><array><string>_smb._tcp</string></array>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>NSHighResolutionCapable</key><true/>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>Папка</string>
<key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSHandlerRank</key><string>Alternate</string>
<key>LSItemContentTypes</key><array><string>public.folder</string><string>public.volume</string></array>
</dict></array>
</dict></plist>
P
# Имя программы на обоих языках: на английском маке она называется Shmyg.
for l in "ru Шмыг Папка" "en Shmyg Folder"; do
  set -- $l
  mkdir -p "$new/Contents/Resources/$1.lproj"
  printf '"CFBundleDisplayName" = "%s";\n"CFBundleName" = "%s";\n"Папка" = "%s";\n' "$2" "$2" "$3" > "$new/Contents/Resources/$1.lproj/InfoPlist.strings"
done
echo '"NSLocalNetworkUsageDescription" = "Чтобы быстро удалять файлы на сетевых дисках, «Шмыг» обращается к роутеру напрямую.";' >> "$new/Contents/Resources/ru.lproj/InfoPlist.strings"
# Без явного правила мак узнаёт программу по отпечатку файла, а он меняется с каждой сборкой, и доступы спрашиваются заново.
# Здесь сказано: это та же программа, пока у неё то же имя.
sed -i "" "s/NUMBER/$(date +%Y%m%d%H%M%S)/" "$new/Contents/Info.plist"
codesign --force -s - -i local.shmyg.app -r='designated => identifier "local.shmyg.app"' "$new"
rm -rf Шмыг.app
mv "$new" Шмыг.app
echo "Готово: $PWD/Шмыг.app"
