#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

if [ -n "${GITHUB_WORKSPACE:-}" ] && [ -d "$GITHUB_WORKSPACE/wrt/package" ]; then
	PACKAGE_PATH="$GITHUB_WORKSPACE/wrt/package"
	FEEDS_PATH="$GITHUB_WORKSPACE/wrt/feeds"
	OTHER_PATH="$GITHUB_WORKSPACE/Others"
else
	PACKAGE_PATH="./package"
	FEEDS_PATH="./feeds"
	OTHER_PATH="$(pwd)/Others"
fi


#移除源码内置的雅典娜LED控制（源码 package 下，现位于 package/viking）
#Packages.sh 的清理只扫描 feeds/luci 与 feeds/packages，源码树自带的同名包不会被删除；
#不删掉会与上游拆分版(athena-led + luci-app-athena-led)重名，设备 profile 强制选中的
#luci-app-athena-led 仍会落到内置旧版，新版永远编不进固件
#删掉内置旧版后，profile 里的 luci-app-athena-led 会自然落到新版，再由 +athena-led 依赖带出核心包，
#这样只有雅典娜设备会带这个菜单；不需要、也不应该在 Config 里全局写 CONFIG_PACKAGE_athena-led=y
ATHENA_BUILTIN="$(find "$PACKAGE_PATH" -mindepth 2 -maxdepth 3 -type d -iname '*athena-led*' 2>/dev/null)"
if [ -n "$ATHENA_BUILTIN" ]; then
	echo " "
	while IFS= read -r DIR; do
		if rm -rf "$DIR"; then
			echo "Delete built-in directory: $DIR"
		else
			echo "built-in directory delete failed: $DIR; continuing!"
		fi
	done <<< "$ATHENA_BUILTIN"
fi

#保持雅典娜LED控制的菜单位置与内置旧版一致(系统菜单)，上游默认挂在服务菜单
ATHENA_MENU="$PACKAGE_PATH/luci-app-athena-led/root/usr/share/luci/menu.d/luci-app-athena-led.json"
if [ -f "$ATHENA_MENU" ]; then
	echo " "
	if sed -i 's#admin/services/athena_led#admin/system/athena_led#' "$ATHENA_MENU"; then
		echo "athena-led has been fixed!"
	else
		echo "athena-led fix failed; continuing!"
	fi
fi

#上游界面包没走 luci.mk，缺少 luci-base/host 时 po2lmo 不可用，中文语言包会静默编不出来
ATHENA_LUCI_MK="$PACKAGE_PATH/luci-app-athena-led/Makefile"
if [ -f "$ATHENA_LUCI_MK" ] && ! grep -q "PKG_BUILD_DEPENDS" "$ATHENA_LUCI_MK"; then
	echo " "
	if sed -i 's#^include \$(INCLUDE_DIR)/package.mk#PKG_BUILD_DEPENDS:=luci-base/host\n&#' "$ATHENA_LUCI_MK"; then
		echo "athena-led i18n depends has been fixed!"
	else
		echo "athena-led i18n depends fix failed; continuing!"
	fi
fi

#移除 jdcloud_re-cs-02 设备 profile 中的独立中文语言包
#源码 target/linux/qualcommax/image/ipq60xx.mk 的 DEVICE_PACKAGES 写死了 luci-i18n-athena-led-zh-cn，
#新版 luci-app-athena-led(v2.4.0) 语言已内置，不再产出该独立包，固件打包时 apk 会报
#"ERROR: unable to select packages: luci-i18n-athena-led-zh-cn (no such package)"
ATHENA_PROFILE_MK="$PACKAGE_PATH/../target/linux/qualcommax/image/ipq60xx.mk"
if [ -f "$ATHENA_PROFILE_MK" ]; then
	echo " "
	if sed -i '/jdcloud_re-cs-02/s/ luci-i18n-athena-led-zh-cn//' "$ATHENA_PROFILE_MK"; then
		echo "athena-led profile has been fixed!"
	else
		echo "athena-led profile fix failed; continuing!"
	fi
fi

HP_DIR="$(find "$PACKAGE_PATH" -maxdepth 3 -type d -iname '*homeproxy*' -print -quit 2>/dev/null)"
if [ -n "$HP_DIR" ]; then
	echo " "
	if hp_preset_resources "$HP_DIR"; then
		echo "homeproxy data has been updated!"
	else
		echo "homeproxy resource preset completed with errors; continuing!"
	fi
fi

#解决wan口地址与lan口冲突
HOTPLUG_IFACE_DIR="$GITHUB_WORKSPACE/wrt/files/etc/hotplug.d/iface"
mkdir -p "$HOTPLUG_IFACE_DIR"
if [ -f "$OTHER_PATH/90-autolanip" ]; then
	echo " "
	if cp -f "$OTHER_PATH/90-autolanip" "$HOTPLUG_IFACE_DIR/90-autolanip" && chmod +x "$HOTPLUG_IFACE_DIR/90-autolanip"; then
		echo "autolanip has been added!"
	else
		echo "autolanip add failed; continuing!"
	fi
fi

#修补命令统一入口：FIX <名称> <守卫目录> <命令...>
#守卫目录不存在时直接跳过，保证在 bash -e 下不中断
FIX() {
	local NAME=$1
	local GUARD=$2
	shift 2

	[ -d "$GUARD" ] || [ -f "$GUARD" ] || return 0

	echo " "
	if "$@"; then
		echo "$NAME has been fixed!"
	else
		echo "$NAME fix failed; continuing!"
	fi
}

#关闭GnuTLS的TPM2自动探测，避免引入未声明的TSS2依赖
GNUTLS_FILE="$FEEDS_PATH/packages/libs/gnutls/Makefile"
FIX "gnutls" "$GNUTLS_FILE" sed -i '/package.mk/a CONFIGURE_ARGS += --without-tpm2' "$GNUTLS_FILE"

#修改argon主题字体和颜色
ARGON_FILE="$PACKAGE_PATH/luci-theme-argon/luci-app-argon-config/root/etc/config/argon"
FIX "theme-argon" "$ARGON_FILE" sed -i "s/primary '.*'/primary '#31a1a1'/g; s/'0.2'/'0.5'/g; s/'none'/'bing'/g; s/'600'/'normal'/g" "$ARGON_FILE"

#修改aurora菜单式样
AURORA_PATH="$PACKAGE_PATH/luci-app-aurora-config/root/usr/share/aurora"
FIX "theme-aurora" "$AURORA_PATH" find "$AURORA_PATH" -type f -name '*.template' -exec sed -i \
	"s/nav_type '.*'/nav_type 'dropdown'/g; s/struct_radius_base '.*'/struct_radius_base '0.125rem'/g" {} +

#修改natmapt菜单位置
NATMAPT_FILE="$PACKAGE_PATH/luci-app-natmapt/root/usr/share/luci/menu.d/luci-app-natmap.json"
FIX "natmapt" "$NATMAPT_FILE" sed -i "s/network/services/g" "$NATMAPT_FILE"

#精简 sing-box 编译参数：
#1. 去掉不必要的 tags：with_gvisor、with_wireguard、with_acme、with_clash_api、with_dhcp
#   v1.14 的 Tailscale 依赖 with_gvisor，因此同步去掉 with_tailscale 以免编译失败
#2. GO_PKG_LDFLAGS 增加 -s -w 剥离调试信息
#3. Build/Compile 增加 -trimpath 去除本地编译路径
PATCH_SINGBOX_MAKEFILE() {
	local MK=$1 TMP
	TMP="$(mktemp)"
	awk '
	BEGIN { skip = 0; in_bc = 0; added_bc = 0; added_ld = 0 }
	{
		if (in_bc) {
			if ($0 ~ /^endef[[:space:]]*$/) in_bc = 0
			next
		}
		if ($0 ~ /^define Build\/Compile[[:space:]]*$/) { in_bc = 1; next }

		if ($0 ~ /^[[:space:]]*config SING_BOX_(TINY_)?BUILD_(ACME|CLASH_API|DHCP|GVISOR|TAILSCALE|WIREGUARD)[[:space:]]*$/) {
			skip = 1
			next
		}
		if (skip) {
			if ($0 ~ /^[[:space:]]*$/) {
				skip = 0
				print
				next
			}
			if ($0 !~ /^[[:space:]]*endif[[:space:]]*$/ && $0 !~ /^[[:space:]]*config[[:space:]]/) next
			skip = 0
		}

		if ($0 ~ /CONFIG_SING_BOX_(TINY_)?BUILD_(ACME|CLASH_API|DHCP|GVISOR|TAILSCALE|WIREGUARD)/) next
		if ($0 ~ /^GO_PKG_LDFLAGS[[:space:]]*[:+?]*=/) next

		if ($0 ~ /^GO_PKG_TAGS:=/) {
			gsub(/with_(acme|clash_api|dhcp|gvisor|tailscale|wireguard),?/, "")
			gsub(/,+/, ",")
			sub(/,$/, "")
		}

		gsub(/\+SING_BOX_BUILD_GVISOR:kmod-tun/, "+kmod-tun")

		if (index($0, "$(eval $(call BuildPackage,sing-box))") == 1 && !added_bc) {
			print "define Build/Compile"
			print "\t$(call GoPackage/Build/Compile,-trimpath)"
			print "endef"
			print ""
			added_bc = 1
		}
		print
		if ($0 ~ /^GO_PKG_BUILD_PKG:/ && !added_ld) {
			print "GO_PKG_LDFLAGS:=-s -w"
			added_ld = 1
		}
	}' "$MK" > "$TMP" || { rm -f "$TMP"; return 1; }
	mv -f "$TMP" "$MK"
}

SINGBOX_MAKEFILES="$(find "$PACKAGE_PATH" "$FEEDS_PATH" -maxdepth 4 -type f -path '*/sing-box/Makefile' 2>/dev/null)"
if [ -n "$SINGBOX_MAKEFILES" ]; then
	echo " "
	while IFS= read -r SINGBOX_MAKEFILE; do
		[ -n "$SINGBOX_MAKEFILE" ] || continue
		if PATCH_SINGBOX_MAKEFILE "$SINGBOX_MAKEFILE"; then
			echo "sing-box Makefile has been optimized: $SINGBOX_MAKEFILE"
		else
			echo "sing-box Makefile optimization failed: $SINGBOX_MAKEFILE; continuing!"
		fi
	done <<< "$SINGBOX_MAKEFILES"
fi
