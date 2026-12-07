#!/bin/sh
# Fedora's own RPM-built Python extensions under each setting.
#
#   pkgs.sh ENV_NAME OUTDIR
#
# Installs seven packages with dnf, runs the same control as run.sh, then imports and calls each
# module once under every setting (lib.sh lists them), with and without a second thread running.
# The interpreter is always /usr/bin/python3, the one the packages are built for; PYTHON is not
# read. If that interpreter or a library it links is unmarked, its processes start without a
# shadow stack, and only the rows under "on" test anything: the outcome of the others reads
# ok-no-shstk, and pkgs-facts.txt says interpreter_marked=no.
#
# Writes to OUTDIR:
#   pkgs-facts.txt  the host, glibc, the interpreter and its marking, the package versions, the
#                   control's verdict
#   pkgs.tsv        one row per case; "objects" counts the ELF objects of the module's package
#                   directory (for the interpreter: its binary and the libraries it links) and
#                   "objects_marked" those that are marked; the last column repeats the control's
#                   verdict
#   pkgs.log
#
# Exit status as run.sh: 4 if dnf failed or a module is missing; otherwise 3 if the control
# failed; otherwise 0.
set -u
[ $# -eq 2 ] || { echo "usage: pkgs.sh ENV_NAME OUTDIR" >&2; exit 2; }
envname=$1
out=$2
here=$(cd "$(dirname "$0")" && pwd)
. "$here/lib.sh"
py=/usr/bin/python3
need dnf rpm gcc readelf ldd find sed awk grep mktemp od
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
res=$out/pkgs.tsv
facts=$out/pkgs-facts.txt
log=$out/pkgs.log
PYERR=$work/stderr
: >"$log"

PKGS="python3-greenlet python3-cryptography python3-pydantic-core python3-numpy python3-markupsafe python3-msgpack python3-orjson"
failed=0
# shellcheck disable=SC2086 # PKGS is a list of words
dnf -y -q install python3 $PKGS >>"$log" 2>&1 || failed=1
need "$py"
{
	echo "env=$envname"
	clean_env
	host_facts "$work"
	py_facts "$py"
	for p in $PKGS; do echo "rpm=$(rpm -q "$p" 2>&1)"; done
	[ "$failed" -eq 0 ] || echo "failed: dnf install"
} >"$facts"

control "$work" "$here" "$log"
control_verdict >>"$facts"

printf 'env\tmodule\tobjects\tobjects_marked\tsetting\tthreads\trc\toutcome\tfeatures_before_after\tstderr_bytes\tcontrol\n' >"$res"
elf() { [ "$(head -c 4 "$1" | od -An -c | tr -d ' \n')" = '177ELF' ]; }
cases() { # NAME OBJECTS MARKED IMPORT CALL
	for s in $SETTINGS; do
		for th in 0 1; do
			pyrun "$s" "$py" "$th" "$4" "$5"
			printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$envname" "$1" "$2" "$3" "$s" "$th" "$RC" "$OC" "$FEATS" "$ERRB" "$CONTROL" >>"$res"
		done
	done
}
mod() { # MODULE IMPORT CALL
	dir=$("$py" -c "import importlib.util, os; s = importlib.util.find_spec('$1'); print(os.path.dirname(s.origin) if s and s.origin else '')" 2>/dev/null)
	n=0
	m=0
	if [ -n "$dir" ]; then
		for f in $(find "$dir" -name '*.so*' -type f | sort); do
			elf "$f" || continue
			n=$((n + 1))
			[ "$(marked "$f")" = yes ] && m=$((m + 1))
		done
	fi
	cases "$1" "$n" "$m" "$2" "$3"
}
n=0
m=0
for f in $PY_FILES; do
	n=$((n + 1))
	[ "$(marked "$f")" = yes ] && m=$((m + 1))
done
cases interpreter "$n" "$m" pass pass
mod greenlet "import greenlet" "greenlet.greenlet(lambda: 7).switch()"
mod cryptography "from cryptography.hazmat.primitives import hashes" "h = hashes.Hash(hashes.SHA256()); h.update(b'x'); h.finalize()"
mod pydantic_core "import pydantic_core" "pydantic_core.SchemaValidator({'type': 'int'}).validate_python(3)"
mod numpy "import numpy" "numpy.arange(9).reshape(3, 3).dot(numpy.ones(3))"
mod markupsafe "from markupsafe import _speedups" "import markupsafe; markupsafe.escape('<')"
mod msgpack "from msgpack import _cmsgpack" "import msgpack; msgpack.packb(1)"
mod orjson "import orjson" "orjson.dumps({'a': 1})"

want=$((8 * $(echo $SETTINGS | wc -w) * 2))
got=$(awk -F '\t' 'NR > 1 && !seen[$2, $5, $6]++' "$res" | wc -l | tr -d ' ')
missing=$(awk -F '\t' 'NR > 1 && ($3 == 0 || $8 == "not-installed") { print $2 }' "$res" | sort -u | tr '\n' ' ')
none=$(awk -F '\t' 'NR > 1 && $8 == "ok-no-shstk"' "$res" | wc -l | tr -d ' ')
echo "cases=$got expected=$want modules_missing=${missing:-none} ok_no_shstk_rows=$none" >>"$facts"
COVERED=no
if [ "$got" -eq "$want" ] && [ -z "$missing" ]; then COVERED=yes; fi
finish "$failed" "$COVERED"
