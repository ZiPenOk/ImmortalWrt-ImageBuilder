#!/bin/bash
# Log file for debugging
# 目前支持少部分第三方软件apk 通过打开shell/apk-custom-packages.sh的注释来集成
source shell/apk-custom-packages.sh
source shell/project-update.sh
echo "第三方apk软件包: $CUSTOM_PACKAGES"
LOGFILE="/tmp/uci-defaults-log.txt"
echo "Starting 99-custom.sh at $(date)" >> $LOGFILE
echo "编译固件大小为: $PROFILE MB"
echo "Include Docker: $INCLUDE_DOCKER"

project_prepare_update_metadata
project_prepare_root_password_defaults

if [ -d custom ] && find custom -mindepth 1 -maxdepth 1 -type f -print -quit | grep -q .; then
  cp -f custom/* files/etc/config/
fi

echo "Create pppoe-settings"
mkdir -p  /home/build/immortalwrt/files/etc/config

# 创建pppoe配置文件。账号密码来自 GitHub Actions Secrets，不输出到构建日志。
if [ "$ENABLE_PPPOE" = "yes" ]; then
  cat << EOF > /home/build/immortalwrt/files/etc/config/pppoe-settings
enable_pppoe=yes
pppoe_account=${PPPOE_ACCOUNT}
pppoe_password=${PPPOE_PASSWORD}
EOF
else
  printf '%s\n' 'enable_pppoe=no' > /home/build/immortalwrt/files/etc/config/pppoe-settings
fi

if [ -z "$CUSTOM_PACKAGES" ]; then
  echo "⚪️ 未选择 任何第三方软件包"
else
  # ============= 同步第三方插件库==============
  # 同步第三方软件仓库run/apk
  echo "🔄 正在同步第三方软件仓库 Cloning run file repo..."
  git clone --depth=1 https://github.com/wukongdaily/apk.git /tmp/store-apk-repo

  # 拷贝 run/x86 下所有 run 文件和apk文件 到 extra-packages 目录
  mkdir -p /home/build/immortalwrt/extra-packages
  cp -r /tmp/store-apk-repo/run/x86/* /home/build/immortalwrt/extra-packages/

  echo "✅ Run files copied to extra-packages:"
  # 解压并拷贝apk到packages目录
  sh shell/apk-prepare-packages.sh
  ls -lah /home/build/immortalwrt/packages/
fi


# 输出调试信息
echo "$(date '+%Y-%m-%d %H:%M:%S') - 开始构建固件..."

# ============= imm仓库内的插件==============
# 定义所需安装的包列表 下列插件你都可以自行删减
PACKAGES=""
PACKAGES="$PACKAGES curl"
PACKAGES="$PACKAGES jq bc wget-ssl uclient-fetch"
PACKAGES="$PACKAGES -attendedsysupgrade-common -luci-app-attendedsysupgrade -luci-i18n-attendedsysupgrade-zh-cn"
PACKAGES="$PACKAGES luci-i18n-diskman-zh-cn"
PACKAGES="$PACKAGES luci-i18n-firewall-zh-cn"
PACKAGES="$PACKAGES luci-theme-argon"
PACKAGES="$PACKAGES luci-app-argon-config"
PACKAGES="$PACKAGES luci-i18n-argon-config-zh-cn"
#25.12
PACKAGES="$PACKAGES luci-i18n-package-manager-zh-cn"
PACKAGES="$PACKAGES luci-i18n-ttyd-zh-cn"
PACKAGES="$PACKAGES openssh-sftp-server"

# 文件管理器
PACKAGES="$PACKAGES luci-i18n-filemanager-zh-cn"
# ======== shell/apk-custom-packages.sh =======
# 合并imm仓库以外的第三方插件 暂时注释
PACKAGES="$PACKAGES $CUSTOM_PACKAGES"


# 判断是否需要编译 Docker 插件
if [ "$INCLUDE_DOCKER" = "yes" ]; then
    PACKAGES="$PACKAGES luci-i18n-dockerman-zh-cn"
    echo "Adding package: luci-i18n-dockerman-zh-cn"
fi

# 若构建openclash 则添加内核
if echo "$PACKAGES" | grep -q "luci-app-openclash"; then
    echo "✅ 已选择 luci-app-openclash，添加 openclash core"
    mkdir -p files/etc/openclash/core
    # Download and validate the latest Clash Meta core for OpenClash.
    META_URL="https://raw.githubusercontent.com/vernesong/OpenClash/core/dev/meta/clash-linux-amd64-v3.tar.gz"
    META_ARCHIVE="$(mktemp /tmp/clash-meta.XXXXXX.tar.gz)"
    if ! wget -q "$META_URL" -O "$META_ARCHIVE" || [ ! -s "$META_ARCHIVE" ]; then
        echo "Failed to download Clash Meta core" >&2
        rm -f "$META_ARCHIVE"
        exit 1
    fi
    if ! tar -xOzf "$META_ARCHIVE" > files/etc/openclash/core/clash_meta || [ ! -s files/etc/openclash/core/clash_meta ]; then
        echo "Failed to extract Clash Meta core" >&2
        rm -f "$META_ARCHIVE" files/etc/openclash/core/clash_meta
        exit 1
    fi
    rm -f "$META_ARCHIVE"
    chmod +x files/etc/openclash/core/clash_meta
    # Download the latest OpenClash Geo databases.
    mkdir -p files/etc/openclash
    wget -q "https://github.com/alecthw/mmdb_china_ip_list/releases/latest/download/Country-lite.mmdb" \
        -O files/etc/openclash/Country.mmdb || { echo "Failed to download GeoIP MMDB" >&2; exit 1; }
    wget -q "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geoip.dat" \
        -O files/etc/openclash/GeoIP.dat || { echo "Failed to download GeoIP DAT" >&2; exit 1; }
    wget -q "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat" \
        -O files/etc/openclash/GeoSite.dat || { echo "Failed to download GeoSite DAT" >&2; exit 1; }
    wget -q "https://github.com/xishang0128/geoip/releases/latest/download/GeoLite2-ASN.mmdb" \
        -O files/etc/openclash/GeoIP-ASN.mmdb || { echo "Failed to download Geo ASN MMDB" >&2; exit 1; }
    # Download the package generated from the OpenClash dev branch.
    DEV_PACKAGE_BASE="https://raw.githubusercontent.com/vernesong/OpenClash/package/dev"
    OPENCLASH_VERSION=$(curl -fsSL "$DEV_PACKAGE_BASE/version" | sed -n '1s/^v//p')
    URL="$DEV_PACKAGE_BASE/luci-app-openclash-${OPENCLASH_VERSION}.apk"
    echo "OpenClash dev apk: $URL"
    wget -q "$URL" -P /home/build/immortalwrt/packages/ || {
        echo "Failed to download OpenClash dev apk"
        exit 1
    }
else
    echo "⚪️ 未选择 luci-app-openclash"
fi

if echo "$PACKAGES" | grep -q "luci-app-ssr-plus"; then
    echo "✅ 已选择 luci-app-ssr-plus，添加 mihomo core"
    mkdir -p files/usr/bin
    # Download mihomo
    MIHOMO_URL="https://github.com/MetaCubeX/mihomo/releases/download/v1.19.24/mihomo-linux-amd64-compatible-v1.19.24.gz"
    mkdir -p files/usr/bin
    wget -qO- "$MIHOMO_URL" | gzip -dc > files/usr/bin/mihomo
    chmod +x files/usr/bin/mihomo
    echo "✅ 已下载 mihomo core"
    ls -lah files/usr/bin
else
    echo "⚪️ 未选择 luci-app-ssr-plus"
fi

# 构建镜像
if ! project_install_zashboard_overlay; then
    echo "Custom Zashboard installation failed" >&2
    exit 1
fi

if ! project_install_mosdns_packages; then
    echo "MosDNS-T package preparation failed" >&2
    exit 1
fi

if ! project_install_easytier_packages x86_64; then
    echo "EasyTier package preparation failed" >&2
    exit 1
fi

echo "$(date '+%Y-%m-%d %H:%M:%S') - Building image with the following packages:"
echo "$PACKAGES"

make image PROFILE="generic" PACKAGES="$PACKAGES" FILES="/home/build/immortalwrt/files" ROOTFS_PARTSIZE=$PROFILE

if [ $? -ne 0 ]; then
    echo "$(date '+%Y-%m-%d %H:%M:%S') - Error: Build failed!"
    exit 1
fi

project_remove_unneeded_firmware_assets

if ! project_copy_online_firmware_asset; then
    echo "Online firmware asset preparation failed" >&2
    exit 1
fi

echo "$(date '+%Y-%m-%d %H:%M:%S') - Build completed successfully."
