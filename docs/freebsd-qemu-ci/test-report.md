# FreeBSD host + QEMU guest GitHub Actions 测试报告

## 1. 测试概况

- 测试方式：GitHub Actions 工作流 [`.github/workflows/freebsd-qemu.yml`](../../.github/workflows/freebsd-qemu.yml)
- 测试脚本：[`hack/freebsd-ci.sh`](../../hack/freebsd-ci.sh)
- 测试用例：[`test-cases.md`](test-cases.md)
- 验证分支：`freebsd-qemu-ci`
- 最终运行：[run 51032420387](https://github.com/amutu/lima-freebsd/actions/runs/51032420387)（`push` 触发，结论 **success**）
- 测试提交：`49cac4844114dfe3c8a80f33c076303a96512189`
- 完成时间：2026-12-22 10:35 UTC（workflow 总耗时约 16 分钟）
- 结果汇总：**34 PASS / 0 FAIL / 0 SKIP**
  - FreeBSD host 构建与单元测试：6/6 PASS
  - QEMU Alpine x86_64 guest：14/14 PASS
  - QEMU Alpine aarch64 guest：14/14 PASS

工作流把每次运行的详细报告、日志和结果表提交到结果分支
`ci/freebsd-qemu-report`，本次对应提交为 `67c873dc`。该分支包含：

- `README.md`：运行汇总
- `ci-report/host.md`、`ci-report/alpine-x86_64.md`、`ci-report/alpine-aarch64.md`
- `ci-report/logs/`：构建、启动、hostagent、串口、重启、删除日志
- `ci-report/results-*.tsv`：逐用例结果

## 2. 测试环境

| 项目 | 值 |
| --- | --- |
| GitHub runner | `ubuntu-24.04` |
| FreeBSD host action | `vmactions/freebsd-vm@ce0e1b31d546d0c27ad43c9ec18f10bca2487915`（`v1`） |
| FreeBSD host | FreeBSD 15.2-RELEASE amd64 |
| 测试执行用户 | 非 root 用户 `ci`（uid 1001，与同步 workspace 的 uid 一致） |
| Go | `go version go1.27.5 freebsd/amd64` |
| QEMU | QEMU emulator version 11.1.4（FreeBSD `qemu-nox11`，TCG） |
| Guest 镜像 | `template:alpine-3.24`（Alpine 3.24.4 cloud image，`x86_64` 与 `aarch64`） |
| Guest 内核 | `Linux 6.18.60-0-virt x86_64` / `aarch64` |
| Guest 用户 | `lima`（uid 1000，home `/home/lima.guest`） |
| 网络 | QEMU slirp `192.168.5.0/24`，guest eth0 `192.168.5.15/24` |
| 9p 挂载 | `--mount-only /tmp/lima-ci-home`，只读（`ro`） |

## 3. 用例结果

### 3.1 FreeBSD host（H-01 ~ H-06）

| 用例 | 结果 | 关键证据 |
| --- | --- | --- |
| H-01 `gmake native` | PASS | `rc=0 elapsed=78s`，生成 `_output/bin/limactl` |
| H-02 `limactl --version` | PASS | `limactl version 49cac4844114dfe3c8a80f33c076303a96512189` |
| H-03 `--list-drivers` | PASS | `drivers=bhyve,qemu`，确认 `qemu` 已注册 |
| H-04 `limactl info` | PASS | `hostOS=freebsd hostArch=x86_64 vmTypes= bhyve qemu` |
| H-05 `--list-templates` | PASS | 85 个模板，包含 `alpine-3.24` 与 `freebsd` |
| H-06 `go test ./...` | PASS | `rc=0 elapsed=27s ok=55` |

### 3.2 QEMU Alpine guest（G-00 ~ G-13）

| 用例 | x86_64 | aarch64 | 关键证据 |
| --- | --- | --- | --- |
| G-00 构建 + QEMU/固件 | PASS | PASS | 构建 275s / 352s；`qemu-system-<arch>` 与 `/usr/local/share/qemu/edk2-<arch>-code.fd` 存在 |
| G-01 `limactl start`（qemu TCG） | PASS | PASS | 首次启动 177s / 335s，状态 Running |
| G-02 实例配置与 TCG 警告 | PASS | PASS | `status=Running vmType=qemu os=Linux`，hostagent 日志出现 `QEMU on FreeBSD has no hardware accelerator` |
| G-03 guest 内核/架构 | PASS | PASS | `Linux 6.18.60-0-virt x86_64` / `aarch64` |
| G-04 guest 发行版 | PASS | PASS | `alpine 3.24.4` |
| G-05 guestagent 架构与进程 | PASS | PASS | ELF `e_machine` `3e00`（x86_64）/ `b700`（aarch64），`proc=yes` |
| G-06 SSH host key 固定 | PASS | PASS | `ssh.known_hosts` 含 `ssh-ed25519` key |
| G-07 9p 只读挂载与宿主文件 | PASS | PASS | `mp=/tmp/lima-ci-home ro=yes marker=...` 与 host 写入内容一致 |
| G-08 网络与 DNS | PASS | PASS | `eth0 inet 192.168.5.15/24`；`getent hosts dl-cdn.alpinelinux.org` 返回地址 |
| G-09 guest 出站 HTTPS | PASS | PASS | `wget` 返回 `HTTP/1.1 200 OK` |
| G-10 静态端口转发 | PASS | PASS | `GET http://127.0.0.1:18080 -> lima-ci-port-forward-ok`（host 18080 → guest 8080） |
| G-11 stop / start | PASS | PASS | 停止 10s / 25s，重启 68s / 121s，重启后状态 Running 且 shell 可用 |
| G-12 重启后 host key 不变 | PASS | PASS | `keytype=ssh-ed25519 unchanged=yes` |
| G-13 delete 清理 | PASS | PASS | `rc=0 dir_gone=yes qemu_left=no` |

## 4. 测试过程中发现的问题与处理

1. **`limactl` 拒绝以 root 运行**
   `vmactions/freebsd-vm` 默认通过 root 执行脚本，`limactl` 输出
   `limactl: must not run as the root user`。工作流改为按 workspace 的 owner uid 复用/创建
   非 root 用户（本机为 `ci`，uid 1001），设置可写 `HOME=/home/ci`，再通过
   `su -m` 执行测试脚本。

2. **同步到 FreeBSD VM 的 workspace 无法用于 git / Go VCS 标记**
   vmactions 同步后的 workspace 属于非 root uid，root 执行 `git describe` 报 dubious
   ownership，`go build` 报 `error obtaining VCS status: exit status 128`。处理：
   - `gmake` 通过命令行的 `VERSION=<GITHUB_SHA>` 传入版本，不再依赖 VM 内 `.git`；
   - 在脚本中为 workspace 添加 git `safe.directory`；
   - 设置 `GOFLAGS=-buildvcs=false` 作为兜底。

3. **测试步骤失败时日志/报告无法同步回 runner**
   vmactions 在 `run` 非零退出时不会执行 copyback。工作流把测试命令放在子 shell 中，
   始终把输出写入 `ci-run-*.log`、退出码写入 `ci-run-*.exit` 并以 0 退出 action；
   随后在 runner 的独立步骤检查退出码，同时把日志作为 artifact 上传并提交到结果分支。

4. **Alpine guest 没有 busybox `httpd` applet**
   首次尝试用 `httpd` / `busybox httpd` 启动端口转发测试服务时，guest 报
   `httpd: applet not found`。改用 guest 内已有的 `python3 -m http.server 8080`
   提供测试页面后 G-10 通过。

5. **FreeBSD host 上的已知警告（符合预期）**
   - QEMU 无硬件加速，回退 TCG（hostagent 警告）；
   - guest 到公网 ICMP 不可用（FreeBSD 普通用户无 ICMP socket，Lima 输出警告）；
   - host/guest 时区未配置的告警（测试中不影响 TCP/UDP/DNS）。

## 5. 已知限制与未覆盖项

- 按要求不测试 `bhyve` 驱动，仅验证 `vmType: qemu`。
- FreeBSD aarch64 guest 在 TCG 下首次启动耗时过长（此前本机实测约 1 小时 44 分钟），
  CI 只启动 Alpine guest。
- FreeBSD host 下 QEMU 的可写 9p 挂载此前本机测试失败，本 workflow 只覆盖只读 9p
  挂载，未把可写 9p 纳入 CI。
- G-10 验证静态 TCP 端口转发；动态端口转发（依赖 Linux guestagent）和 UDP 端口转发
  不在本次 CI 用例内。
- 未在 CI 中运行 `gmake lint` 或 BATS；本 workflow 聚焦于 FreeBSD host 下构建、单元测试
  与 QEMU guest 功能。

## 6. 复现方式

在 GitHub 上重新运行 workflow：

```bash
git push origin freebsd-qemu-ci
```

或手动触发 `freebsd-qemu` workflow 的 `workflow_dispatch`。本地复现（需要 FreeBSD
主机、非 root 用户、`gmake`、`git`、Go 1.26+ 和 QEMU）：

```sh
sh hack/freebsd-ci.sh host
sh hack/freebsd-ci.sh guest x86_64
sh hack/freebsd-ci.sh guest aarch64
```

获取本次 CI 的详细报告与日志：

```bash
git fetch origin +ci/freebsd-qemu-report:refs/remotes/origin/ci/freebsd-qemu-report
git show origin/ci/freebsd-qemu-report:README.md
```
