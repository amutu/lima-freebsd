# FreeBSD host CI 测试报告：FreeBSD host + QEMU Alpine aarch64 guest

- 时间 (UTC): 2026-12-25 07:46:12
- Git commit: 5c420b94c4f20b5edf1f40a3600a1e69c2a818b7
- 主机: FreeBSD 15.2-RELEASE amd64
- FreeBSD: 15.2-RELEASE 15.2-RELEASE 
- Go: go version go1.27.5 freebsd/amd64
- QEMU: QEMU emulator version 11.1.4
- 汇总: PASS=14 FAIL=0 SKIP=0 TOTAL=14

| 用例 | 检查项 | 结果 | 证据 |
| --- | --- | --- | --- |
| G-00 | 构建 limactl/guestagents/templates 并准备 QEMU | PASS | rc=0 elapsed=341s qemu=QEMU emulator version 11.1.4 firmware=/usr/local/share/qemu/edk2-aarch64-code.fd |
| G-01 | limactl start 创建并启动 QEMU Alpine aarch64 guest | PASS | rc=0 elapsed=301s |
| G-02 | 实例状态、vmType=qemu 与 TCG 回退警告 | PASS | status=Running vmType=qemu arch=aarch64 os=Linux accel-warning=yes |
| G-03 | guest 内核与架构 (uname -srm) | PASS | Linux 6.18.60-0-virt aarch64 |
| G-04 | guest 发行版 (/etc/os-release) | PASS | alpine 3.24.4 |
| G-05 | guestagent 二进制架构与进程 | PASS | path=/usr/local/bin/lima-guestagent machine=b700 proc=yes |
| G-06 | 首次启动后 SSH host key 已固定到 ssh.known_hosts | PASS | keytype=ssh-ed25519 |
| G-07 | 9p 只读挂载与宿主标记文件可见 | PASS | mp=/tmp/lima-ci-home ro=yes marker=lima-ci-marker-aarch64-3116 |
| G-08 | guest 网络地址与 DNS 解析 | PASS |     inet 192.168.5.15/24 brd 192.168.5.255 scope global dynamic noprefixroute eth0 151.101.162.132   dl-cdn.alpinelinux.org  dl-cdn.alpinelinux.org |
| G-09 | guest 出站 HTTPS 访问 | PASS | rc=0   HTTP/1.1 200 OK |
| G-10 | 静态端口转发 host:18080 -> guest:8080 | PASS | GET http://127.0.0.1:18080 -> lima-ci-port-forward-ok |
| G-11 | limactl stop 后再次 start 并保持可用 | PASS | stop=23s status=Stopped restart=115s status=Running shell=ok |
| G-12 | 重启后 SSH host key 保持不变 | PASS | keytype=ssh-ed25519 unchanged=yes |
| G-13 | limactl delete --force 清理实例与 QEMU 进程 | PASS | rc=0 dir_gone=yes qemu_left=no |

## 说明

- 本报告由 hack/freebsd-ci.sh 在 FreeBSD 主机上的 GitHub Actions（vmactions/freebsd-vm）中生成。
- bhyve 驱动不在本 workflow 的测试范围内；QEMU 在 FreeBSD 上只能使用 TCG 软件模拟。
- FreeBSD guest 首次启动耗时过长（本机实测约 1h44m），CI 仅启动 Alpine Linux guest。
