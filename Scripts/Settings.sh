#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#移除luci-app-attendedsysupgrade
find ./feeds/luci/collections/ -type f -name "Makefile" -exec sed -i "/attendedsysupgrade/d" {} +
#修改默认主题
find ./feeds/luci/collections/ -type f -name "Makefile" -exec sed -i "s/luci-theme-bootstrap/luci-theme-$WRT_THEME/g" {} +
#修改immortalwrt.lan关联IP
find ./feeds/luci/modules/luci-mod-system/ -type f -name "flash.js" -exec sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" {} +
#添加编译日期标识
find ./feeds/luci/modules/luci-mod-status/ -type f -name "10_system.js" -exec sed -i "s/(\(luciversion || ''\))/(\1) + (' \/ $WRT_MARK-$WRT_DATE')/g" {} +
#修改默认密码 password
sed -i "s/root:.*/root:\$5\$MZloauSqpcvpjtZb\$NuVJ6qEGPkanc7\/986bDfZnF22V43GXfxl00hhremR4:20440:0:99999:7:::/g" $(find ./package/base-files/files/etc/ -type f -name "shadow")

# TTYD 免登录
sed -i 's|/bin/login|/bin/login -f root|g' feeds/packages/utils/ttyd/files/ttyd.config

#修改默认WIFI账号密码
WIFI_UC="./package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
# 源码目录会迁移（emortal → viking 等），自动定位 router-tool 配置文件
ROUTER_TOOL=$(find ./package ./feeds -type f -path '*luci-app-router-tool/root/etc/config/router-tool' 2>/dev/null | head -n1)
# OWRT 分支的 mac80211.uc 由 default_ssid() 生成 SSID, 会按频段拼上 -2.4G/-5.2G/-5.8G 后缀。
# 这里在编译期直接改写该函数, 让所有频段统一使用 $WRT_SSID, 不拼接任何后缀。
if [ -f "$WIFI_UC" ]; then
	# 兼容旧版写法: set ${si}.ssid='OWRT' / key='...'
	sed -i "s/ssid='[^']*'/ssid='$WRT_SSID'/g; s/key='[^']*'/key='$WRT_WORD'/g" "$WIFI_UC"
	# OWRT 分支: 用 default_ssid() 生成 SSID, 直接替换整个函数体, 不拼任何后缀
	if grep -q 'function default_ssid' "$WIFI_UC"; then
		awk -v ssid="$WRT_SSID" '
			/function default_ssid\(band, first_channel\) \{/ {
				print "\tfunction default_ssid(band, first_channel) {"
				print "\t\treturn \047" ssid "\047;"
				print "\t}"
				skip = 1
				next
			}
			skip && /^\t\}$/ { skip = 0; next }
			skip { next }
			{ print }
		' "$WIFI_UC" > "$WIFI_UC.tmp" && mv "$WIFI_UC.tmp" "$WIFI_UC"
	fi
fi
# uci 配置文件: config wireless 'defaults' 下的 option ssid/key
# 这两项必须同时非空, mac80211.uc 才会把它们当作 preset 使用（WiFi 密码走 preset.key）
if [ -f "$ROUTER_TOOL" ]; then
	SSID_SED=$(printf '%s' "$WRT_SSID" | sed 's/[&\\]/\\&/g')
	WORD_SED=$(printf '%s' "$WRT_WORD" | sed 's/[&\\]/\\&/g')
	sed -i \
		-e "s|^\([[:space:]]*option ssid \)'[^']*'|\1'$SSID_SED'|" \
		-e "s|^\([[:space:]]*option key \)'[^']*'|\1'$WORD_SED'|" \
		"$ROUTER_TOOL"
fi

# luci-app-router-tool 在 uci-defaults 之后启动，会按角色模板重写 network/dhcp。
# 默认模板会把 LAN IPv6 改回 ip6assign=60、ra/dhcpv6/ndp=hybrid，覆盖
# 999-disable-lan-ipv6。这里直接改 router-tool 的 auto.json，让它本身不再下发
# LAN IPv6；WAN6 仍保持上游默认，不做处理。
# 注意：luci-app-router-tool 位于源码 package 下（并非 feeds），两处都要找。
ROUTER_TOOL_AUTOJSON=$(find ./package ./feeds -type f -path '*luci-app-router-tool*' -name auto.json 2>/dev/null | head -n1)
if [ -n "$ROUTER_TOOL_AUTOJSON" ]; then
	if command -v python3 >/dev/null 2>&1; then
		PY=python3
	elif command -v python >/dev/null 2>&1; then
		PY=python
	else
		PY=
	fi
	if [ -n "$PY" ]; then
		"$PY" - "$ROUTER_TOOL_AUTOJSON" <<'PY'
import json
import sys

path = sys.argv[1]
with open(path, encoding="utf-8") as f:
    data = json.load(f)

net_lan = data.get("common", {}).get("network", {}).get("lan")
if net_lan is not None:
    for key in ("ip6assign", "ip6ifaceid", "ip6hint"):
        net_lan[key] = None

dhcp_lan = data.get("common", {}).get("dhcp", {}).get("lan")
if dhcp_lan is not None:
    for key in ("ra", "dhcpv6", "ndp"):
        dhcp_lan[key] = "disabled"
    for key in ("ra_flags", "ra_slaac", "ra_default", "ra_management",
                "dhcpv6_pd", "dhcpv6_na", "ndproxy_routing"):
        dhcp_lan[key] = None

for role in ("main", "sub"):
    role_lan = data.get("roles", {}).get(role, {}).get("dhcp", {}).get("lan")
    if role_lan is None:
        continue
    for key in ("ra", "dhcpv6", "ndp"):
        role_lan[key] = "disabled"
    role_lan["ndproxy_routing"] = None

with open(path, "w", encoding="utf-8") as f:
    json.dump(data, f, indent="\t", ensure_ascii=False)
    f.write("\n")
PY
		echo "已修改 router-tool 默认模板: $ROUTER_TOOL_AUTOJSON"
	else
		echo "警告：未找到 python/python3，跳过 router-tool 默认模板修改" >&2
	fi
else
	echo "警告：未找到 luci-app-router-tool 的 auto.json，跳过默认模板修改" >&2
fi

CFG_FILE="./package/base-files/files/bin/config_generate"
#修改默认IP地址
sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" $CFG_FILE
#修改默认主机名
sed -i "s/hostname='.*'/hostname='$WRT_NAME'/g" $CFG_FILE

# wan6 保持上游默认（启用），不做禁用处理；
# 内网 IPv6 由 Others/uci-defaults/999-disable-lan-ipv6 关闭（WAN 侧 IPv6 仍可用）。
#
# ===== 以下为旧方案（默认禁用 wan6），已停用，保留备用 =====
# 需要重新禁用 wan6 时去掉下面整段注释即可（LAN IPv6 仍由 999 脚本单独负责）
# 上游 config_generate 首次开机生成 wan6(proto dhcpv6) 时不会带 disabled，
# 只靠首启 uci-defaults 事后禁用，在升级保留配置 / 配置重新生成时会失效，
# 所以直接改生成脚本，让 wan6 一被创建就是 disabled='1'。
# 插入行沿用上游该行自身的变量名（如 network.${1}6），不写死，避免上游改名后打错位置。
# if [ -f "$CFG_FILE" ]; then
# 	awk '
# 		{
# 			if (pending && $0 !~ /.disabled=/) print prefix ".disabled=\0471\047"
# 			print
# 			pending = ($0 ~ /.proto=.dhcpv6./)
# 			if (pending) { prefix = $0; sub(/.proto=.*/, "", prefix) }
# 		}
# 	' "$CFG_FILE" > "$CFG_FILE.tmp" && mv "$CFG_FILE.tmp" "$CFG_FILE"
#
# 	if grep -qE "^[[:space:]]*set network\..*\.disabled='1'" "$CFG_FILE"; then
# 		echo "wan6 已在 config_generate 中默认禁用"
# 	else
# 		echo "警告：config_generate 结构变化，未能写入 wan6 disabled，仅依赖 uci-defaults 兜底" >&2
# 	fi
# fi
# ===== 旧方案结束 =====

# 自定义脚本同步（Others/uci-defaults → package/base-files/files/etc/uci-defaults）
UCI_DEFAULTS_DIR="./package/base-files/files/etc/uci-defaults"
CUSTOM_UCI_DEFAULTS="${GITHUB_WORKSPACE:+$GITHUB_WORKSPACE/Others/uci-defaults}"
CUSTOM_UCI_DEFAULTS="${CUSTOM_UCI_DEFAULTS:-../Others/uci-defaults}"

mkdir -p "$UCI_DEFAULTS_DIR"

if [ -d "$CUSTOM_UCI_DEFAULTS" ] && find "$CUSTOM_UCI_DEFAULTS" -maxdepth 1 -type f | grep -q .; then
	while IFS= read -r FILE; do
		BASENAME=$(basename "$FILE")
		cp -f "$FILE" "$UCI_DEFAULTS_DIR/$BASENAME"
		sed -i 's/\r$//' "$UCI_DEFAULTS_DIR/$BASENAME"
		chmod +x "$UCI_DEFAULTS_DIR/$BASENAME"
	done < <(find "$CUSTOM_UCI_DEFAULTS" -maxdepth 1 -type f)

	echo "已同步自定义 uci-defaults 脚本到: $UCI_DEFAULTS_DIR"
else
	echo "未找到自定义 uci-defaults 脚本，跳过同步"
fi

# 安装 tmd 到 /usr/bin/tmd（编译期从目标仓库在线下载）
USR_BIN_DIR="./package/base-files/files/usr/bin"
mkdir -p "$USR_BIN_DIR"
curl -fsSL "https://raw.githubusercontent.com/laosan-xx/diy-shell/main/wrt/tmd.sh" -o "$USR_BIN_DIR/tmd" \
	&& chmod +x "$USR_BIN_DIR/tmd" \
	&& echo "已安装 tmd 到系统: $USR_BIN_DIR/tmd" \
	|| echo "错误：下载 tmd 失败，跳过安装。" >&2

#配置文件修改
echo "CONFIG_PACKAGE_luci=y" >> ./.config
echo "CONFIG_LUCI_LANG_zh_Hans=y" >> ./.config
echo "CONFIG_PACKAGE_luci-theme-$WRT_THEME=y" >> ./.config
echo "CONFIG_PACKAGE_luci-app-$WRT_THEME=y" >> ./.config
echo "CONFIG_PACKAGE_luci-app-$WRT_THEME-config=y" >> ./.config

#引入私有扩展配置
if [ -f "$GITHUB_WORKSPACE/Config/PRIVATE.txt" ]; then
	echo "Applying private configurations from PRIVATE.txt..."
	cat $GITHUB_WORKSPACE/Config/PRIVATE.txt >> ./.config
fi

#手动调整的插件
if [ -n "$WRT_PACKAGE" ]; then
	echo -e "$WRT_PACKAGE" >> ./.config
fi

#设备筛选：Config/*.txt 保持与上游一致，本地保留的设备统一写在 Config/PRIVATE-DEVICES.txt，
#用 [配置名] 分段对应 Config/<配置名>.txt。
#生成 .config 时把该配置的设备全部置 n，再按该分段里的 =y 行置 y；
#这样上游新增设备默认不编译，上游修改设备列表也不会与本地产生合并冲突。
#没有对应分段的配置（其它平台/TEST）保持上游默认，不做筛选。
LOCAL_DEVICES="${GITHUB_WORKSPACE:+$GITHUB_WORKSPACE/Config/PRIVATE-DEVICES.txt}"
LOCAL_DEVICES="${LOCAL_DEVICES:-../Config/PRIVATE-DEVICES.txt}"
if [ -n "${WRT_CONFIG:-}" ] && [ -f "$LOCAL_DEVICES" ] && [ -f ./.config ] && grep -q "^\[$WRT_CONFIG\][[:space:]]*$" "$LOCAL_DEVICES"; then
	awk -v list="$LOCAL_DEVICES" -v cfg="$WRT_CONFIG" '
	BEGIN {
		cur = ""
		while ((getline line < list) > 0) {
			gsub(/\r$/, "", line)
			if (line ~ /^\[[^]]+\]$/) {
				cur = substr(line, 2, length(line) - 2)
				continue
			}
			if (cur == cfg && line ~ /^CONFIG_TARGET_DEVICE_[^=]+=y$/) {
				key = line
				sub(/=y$/, "", key)
				keep[key] = 1
			}
		}
		close(list)
	}
	/^CONFIG_TARGET_DEVICE_PACKAGES_/ { print; next }
	/^CONFIG_TARGET_DEVICE_[^=]+=/ || /^# CONFIG_TARGET_DEVICE_.* is not set$/ {
		key = $0
		if ($0 ~ /^# /) {
			sub(/^# /, "", key)
			sub(/ is not set$/, "", key)
		} else {
			sub(/=[yn]$/, "", key)
		}
		if (key in keep) {
			print key "=y"
			seen[key] = 1
		} else {
			print key "=n"
		}
		next
	}
	{ print }
	END {
		for (key in keep) {
			if (!(key in seen))
				printf "警告: 保留设备未出现在当前配置中: %s\n", key > "/dev/stderr"
		}
	}
	' ./.config > ./.config.tmp && mv ./.config.tmp ./.config
	echo "已应用本地设备清单: $LOCAL_DEVICES [$WRT_CONFIG]"
else
	echo "未找到配置 $WRT_CONFIG 的本地设备清单，保持上游设备列表"
fi

#高通平台调整
DTS_PATH="./target/linux/qualcommax/dts/"
if [[ "${WRT_TARGET^^}" == *"QUALCOMMAX"* ]]; then
	#无WIFI配置调整Q6大小
	if [[ "$WRT_WIFI" == "WIFI-NO" ]]; then
		find $DTS_PATH -type f ! -iname '*nowifi*' -exec sed -i 's/ipq\(6018\|8074\).dtsi/ipq\1-nowifi.dtsi/g' {} +
		echo "qualcommax set up nowifi successfully!"
	fi
fi
