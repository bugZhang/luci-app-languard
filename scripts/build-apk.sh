#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
name=luci-app-languard
version=${1:-0.4.0-r3}
output="dist/$name-$version.apk"
apk_tool=${APK_TOOL:-apk}
po2lmo_tool=${PO2LMO_TOOL:-po2lmo}

"$apk_tool" version --check "$version"
mkdir -p dist
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
stage="$work/package"

mkdir -p "$stage/www" "$stage/lib/apk/packages"
cp -R root/. "$stage/"
cp -R htdocs/. "$stage/www/"
find "$stage" -type d -exec chmod 755 {} +
find "$stage" -type f -exec chmod 644 {} +
chmod 755 "$stage/etc/init.d/languard"
mkdir -p "$stage/usr/lib/lua/luci/i18n"
"$po2lmo_tool" po/zh_Hans/languard.po "$stage/usr/lib/lua/luci/i18n/luci-app-languard.zh-cn.lmo"

config=/etc/config/languard
printf '%s\n' "$config" > "$stage/lib/apk/packages/$name.conffiles"
checksum=$(sha256sum "$stage$config")
printf '%s %s\n' "$config" "${checksum%% *}" > "$stage/lib/apk/packages/$name.conffiles_static"

cat > "$work/refresh-luci" <<'HOOK'
#!/bin/sh
if [ -z "${IPKG_INSTROOT:-}" ]; then
	rm -f /tmp/luci-indexcache.*.json
	rm -rf /tmp/luci-modulecache
	/etc/init.d/rpcd reload
	if [ -x /etc/init.d/languard ]; then
		/etc/init.d/languard enable
		if /etc/init.d/languard running >/dev/null 2>&1; then
			/etc/init.d/languard restart
		else
			/etc/init.d/languard start
		fi
	fi
fi
HOOK
cat > "$work/stop-languard" <<'HOOK'
#!/bin/sh
if [ -z "${IPKG_INSTROOT:-}" ]; then
	/etc/init.d/languard stop
	/etc/init.d/languard disable
fi
HOOK
chmod 755 "$work/refresh-luci" "$work/stop-languard"

"$apk_tool" mkpkg \
	--info "name:$name" \
	--info "version:$version" \
	--info "arch:noarch" \
	--info "description:LanGuard device schedules and daily Internet quotas" \
	--info "depends:luci-base ucode ucode-mod-fs ucode-mod-uci ucode-mod-ubus ucode-mod-uloop nftables-json kmod-nft-fib" \
	--script "pre-deinstall:$work/stop-languard" \
	--script "post-install:$work/refresh-luci" \
	--script "post-upgrade:$work/refresh-luci" \
	--script "post-deinstall:$work/refresh-luci" \
	--files "$stage" \
	--output "$work/$name.apk"
mv "$work/$name.apk" "$output"
printf '%s\n' "$output"
