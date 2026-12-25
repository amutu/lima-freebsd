# FreeBSD host CI 测试报告：FreeBSD host（构建与单元测试）

- 时间 (UTC): 2026-12-25 07:34:23
- Git commit: 5c420b94c4f20b5edf1f40a3600a1e69c2a818b7
- 主机: FreeBSD 15.2-RELEASE amd64
- FreeBSD: 15.2-RELEASE 15.2-RELEASE 
- Go: go version go1.27.5 freebsd/amd64
- QEMU: QEMU emulator version 11.1.4
- 汇总: PASS=6 FAIL=0 SKIP=0 TOTAL=6

| 用例 | 检查项 | 结果 | 证据 |
| --- | --- | --- | --- |
| H-01 | gmake native 构建 limactl 与辅助程序 | PASS | rc=0 elapsed=83s binary=/home/runner/work/lima-freebsd/lima-freebsd/_output/bin/limactl |
| H-02 | limactl --version 输出版本 | PASS | limactl version 5c420b94c4f20b5edf1f40a3600a1e69c2a818b7 |
| H-03 | limactl start --list-drivers 注册 qemu 驱动 | PASS | rc=0 drivers=qemu,bhyve |
| H-04 | limactl info 报告 FreeBSD 主机与 qemu 驱动 | PASS | hostOS=freebsd hostArch=x86_64 vmTypes=vmTypes bhyve qemu  |
| H-05 | 模板 store 包含 alpine-3.24 与 freebsd | PASS | rc=0 templates=89 |
| H-06 | go test ./... 单元测试 | PASS | rc=0 elapsed=52s ok=60 |

## 说明

- 本报告由 hack/freebsd-ci.sh 在 FreeBSD 主机上的 GitHub Actions（vmactions/freebsd-vm）中生成。
- bhyve 驱动不在本 workflow 的测试范围内；QEMU 在 FreeBSD 上只能使用 TCG 软件模拟。
