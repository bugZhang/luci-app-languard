# LanGuard

LanGuard 是用于配置局域网设备上网时间策略的 LuCI 应用。当前版本是配置预览，支持添加设备、设置每日额度和每周禁网时段，并将策略保存到 `/etc/config/languard`。实际计时、流量拦截和用量持久化待接入。

已在 ImmortalWrt 25.12-SNAPSHOT `r38318-761b7ff22c` 和 LuCI `openwrt-25.12` 上验证。安装包为 APK v3，依赖 `luci-base` 和 `ucode`。

## 在 LuCI 中配置

1. 登录路由器后台，打开 **服务 → LanGuard**。简体中文界面显示「LanGuard（上网时间管理）」。
2. 在「设备」区点击「添加」，填写设备 MAC 地址，按需填写备注名，并勾选「Enable device policy」。如果设备使用 Wi-Fi 私有地址，请填写该网络上的固定私有 MAC 地址。
3. 在「Daily quota (minutes)」填写每日额度。填写 `120` 表示每天 120 分钟外网活动额度。留空表示关闭额度限制。
4. 如果要配置固定禁网时间，在设备上勾选「Enable weekly schedule」。在「Weekly blocked periods」区点击「添加」，选择设备、开始日、开始和结束时间。同一设备可以配置多个时段。
5. 点击「保存并应用」提交配置。「保存」将变更暂存在 LuCI，之后仍需应用。

例如给平板配置每天 120 分钟，并在周五晚上禁网，在设备区填写 `120`，再添加一条周五 `22:00–07:00` 的时段。结束时间早于开始时间时，表示次日结束。这条时段从周五 22:00 延续到周六 07:00。后台接入后，即使当日额度还有剩余，禁网时段仍会生效。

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

默认产物为 `dist/luci-app-languard-0.1.0-r3.apk`。发布新包时通过参数指定更高的版本号。

```sh
sh scripts/build-apk.sh 0.1.0-r4
```

## 安装、升级和卸载

将 APK 复制到路由器的 `/tmp` 后，通过 SSH 执行以下命令。本地构建包未签名，因此安装自己构建且信任的包时使用 `--allow-untrusted`。

```sh
apk add --allow-untrusted /tmp/luci-app-languard-0.1.0-r3.apk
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
