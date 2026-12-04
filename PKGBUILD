# Maintainer: Daniel Rodriguez Aires <contact@dann.com.ar>
#
# Compila el CLI y la interfaz desde este checkout (makepkg -si; en x86_64
# requiere godot con export templates de Linux). El paquete con los binarios
# de la release es godot-manager-bin (packaging/arch).
pkgname=godot-manager
# Sale del checkout (tag + commits + hash, p. ej. 2.6.0.r3.g0a1c7fb): no hay
# que actualizarlo a mano y makepkg no reescribe este archivo.
pkgver=$(git -C "${startdir:-.}" describe --tags --long 2>/dev/null | sed 's/^v//;s/-/.r/;s/-/./g')
pkgver=${pkgver:-0}
pkgrel=1
pkgdesc="Instala y selecciona versiones de Godot (stable, dev, mono, export templates, simbolos de debug) por proyecto"
arch=('x86_64' 'aarch64')
license=('MIT')
makedepends=('go' 'git')
optdepends=('gdb: usar los simbolos de debug (godot-manager symbols)')
provides=('godot')
conflicts=('godot-manager-bin' 'godot' 'godot-mono')
options=('!strip' '!debug')

build() {
    cd "$startdir"
    export CGO_ENABLED=0
    export GOFLAGS="-trimpath -mod=readonly -modcacherw"
    go build -ldflags "-X main.version=$pkgver" -o "$srcdir/" ./cmd/...
    if [[ $CARCH == x86_64 ]]; then
        godot --headless --path "$startdir/ui" --export-release Linux "$srcdir/godot-manager-ui.x86_64"
    fi
}

package() {
    install -Dm755 "$srcdir/godot-manager" "$pkgdir/usr/bin/godot-manager"
    install -Dm755 "$srcdir/godot" "$pkgdir/usr/bin/godot"
    install -Dm644 "$startdir/LICENSE" "$pkgdir/usr/share/licenses/$pkgname/LICENSE"
    if [[ -f $srcdir/godot-manager-ui.x86_64 ]]; then
        install -Dm755 "$srcdir/godot-manager-ui.x86_64" "$pkgdir/usr/bin/godot-manager-ui"
        install -Dm644 "$startdir/packaging/arch/godot-manager.desktop" "$pkgdir/usr/share/applications/godot-manager.desktop"
        install -Dm644 "$startdir/packaging/arch/godot-manager.svg" "$pkgdir/usr/share/icons/hicolor/scalable/apps/godot-manager.svg"
    fi
    local gm="$srcdir/godot-manager"
    "$gm" completion bash | install -Dm644 /dev/stdin "$pkgdir/usr/share/bash-completion/completions/godot-manager"
    "$gm" completion zsh | install -Dm644 /dev/stdin "$pkgdir/usr/share/zsh/site-functions/_godot-manager"
    "$gm" completion fish | install -Dm644 /dev/stdin "$pkgdir/usr/share/fish/vendor_completions.d/godot-manager.fish"
}
