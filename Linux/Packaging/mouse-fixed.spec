Name: mouse-fixed
Version: %{app_version}
Release: 1
Summary: Smooth scrolling and touchpad gestures for any mouse
License: MIT
URL: https://github.com/hquan187-soict/Mouse-Fixed
Requires: systemd, python3-gobject, gtk4, libadwaita >= 1.5, adwaita-icon-theme
AutoReqProv: no
# The program is already built and stripped.
%global debug_package %{nil}
%global __os_install_post %{nil}

%description
Every notch of the wheel becomes a glide. Holding a button and moving the
mouse switches workspaces, and in GNOME on Wayland the screen follows the
hand like on a touchpad. Every button can get its own actions.

%install
cp -a %{app_files}/. %{buildroot}/

%files
%attr(-, root, root) /usr/bin/mouse-fixed
%attr(-, root, root) /usr/libexec/mouse-fixed-service
%attr(-, root, root) /usr/lib/systemd/system/mouse-fixed.service
%attr(-, root, root) /usr/share/applications/*.desktop
%attr(-, root, root) /usr/share/icons/hicolor/256x256/apps/*.png
%attr(-, root, root) /usr/share/locale/*/LC_MESSAGES/mouse-fixed.mo
%attr(-, root, root) %doc /usr/share/doc/mouse-fixed
%attr(-, root, root) %config(noreplace) /etc/xdg/autostart/mouse-fixed-agent.desktop

%post
systemctl daemon-reload || :
if [ $1 -eq 1 ]; then
    systemctl enable --quiet mouse-fixed.service || :
    systemctl start mouse-fixed.service || :
fi

%preun
if [ $1 -eq 0 ]; then
    systemctl disable --quiet --now mouse-fixed.service || :
fi

%postun
systemctl daemon-reload || :
if [ $1 -ge 1 ]; then
    # An update leaves it off for users who turned it off.
    systemctl try-restart mouse-fixed.service || :
fi
