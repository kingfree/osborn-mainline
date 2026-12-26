# 09 · 手机上的 OpenCode v2.6.7 + MiniMax Token Plan

> 目标：在手机 Arch（aarch64 glibc 2.43，3.6 GB RAM）上装 OpenCode CLI，并把主机的 MiniMax Token Plan（MiniMax CN coding plan）凭据与默认模型配好。

## 安装（不建议在手机上直接 curl 下载）

官方安装脚本 `https://opencode.ai/install` 会按平台选 `@opencode/cli-linux-arm64` 包（当前 2.6.7，tgz ≈ 127 MB，解压后单文件 `bin/opencode` ≈ 265 MB）。手机 Wi‑Fi 下载可能很慢且容易断，**推荐在主机下载后用 USB NCM 的 `scp` 推过去**（~8 s）：

```sh
# 在 WSL/Linux 主机（能快速访问 registry.npmjs.org）：
curl -fsSL -C - -m 300 -o cli-linux-arm64-2.6.7.tgz \
  https://registry.npmjs.org/@opencode/cli-linux-arm64/-/cli-linux-arm64-2.6.7.tgz
tar xzf cli-linux-arm64-2.6.7.tgz      # -> package/bin/opencode, package/package.json
sha256sum package/bin/opencode          # 1eeba81d810fff55f6cfbbacbeb566ee8b39c542b21650137000879294643634

# 推到手机（示例 IP 172.16.42.1 是 USB NCM）：
ssh root@172.16.42.1 'mkdir -p /home/osborn/.opencode/bin'
scp package/bin/opencode root@172.16.42.1:/home/osborn/.opencode/bin/opencode
ssh root@172.16.42.1 'chown -R osborn:osborn /home/osborn/.opencode; chmod 755 /home/osborn/.opencode/bin/opencode; ln -sf /home/osborn/.opencode/bin/opencode /usr/local/bin/opencode; sync'
ssh root@172.16.42.1 'runuser -u osborn -- env HOME=/home/osborn sh -c "cd /home/osborn && opencode --version"'   # opencode v2.6.7
```

> 踩坑：**二进制在手机崩溃/硬复位后曾出现内容损坏**（同大小但 sha256 变了，运行 `opencode --version` 变成 `1.4.4` / 输出 Bun 1.4.4 帮助，并写出 NUL 垃圾 `service.json`）。遇到这种情况：重新 `scp` 二进制 → 校验 sha256 → `sync`；删除损坏的 `~/.config/opencode/service.json`、`~/.local/state/opencode/service.json`、`~/.local/share/opencode/opencode.db*` 让它重建。

## 凭据导入（MiniMax Token Plan）

主机 OpenCode 的凭据存在 `~/.local/share/opencode/opencode.db` 的 `credential` 表（V2 服务）；可用自带 CLI 导出：

```sh
# 主机（Windows 示例路径；用 Rune/OpenCode 的 CLI 可执行文件）
opencode-cli.exe auth export > host_auth_export.json
# 结构: [ { "id": "cred_...", "integrationID": "minimax-cn-coding-plan",
#           "label": "MiniMax Token Plan (minimax.cn)", "active": true,
#           "value": { "type": "key", "key": "sk-c..." } }, ... ]
```

只挑出 `minimax-cn-coding-plan` 那一条（不要导入其他 OAuth/无关 key），`scp` 到手机后：

```sh
chown osborn:osborn /tmp/mm_auth.json; chmod 600 /tmp/mm_auth.json
runuser -u osborn -- env HOME=/home/osborn PATH=/usr/local/bin:/usr/bin:/bin \
  sh -c 'cd /home/osborn && opencode auth import /tmp/mm_auth.json'
# -> Imported 1 credential
opencode auth list    # MiniMax Token Plan (minimax.cn)  stored
opencode models | grep minimax-cn-coding-plan
# minmax-cn-coding-plan/DeepSeek-Flash
# minimax-cn-coding-plan/MiniMax-M3.1-Flash
# minimax-cn-coding-plan/MiniMax-M4
rm -f /tmp/mm_auth.json
```

> 模型目录来自 models.dev 内置目录：provider `minimax-cn-coding-plan`（`MiniMax Token Plan (minimax.cn)`），模型 `DeepSeek-Flash` 等；不需要在 opencode.json 里手写 baseURL。

## 默认模型（`~/.config/opencode/opencode.json`）

```json
{
  "$schema": "https://opencode.ai/config.json",
  "update": "disable",
  "model": "minimax-cn-coding-plan/DeepSeek-Flash"
}
```

（`files/opencode/opencode.json` 即此文件；`update: disable` 防止它自动升级破坏已装版本。）

## 验证

```sh
runuser -u osborn -- env HOME=/home/osborn PATH=/usr/local/bin:/usr/bin:/bin \
  sh -c 'cd /home/osborn && opencode run "只回复两个字：正常" < /dev/null'
# > build · DeepSeek-Flash
# 正常
```

- 通过 SSH 非交互调用 `opencode run` 时**必须加 `< /dev/null`**，否则它会等 stdin 一直不返回。
- 日常在手机 Foot 终端里直接运行 `opencode` 进 TUI 即可（终端里 PATH 已包含 `/usr/local/bin`）。
- `opencode serve --service` 后台服务常驻约 290 MB RSS；手机总共 3.6 GB RAM，注意别同时开太多重负载。
- 如连不上 models.dev（会报 `Failed to fetch models.dev` 超时），不影响已缓存的模型目录与请求。

## 网络路由（可选）

若 Wi‑Fi 的 DHCP 网关不能直连 npm/GitHub，可在 NetworkManager 连接里加静态默认路由优先走旁路由（例如 `192.168.0.50`，metric 50；DHCP 网关保留 metric 600 作备用），见 `docs/04-wifi.md` 末尾。`nmcli connection up <SSID>` 后 `ip route` 可见两条默认路由，优先走 .50。
