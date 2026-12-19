# luci-app-languard 开发计划

目标固件为 ImmortalWrt 25.12-SNAPSHOT r38318-761b7ff22c，LuCI 使用 openwrt-25.12。首版运行在转发受控设备外网流量的主路由上。

| 阶段 | 任务 | 验收 |
|---|---|---|
| 1 | 在目标版本验证 fw4 转发路径、双向设备识别和卸载约束 | IPv4、IPv6、持续流量、局域网和普通设备均有结果 |
| 2 | 定义 UCI 配置和 ucode 策略 | 跨午夜、重叠时段、规则优先级和当天额度均有回归检查 |
| 3 | 串接防火墙、采样、状态文件和 procd 服务 | 原子应用、计数器重建、跨天、防火墙重载和重启恢复通过 |
| 4 | LuCI 页面和 RPC | 管理员能配置设备及计划、查看状态并执行暂停、加时和临时放行 |
| 5 | 打包和目标路由器验收 | 安装、升级、卸载和真实设备使用场景通过 |

定量默认值为每 5 秒采样和每 60 秒保存变更。周期内有实际转发的外网活动才扣减，双向流量和两种地址族共用额度。额度以路由器本地日期刷新，禁网计划跨午夜按开始日归属。状态持久化路径为 `/etc/languard/usage.json`。

目标构建锁定的 [fw4 源码](https://github.com/openwrt/firewall4/blob/b6e5157527d361f99ad52eaa6da273cb0f2dfd59/root/usr/share/firewall4/templates/ruleset.uc) 在 ingress 部署流量卸载，并在 forward 链提前接受已建立连接。防火墙原型需要在普通 forward 放行前执行阻断，并在 fw4 放行后计量。已卸载流量能否经过计量和阻断规则以目标环境测试结果为准。

## 当前进度

- 阶段 1 已在同版本 QEMU 中加载及卸载防火墙原型，并在 Linux 网络命名空间中验证 IPv4、IPv6、双向计量、阻断和普通设备联网。原型使用固定下行地址。生产实现需处理地址变化及过期，并覆盖流量卸载和持续 TCP 连接。
- 阶段 2 已实现纯 ucode 配置校验及策略计算。同版本虚拟机通过 `ucode tests/policy.uc`。已设置限制的设备在时钟状态未知时暂时禁网。服务需要提供可信时钟状态。
- 阶段 3 已接入 procd、动态邻居地址、独立 nftables 表及用量持久化。为覆盖透明代理，在 prerouting 重定向前拦截，在 forward 和 input 计量上行，在 postrouting 计量或拦截下行。开机后等待校时标记，120 秒后接受 2024 年起的系统日期。
- 阶段 4 已实现设备配置和执行状态轮询。暂停、加时和临时放行尚未接入界面。
- 阶段 5 已验证 ImmortalWrt 25.12.2 上的 APK 升级、LuCI 状态及真实设备禁网。整机重启、卸载、持续 TCP 和流量卸载场景仍需单独验证。

## 回归测试

常规采样只读取专用表计数器，配置缓存按文件标识、时间和大小失效。服务 reload 和单设备切换会强制重新读取配置。每 60 秒或收到重载通知时检查规则和映射数量。整表丢失在下次常规采样时重建。禁网测试批次基于计量批次生成，须按顺序加载。

在有 ucode 的环境生成规则，在支持网络命名空间且安装了 iproute2、iputils-ping 和 nftables 的 Linux 环境中以 root 运行转发测试。无参数运行 `sh tests/forwarding.sh` 可重跑早期原型。

```sh
ucode tests/policy.uc
ucode tests/discovery.uc
ucode tests/firewall.uc > /tmp/measure.nft
ucode tests/firewall.uc block > /tmp/block.nft
sh tests/forwarding.sh /tmp/measure.nft /tmp/block.nft
```
