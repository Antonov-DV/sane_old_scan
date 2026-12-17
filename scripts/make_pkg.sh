#!/bin/bash
# Сборка АВТОНОМНОГО установочного пакета SaneOldScan.
# Внутри .app bundled SANE-рантайм (пропатченный genesys для LiDE 100) —
# Homebrew конечному пользователю НЕ нужен.
# Результат: build/SaneOldScan-<версия>-arm64.pkg
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="1.0"
IDENTIFIER="ru.local.saneoldscan"
PKG_NAME="SaneOldScan-${VERSION}-arm64.pkg"

echo "▶ Сборка приложения"
./scripts/make_app.sh

echo "▶ Приватный SANE-рантайм (патченный genesys внутри бандла)"
./scripts/build_sane_runtime.sh

APP="build/SaneOldScan.app"
# ВАЖНО: абсолютный путь — install_name_tool -change сверяет строки
# с путями, зашитыми в бинарники при сборке.
STAGE="$PWD/build/sane-runtime/stage/Applications/SaneOldScan.app"
FW="$APP/Contents/Frameworks"
mkdir -p "$FW/lib/sane" "$FW/bin" "$APP/Contents/Resources/sane.d"

# --- Кладём рантайм в бандл ---
# ВАЖНО: configure зашивает libdir=$PREFIX/lib и PATH_SANE_LIB_DIR=
# $libdir/sane, поэтому genesys обязан лежать в Frameworks/lib/sane/.
cp "$STAGE/Contents/Frameworks/lib/libsane.1.dylib" "$FW/libsane.1.dylib"
cp "$STAGE/Contents/Frameworks/lib/sane/libsane-genesys.1.so" "$FW/lib/sane/libsane-genesys.1.so"
cp "$STAGE/Contents/Frameworks/bin/scanimage" "$FW/bin/scanimage"
cp "$STAGE/Contents/Resources/sane.d/sane.d/genesys.conf" "$APP/Contents/Resources/sane.d/genesys.conf"
# Минимальный dll.conf: в бандле только genesys.
printf 'genesys\n' > "$APP/Contents/Resources/sane.d/dll.conf"
for f in "$FW/libsane.1.dylib" "$FW/lib/sane/libsane-genesys.1.so" "$FW/bin/scanimage" \
         "$APP/Contents/Resources/sane.d/dll.conf" "$APP/Contents/Resources/sane.d/genesys.conf"; do
    [ -f "$f" ] || { echo "ОШИБКА: не найден $f"; exit 1; }
done

# --- Переписываем зависимости с /opt/homebrew на бандл ---
APP_BIN="$APP/Contents/MacOS/SaneOldScan"
LIBSANE_OLD="/opt/homebrew/opt/sane-backends/lib/libsane.1.dylib"
LIBUSB_SRC=$(otool -L "$FW/libsane.1.dylib" | awk '/libusb/{print $1; exit}')
LIBUSB_BASE=$(basename "$LIBUSB_SRC")
cp "$LIBUSB_SRC" "$FW/$LIBUSB_BASE"

# libusb и libsane получают имена через @rpath: у приложения и тестового
# scanimage разная глубина (Contents/MacOS vs Frameworks/bin), поэтому
# каждому задаются свои LC_RPATH, а зависимости ссылаются через @rpath.
install_name_tool -id "@rpath/$LIBUSB_BASE" "$FW/$LIBUSB_BASE"

install_name_tool -change "$LIBSANE_OLD" \
    "@executable_path/../Frameworks/libsane.1.dylib" "$APP_BIN"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP_BIN"
install_name_tool -change "$LIBUSB_SRC" \
    "@rpath/$LIBUSB_BASE" "$FW/libsane.1.dylib"
install_name_tool -change "$LIBUSB_SRC" \
    "@rpath/$LIBUSB_BASE" "$FW/lib/sane/libsane-genesys.1.so"
# scanimage (тестовый CLI) лежит в Frameworks/bin/ — его ../ это Frameworks.
install_name_tool -change "/Applications/SaneOldScan.app/Contents/Frameworks/lib/libsane.1.dylib" \
    "@executable_path/../libsane.1.dylib" "$FW/bin/scanimage"
install_name_tool -change "$LIBUSB_SRC" \
    "@executable_path/../$LIBUSB_BASE" "$FW/bin/scanimage"

# Перекодесайн всего, что меняли (старые подписи невалидны).
codesign -f -s - "$FW/libsane.1.dylib"
codesign -f -s - "$FW/lib/sane/libsane-genesys.1.so"
codesign -f -s - "$FW/$LIBUSB_BASE"
codesign -f -s - "$FW/bin/scanimage"
codesign -f -s - "$APP_BIN"

# --- Фейл-фаст: не осталось ли ссылок на Homebrew ---
FAIL=0
for b in "$APP_BIN" "$FW/libsane.1.dylib" "$FW/lib/sane/libsane-genesys.1.so" "$FW/bin/scanimage" "$FW/$LIBUSB_BASE"; do
    if otool -L "$b" | grep -q "/opt/homebrew"; then
        echo "ОШИБКА: $b всё ещё зависит от /opt/homebrew"
        otool -L "$b" | grep "/opt/homebrew" | head -3
        FAIL=1
    fi
done
[ "$FAIL" -eq 0 ] || exit 1
echo "Бандл самодостаточен: ссылок на Homebrew нет."

echo "▶ Компонентный пакет собранного приложения"
pkgbuild --component "$APP" \
         --install-location /Applications \
         --identifier "$IDENTIFIER" \
         --version "$VERSION" \
         build/component.pkg

echo "▶ Дистрибутив с лицензией MIT в мастере установки"
textutil -convert rtf LICENSE -output build/license.rtf
productbuild --synthesize --package build/component.pkg build/distribution.xml

python3 - "$IDENTIFIER" "$VERSION" "$(pwd)/build/license.rtf" << 'PYEOF'
import sys, re
path = 'build/distribution.xml'
xml = open(path).read()
identifier, version, license_path = sys.argv[1], sys.argv[2], sys.argv[3]
addition = (f'    <title>SaneOldScan {version}</title>\n'
            f'    <license file="{license_path}"/>\n')
xml = re.sub(r'(<installer-gui-script[^>]*>\n)', r'\1' + addition, xml, count=1)
open(path, 'w').write(xml)
PYEOF

productbuild --distribution build/distribution.xml \
             --package-path build \
             "build/${PKG_NAME}"

rm -f build/component.pkg build/distribution.xml build/license.rtf

echo "Готово: build/${PKG_NAME}"
echo "Двойной клик по пакету — и приложение со встроенным SANE ставится в /Applications. Homebrew не нужен."
