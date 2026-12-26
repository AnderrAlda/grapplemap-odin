#!/usr/bin/env bash
# GrappleMap-Odin build driver. Usage: ./build.sh <target> [args]
set -euo pipefail
cd "$(dirname "$0")"

COLLECTION="-collection:app=src"
VET="-vet -strict-style -warnings-as-errors"
OUT="build"
BIN="$OUT/grapplemap"
TEST_PKGS=(src src/core src/render src/ui src/editor tests/fidelity tools/golden/measure bench/render)
# Odin dirs formatted and fmt-checked besides src/ (bench/ only once it exists).
FMT_DIRS=(src tests/fidelity tests/golden_runner bench tools/golden/measure)

# AddressSanitizer: Linux and macOS. Skipped on macOS CI runners, where the Odin-bundled
# LLVM and Apple's ASan runtime disagree on the ASan ABI version (link error).
sanitize_flag() {
	case "$(uname -s)" in
	Linux) echo "-sanitize:address" ;;
	Darwin) [ -n "${CI:-}" ] || echo "-sanitize:address" ;;
	*) echo "" ;;
	esac
}

odin_files() { git ls-files '*.odin' 2>/dev/null || find src -name '*.odin'; }

cmd_setup() {
	git config core.hooksPath .githooks
	chmod +x .githooks/* .claude/hooks/*.sh 2>/dev/null || true
	echo "Git hooks activated (core.hooksPath=.githooks)."
	git submodule update --init || echo "WARN: could not init submodules (offline?); run: git submodule update --init"
	command -v odin >/dev/null || echo "WARN: odin not found; install $(cat .odin-version) (see README)."
	command -v odinfmt >/dev/null || echo "WARN: odinfmt not found (build it from github.com/DanielGavin/ols)."
	command -v jq >/dev/null || echo "WARN: jq not found (needed by Claude Code hooks)."
}

# changelog-check [dir]: every fragment in changelog.d/ (README.md excluded) must be non-empty, start with a Keep a
# Changelog heading and use only known headings (#98). Format check only.
cmd_changelog_check() {
	local dir="${1:-changelog.d}" f bad=0 first
	for f in "$dir"/*.md; do
		[ -e "$f" ] || continue
		[ "$(basename "$f")" = "README.md" ] && continue
		first=$(grep -m1 -v '^[[:space:]]*$' "$f" || true)
		if [ -z "$first" ]; then
			echo "changelog fragment $f is empty" >&2
			bad=1
		elif ! [[ "$first" =~ ^###\ (Added|Changed|Deprecated|Removed|Fixed|Security)$ ]]; then
			echo "changelog fragment $f must start with a '### <Added|Changed|Deprecated|Removed|Fixed|Security>' heading" >&2
			bad=1
		fi
		if grep -E '^### ' "$f" | grep -q -v -E '^### (Added|Changed|Deprecated|Removed|Fixed|Security)$'; then
			echo "changelog fragment $f has an unknown '###' heading" >&2
			bad=1
		fi
	done
	return $bad
}

# core-trig-check: `core` computes atan2/sin/cos only with its correctly rounded `cr_*` functions, never with
# `math.atan2`/`math.sin`/`math.cos` or `libc.` (ADR 0003, amendment #161). A grep: an aliased import
# (`import m "core:math"`) escapes it; full-line `//` comments are ignored, a trailing one that spells
# `math.sin` trips it.
cmd_core_trig_check() {
	# Calls and proc values of core:math and core:c/libc (`math.sin`, `libc.atan2(`, ...), in every .odin file.
	if grep -rnE --include='*.odin' '(^|[^A-Za-z0-9_])(math|libc)\.(atan2|sin|cos)[a-z0-9_]*([^A-Za-z0-9_]|$)' src/core |
		grep -vE '^[^:]+:[0-9]+:[[:space:]]*//'; then
		echo "src/core must use cr_atan2/cr_sin/cr_cos, not math./libc. atan2/sin/cos (ADR 0003, amendment #161)" >&2
		return 1
	fi
}

cmd_check() {
	cmd_changelog_check
	cmd_core_trig_check
	odin check src $COLLECTION $VET
	odin check src/render $COLLECTION $VET -no-entry-point
	odin check tests/fidelity $COLLECTION $VET -no-entry-point
	odin check tests/golden_runner $COLLECTION $VET -no-entry-point
	odin check tools/golden/measure $VET
	[ -d bench ] && ls bench/*.odin >/dev/null 2>&1 && odin check bench $COLLECTION $VET
	odin check bench/render $COLLECTION $VET
	return 0
}

cmd_fmt() {
	local d
	for d in "${FMT_DIRS[@]}"; do
		[ -d "$d" ] && odinfmt -w "$d"
	done
	return 0
}

cmd_fmt_check() {
	local bad=0 f re
	re="^($(IFS='|'; echo "${FMT_DIRS[*]}"))/"
	for f in $(odin_files | grep -E "$re" || true); do
		if ! odinfmt -stdin <"$f" | diff -q - "$f" >/dev/null; then
			echo "needs formatting: $f"
			bad=1
		fi
	done
	return $bad
}

cmd_debug() {
	mkdir -p "$OUT"
	# shellcheck disable=SC2046
	odin build src $COLLECTION $VET -debug $(sanitize_flag) -out:"$BIN-debug"
}

cmd_release() {
	mkdir -p "$OUT"
	odin build src $COLLECTION $VET -o:speed -out:"$BIN"
}

cmd_run() {
	cmd_debug
	"$BIN-debug" "$@"
}

cmd_test() {
	# Git hooks (pre-push) and the Stop hook export GIT_DIR & co.; every git call below would hit the real repo (#111).
	local v
	while IFS= read -r v; do unset "$v"; done < <(git rev-parse --local-env-vars)
	mkdir -p "$OUT"
	bash tests/hooks/guard-bash.test.sh
	bash tests/hooks/protect-paths.test.sh
	bash tests/changelog/fragments.test.sh
	bash tests/worktree/worktree.test.sh
	bash tests/worker/worker.test.sh
	# The sandbox regression test runs this function nested; the nested run skips it and the Odin packages.
	[ -n "${GM_IN_SANDBOX_REGRESSION:-}" ] && return 0
	bash tests/lib/sandbox.test.sh
	local pkg
	for pkg in "${TEST_PKGS[@]}"; do
		[ -d "$pkg" ] || continue
		ls "$pkg"/*.odin >/dev/null 2>&1 || continue
		# Leaks and bad frees fail the test, not only a log line (#151).
		# shellcheck disable=SC2046
		odin test "$pkg" $COLLECTION $VET -debug $(sanitize_flag) -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true -out:"$OUT/test-$(basename "$pkg")"
	done
}

GOLDEN_IMAGE="grapplemap-golden"
ORACLE_IMAGES="tests/fixtures/oracle/images"

# golden_image: builds the pinned image (cached unless tools/golden/Dockerfile changed).
golden_image() {
	command -v docker >/dev/null || { echo "error: docker not found; the golden targets need Docker" >&2; return 1; }
	# GOLDEN_IMAGE_PREBUILT: CI built (and cached) the image with buildx and loaded it; a plain `docker build` would not hit that cache.
	[ -n "${GOLDEN_IMAGE_PREBUILT:-}" ] && docker image inspect "$GOLDEN_IMAGE" >/dev/null 2>&1 && return 0
	docker build -q --platform linux/amd64 -t "$GOLDEN_IMAGE" -f tools/golden/Dockerfile tools/golden >/dev/null
}

# golden_inner_guard NAME: the inner targets only run inside the pinned image, with the pinned Odin.
golden_inner_guard() {
	[ -f /opt/VERSIONS ] || { echo "$1 runs inside tools/golden/Dockerfile (./build.sh ${1%-inner})"; return 1; }
	[ "$(cat /opt/odin/RELEASE)" = "$(cat .odin-version)" ] ||
		{ echo "tools/golden/Dockerfile has Odin $(cat /opt/odin/RELEASE), .odin-version says $(cat .odin-version)"; return 1; }
}

# test-golden [--update]: renders the golden set (tests/golden_runner/set.odin) in the pinned Mesa image and compares
# it, pixel for pixel, with tests/golden/*.png. --update rewrites the PNGs instead (only with Ander's OK, CLAUDE.md).
# On a difference tests/golden/_actual/ gets the actual image and a diff per failing case. Needs Docker and the
# reference/GrappleMap submodule; not part of `ci` (the CI `golden` job runs it).
cmd_test_golden() {
	case "${1:-}" in
	"" | --update) ;;
	*) echo "usage: ./build.sh test-golden [--update]" >&2; return 2 ;;
	esac
	[ -f reference/GrappleMap/GrappleMap.txt ] || { echo "error: reference/GrappleMap not initialised (git submodule update --init)" >&2; return 1; }
	golden_image
	find tests/golden/_actual -mindepth 1 -delete 2>/dev/null || true
	docker run --rm --platform linux/amd64 --user "$(id -u):$(id -g)" -v "$PWD":/repo "$GOLDEN_IMAGE" \
		./build.sh test-golden-inner "$@"
}

# test-golden-inner: the part of test-golden that runs inside the image. No -sanitize:address: Mesa leaks inside the
# driver; our allocations are checked by Odin's tracking allocator (ODIN_TEST_FAIL_ON_BAD_MEMORY).
cmd_test_golden_inner() {
	local update=false
	[ "${1:-}" = --update ] && update=true
	golden_inner_guard test-golden-inner || return 1
	mkdir -p "$OUT"
	cat /opt/VERSIONS
	xvfb-run -a odin test tests/golden_runner $COLLECTION $VET -define:GOLDEN_UPDATE="$update" \
		-define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true -out:"$OUT/test-golden"
}

# golden-measure [lines|quads] [16|raylib] (default: lines 16, as render.IMAGE_OPTIONS_DEFAULT): renders the oracle's images (one per $ORACLE_IMAGES/p<N>-480x360.png) in
# the pinned Mesa image (tools/golden/Dockerfile) with that grid style and depth, twice, and prints per image the
# difference against the oracle and whether both runs are identical. Outputs: build/golden-measure/<grid>-<depth>/.
cmd_golden_measure() {
	local grid="${1:-lines}" depth="${2:-16}"
	case "$grid $depth" in
	"lines 16" | "lines raylib" | "quads 16" | "quads raylib") ;;
	*) echo "usage: ./build.sh golden-measure [lines|quads] [16|raylib]"; return 2 ;;
	esac
	golden_image
	docker run --rm --platform linux/amd64 --user "$(id -u):$(id -g)" -v "$PWD":/repo "$GOLDEN_IMAGE" \
		./build.sh golden-measure-inner "$grid" "$depth"
}

# golden-measure-inner: the part of golden-measure that runs inside the image.
cmd_golden_measure_inner() {
	local grid="${1:-lines}" depth="${2:-16}" out f base n run det stats
	out="$OUT/golden-measure/$grid-$depth"
	golden_inner_guard golden-measure-inner || return 1
	mkdir -p "$out"
	odin build src $COLLECTION $VET -o:speed -out:"$out/grapplemap"
	odin build tools/golden/measure $VET -o:speed -out:"$out/measure"
	cat /opt/VERSIONS
	echo "grid=$grid depth=$depth GALLIUM_DRIVER=$GALLIUM_DRIVER"
	for f in "$ORACLE_IMAGES"/p*-480x360.png; do
		base="$(basename "$f" .png)"
		n="${base%%-*}"
		for run in 1 2; do
			xvfb-run -a "$out/grapplemap" --load reference/GrappleMap/GrappleMap.txt --image "$n" "$out/$base-run$run.png" \
				--grid "$grid" --depth "$depth" >/dev/null
		done
		cmp -s "$out/$base-run1.png" "$out/$base-run2.png" && det=identical || det=DIFFERENT
		stats="$("$out/measure" "$out/$base-run1.png" "$f" "$out/$base")"
		printf '%s\t%s\truns=%s\n' "$base" "$stats" "$det"
	done
}

cmd_bench() {
	[ -d bench ] && ls bench/*.odin >/dev/null 2>&1 || { echo "no benchmarks yet."; return 0; }
	mkdir -p "$OUT"
	odin run bench $COLLECTION $VET -o:speed -out:"$OUT/bench"
}

# bench-render: render bench of t337 on both paths into an offscreen 1920x1080 MSAA 4x target, with the modern
# path's GPU time per pass (bench/render). Needs a display and the
# reference/GrappleMap submodule; no automatic xvfb-run (software GL numbers are meaningless).
cmd_bench_render() {
	if [ "$(uname -s)" = Linux ] && [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
		echo "bench-render needs a display (DISPLAY/WAYLAND_DISPLAY unset); run it from a desktop session." >&2
		return 1
	fi
	mkdir -p "$OUT"
	odin run bench/render $COLLECTION $VET -o:speed -out:"$OUT/bench-render"
}

# smoke: debug build without ASan (build/grapplemap-smoke: loading the real database takes ~11 s there, 2+ min with ASan; the
# tracking allocator still finds leaks and bad frees, ASan stays in `test`), then the viewer on the real database for a few seconds: a transition that plays, a
# position at rest, the default database path. Each run must exit 0 (3 = leak or bad free).
# Runs under xvfb-run when DISPLAY is unset. Not part of `ci` (needs X and the reference/GrappleMap submodule); the
# CI `build` job (ubuntu, debug) runs it.
cmd_smoke() {
	[ -f reference/GrappleMap/GrappleMap.txt ] || { echo "error: reference/GrappleMap not initialised (git submodule update --init)" >&2; return 1; }
	mkdir -p "$OUT"
	odin build src $COLLECTION $VET -debug -out:"$OUT/grapplemap-smoke"
	local run=() args
	[ -n "${DISPLAY:-}" ] || run=(xvfb-run -a)
	for args in "--show t337 --frames 120" "--show p96 --frames 30" "--style reference --show p96 --frames 120" "--frames 20" \
		"--show p96 --actions P,P,CtrlF --frames 30" "--show p96 --actions 1,5,F1 --frames 30"; do
		echo "smoke: grapplemap-smoke $args"
		# shellcheck disable=SC2086
		${run[@]+"${run[@]}"} "$OUT/grapplemap-smoke" $args
	done
	# `--image` on the modern path: exit 0 and a non-empty file.
	local img
	img="$(mktemp "$OUT/smoke-XXXXXX.png")"
	echo "smoke: grapplemap-smoke --image p96 $img --style modern"
	if ! ${run[@]+"${run[@]}"} "$OUT/grapplemap-smoke" --image p96 "$img" --style modern || [ ! -s "$img" ]; then
		rm -f "$img"
		echo "smoke: modern --image failed" >&2
		return 1
	fi
	rm -f "$img"
}

cmd_ci() {
	cmd_fmt_check
	cmd_check
	cmd_test
	cmd_debug
	cmd_release
}

cmd_worktree() {
	local branch="${1:?usage: ./build.sh worktree <branch>}"
	# Base dir comes from the main worktree (<main>/.git -> <main> -> parent), not from $PWD, so running this
	# from another worktree gives the same path.
	local common main base dir
	common="$(git rev-parse --path-format=absolute --git-common-dir)"
	main="$(dirname "$common")"
	base="$(dirname "$main")/grapplemap-odin-wt"
	dir="$base/${branch//\//-}"
	mkdir -p "$base"
	if git show-ref --verify --quiet "refs/heads/$branch"; then
		git worktree add "$dir" "$branch"
	else
		git worktree add -b "$branch" "$dir" origin/main
	fi
	git -C "$dir" submodule update --init || echo "WARN: could not init submodules in $dir (offline?)"
	echo "Worktree ready: $dir"
}

# worktree-remove <branch>: removes the worktree of <branch> and the local branch, only if the worktree and its submodules
# have no changes (untracked included; ignored build outputs do not count). Works from any worktree: paths come from
# `git worktree list --porcelain`, not from $PWD. --force is needed because git refuses to remove worktrees with submodules.
cmd_worktree_remove() {
	local branch="${1:?usage: ./build.sh worktree-remove <branch>}" wt="" path="" line
	case "$branch" in
	main* | master*) echo "error: refusing to remove protected branch '$branch'" >&2; return 1 ;;
	esac
	while IFS= read -r line; do
		case "$line" in
		"worktree "*) path="${line#worktree }" ;;
		"branch refs/heads/$branch") wt="$path" ;;
		esac
	done < <(git worktree list --porcelain)
	if [ -z "$wt" ]; then
		if git show-ref --verify --quiet "refs/heads/$branch"; then
			echo "error: branch '$branch' has no worktree; nothing removed" >&2
		else
			echo "error: branch '$branch' does not exist; nothing removed" >&2
		fi
		return 1
	fi
	if [ "$wt" = "$(git worktree list --porcelain | sed -n '1s/^worktree //p')" ]; then
		echo "error: '$wt' is the main worktree; nothing removed" >&2
		return 1
	fi
	case "$PWD/" in
	"$wt"/*) echo "error: build.sh was run from inside '$wt'; run this from another worktree. Nothing removed" >&2; return 1 ;;
	esac
	local dirty sub_dirty
	dirty=$(git -C "$wt" status --short --untracked-files=all --ignore-submodules=none) || return 1
	sub_dirty=$(git -C "$wt" submodule foreach --recursive --quiet 'git status --short --untracked-files=all | sed "s|^|$displaypath: |"') || return 1
	if [ -n "$dirty$sub_dirty" ]; then
		echo "error: worktree '$wt' has uncommitted changes; nothing removed:" >&2
		[ -z "$dirty" ] || printf '%s\n' "$dirty" >&2
		[ -z "$sub_dirty" ] || { echo "submodules:" >&2; printf '%s\n' "$sub_dirty" >&2; }
		return 1
	fi
	git worktree remove --force "$wt"
	git worktree prune
	git branch -D "$branch"
	echo "Removed worktree $wt and branch $branch"
}

# worker-state <w-name>: state of a worker's Rex session (#266): idle|working|done|blocked|error, or "unknown" when
# the root program_status record is missing (e.g. a claude that does not publish OSC 7501). Fails when the session
# does not exist. Only `w-*` sessions are accepted, so the permission rule for it cannot reach other sessions.
worker_check() { # worker_check <name>: validates the name and the tools
	case "${1:-}" in
	w-?*) ;;
	*) echo "error: worker name must start with 'w-' (got '${1:-}')" >&2; return 2 ;;
	esac
	command -v rex >/dev/null || { echo "error: rex not found in PATH" >&2; return 1; }
	command -v jq >/dev/null || { echo "error: jq not found in PATH" >&2; return 1; }
}

cmd_worker_state() {
	worker_check "${1:-}" || return
	local out
	out=$(rex block call -s "$1" program_status) || return 1
	printf '%s' "$out" | jq -r '[.records[]? | select((.id // "") == "")][0].state // "unknown"'
}

# worker-kill <w-name>: kills exactly one worker session (a single `w-*` name; `rex kill` itself takes several
# sessions, so the permission rule is on this wrapper and not on `rex kill`).
cmd_worker_kill() {
	[ "$#" -eq 1 ] || { echo "usage: ./build.sh worker-kill <w-name>" >&2; return 2; }
	worker_check "$1" || return
	rex kill "$1"
}

# worker-wait <w-name> [--for DUR]: blocks until the worker's root program_status leaves "working" and prints the new
# state; prints "timeout" (exit 0) after DUR (<n>[s|m|h], default 10m). No polling: it follows `rex events`.
# The stream is opened before the second state read; at the deadline the state is read once more, so a change that
# slipped in between is not lost. Exit != 0 when the session is missing or the event stream ends early.
cmd_worker_wait() {
	local name="${1:-}" dur=10m secs state pid line rc end left fifo
	worker_check "$name" || return
	shift
	case "${1:-}" in
	--for) dur="${2:?usage: ./build.sh worker-wait <w-name> [--for DUR]}" ;;
	"") ;;
	*) echo "usage: ./build.sh worker-wait <w-name> [--for DUR]" >&2; return 2 ;;
	esac
	# DUR: <n>[s|m|h]. Deadline kept with bash's `read -t`, so no GNU `timeout` is needed (absent on macOS).
	[[ "$dur" =~ ^([0-9]+)([smh]?)$ ]] || { echo "error: bad duration '$dur' (use <n>[s|m|h])" >&2; return 2; }
	secs=$((10#${BASH_REMATCH[1]}))
	case "${BASH_REMATCH[2]}" in m) secs=$((secs * 60)) ;; h) secs=$((secs * 3600)) ;; esac
	state=$(cmd_worker_state "$name") || return 1
	[ "$state" = working ] || { printf '%s\n' "$state"; return 0; }
	# A FIFO and a fixed fd (not `{fd}`/`$!` of a process substitution) so it also runs on macOS's bash 3.2.
	fifo=$(mktemp -u "${TMPDIR:-/tmp}/worker-wait.XXXXXX") || return 1
	mkfifo "$fifo" || return 1
	rex events -s "$name" --json >"$fifo" 2>/dev/null &
	pid=$!
	disown "$pid" 2>/dev/null || true # no "Terminated" job notice when it is killed (bash 3.2)
	trap "kill $pid 2>/dev/null || true; rm -f '$fifo'" EXIT
	exec 3<"$fifo"
	state=$(cmd_worker_state "$name") || { kill "$pid" 2>/dev/null || true; return 1; }
	[ "$state" = working ] || { kill "$pid" 2>/dev/null || true; exec 3<&-; printf '%s\n' "$state"; return 0; }
	end=$((SECONDS + secs))
	rc=0
	while :; do
		left=$((end - SECONDS))
		[ "$left" -gt 0 ] || { rc=0; break; }
		IFS= read -r -t "$left" line <&3 && rc=0 || rc=$?
		[ "$rc" -eq 0 ] || break
		state=$(printf '%s' "$line" | jq -r '
			.payload.event.payload
			| select(.name == "program_status_changed" and ((.payload.id // "") == ""))
			| .payload.record.state | select(. != "working")') || continue
		[ -z "$state" ] && continue
		kill "$pid" 2>/dev/null || true
		exec 3<&-
		printf '%s\n' "$state"
		return 0
	done
	kill "$pid" 2>/dev/null || true
	exec 3<&-
	# Deadline (loop exhausted, or read timed out: rc > 128) or a cut stream (EOF): decide by a last state read.
	state=$(cmd_worker_state "$name") || return 1
	[ "$state" = working ] || { printf '%s\n' "$state"; return 0; }
	# bash 3.2 returns 1 (not > 128) when `read -t` times out, so the clock decides: before the deadline it is EOF.
	if [ "$rc" -eq 0 ] || [ "$rc" -gt 128 ] || [ "$SECONDS" -ge "$end" ]; then echo timeout; return 0; fi
	echo "error: rex events for $name ended early (server restarted?)" >&2
	return 1
}

# oracle [--sample]|--full|--update-full-hashes|--test|--images: runs the oracle dumper (tools/oracle, #34, #35) in
# Docker; --sample is the default (spec, "UX / behaviour").
# --full dumps the whole original DB to build/oracle/full/ (wiped first, so reruns give the same bytes) and checks it
# against tests/fixtures/oracle/FULL.sha256 when that exists; --update-full-hashes rewrites FULL.sha256 instead.
# --sample dumps the blocks of tools/oracle/sample.tsv and rewrites tests/fixtures/oracle/ (every file but
# FULL.sha256; images/ is never touched) plus MANIFEST.sha256. --test dumps tools/oracle/dump/testdata/*.txt and
# diffs each against its committed expected directory. --images renders the positions of tools/oracle/images.tsv
# with the original's ImageMaker into tests/fixtures/oracle/images/ (+ meta.json) and rewrites MANIFEST.sha256.
# Not part of `ci`: it needs Docker (amd64 image); PNGs also depend on Mesa (ADR 0002), so never in CI.
ORACLE_IMAGE="grapplemap-oracle"
ORACLE_TESTDATA="tools/oracle/dump/testdata"
ORACLE_FIXTURES="tests/fixtures/oracle"
ORACLE_IMAGES_LIST="tools/oracle/images.tsv"

oracle_image() {
	command -v docker >/dev/null || { echo "error: docker not found; ./build.sh oracle needs Docker" >&2; return 1; }
	docker info >/dev/null 2>&1 || { echo "error: cannot reach the Docker daemon (is it running?)" >&2; return 1; }
	echo "building the oracle image (cached after the first time; the first build takes minutes)..." >&2
	# ORACLE_BUILD_FLAGS (empty by default): extra `docker build` flags; the oracle workflow passes the layer cache.
	# shellcheck disable=SC2086
	docker build --quiet --platform linux/amd64 ${ORACLE_BUILD_FLAGS:-} -f tools/oracle/Dockerfile -t "$ORACLE_IMAGE" . >/dev/null
}

oracle_run() { docker run --rm --platform linux/amd64 -u "$(id -u):$(id -g)" "$@"; }

# oracle_dump OUT [dumper options]: dumps the original DB to OUT (wiped first).
oracle_dump() {
	local out="$1" commit mounts=()
	shift
	# sample.tsv is mounted only for --sample (a missing file would make Docker create a root-owned directory).
	[ "${1:-}" = --sample ] && mounts=(-v "$PWD/tools/oracle/sample.tsv:/sample.tsv:ro")
	oracle_image
	commit=$(git -C reference/GrappleMap rev-parse HEAD) || { echo "error: reference/GrappleMap not initialised" >&2; return 1; }
	rm -r -f "$out"
	mkdir -p "$out"
	oracle_run -v "$PWD/$out:/out" ${mounts[@]+"${mounts[@]}"} "$ORACLE_IMAGE" \
		grapplemap-oracle-dump /oracle/GrappleMap.txt /out --versions /oracle/VERSIONS --commit "$commit" "$@"
}

# oracle_full [update]: with "update", rewrites FULL.sha256; otherwise checks the dump against it when it exists
# (diff of the whole list: same file set and hashes).
oracle_full() {
	local out="$OUT/oracle/full" hashes="$ORACLE_FIXTURES/FULL.sha256"
	oracle_dump "$out"
	(cd "$out" && sha256sum -- *) >"$out.sha256"
	cat "$out.sha256"
	if [ "${1:-}" = update ]; then
		mkdir -p "$ORACLE_FIXTURES"
		cp "$out.sha256" "$hashes"
		echo "wrote $hashes"
	elif [ -f "$hashes" ]; then
		diff "$hashes" "$out.sha256" || { echo "FAIL: the full dump differs from $hashes" >&2; return 1; }
		echo "ok   full dump matches $hashes"
	fi
}

# The sample is dumped to build/ first, so a failing dumper never leaves tests/fixtures/oracle/ half written.
oracle_sample() {
	local out="$OUT/oracle/sample"
	oracle_dump "$out" --sample /sample.tsv
	mkdir -p "$ORACLE_FIXTURES"
	find "$ORACLE_FIXTURES" -maxdepth 1 -type f ! -name FULL.sha256 -delete
	cp "$out"/* "$ORACLE_FIXTURES"/
	oracle_manifest
}

# Every fixture but the manifests, images/ included (written by --images only), in C-locale path order.
oracle_manifest() {
	(cd "$ORACLE_FIXTURES" && find . -type f ! -name '*.sha256' | sed 's|^\./||' | LC_ALL=C sort \
		| while read -r f; do sha256sum -- "$f"; done >MANIFEST.sha256 && cat MANIFEST.sha256)
}

# oracle_images_check DIR [manifest]: DIR holds exactly one p<node>-480x360.png per row of images.tsv plus meta.json,
# meta.json lists exactly those PNGs and the blocks of images.tsv in its order; with "manifest", MANIFEST.sha256 also
# lists every file of DIR (as images/<file>) with its current hash.
oracle_images_check() {
	local dir="$1" rows files pngs listed line f
	rows=$(tail -n +2 "$ORACLE_IMAGES_LIST" | grep -c .) || true
	[ -f "$dir/meta.json" ] || { echo "FAIL images: no $dir/meta.json" >&2; return 1; }
	files=$(cd "$dir" && find . -type f ! -name meta.json | sed 's|^\./||' | LC_ALL=C sort)
	pngs=$(printf '%s\n' "$files" | grep -x 'p[0-9]*-480x360\.png') || true
	listed=$(jq -r '.images[].file' "$dir/meta.json" | LC_ALL=C sort)
	if [ "$files" != "$pngs" ] || [ "$(printf '%s\n' "$pngs" | grep -c .)" -ne "$rows" ]; then
		echo "FAIL images: expected $rows p<node>-480x360.png + meta.json in $dir, got: $files" >&2
		return 1
	fi
	[ "$pngs" = "$listed" ] || { echo "FAIL images: meta.json lists '$listed', $dir has '$pngs'" >&2; return 1; }
	[ "$(jq -r '.images[].block' "$dir/meta.json")" = "$(tail -n +2 "$ORACLE_IMAGES_LIST" | cut -f1)" ] \
		|| { echo "FAIL images: the blocks of meta.json differ from $ORACLE_IMAGES_LIST" >&2; return 1; }
	[ "${2:-}" = manifest ] || return 0
	for f in meta.json $pngs; do
		line="$(cd "$dir" && sha256sum -- "$f" | cut -d' ' -f1)  images/$f"
		grep -qxF "$line" "$ORACLE_FIXTURES/MANIFEST.sha256" \
			|| { echo "FAIL images: MANIFEST.sha256 does not list images/$f with its hash" >&2; return 1; }
	done
	echo "ok   images: $rows PNGs + meta.json, listed in MANIFEST.sha256"
}

# Rendered in build/ first, then tests/fixtures/oracle/images/ is rewritten from scratch. GALLIUM_DRIVER=softpipe:
# OSMesa's default llvmpipe writes 4-byte pixels into the OSMESA_RGB (3-byte) buffer ImageMaker uses, and its output
# changes from run to run and with the host's SIMD width (tools/oracle/README.md, "Reference images").
oracle_images() {
	local out="$OUT/oracle/images" commit
	oracle_image
	commit=$(git -C reference/GrappleMap rev-parse HEAD) || { echo "error: reference/GrappleMap not initialised" >&2; return 1; }
	rm -r -f "$out"
	mkdir -p "$out"
	oracle_run -e GALLIUM_DRIVER=softpipe -v "$PWD/$out:/out" -v "$PWD/$ORACLE_IMAGES_LIST:/images.tsv:ro" "$ORACLE_IMAGE" \
		grapplemap-images --db /oracle/GrappleMap.txt --list /images.tsv --out /out --versions /oracle/VERSIONS \
		--commit "$commit"
	oracle_images_check "$out" # before touching the fixtures
	rm -r -f "$ORACLE_FIXTURES/images"
	mkdir -p "$ORACLE_FIXTURES/images"
	cp "$out"/* "$ORACLE_FIXTURES/images/"
	oracle_manifest
	oracle_images_check "$ORACLE_FIXTURES/images" manifest
}

oracle_test() {
	local f name out fail=0 n=0 status expect_fail sample_args
	oracle_image
	for f in "$ORACLE_TESTDATA"/*.txt; do
		name=$(basename "$f" .txt)
		out="$OUT/oracle/test/$name"
		rm -r -f "$out"
		mkdir -p "$out"
		n=$((n + 1))
		# A DB the original rejects is expected to fail: its expected directory holds only meta.json (with errors).
		status=0
		expect_fail=0
		[ -f "$ORACLE_TESTDATA/$name/graph.ndjson" ] || expect_fail=1
		# <name>.sample.tsv next to <name>.txt (often a symlink to basic.txt): run that case with --sample.
		sample_args=()
		[ -f "$ORACLE_TESTDATA/$name.sample.tsv" ] && sample_args=(--sample "/testdata/$name.sample.tsv")
		oracle_run -v "$PWD/$ORACLE_TESTDATA:/testdata:ro" -v "$PWD/$out:/out" "$ORACLE_IMAGE" \
			grapplemap-oracle-dump "/testdata/$name.txt" /out ${sample_args[@]+"${sample_args[@]}"} 2>"$out.stderr" || status=$?
		if { [ "$status" -ne 0 ] && [ "$expect_fail" -eq 0 ]; } || { [ "$status" -eq 0 ] && [ "$expect_fail" -eq 1 ]; }; then
			echo "FAIL $name: dumper exit status $status (expected $([ "$expect_fail" -eq 1 ] && echo non-zero || echo 0))" >&2
			cat "$out.stderr" >&2
			fail=1
		elif ! diff -r "$ORACLE_TESTDATA/$name" "$out"; then
			echo "FAIL $name: output differs from $ORACLE_TESTDATA/$name/" >&2
			fail=1
		else
			echo "ok   $name"
		fi
	done
	[ "$n" -gt 0 ] || { echo "error: no $ORACLE_TESTDATA/*.txt" >&2; return 1; }
	return $fail
}

cmd_oracle() {
	case "${1:-}" in
	--full) oracle_full ;;
	--update-full-hashes) oracle_full update ;;
	--sample | "") oracle_sample ;;
	--test) oracle_test ;;
	--images) oracle_images ;;
	*) echo "usage: ./build.sh oracle [--sample]|--full|--update-full-hashes|--test|--images (default: --sample)" >&2; return 2 ;;
	esac
}

target="${1:-}"
[ $# -gt 0 ] && shift
case "$target" in
setup) cmd_setup ;;
check) cmd_check ;;
changelog-check) cmd_changelog_check "$@" ;;
fmt) cmd_fmt ;;
fmt-check) cmd_fmt_check ;;
debug) cmd_debug ;;
release) cmd_release ;;
run) cmd_run "$@" ;;
test) cmd_test ;;
test-golden) cmd_test_golden "$@" ;;
test-golden-inner) cmd_test_golden_inner "$@" ;;
bench) cmd_bench ;;
bench-render) cmd_bench_render ;;
smoke) cmd_smoke ;;
golden-measure) cmd_golden_measure "$@" ;;
golden-measure-inner) cmd_golden_measure_inner "$@" ;;
ci) cmd_ci ;;
worktree) cmd_worktree "$@" ;;
worktree-remove) cmd_worktree_remove "$@" ;;
worker-state) cmd_worker_state "$@" ;;
worker-wait) cmd_worker_wait "$@" ;;
worker-kill) cmd_worker_kill "$@" ;;
oracle) cmd_oracle "$@" ;;
*)
	echo "usage: ./build.sh {setup|check|changelog-check [dir]|fmt|fmt-check|debug|release|run|test|test-golden [--update]|golden-measure [lines|quads] [16|raylib]|bench|bench-render|ci|worktree <branch>|worktree-remove <branch>|worker-state <w-name>|worker-wait <w-name> [--for DUR]|worker-kill <w-name>|oracle [--sample]|--full|--update-full-hashes|--test|--images}"
	exit 2
	;;
esac
