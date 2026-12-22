# FreeBSD host + QEMU guest GitHub Actions 测试用例

本文档定义 GitHub Actions 工作流 `freebsd-qemu` 的测试用例。工作流使用
`vmactions/freebsd-vm@v1` 在 GitHub 托管的 Ubuntu runner 中启动 FreeBSD 15.2 amd64
虚拟机作为 host，验证 Lima FreeBSD 端口在 `vmType: qemu` 下的构建、主机侧功能以及
QEMU guest 功能。

## 范围与前提

- Host：FreeBSD 15.2 amd64（由 `vmactions/freebsd-vm` 提供），每次运行使用全新
  `$HOME/.lima`；`limactl` 必须以非 root 用户运行，CI 使用与 workspace 相同的 UID
  创建/复用非 root 用户来执行测试。
- 驱动：仅测试 `vmType: qemu`；按要求不测试 `bhyve` 驱动。
- Guest：`template:alpine-3.24`（Alpine Linux 3.24 cloud image），分别测试 `x86_64`
  和 `aarch64` 两种架构。FreeBSD guest 首次启动在 TCG 下实测约 1 小时 44 分钟，不适合
  CI，因此不在本工作流启动。
- FreeBSD 上的 QEMU 没有硬件加速，始终使用 TCG 软件模拟。
- 已知限制：FreeBSD host 下 QEMU 的**可写 9p** 挂载在之前的本地测试中失败，本工作流
  只验证默认的只读 9p 挂载，不把可写 9p 作为用例。
- 每个 guest 用例都运行在独立的 FreeBSD VM 中，工作目录同步回 runner 后由工作流把
  报告提交到 `ci/freebsd-qemu-report` 分支并上传 artifact。

## 测试用例

### A. FreeBSD host（不启动 guest）

| 用例 | 检查项 | 预期结果 |
| --- | --- | --- |
| H-01 | `gmake native` 构建 `limactl`、插件、helpers、guestagent 与模板 | 退出码 0，生成 `_output/bin/limactl` |
| H-02 | `limactl --version` | 退出码 0，输出版本字符串 |
| H-03 | `limactl start --list-drivers` | 输出包含 `qemu`（FreeBSD 端口同时注册 `bhyve`，但不在测试范围） |
| H-04 | `limactl info` | `hostOS` 为 `freebsd`，`hostArch` 为 `x86_64`，`vmTypes` 包含 `qemu` |
| H-05 | `limactl start --list-templates` | 包含 `alpine-3.24` 与 `freebsd` 模板 |
| H-06 | `go test ./...` | 所有 Go 单元测试通过，无 `FAIL` 包 |

### B. QEMU Alpine guest（`x86_64`、`aarch64` 各执行一遍）

实例名 `ci-alpine-<arch>`，启动参数：
`--vm-type=qemu --arch=<arch> --port-forward="18080:8080,static=true"`，
并显式设置 guest 用户为 `lima`（uid 1000，home `/home/lima.guest`），避免依赖
CI host 的登录用户。

| 用例 | 检查项 | 预期结果 |
| --- | --- | --- |
| G-00 | `gmake limactl guestagents templates`；检查 `qemu-system-<arch>` 与 UEFI 固件 | 退出码 0，QEMU 与 `/usr/local/share/qemu/edk2-<arch>-code.fd` 存在 |
| G-01 | `limactl start --tty=false --name=... --vm-type=qemu --arch=<arch> --timeout=45m template:alpine-3.24` | 退出码 0，实例达到 Running；记录首次启动耗时 |
| G-02 | `limactl ls ci-alpine-<arch> --yq ...` 与 hostagent 日志 | `status=Running`、`vmType=qemu`、`arch=<arch>`、`config.os=Linux`；日志出现 FreeBSD QEMU 无硬件加速回退 TCG 警告 |
| G-03 | guest `uname -srm` | 输出 `Linux ... <arch>`（`aarch64` 或 `x86_64`） |
| G-04 | guest `/etc/os-release` | `ID=alpine`，`VERSION_ID` 以 `3.24` 开头 |
| G-05 | guest `/usr/local/bin/lima-guestagent` 与进程 | 文件存在且可执行；ELF `e_machine` 为 `0xb7`（aarch64）或 `0x3e`（x86_64）；`/proc/*/comm` 中有 `lima-guestagent` |
| G-06 | `$LIMA_HOME/<name>/ssh.known_hosts` | 首次启动成功后文件非空并包含 host key |
| G-07 | guest `/proc/mounts` 的 9p 挂载；host 在 `/tmp/lima-ci-home/lima-ci-marker` 写入标记文件，并用 `--mount-only /tmp/lima-ci-home` 只读挂载 | 存在 9p 挂载且选项包含 `ro`；guest 读取到标记文件内容一致 |
| G-08 | guest `eth0` 地址；`getent hosts dl-cdn.alpinelinux.org` | `eth0` 有 `192.168.5.0/24` 网段地址；DNS 解析成功返回地址 |
| G-09 | guest 内 `wget -S -q -O /dev/null --timeout=15 https://example.com` | 退出码 0，返回 `HTTP/` 响应行 |
| G-10 | 静态端口转发 `host 18080 -> guest 8080`：guest 启动 `python3 -m http.server`，host 用 `fetch` 访问 `http://127.0.0.1:18080/` | 返回 guest 写入的 `lima-ci-port-forward-ok` |
| G-11 | `limactl stop` 后 `limactl start --tty=false --timeout=20m`，再 `limactl shell ... true` | 停止后状态 Stopped；重启后 Running 且 shell 可用；记录停止与重启耗时 |
| G-12 | 重启前后 `ssh.known_hosts` 的 key 类型与公钥 | 保持不变 |
| G-13 | `limactl delete --force` | 退出码 0；实例目录移除；host 上无残留 `qemu-system` 进程 |

## 通过标准

- 每个 Suite 的 `FAIL=0` 时脚本退出码为 0；工作流任一 job 失败即整体失败。
- 报告中每个用例都记录 PASS/FAIL/SKIP 及观测到的证据字符串。
