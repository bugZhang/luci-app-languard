# LanGuard

LanGuard 是用于配置局域网设备上网时间策略的 LuCI 应用。当前版本是配置预览，支持添加设备、设置每日额度和每周禁网时段，并将策略保存到 `/etc/config/languard`。实际计时、流量拦截和用量持久化待接入。

已在 ImmortalWrt 25.12-SNAPSHOT `r38318-761b7ff22c` 和 LuCI `openwrt-25.12` 上验证。安装包为 APK v3，依赖 `luci-base` 和 `ucode`。

## 在 LuCI 中配置

1. 登录路由器后台，打开 **服务 → LanGuard**。简体中文界面显示「LanGuard（上网时间管理）」。
2. 设备列表显示名称、MAC 地址、策略开关、每日额度和每周计划。点击「添加设备」或某行的「编辑」，进入单台设备的配置页。
3. 填写 MAC 地址和可选的设备名，勾选「启用设备策略」。如果使用 Wi-Fi 私有地址，请填写该网络上的固定私有 MAC 地址。「每日额度（分钟）」留空表示不限额。
4. 需要定时禁网时，勾选「启用每周计划」，在「每周禁网时段」点击「添加时段」，选择开始日并填写起止时间。可添加多个时段，均归属于当前设备。
5. 点击「保存并应用」提交配置，或点击「保存」暂存后返回列表，稍后统一应用。点击「返回设备列表」可放弃本次未保存的编辑。
6. 在列表中点击「删除」并确认，再点击「保存并应用」，即可删除设备及其全部禁网时段。

例如给平板配置每天 120 分钟，并在周五晚上禁网，在每日额度中填写 `120`，再添加一条周五 `22:00–07:00` 的时段。结束时间早于开始时间时，表示次日结束。这条时段从周五 22:00 延续到周六 07:00。后台接入后，即使当日额度还有剩余，禁网时段仍会生效。

## 打包 APK

在 Linux 构建环境中准备带 `mkpkg` 的 apk-tools 3、LuCI 的 `po2lmo` 和 `sha256sum`。可以使用 ImmortalWrt SDK 的主机工具。路由器内的 APK 命令用于安装，目标固件自带的版本未编入 `mkpkg`。

在仓库根目录执行以下命令。构建脚本默认使用 PATH 中的 `apk` 和 `po2lmo`。

```sh
sh scripts/build-apk.sh
```

工具位于其他目录时，指定实际路径。

```sh
APK_TOOL=/path/to/apk PO2LMO_TOOL=/path/to/po2lmo sh scripts/build-apk.sh
```

默认产物为 `dist/luci-app-languard-0.1.0-r4.apk`。发布新包时通过参数指定更高的版本号。

```sh
sh scripts/build-apk.sh 0.1.0-r5
```

## 安装、升级和卸载

将 APK 复制到路由器的 `/tmp` 后，通过 SSH 执行以下命令。本地构建包未签名，因此安装自己构建且信任的包时使用 `--allow-untrusted`。

```sh
apk add --allow-untrusted /tmp/luci-app-languard-0.1.0-r4.apk
apk info -L luci-app-languard
```

安装后重新登录 LuCI，打开 **服务 → LanGuard**。

LanGuard 会跟随 **系统 → 系统 → 语言和界面** 的语言设置。英文使用内置文案，简体中文使用 APK 内的翻译。如果语言列表里没有简体中文，安装与固件匹配的 `luci-i18n-base-zh-cn`。

从改名前的开发版迁移时，先备份旧版的 UCI 配置文件。安装新包后，将备份复制到 `/etc/config/languard`，确认 LuCI 中能看到原有设备和禁网时段，再卸载旧包。

升级时上传新版 APK，用同样的 `apk add --allow-untrusted` 命令安装新文件。升级会保留已修改的 `/etc/config/languard`。APK 如果生成 `/etc/config/languard.apk-new`，可将其与现有配置比较，再按需合并新版默认设置。

```sh
apk del luci-app-languard
```

卸载会移除 LuCI 菜单、页面和策略模块。APK 保留修改过的配置文件，以便重新安装时继续使用。
