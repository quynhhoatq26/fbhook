# fbhook v24 (rootless)

Facebook cookie hook cho Dopamine rootless.

## Cau truc
- Tweak.x: source code Objective-C
- Makefile: theos config rootless
- fbhook.plist: filter chi inject vao com.facebook.Facebook
- layout/DEBIAN/postinst: tu dong tao symlink khi cai
- .github/workflows/build.yml: GitHub Actions build deb

## Build
Push code -> GitHub Actions tu build -> tai deb tu artifacts

## Cai
dpkg -i fbhook-v24.deb
