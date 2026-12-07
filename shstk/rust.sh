#!/bin/sh
# One Rust extension, built twice: with the distribution's rustc and with upstream's stable rustc.
#
#   [PYTHON=python3.14] rust.sh ENV_NAME OUTDIR
#
# ext-rs is a PyO3 module with one function, built by maturin with the crate versions of its
# Cargo.lock. It is the Rust counterpart of run.sh's setuptools and meson-python pair: the same
# source, and the marking is whatever each toolchain does when no flag is given.
#   maturin-distro-rustc    built with /usr/bin/rustc and /usr/bin/cargo
#   maturin-upstream-rustc  built with the stable toolchain that rustup installs
# Runs the same control as run.sh, then imports and calls each build once under every setting
# (lib.sh lists them), with and without a second thread already running.
#
# rustup-init is downloaded from static.rust-lang.org, checked against the sha256 published next
# to it, and installs into a scratch directory that is removed at exit; nothing is written to the
# home directory. Needs the distribution's rust and cargo packages, gcc, binutils, curl, the
# interpreter's development headers and network access for pip, cargo and rustup.
#
# Writes to OUTDIR:
#   rust-facts.txt     the host, glibc, the interpreter, both toolchains, the control's verdict
#   rust.tsv           one row per case, in the columns of results.tsv
#   rust-versions.txt  what pip installed and the crate versions of Cargo.lock
#   rust.log
#
# Exit status as run.sh: 4 if a build or an install failed; otherwise 3 if the control failed;
# otherwise 0.
set -u
[ $# -eq 2 ] || { echo "usage: rust.sh ENV_NAME OUTDIR" >&2; exit 2; }
envname=$1
out=$2
here=$(cd "$(dirname "$0")" && pwd)
. "$here/lib.sh"
py=${PYTHON:-python3}
need gcc readelf ldd find sed awk grep mktemp curl sha256sum /usr/bin/rustc /usr/bin/cargo "$py"
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
res=$out/rust.tsv
facts=$out/rust-facts.txt
log=$out/rust.log
ver=$out/rust-versions.txt
PYERR=$work/stderr
: >"$log"

{
	echo "env=$envname"
	clean_env
	host_facts "$work"
	py_facts "$py"
} >"$facts"

control "$work" "$here" "$log"
control_verdict >>"$facts"
start_rows

failed=0
fail() {
	echo "failed: $1" >>"$facts"
	failed=$((failed + 1))
}

# Upstream's stable toolchain, in $work. The builds use its own bin directory, not rustup's
# proxies, so they need no rustup environment.
UP=$work/upstream
TC=$UP/rustup/toolchains/stable-x86_64-unknown-linux-gnu
base=https://static.rust-lang.org/rustup/dist/x86_64-unknown-linux-gnu
mkdir -p "$UP"
if curl -sfL --retry 3 -o "$UP/rustup-init" "$base/rustup-init" &&
	curl -sfL --retry 3 -o "$UP/rustup-init.sha256" "$base/rustup-init.sha256"; then
	want=$(cut -d ' ' -f 1 "$UP/rustup-init.sha256")
	have=$(sha256sum "$UP/rustup-init" | cut -d ' ' -f 1)
	echo "rustup_init_sha256=$have" >>"$facts"
	if [ -n "$want" ] && [ "$want" = "$have" ]; then
		chmod +x "$UP/rustup-init"
		RUSTUP_HOME=$UP/rustup CARGO_HOME=$UP/cargo "$UP/rustup-init" -y -q --no-modify-path --profile minimal --default-toolchain stable >>"$log" 2>&1 || fail "rustup install"
	else
		fail "rustup-init does not match its published sha256"
	fi
else
	fail "rustup-init download"
fi

toolchain() { # LABEL RUSTC CARGO
	echo "$1_rustc=$("$2" -V 2>&1)"
	echo "$1_rustc_host=$("$2" -vV 2>&1 | sed -n 's/^host: //p')"
	echo "$1_cargo=$("$3" -V 2>&1)"
}
{
	toolchain distro /usr/bin/rustc /usr/bin/cargo
	if _p=$(rpm -qf /usr/bin/rustc 2>/dev/null); then echo "distro_rustc_package=$_p"; else echo "distro_rustc_package=$(dpkg -S /usr/bin/rustc 2>/dev/null)"; fi
	toolchain upstream "$TC/bin/rustc" "$TC/bin/cargo"
} >>"$facts"

# One venv and one copy of the source for each build. maturin goes into the venvs and build
# isolation is off, so rust-versions.txt names it. --locked keeps the crates of Cargo.lock.
D=$work/venv-distro-rustc
U=$work/venv-upstream-rustc
for v in "$D" "$U"; do
	"$py" -m venv "$v" >>"$log" 2>&1 || fail "venv ${v##*/}"
	"$v/bin/python" -m pip install -q --upgrade pip >>"$log" 2>&1 || fail "pip upgrade in ${v##*/}"
	"$v/bin/python" -m pip install -q maturin >>"$log" 2>&1 || fail "maturin in ${v##*/}"
done
cp -R "$here/ext-rs" "$work/rs-distro"
cp -R "$here/ext-rs" "$work/rs-upstream"
MATURIN_PEP517_ARGS=--locked
export MATURIN_PEP517_ARGS
PATH="$D/bin:/usr/bin:$PATH" CARGO_HOME=$work/cargo-distro \
	"$D/bin/python" -m pip install -q --no-build-isolation "$work/rs-distro" >>"$log" 2>&1 || fail "build with the distribution's rustc"
PATH="$U/bin:$TC/bin:$PATH" CARGO_HOME=$UP/cargo \
	"$U/bin/python" -m pip install -q --no-build-isolation "$work/rs-upstream" >>"$log" 2>&1 || fail "build with upstream's rustc"
{
	pip_record "$D" "$U"
	echo "== Cargo.lock"
	awk '$1 == "name" { n = $3 } $1 == "version" && n != "" { print n " " $3; n = "" }' "$here/ext-rs/Cargo.lock" | tr -d '"'
} >"$ver"

imp maturin-distro-rustc "$D/bin/python" "$(so "$D" 'pyprobe_rs*.so')" "import pyprobe_rs" "pyprobe_rs.f()"
imp maturin-upstream-rustc "$U/bin/python" "$(so "$U" 'pyprobe_rs*.so')" "import pyprobe_rs" "pyprobe_rs.f()"

coverage 2
finish "$failed" "$COVERED"
