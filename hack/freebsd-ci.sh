#!/bin/sh

# SPDX-FileCopyrightText: Copyright The Lima Authors
# SPDX-License-Identifier: Apache-2.0

# Runs Lima tests on a FreeBSD host inside the GitHub Actions FreeBSD VM.
# Usage:
#   sh hack/freebsd-ci.sh host
#   sh hack/freebsd-ci.sh guest <x86_64|aarch64>

set -eu

PATH="/usr/local/bin:/usr/local/sbin:$PATH"
export PATH

scriptdir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH='' cd -- "$scriptdir/.." && pwd)
cd "$repo_root"

if command -v git >/dev/null 2>&1; then
	git config --global --add safe.directory "$repo_root" 2>/dev/null || true
fi
if [ -n "${GOFLAGS:-}" ]; then
	export GOFLAGS="${GOFLAGS} -buildvcs=false"
else
	export GOFLAGS="-buildvcs=false"
fi

REPORT_DIR="${REPORT_DIR:-$repo_root/ci-report}"
mkdir -p "$REPORT_DIR/logs"

LIMACTL="$repo_root/_output/bin/limactl"
export LIMA_HOME="${LIMA_HOME:-$HOME/.lima}"

RESULTS=""
REPORT_FILE=""
STATUS=0
CLEANED_UP=0
NAME=""
ARCH=""
SUITE=""
SUITE_TITLE=""

md_escape() {
	printf '%s' "$1" | tr '\n\r\t' '   ' | sed 's/|/\\|/g' | cut -c1-500
}

record() {
	st=$1
	id=$2
	desc=$3
	ev=$(md_escape "$4")
	printf '%s\t%s\t%s\t%s\n' "$st" "$id" "$desc" "$ev" >>"$RESULTS"
	printf 'CI-TEST\t%s\t%s\t%s\t%s\n' "$st" "$id" "$desc" "$ev"
}

pass() {
	record PASS "$1" "$2" "$3"
}

fail() {
	record FAIL "$1" "$2" "$3"
	STATUS=1
}

skip() {
	record SKIP "$1" "$2" "$3"
}

make_version() {
	if [ -n "${GITHUB_SHA:-}" ]; then
		printf '%s' "$GITHUB_SHA"
	elif command -v git >/dev/null 2>&1 && git rev-parse --git-dir >/dev/null 2>&1; then
		git describe --match 'v[0-9]*' --dirty='.m' --always --tags 2>/dev/null || printf unknown
	else
		printf unknown
	fi
}

collect_logs() {
	[ -n "$NAME" ] || return 0
	[ -d "$LIMA_HOME/$NAME" ] || return 0
	for f in "$LIMA_HOME/$NAME"/*.log; do
		[ -f "$f" ] || continue
		tail -n 200 "$f" >"$REPORT_DIR/logs/$SUITE-${ARCH:-host}-$(basename "$f")" 2>/dev/null || true
	done
}

write_report() {
	[ -n "$REPORT_FILE" ] || return 0
	passed=$(grep -c '^PASS' "$RESULTS" 2>/dev/null || true)
	failed=$(grep -c '^FAIL' "$RESULTS" 2>/dev/null || true)
	skipped=$(grep -c '^SKIP' "$RESULTS" 2>/dev/null || true)
	[ -n "$passed" ] || passed=0
	[ -n "$failed" ] || failed=0
	[ -n "$skipped" ] || skipped=0
	total=$((passed + failed + skipped))
	{
		printf '# FreeBSD host CI 测试报告：%s\n\n' "$SUITE_TITLE"
		printf -- '- 时间 (UTC): %s\n' "$(date -u '+%Y-%m-%d %H:%M:%S')"
		printf -- '- Git commit: %s\n' "${GITHUB_SHA:-$(git rev-parse HEAD 2>/dev/null || printf unknown)}"
		printf -- '- 主机: %s\n' "$(uname -srm)"
		if command -v freebsd-version >/dev/null 2>&1; then
			printf -- '- FreeBSD: %s\n' "$(freebsd-version -ku 2>/dev/null | tr '\n' ' ')"
		fi
		printf -- '- Go: %s\n' "$(go version 2>/dev/null || printf n/a)"
		if command -v qemu-system-x86_64 >/dev/null 2>&1; then
			printf -- '- QEMU: %s\n' "$(qemu-system-x86_64 --version 2>/dev/null | head -n 1)"
		fi
		printf -- '- 汇总: PASS=%s FAIL=%s SKIP=%s TOTAL=%s\n\n' "$passed" "$failed" "$skipped" "$total"
		printf '| 用例 | 检查项 | 结果 | 证据 |\n'
		printf '| --- | --- | --- | --- |\n'
		tab=$(printf '\t')
		while IFS=$tab read -r st id desc ev; do
			printf '| %s | %s | %s | %s |\n' "$id" "$desc" "$st" "$ev"
		done <"$RESULTS"
		printf '\n## 说明\n\n'
		printf -- '- 本报告由 hack/freebsd-ci.sh 在 FreeBSD 主机上的 GitHub Actions（vmactions/freebsd-vm）中生成。\n'
		printf -- '- bhyve 驱动不在本 workflow 的测试范围内；QEMU 在 FreeBSD 上只能使用 TCG 软件模拟。\n'
		if [ "$SUITE" = guest ]; then
			printf -- '- FreeBSD guest 首次启动耗时过长（本机实测约 1h44m），CI 仅启动 Alpine Linux guest。\n'
		fi
	} >"$REPORT_FILE"
}

cleanup() {
	[ "$CLEANED_UP" -eq 0 ] || return 0
	CLEANED_UP=1
	set +e
	collect_logs
	write_report
	if [ -n "$NAME" ] && [ -x "$LIMACTL" ]; then
		if "$LIMACTL" ls -q "$NAME" >/dev/null 2>&1; then
			"$LIMACTL" delete --force "$NAME" >/dev/null 2>&1
		fi
	fi
	rm -f "$HOME/lima-ci-marker"
	rm -rf /tmp/lima-ci-home
	rm -rf "$repo_root/_output"
}
trap cleanup EXIT

shell_cmd() {
	"$LIMACTL" --log-level=error shell --workdir=/ "$NAME" -- "$@"
}

run_host() {
	SUITE=host
	SUITE_TITLE="FreeBSD host（构建与单元测试）"
	REPORT_FILE="$REPORT_DIR/host.md"
	RESULTS="$REPORT_DIR/results-host.tsv"
	: >"$RESULTS"

	MAKE_VERSION=$(make_version)
	log="$REPORT_DIR/logs/gmake-native.log"
	t0=$(date +%s)
	if gmake VERSION="$MAKE_VERSION" native >"$log" 2>&1; then
		rc=0
	else
		rc=$?
	fi
	t1=$(date +%s)
	dur=$((t1 - t0))
	if [ "$rc" -eq 0 ] && [ -x "$LIMACTL" ]; then
		pass H-01 "gmake native 构建 limactl 与辅助程序" "rc=0 elapsed=${dur}s binary=$LIMACTL"
	else
		fail H-01 "gmake native 构建 limactl 与辅助程序" "rc=$rc elapsed=${dur}s log=$(tail -n 5 "$log" 2>/dev/null)"
	fi

	if [ ! -x "$LIMACTL" ]; then
		for id in H-02 H-03 H-04 H-05 H-06; do
			skip "$id" "构建失败，跳过" "H-01 failed"
		done
		return
	fi

	if out=$("$LIMACTL" --version 2>&1); then
		rc=0
	else
		rc=$?
	fi
	if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q 'limactl version'; then
		pass H-02 "limactl --version 输出版本" "$out"
	else
		fail H-02 "limactl --version 输出版本" "rc=$rc out=$out"
	fi

	log="$REPORT_DIR/logs/list-drivers.log"
	if "$LIMACTL" start --list-drivers >"$log" 2>&1; then
		rc=0
	else
		rc=$?
	fi
	drivers=$(tr '\n' ',' <"$log" | sed 's/,$//')
	if [ "$rc" -eq 0 ] && grep -qx qemu "$log"; then
		pass H-03 "limactl start --list-drivers 注册 qemu 驱动" "rc=0 drivers=$drivers"
	else
		fail H-03 "limactl start --list-drivers 注册 qemu 驱动" "rc=$rc drivers=$drivers"
	fi

	log="$REPORT_DIR/logs/info.json"
	if "$LIMACTL" info >"$log" 2>&1; then
		rc=0
	else
		rc=$?
	fi
	hostos=$(sed -n 's/.*"hostOS": "\([^"]*\)".*/\1/p' "$log" | head -n 1)
	hostarch=$(sed -n 's/.*"hostArch": "\([^"]*\)".*/\1/p' "$log" | head -n 1)
	vmtypes=$(sed -n '/"vmTypes"/,/]/p' "$log" | grep -o '"[^"]*"' | tr '\n' ' ' | sed 's/"//g')
	if [ "$rc" -eq 0 ] && [ "$hostos" = freebsd ] && [ "$hostarch" = x86_64 ] &&
		sed -n '/"vmTypes"/,/]/p' "$log" | grep -q '"qemu"'; then
		pass H-04 "limactl info 报告 FreeBSD 主机与 qemu 驱动" "hostOS=$hostos hostArch=$hostarch vmTypes=$vmtypes"
	else
		fail H-04 "limactl info 报告 FreeBSD 主机与 qemu 驱动" "rc=$rc hostOS=$hostos hostArch=$hostarch vmTypes=$vmtypes"
	fi

	log="$REPORT_DIR/logs/list-templates.log"
	if "$LIMACTL" start --list-templates >"$log" 2>&1; then
		rc=0
	else
		rc=$?
	fi
	if [ "$rc" -eq 0 ] && grep -qx alpine-3.24 "$log" && grep -qx freebsd "$log"; then
		pass H-05 "模板 store 包含 alpine-3.24 与 freebsd" "rc=0 templates=$(wc -l <"$log" | tr -d ' ')"
	else
		fail H-05 "模板 store 包含 alpine-3.24 与 freebsd" "rc=$rc alpine-3.24=$(grep -cx alpine-3.24 "$log") freebsd=$(grep -cx freebsd "$log")"
	fi

	log="$REPORT_DIR/logs/go-test.log"
	t0=$(date +%s)
	if go test ./... >"$log" 2>&1; then
		rc=0
	else
		rc=$?
	fi
	t1=$(date +%s)
	dur=$((t1 - t0))
	ok_count=$(grep -c '^ok' "$log" 2>/dev/null || true)
	[ -n "$ok_count" ] || ok_count=0
	fail_lines=$(grep -E '^FAIL|^--- FAIL' "$log" 2>/dev/null | head -n 3 || true)
	if [ "$rc" -eq 0 ] && [ -z "$fail_lines" ]; then
		pass H-06 "go test ./... 单元测试" "rc=0 elapsed=${dur}s ok=${ok_count}"
	else
		fail H-06 "go test ./... 单元测试" "rc=$rc elapsed=${dur}s ok=${ok_count} fail=$fail_lines"
	fi
}

run_guest() {
	ARCH_ARG="${1:-}"
	case "$ARCH_ARG" in
	x86_64 | aarch64)
		ARCH="$ARCH_ARG"
		;;
	*)
		echo "usage: $0 guest <x86_64|aarch64>" >&2
		exit 2
		;;
	esac
	SUITE=guest
	SUITE_TITLE="FreeBSD host + QEMU Alpine $ARCH guest"
	REPORT_FILE="$REPORT_DIR/alpine-$ARCH.md"
	RESULTS="$REPORT_DIR/results-alpine-$ARCH.tsv"
	: >"$RESULTS"
	NAME="ci-alpine-$ARCH"
	MARKER="lima-ci-marker-$ARCH-$$"

	MAKE_VERSION=$(make_version)
	log="$REPORT_DIR/logs/build-$ARCH.log"
	t0=$(date +%s)
	if gmake VERSION="$MAKE_VERSION" limactl guestagents templates >"$log" 2>&1; then
		rc=0
	else
		rc=$?
	fi
	t1=$(date +%s)
	dur=$((t1 - t0))
	qemu_bin="qemu-system-$ARCH"
	firmware="/usr/local/share/qemu/edk2-$ARCH-code.fd"
	qemu_path=$(command -v "$qemu_bin" 2>/dev/null || true)
	if [ "$rc" -eq 0 ] && [ -x "$LIMACTL" ] && [ -n "$qemu_path" ] && [ -f "$firmware" ]; then
		pass G-00 "构建 limactl/guestagents/templates 并准备 QEMU" "rc=0 elapsed=${dur}s qemu=$("$qemu_bin" --version 2>/dev/null | head -n 1) firmware=$firmware"
	else
		fail G-00 "构建 limactl/guestagents/templates 并准备 QEMU" "rc=$rc elapsed=${dur}s qemu=$qemu_path firmware=$firmware log=$(tail -n 5 "$log" 2>/dev/null)"
	fi
	if [ "$rc" -ne 0 ] || [ ! -x "$LIMACTL" ] || [ -z "$qemu_path" ] || [ ! -f "$firmware" ]; then
		for id in G-01 G-02 G-03 G-04 G-05 G-06 G-07 G-08 G-09 G-10 G-11 G-12 G-13; do
			skip "$id" "前置构建失败，跳过" "G-00 failed"
		done
		return
	fi

	rm -rf /tmp/lima-ci-home
	mkdir -p /tmp/lima-ci-home
	chmod 755 /tmp/lima-ci-home
	printf '%s\n' "$MARKER" >/tmp/lima-ci-home/lima-ci-marker

	start_log="$REPORT_DIR/logs/start-$ARCH.full.log"
	t0=$(date +%s)
	if "$LIMACTL" start --tty=false --name="$NAME" --vm-type=qemu --arch="$ARCH" \
		--timeout=45m --port-forward="18080:8080,static=true" --mount-only /tmp/lima-ci-home \
		--set '.user.name = "lima"' --set '.user.home = "/home/lima.guest"' --set '.user.uid = 1000' \
		template:alpine-3.24 >"$start_log" 2>&1; then
		rc=0
	else
		rc=$?
	fi
	t1=$(date +%s)
	START_SECS=$((t1 - t0))
	tail -n 120 "$start_log" >"$REPORT_DIR/logs/start-$ARCH.log"
	rm -f "$start_log"
	if [ "$rc" -eq 0 ]; then
		pass G-01 "limactl start 创建并启动 QEMU Alpine $ARCH guest" "rc=0 elapsed=${START_SECS}s"
	else
		fail G-01 "limactl start 创建并启动 QEMU Alpine $ARCH guest" "rc=$rc elapsed=${START_SECS}s log=$(tail -n 5 "$REPORT_DIR/logs/start-$ARCH.log" 2>/dev/null | tr '\n' ';')"
		for id in G-02 G-03 G-04 G-05 G-06 G-07 G-08 G-09 G-10 G-11 G-12 G-13; do
			skip "$id" "启动失败，跳过" "G-01 failed"
		done
		return
	fi

	status=$("$LIMACTL" ls "$NAME" --yq .status 2>/dev/null || true)
	vmtype=$("$LIMACTL" ls "$NAME" --yq .vmType 2>/dev/null || true)
	arch_got=$("$LIMACTL" ls "$NAME" --yq .arch 2>/dev/null || true)
	os_got=$("$LIMACTL" ls "$NAME" --yq .config.os 2>/dev/null || true)
	warn=$(grep -h -m 1 "no hardware accelerator" "$LIMA_HOME/$NAME"/*.log 2>/dev/null | head -n 1 || true)
	if [ "$status" = Running ] && [ "$vmtype" = qemu ] && [ "$arch_got" = "$ARCH" ] && [ "$os_got" = Linux ] && [ -n "$warn" ]; then
		pass G-02 "实例状态、vmType=qemu 与 TCG 回退警告" "status=$status vmType=$vmtype arch=$arch_got os=$os_got accel-warning=yes"
	else
		fail G-02 "实例状态、vmType=qemu 与 TCG 回退警告" "status=$status vmType=$vmtype arch=$arch_got os=$os_got warn=${warn:-missing}"
	fi

	if out=$(shell_cmd uname -srm 2>&1); then
		rc=0
	else
		rc=$?
	fi
	if [ "$rc" -eq 0 ] && printf '%s\n' "$out" | grep -Eq "^Linux .* $ARCH$"; then
		pass G-03 "guest 内核与架构 (uname -srm)" "$out"
	else
		fail G-03 "guest 内核与架构 (uname -srm)" "rc=$rc out=$out"
	fi

	# shellcheck disable=SC2016
	if out=$(shell_cmd sh -c '. /etc/os-release; echo "$ID $VERSION_ID"' 2>&1); then
		rc=0
	else
		rc=$?
	fi
	if [ "$rc" -eq 0 ] && printf '%s\n' "$out" | grep -Eq '^alpine 3\.24'; then
		pass G-04 "guest 发行版 (/etc/os-release)" "$out"
	else
		fail G-04 "guest 发行版 (/etc/os-release)" "rc=$rc out=$out"
	fi

	# shellcheck disable=SC2016
	script='cmd=$(command -v lima-guestagent 2>/dev/null || echo /usr/local/bin/lima-guestagent); if [ ! -x "$cmd" ]; then echo missing; exit 1; fi; m=$(od -An -tx1 -j18 -N2 "$cmd" | tr -d " \n"); if cat /proc/[0-9]*/comm 2>/dev/null | grep -qx lima-guestagent; then proc=yes; else proc=no; fi; echo "path=$cmd machine=$m proc=$proc"'
	if out=$(shell_cmd sh -c "$script" 2>&1); then
		rc=0
	else
		rc=$?
	fi
	case "$ARCH" in
	aarch64)
		want_machine=b700
		;;
	*)
		want_machine=3e00
		;;
	esac
	if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q "machine=$want_machine proc=yes"; then
		pass G-05 "guestagent 二进制架构与进程" "$out"
	else
		fail G-05 "guestagent 二进制架构与进程" "rc=$rc want_machine=$want_machine out=$out"
	fi

	known_file="$LIMA_HOME/$NAME/ssh.known_hosts"
	known_before=""
	if [ -s "$known_file" ]; then
		known_before=$(awk '{print $2, $3}' "$known_file" | head -n 1)
	fi
	if [ -n "$known_before" ]; then
		pass G-06 "首次启动后 SSH host key 已固定到 ssh.known_hosts" "keytype=$(printf '%s' "$known_before" | awk '{print $1}')"
	else
		fail G-06 "首次启动后 SSH host key 已固定到 ssh.known_hosts" "known_hosts missing or empty: $known_file"
	fi

	# shellcheck disable=SC2016
	script='line=$(grep " 9p " /proc/mounts | head -n 1); mp=$(printf "%s\n" "$line" | cut -d" " -f2); opt=$(printf "%s\n" "$line" | cut -d" " -f4); case ",$opt," in *,ro,*) ro=yes ;; *) ro=no ;; esac; marker=$(cat "$mp/lima-ci-marker" 2>/dev/null); echo "mp=$mp ro=$ro marker=$marker"'
	if out=$(shell_cmd sh -c "$script" 2>&1); then
		rc=0
	else
		rc=$?
	fi
	if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q "ro=yes marker=$MARKER"; then
		pass G-07 "9p 只读挂载与宿主标记文件可见" "$out"
	else
		fail G-07 "9p 只读挂载与宿主标记文件可见" "rc=$rc want_marker=$MARKER out=$out"
	fi

	script='ip -4 addr show dev eth0 2>/dev/null | grep "inet " | head -n 1; getent hosts dl-cdn.alpinelinux.org | head -n 1'
	if out=$(shell_cmd sh -c "$script" 2>&1); then
		rc=0
	else
		rc=$?
	fi
	if [ "$rc" -eq 0 ] && printf '%s\n' "$out" | grep -q 'inet 192\.168\.5\.' &&
		printf '%s\n' "$out" | grep -Eq '^[0-9a-fA-F:.]+[[:space:]]+dl-cdn\.alpinelinux\.org'; then
		pass G-08 "guest 网络地址与 DNS 解析" "$out"
	else
		fail G-08 "guest 网络地址与 DNS 解析" "rc=$rc out=$out"
	fi

	script='unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY all_proxy; wget -S -q -O /dev/null --timeout=15 https://example.com 2>&1'
	if out=$(shell_cmd sh -c "$script" 2>&1); then
		rc=0
	else
		rc=$?
	fi
	http=$(printf '%s\n' "$out" | grep -m 1 'HTTP/' || true)
	if [ "$rc" -eq 0 ]; then
		pass G-09 "guest 出站 HTTPS 访问" "rc=0 ${http:-https-ok}"
	else
		fail G-09 "guest 出站 HTTPS 访问" "rc=$rc out=$(printf '%s\n' "$out" | head -n 3 | tr '\n' ';')"
	fi

	# shellcheck disable=SC2016
	script='rm -rf /tmp/ci-www /tmp/ci-www.log && mkdir -p /tmp/ci-www && echo lima-ci-port-forward-ok > /tmp/ci-www/index.html && command -v python3 >/dev/null 2>&1 || { echo python3-missing; exit 1; }; (nohup python3 -m http.server 8080 --bind 127.0.0.1 --directory /tmp/ci-www >/tmp/ci-www.log 2>&1 </dev/null &) && i=0 && while [ "$i" -lt 15 ]; do if wget -q -O /tmp/ci-check.out --timeout=3 http://127.0.0.1:8080/ 2>/dev/null && grep -q lima-ci-port-forward-ok /tmp/ci-check.out; then echo "guest-ready=yes"; cat /tmp/ci-www.log 2>/dev/null; exit 0; fi; i=$((i + 1)); sleep 1; done; echo "guest-ready=no"; cat /tmp/ci-www.log 2>/dev/null; ps | grep "[p]ython3"; exit 1'
	if guest_out=$(shell_cmd sh -c "$script" 2>&1); then
		rc=0
	else
		rc=$?
	fi
	printf '%s\n' "$guest_out" >"$REPORT_DIR/logs/httpd-$ARCH.log"
	ok=0
	ferr=""
	if [ "$rc" -eq 0 ]; then
		i=0
		while [ "$i" -lt 30 ]; do
			if (
				unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY all_proxy
				fetch -q -T 5 -o /tmp/ci-pf.out http://127.0.0.1:18080/
			) 2>/tmp/ci-pf.err && grep -q lima-ci-port-forward-ok /tmp/ci-pf.out; then
				ok=1
				break
			fi
			ferr=$(cat /tmp/ci-pf.err 2>/dev/null || true)
			i=$((i + 1))
			sleep 2
		done
	fi
	shell_cmd sh -c 'pkill -f http.server >/dev/null 2>&1 || true' >/dev/null 2>&1 || true
	if [ "$ok" -eq 1 ]; then
		pass G-10 "静态端口转发 host:18080 -> guest:8080" "GET http://127.0.0.1:18080 -> lima-ci-port-forward-ok"
	else
		listen=$(sockstat -4 -l 2>/dev/null | grep ':18080' | head -n 1 || true)
		fail G-10 "静态端口转发 host:18080 -> guest:8080" "guest-rc=$rc guest=$(printf '%s' "$guest_out" | tr '\n' ';') fetch_err=$ferr listen=${listen:-none}"
	fi

	t0=$(date +%s)
	if "$LIMACTL" stop "$NAME" >"$REPORT_DIR/logs/stop-$ARCH.log" 2>&1; then
		rc=0
	else
		rc=$?
	fi
	t1=$(date +%s)
	stop_secs=$((t1 - t0))
	status_stopped=$("$LIMACTL" ls "$NAME" --yq .status 2>/dev/null || true)
	t0=$(date +%s)
	if "$LIMACTL" start --tty=false --timeout=20m "$NAME" >"$REPORT_DIR/logs/restart-$ARCH.log" 2>&1; then
		rc2=0
	else
		rc2=$?
	fi
	t1=$(date +%s)
	restart_secs=$((t1 - t0))
	if shell_cmd true >/dev/null 2>&1; then
		rc3=0
	else
		rc3=$?
	fi
	status_running=$("$LIMACTL" ls "$NAME" --yq .status 2>/dev/null || true)
	if [ "$rc" -eq 0 ] && [ "$status_stopped" = Stopped ] && [ "$rc2" -eq 0 ] && [ "$rc3" -eq 0 ] && [ "$status_running" = Running ]; then
		pass G-11 "limactl stop 后再次 start 并保持可用" "stop=${stop_secs}s status=$status_stopped restart=${restart_secs}s status=$status_running shell=ok"
	else
		fail G-11 "limactl stop 后再次 start 并保持可用" "stop_rc=$rc status=$status_stopped restart_rc=$rc2 status=$status_running shell_rc=$rc3"
	fi

	known_after=""
	if [ -s "$known_file" ]; then
		known_after=$(awk '{print $2, $3}' "$known_file" | head -n 1)
	fi
	if [ -n "$known_before" ] && [ "$known_before" = "$known_after" ]; then
		pass G-12 "重启后 SSH host key 保持不变" "keytype=$(printf '%s' "$known_after" | awk '{print $1}') unchanged=yes"
	else
		fail G-12 "重启后 SSH host key 保持不变" "before=${known_before:-empty} after=${known_after:-empty}"
	fi

	collect_logs
	if "$LIMACTL" delete --force "$NAME" >"$REPORT_DIR/logs/delete-$ARCH.log" 2>&1; then
		rc=0
	else
		rc=$?
	fi
	sleep 1
	if [ -d "$LIMA_HOME/$NAME" ]; then
		dir_gone=no
	else
		dir_gone=yes
	fi
	# shellcheck disable=SC2009
	qemu_left=$(ps -axww -o args 2>/dev/null | grep '[q]emu-system' | head -n 1 || true)
	if [ "$rc" -eq 0 ] && [ "$dir_gone" = yes ] && [ -z "$qemu_left" ]; then
		pass G-13 "limactl delete --force 清理实例与 QEMU 进程" "rc=0 dir_gone=yes qemu_left=no"
	else
		fail G-13 "limactl delete --force 清理实例与 QEMU 进程" "rc=$rc dir_gone=$dir_gone qemu_left=$qemu_left"
	fi
	NAME=""
}

case "${1:-}" in
host)
	run_host
	;;
guest)
	run_guest "${2:-}"
	;;
*)
	echo "usage: $0 host|guest <x86_64|aarch64>" >&2
	exit 2
	;;
esac

cleanup
exit "$STATUS"
