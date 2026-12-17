#!/bin/bash
# Сборка приватного SANE-рантайма для бандла SaneOldScan.app:
# sane-backends 1.4.0 + патчи LiDE 100 (гамма-таблица, настройки
# драйвера Canon, профиль полосы) с путями, зашитыми ВНУТРЬ .app.
#
# Результат: build/sane-runtime/stage/Applications/SaneOldScan.app/Contents/
#   ├── Frameworks/bin/scanimage        (для тестов)
#   ├── Frameworks/lib/libsane.1.dylib  (мастер-библиотека dll)
#   ├── Frameworks/sane/libsane-genesys.1.so (пропатченный genesys)
#   └── Resources/sane.d/               (конфиги)
#
# Компилировать нужно на машине с Homebrew (pkg-config/libusb для сборки),
# но РЕЗУЛЬТАТ от Homebrew не зависит: зависимости кладутся рядом.
set -euo pipefail
cd "$(dirname "$0")/.."

SRC="third_party/sane-backends-1.4.0"
STAGE="$PWD/build/sane-runtime/stage"
APP_CONTENTS="/Applications/SaneOldScan.app/Contents"
PREFIX="$APP_CONTENTS/Frameworks"
SYSCONF="$APP_CONTENTS/Resources/sane.d"

if [ ! -d "$SRC" ]; then
    echo "▶ Загрузка исходников sane-backends 1.4.0"
    mkdir -p third_party
    curl -sL -o /tmp/sane-backends.tar.gz \
        "https://gitlab.com/sane-project/backends/-/archive/1.4.0/backends-1.4.0.tar.gz"
    tar xzf /tmp/sane-backends.tar.gz -C third_party
    mv third_party/backends-1.4.0 "$SRC"
fi
cd "$SRC"
echo "1.4.0" > .tarball-version

# Патчи LiDE 100 (идемпотентно: уже применённые не дублируются).
PATCH_DIR="$HOME/Projects/lide100-sane-fixes/patches"
if [ -d "$PATCH_DIR" ]; then
    for p in "$PATCH_DIR"/0*.patch; do
        if patch -p1 -R -s -f --dry-run < "$p" >/dev/null 2>&1; then
            echo "уже применён: $(basename "$p")"
        else
            patch -p1 -s < "$p"
            echo "применён: $(basename "$p")"
        fi
    done
else
    echo "⚠ Нет $PATCH_DIR — патчи LiDE 100 не применены"
fi

# genesys-патчи используют std::clamp (C++17) — апгрейдим стандарт
# и ослабляем проверку C++11 в условиях бэкендов (идемпотентно).
sed -i '' 's/AX_CXX_COMPILE_STDCXX_11(\[noext\], \[optional\])/AX_CXX_COMPILE_STDCXX_17([noext], [mandatory])/' configure.ac 2>/dev/null || true
sed -i '' 's/if test "${HAVE_CXX11}" != "1"; then/if test "${HAVE_CXX11}" != "1" -a "${HAVE_CXX17}" != "1"; then/' acinclude.m4 2>/dev/null || true

echo "▶ autogen + configure (prefix внутри SaneOldScan.app)"
./autogen.sh > build_autogen.log 2>&1
# Защита от протухших артефактов прошлых конфигураций (например, после
# переноса дерева): без этого config.status может не перегенерировать
# config.h — и версия/poll останутся #undef.
rm -f include/sane/config.h config.status config.log
CXX="clang++" PKG_CONFIG_PATH=/opt/homebrew/lib/pkgconfig ./configure \
    --prefix="$PREFIX" \
    --sysconfdir="$SYSCONF" \
    BACKENDS=genesys \
    --disable-locking --disable-nls \
    --without-avahi --without-snmp --without-libcurl --without-poppler-glib \
    --without-tiff > build_configure.log 2>&1

echo "▶ make"
make -j"$(sysctl -n hw.ncpu)" > build_make.log 2>&1
make install DESTDIR="$STAGE" > build_install.log 2>&1

echo "Рантайм собран: $STAGE"
