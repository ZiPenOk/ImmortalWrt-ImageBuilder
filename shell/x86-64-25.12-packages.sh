#!/bin/bash
set -euo pipefail

download_release_asset() {
    local url="$1" path="$2" digest="$3"
    curl -fsSL --retry 3 --retry-delay 2 -o "$path" "$url"
    printf '%s  %s\n' "$digest" "$path" | sha256sum -c -
}

work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT
mkdir -p packages keys

# Use the userspace APKs from the official release. ImageBuilder resolves their
# kernel modules against the selected ImmortalWrt image, including its BPF ABI.
dae_release='https://github.com/QiuSimons/luci-app-daeuniverse/releases/download/daeuniverse_2.0.1-r3_honk_2026.12.24_a0d602b_dae_2026.12.24_92abfe0'
# ImageBuilder looks up local APKs by the name and version in their metadata.
while read -r digest asset package; do
    download_release_asset "$dae_release/$asset" "packages/$package" "$digest"
done <<'APK_ASSETS'
a435e2314d901dcfeb8364bd5a03311aae72f2f2d9b08fe256b05c7b9757e49b dae-2026.12.24.92abfe0-r1-x86_64-openwrt-25.12.7.apk dae-2026.12.24~92abfe0-r1.apk
a8a6ada431d6fb38d5f3ed34dd237223da7f49911a785a25e85bf3a33f85531a honk-2026.12.24.a0d602b-r1-x86_64-openwrt-25.12.7.apk honk-2026.12.24~a0d602b-r1.apk
3b48808252efd84fd5637327d2fdbc21d28631a5cd29acdcf3b6f4b488e23411 luci-app-daeuniverse-2.0.1-r3-openwrt-25.12.7.apk luci-app-daeuniverse-2.0.1-r3.apk
9fdb0ce90610247a01ce4af6a8be9bddadaf913a3be7d81243d8d676b17b5ec6 luci-i18n-daeuniverse-zh-cn-26.358.22770.42afbb9-openwrt-25.12.7.apk luci-i18n-daeuniverse-zh-cn-26.358.22770~42afbb9.apk
APK_ASSETS

# The NAS feeds contain both LuCI apps, iform, and speedtestcli. The Store
# feed supplies taskd and luci-lib-taskd as dependencies of SysTools.
linkease_repo='https://istore.istoreos.com/repo-apk'
curl -fsSL --retry 3 "$linkease_repo/istore-apk.pem" -o keys/istore.pem
for feed in all/nas_luci x86_64/nas all/store; do
    index="$linkease_repo/$feed/packages.adb"
    if ! grep -Fqx "$index" repositories; then
        printf '%s\n' "$index" >> repositories
    fi
done

# AtomDNS ships as a standalone static binary and configuration bundle.
atomdns_release='https://github.com/jasonxtt/atomdns/releases/download/v0.9.0'
download_release_asset "$atomdns_release/atomdns-linux-amd64-musl.tar.gz" "$work_dir/atomdns.tar.gz" \
    2a1992c912677f0e95f724abe2a26781ffb85375ea9a2dc5981ccb39dd296b06
download_release_asset "$atomdns_release/config_rust.zip" "$work_dir/config.zip" \
    876526aaf649782c28207e85df7387b924055856c9fc3d6a788f513ea7d91321
tar -xzf "$work_dir/atomdns.tar.gz" -C "$work_dir" atomdns
install -D -m 0755 "$work_dir/atomdns" files/usr/bin/atomdns
install -D -m 0755 shell/atomdns.init files/etc/init.d/atomdns
mkdir -p files/etc/atomdns
unzip -oq "$work_dir/config.zip" -d files/etc/atomdns
# Leave port 53 available for the existing dnsmasq service.
sed -i 's/listen: ":53"/listen: "127.0.0.1:5335"/g' files/etc/atomdns/config_custom.yaml
