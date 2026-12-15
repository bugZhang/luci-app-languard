#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
name=luci-app-languard
version=${1:-0.1.0-r4}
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
fi
HOOK
chmod 755 "$work/refresh-luci"

"$apk_tool" mkpkg \
	--info "name:$name" \
	--info "version:$version" \
	--info "arch:noarch" \
	--info "description:LanGuard device policy configuration for LuCI" \
	--info "depends:luci-base ucode" \
	--script "post-install:$work/refresh-luci" \
	--script "post-upgrade:$work/refresh-luci" \
	--script "post-deinstall:$work/refresh-luci" \
	--files "$stage" \
	--output "$work/$name.apk"
mv "$work/$name.apk" "$output"
printf '%s\n' "$output"
