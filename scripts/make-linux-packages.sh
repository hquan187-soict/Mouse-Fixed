#!/bin/bash
# Makes the .deb and .rpm for x86_64 and aarch64 in build/linux.
#
# Runs on Debian or Ubuntu with Swift, its static Linux SDK of the same version, gettext, rpm and linux-libc-dev.
set -euo pipefail
cd "$(dirname "$0")/.."
out=${BUILD_DIR:-$PWD/build/linux}
id=io.github.hquan187_soict.MouseFixed
version=$(sed -n 's/^VERSION = "\(.*\)"$/\1/p' Linux/App/mouse-fixed)

# The SDK has its own C library but not the headers of the kernel. Only those are taken from the system.
mkdir -p "$out/kernel" "$out/packages"
ln -sfn /usr/include/linux "$out/kernel/linux"
ln -sfn /usr/include/asm-generic "$out/kernel/asm-generic"
ln -sfn "/usr/include/$(uname -m)-linux-gnu/asm" "$out/kernel/asm"

for arch in ${ARCHS:-x86_64 aarch64}; do
    swift build -c release --package-path Linux --product mouse-fixed-service --scratch-path "$out/$arch" \
        --swift-sdk "$arch-swift-linux-musl" -Xcc -idirafter -Xcc "$out/kernel" -Xlinker -s -Xlinker --gc-sections

    root=$out/root-$arch
    rm -rf "$root"
    install -D "$out/$arch/release/mouse-fixed-service" "$root/usr/libexec/mouse-fixed-service"
    install -D Linux/App/mouse-fixed "$root/usr/bin/mouse-fixed"
    install -Dm644 Linux/Packaging/mouse-fixed.service -t "$root/usr/lib/systemd/system"
    install -Dm644 Linux/Packaging/$id.desktop -t "$root/usr/share/applications"
    install -Dm644 Linux/Packaging/mouse-fixed-agent.desktop -t "$root/etc/xdg/autostart"
    install -Dm644 docs/icon.png "$root/usr/share/icons/hicolor/256x256/apps/$id.png"
    install -Dm644 Linux/Packaging/copyright -t "$root/usr/share/doc/mouse-fixed"
    for po in Linux/App/po/*.po; do
        folder=$root/usr/share/locale/$(basename "$po" .po)/LC_MESSAGES
        mkdir -p "$folder"
        msgfmt -o "$folder/mouse-fixed.mo" "$po"
    done

    rpmbuild -bb --quiet --target "$arch-linux" --define "_topdir $out/rpm-$arch" --define "_rpmdir $out/packages" \
        --define "_rpmfilename %%{NAME}-%%{ARCH}.rpm" --define "app_version $version" \
        --define "app_files $root" Linux/Packaging/mouse-fixed.spec

    deb=amd64
    [ "$arch" = x86_64 ] || deb=arm64
    mkdir "$root/DEBIAN"
    sed "s/@VERSION@/$version/; s/@ARCH@/$deb/" Linux/Packaging/control > "$root/DEBIAN/control"
    echo /etc/xdg/autostart/mouse-fixed-agent.desktop > "$root/DEBIAN/conffiles"
    install -m755 Linux/Packaging/{postinst,prerm,postrm} "$root/DEBIAN"
    dpkg-deb --build --root-owner-group "$root" "$out/packages/mouse-fixed-$deb.deb"
done
