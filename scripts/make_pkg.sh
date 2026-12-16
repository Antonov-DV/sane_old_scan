#!/bin/bash
# Сборка установочного пакета SaneOldScan (GUI-мастер Installer.app).
# Результат: build/SaneOldScan-<версия>-arm64.pkg
# Установка: двойной клик по пакету → мастер (лицензия MIT → установка)
# → приложение в /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="1.0"
IDENTIFIER="ru.local.saneoldscan"
PKG_NAME="SaneOldScan-${VERSION}-arm64.pkg"

echo "▶ Сборка приложения"
./scripts/make_app.sh

echo "▶ Компонентный пакет (payload: /Applications)"
pkgbuild --component build/SaneOldScan.app \
         --install-location /Applications \
         --identifier "$IDENTIFIER" \
         --version "$VERSION" \
         build/component.pkg

echo "▶ Дистрибутив с лицензией MIT в мастере установки"
textutil -convert rtf LICENSE -output build/license.rtf
productbuild --synthesize --package build/component.pkg build/distribution.xml

# Вставляем заголовок и лицензию в distribution-описание.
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
echo "Двойной клик по пакету откроет мастер установки; приложение ставится в /Applications."
