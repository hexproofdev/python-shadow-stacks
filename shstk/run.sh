#!/bin/sh
# Shadow stacks and Python extensions on this machine.
#
#   [PYTHON=python3.14] run.sh ENV_NAME OUTDIR
#
# 1. A control, hijack.c, that overwrites its own return address. The host enforces shadow stacks
#    only if the control runs to "hijacked" under off and is killed under permissive and on.
# 2. Builds of one C source with setuptools, with meson-python, and with meson-python and
#    CFLAGS=-fcf-protection; the markupsafe, msgpack and greenlet wheels; greenlet from source.
# 3. Each of those imported and called once in a fresh interpreter under every setting (lib.sh
#    lists them), with and without a second thread already running. markupsafe and msgpack are
#    imported twice: their extension module directly, and the package, which falls back to
#    pure Python when the extension fails to load.
#
# PYTHON names the interpreter (default python3). It must itself be marked, or its processes
# start without a shadow stack unless the setting on forces one. Needs gcc, binutils, the
# interpreter's development headers and network access for pip. It installs packages from PyPI
# and runs their code.
#
# Writes to OUTDIR:
#   facts.txt     the host, glibc, the interpreter and its marking, the control's verdict
#   results.tsv   one row per case; the last column repeats the control's verdict
#   versions.txt  what pip installed, and the tag and writer of each installed wheel
#   build.log
#
# Exit status: 4 if a build or an install failed or an object is missing; otherwise 3 if the
# control failed, in which case no row counts; otherwise 0. 2 for bad usage or a missing tool.
set -u
[ $# -eq 2 ] || { echo "usage: run.sh ENV_NAME OUTDIR" >&2; exit 2; }
envname=$1
out=$2
here=$(cd "$(dirname "$0")" && pwd)
. "$here/lib.sh"
py=${PYTHON:-python3}
need gcc readelf ldd find sed awk grep mktemp "$py"
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
res=$out/results.tsv
facts=$out/facts.txt
log=$out/build.log
ver=$out/versions.txt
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

# The builds. Each failure is named in facts.txt, and its object reads "missing" in the rows.
V=$work/venv          # the setuptools build, the meson-python build, the wheels
C=$work/venv-cflags   # the meson-python build with CFLAGS=-fcf-protection
G=$work/venv-greenlet # greenlet from source
failed=0
fail() {
	echo "failed: $1" >>"$facts"
	failed=$((failed + 1))
}
for v in "$V" "$C" "$G"; do
	"$py" -m venv "$v" >>"$log" 2>&1 || fail "venv ${v##*/}"
	"$v/bin/python" -m pip install -q --upgrade pip >>"$log" 2>&1 || fail "pip upgrade in ${v##*/}"
done
# The sources are built from a copy, so the checkout can be read-only and stays clean.
cp -R "$here/ext-st" "$here/ext-ms" "$work/"
# The build tools go into the venvs and build isolation is off, so versions.txt names them.
"$V/bin/python" -m pip install -q --upgrade setuptools wheel meson-python ninja >>"$log" 2>&1 || fail "build tools"
"$C/bin/python" -m pip install -q meson-python ninja >>"$log" 2>&1 || fail "build tools for the CFLAGS build"
"$G/bin/python" -m pip install -q --upgrade setuptools wheel >>"$log" 2>&1 || fail "build tools for greenlet"
"$V/bin/python" -m pip install -q --no-build-isolation "$work/ext-st" >>"$log" 2>&1 || fail "setuptools build"
PATH="$V/bin:$PATH" "$V/bin/python" -m pip install -q --no-build-isolation "$work/ext-ms" >>"$log" 2>&1 || fail "meson-python build"
for w in markupsafe msgpack greenlet; do
	"$V/bin/python" -m pip install -q --only-binary :all: "$w" >>"$log" 2>&1 || fail "$w wheel"
done
PATH="$C/bin:$PATH" CFLAGS=-fcf-protection "$C/bin/python" -m pip install -q --no-build-isolation "$work/ext-ms" >>"$log" 2>&1 || fail "meson-python build with CFLAGS"
"$G/bin/python" -m pip install -q --no-cache-dir --no-build-isolation --no-binary greenlet greenlet >>"$log" 2>&1 || fail "greenlet from source"
pip_record "$V" "$C" "$G" >"$ver"

GL="greenlet.greenlet(lambda: 7).switch()"
imp interpreter "$V/bin/python" "$(readlink -f "$(command -v "$py")")" pass pass
imp setuptools-local "$V/bin/python" "$(so "$V" 'pyprobe_st*.so')" "import pyprobe_st" "pyprobe_st.f()"
imp meson-python-local "$V/bin/python" "$(so "$V" 'pyprobe_ms*.so')" "import pyprobe_ms" "pyprobe_ms.f()"
imp meson-python-local+CFLAGS "$C/bin/python" "$(so "$C" 'pyprobe_ms*.so')" "import pyprobe_ms" "pyprobe_ms.f()"
imp markupsafe-wheel "$V/bin/python" "$(so "$V" '_speedups*.so')" "from markupsafe import _speedups" "import markupsafe; markupsafe.escape('<')"
imp msgpack-wheel "$V/bin/python" "$(so "$V" '_cmsgpack*.so')" "from msgpack import _cmsgpack" "import msgpack; msgpack.packb(1)"
# The same two wheels, imported as the package (see the header).
imp markupsafe-package "$V/bin/python" "$(so "$V" '_speedups*.so')" "import markupsafe" "markupsafe.escape('<')" markupsafe._speedups
imp msgpack-package "$V/bin/python" "$(so "$V" '_cmsgpack*.so')" "import msgpack" "msgpack.packb(1)" msgpack._cmsgpack
imp greenlet-wheel "$V/bin/python" "$(so "$V" '_greenlet*.so')" "import greenlet" "$GL"
imp greenlet-source "$G/bin/python" "$(so "$G" '_greenlet*.so')" "import greenlet" "$GL"

coverage 10
finish "$failed" "$COVERED"
