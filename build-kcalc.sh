#!/usr/bin/env bash
set -euo pipefail

output_dir=$(cd -- "$(dirname -- "$0")" && pwd)
tools="$output_dir/../Anylinux-AppImages/useful-tools"
work=$(mktemp -d /tmp/kcalc-appimage.XXXXXXXX)

cleanup() {
	rm -rf -- "$work"
}
trap cleanup EXIT

git clone https://invent.kde.org/utilities/kcalc.git "$work/src"
src="$work/src"

cp -- "$tools/quick-sharun.sh" "$work/quick-sharun"
cp -- "$tools/get-debloated-pkgs.sh" "$work/get-debloated-pkgs.sh"
chmod +x "$work/quick-sharun"

cat > "$work/build-in-archbox.sh" <<'BUILD'
#!/usr/bin/env bash
set -euo pipefail
work=$1
src=$2
# ~/.pixi/bin/find is fd, which breaks quick-sharun
export PATH=/usr/sbin:/usr/bin:/sbin:/bin:$PATH

wait_pacman() {
	while [ -f /var/lib/pacman/db.lck ]; do
		sleep 2
	done
}

# serialize pacman with concurrent builds in archbox
(
	flock 9
	wait_pacman
	sudo -n pacman -S --needed --noconfirm \
		cmake ninja gcc pkgconf git gettext desktop-file-utils appstream \
		extra-cmake-modules gmp mpfr libmpc \
		qt6-base qt6-svg qt6-wayland \
		kconfig kconfigwidgets kcoreaddons kcrash kcolorscheme kguiaddons \
		ki18n kiconthemes knotifications kxmlgui kdoctools \
		breeze-icons qt6ct kvantum lxqt-qtplugin
	# debloated mesa must be installed after any pacman -S
	wait_pacman
	sudo -n sh "$work/get-debloated-pkgs.sh" --add-mesa --prefer-nano
) 9>/tmp/archbox-pacman.lock

cmake -S "$src" -B "$work/build" -G Ninja \
	-DCMAKE_BUILD_TYPE=Release \
	-DCMAKE_INSTALL_PREFIX=/usr \
	-DBUILD_TESTING=OFF \
	-DINSTALL_ICONS=ON
cmake --build "$work/build" -j"$(nproc)"
sudo -n cmake --install "$work/build"

version=$(git -C "$src" describe --tags --always)
version=${version#v}
mkdir -p "$work/pkg"
cd "$work/pkg"
export APPDIR="$work/pkg/AppDir"
export OUTPATH="$work/pkg"
export VERSION="$version"
export OUTNAME="KCalc-${version}-x86_64.AppImage"
export DESKTOP=/usr/share/applications/org.kde.kcalc.desktop
icon=""
for c in /usr/share/icons/hicolor/256x256/apps/accessories-calculator.png \
	/usr/share/icons/breeze/apps/48/accessories-calculator.svg; do
	if [ -e "$c" ]; then icon=$c; break; fi
done
export ICON="$icon"
export DEPLOY_QT=1
export DEPLOY_KF=1

extra_paths=()
for p in /usr/share/config.kcfg/kcalc.kcfg /usr/share/kconf_update/kcalcrc.upd \
	/usr/share/icons/breeze /usr/share/icons/breeze-dark; do
	[ -e "$p" ] && extra_paths+=("$p")
done
while IFS= read -r f; do
	extra_paths+=("$f")
done < <(/usr/bin/find /usr/share/locale -name 'kcalc.mo' 2>/dev/null)

"$work/quick-sharun" /usr/bin/kcalc "${extra_paths[@]}"
"$work/quick-sharun" --make-appimage
"$work/quick-sharun" --test "$OUTPATH/$OUTNAME"
test -s "$OUTPATH/$OUTNAME"

# remove only what cmake installed into archbox
if [ -f "$work/build/install_manifest.txt" ]; then
	while IFS= read -r f; do
		if [ -f "$f" ] || [ -L "$f" ]; then sudo -n rm -f -- "$f"; fi
	done < "$work/build/install_manifest.txt"
fi
BUILD

distrobox enter archbox -- bash "$work/build-in-archbox.sh" "$work" "$src"

image=$(basename -- "$work"/pkg/*.AppImage)
mv -- "$work/pkg/$image" "$output_dir/$image"
chmod +x "$output_dir/$image"
sha256sum "$output_dir/$image"
printf '打包完成：%s\n' "$output_dir/$image"
