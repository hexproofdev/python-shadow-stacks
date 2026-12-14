# Shared by run.sh, pkgs.sh and rust.sh, which source it.

need() {
	for _c in "$@"; do
		command -v "$_c" >/dev/null 2>&1 || { echo "missing tool: $_c" >&2; exit 2; }
	done
}

# marked FILE: yes or no for the SHSTK property; missing if there is no such file; unreadable if
# readelf could not read it. readelf exits 0 on a damaged file and says "readelf: Error".
marked() {
	if [ -z "$1" ] || [ ! -f "$1" ]; then echo missing; return; fi
	_n=$(readelf -n "$1" 2>&1) || { echo unreadable; return; }
	case $_n in *'readelf: Error'*) echo unreadable; return ;; esac
	if printf '%s\n' "$_n" | grep -q 'x86 feature:.*SHSTK'; then echo yes; else echo no; fi
}

# The settings. "unset" leaves GLIBC_TUNABLES unset, which is the distribution's own behaviour.
# off, permissive and on set glibc.cpu.x86_shstk and also glibc.cpu.hwcaps=SHSTK. "hwcaps-only"
# sets glibc.cpu.hwcaps=SHSTK alone, which leaves the mode at the default glibc was built with.
# "on-no-hwcaps" sets glibc.cpu.x86_shstk=on alone; only the control runs under it, to show
# whether this glibc needs the hwcaps part.
SETTINGS="unset off permissive on hwcaps-only"
tunables() {
	case $1 in
	unset) echo "" ;;
	hwcaps-only) echo "glibc.cpu.hwcaps=SHSTK" ;;
	on-no-hwcaps) echo "glibc.cpu.x86_shstk=on" ;;
	*) echo "glibc.cpu.hwcaps=SHSTK:glibc.cpu.x86_shstk=$1" ;;
	esac
}
runwith() { # SETTING COMMAND...
	_rw=$1
	shift
	if [ "$_rw" = unset ]; then env -u GLIBC_TUNABLES "$@"; else GLIBC_TUNABLES=$(tunables "$_rw") "$@"; fi
}

# clean_env: a build here must see no compiler flags but the ones its script names, so the
# caller's are unset, and named in the facts. MSGPACK_PUREPYTHON is unset for the same reason:
# it makes msgpack skip its extension, which a msgpack-package row would read as a fallback.
# Variables that change what is loaded or installed are left alone and named. Names only: a
# value can hold a credential.
clean_env() {
	for _v in CFLAGS CXXFLAGS CPPFLAGS LDFLAGS CC CXX RUSTFLAGS CARGO_ENCODED_RUSTFLAGS MSGPACK_PUREPYTHON; do
		if env | grep -q "^$_v="; then
			echo "env_unset=$_v"
			unset "$_v"
		fi
	done
	env | sed -n -E 's/^(LD_PRELOAD|LD_LIBRARY_PATH|GLIBC_TUNABLES|PIP_[A-Z_]+|PYTHON[A-Z]+|CARGO_[A-Z_]+|RUSTUP_[A-Z_]+)=.*/env_set=\1/p'
}

# host_facts WORK
host_facts() {
	echo "cpu=$(sed -n 's/^model name[[:space:]]*: //p' /proc/cpuinfo | head -n 1)"
	echo "cpu_family_model=$(awk -F ': ' '/^cpu family/ { f = $2 } /^model[[:space:]]*:/ { print f "/" $2; exit }' /proc/cpuinfo)"
	if grep -qw user_shstk /proc/cpuinfo; then echo "user_shstk=yes"; else echo "user_shstk=no"; fi
	echo "kernel=$(uname -r)"
	echo "os=$(. /etc/os-release && echo "$PRETTY_NAME")"
	if _g=$(rpm -q glibc 2>/dev/null); then echo "glibc=$_g"; else echo "glibc=$(dpkg-query -W -f '${Package} ${Version}' libc6 2>/dev/null)"; fi
	_r=$(dnf -q repoquery --installed --qf '%{from_repo}\n' glibc 2>/dev/null | head -n 1)
	if [ -n "$_r" ]; then echo "glibc_from_repo=$_r"; fi
	echo "gcc=$(gcc --version | head -n 1)"
	echo "readelf=$(readelf --version | head -n 1)"
	# What each compiler does when given no flag, and the flags the distribution's RPM builds add.
	echo 'int f(void) { return 0; }' >"$1/bare.c"
	for _c in gcc clang; do
		command -v "$_c" >/dev/null 2>&1 || continue
		rm -f "$1/bare.o"
		"$_c" -c -o "$1/bare.o" "$1/bare.c" 2>/dev/null
		echo "bare_compile_marked=$_c $(marked "$1/bare.o")"
	done
	if [ -f /usr/lib/rpm/redhat/macros ]; then echo "rpm_build_cflags=$(rpm -E '%{?build_cflags}' 2>/dev/null)"; fi
	grep -E '^Seccomp' /proc/self/status
	if [ -n "${ImageOS:-}" ]; then echo "runner_image=$ImageOS ${ImageVersion:-}"; fi
	if [ -n "${GITHUB_RUN_ID:-}" ]; then echo "github_run=${GITHUB_REPOSITORY:-} $GITHUB_RUN_ID ${GITHUB_SHA:-}"; fi
	echo "measured_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}

# py_facts PYTHON: the interpreter, the marking of its binary and of each library it links, and
# the compiler flags it recorded for extension builds. glibc gives a process a shadow stack only
# if the program and every library it links are marked (the loader is listed and does not
# count: glibc does not check its own). Sets PY_MARKED to yes or no and PY_FILES to those files.
py_facts() {
	_pb=$(readlink -f "$(command -v "$1")")
	echo "python=$("$_pb" -VV 2>&1 | tr '\n' ' ')"
	PY_MARKED=$(marked "$_pb")
	PY_FILES=$_pb
	echo "python_binary=$_pb marked=$PY_MARKED"
	for _l in $(ldd "$_pb" | awk '/=>/ { print $3 }'); do
		_lm=$(marked "$_l")
		echo "python_needs=$_l marked=$_lm"
		PY_FILES="$PY_FILES $_l"
		[ "$_lm" = yes ] || PY_MARKED=no
	done
	# ldd prints the loader and anything in LD_PRELOAD without an arrow. A preloaded library
	# counts like a linked one.
	for _l in $(ldd "$_pb" | awk '!/=>/ && $1 ~ /^\// { print $1 }'); do
		_lm=$(marked "$_l")
		case ${_l##*/} in
		ld-linux*) echo "python_loader=$_l marked=$_lm" ;;
		*)
			echo "python_preloaded=$_l marked=$_lm"
			PY_FILES="$PY_FILES $_l"
			[ "$_lm" = yes ] || PY_MARKED=no
			;;
		esac
	done
	# The whole of CFLAGS as sysconfig gives it: CPython's own flags, then the distribution's.
	echo "sysconfig_CFLAGS=$("$_pb" -c "import sysconfig; print(sysconfig.get_config_var('CFLAGS'))" 2>&1)"
	if [ "$PY_MARKED" = yes ]; then
		echo "interpreter_marked=yes"
	else
		PY_MARKED=no
		echo "interpreter_marked=no: its processes start without a shadow stack unless a setting forces one; a row that reads ok-no-shstk or ok-no-shstk-fallback tested nothing"
	fi
}

# control WORK SRCDIR LOG: build hijack.c and run it under each setting. One line per setting goes
# to WORK/control.tsv: setting, marked, rc, outcome, features. The outcome is "hijacked" (exit 0
# and the word printed), "blocked" (SIGSEGV, exit 139, with shstk in x86_Thread_features and the
# word not printed) or "other". Sets:
#   CONTROL        valid when the binary is marked, off is hijacked and permissive and on are
#                  both blocked; otherwise invalid
#   CONTROL_WHY    the outcomes
#   CONTROL_CAUSE  for an invalid control, what failed
#   CONTROL_BUILT  no if hijack.c did not compile
#   CONTROL_HWCAPS yes if on is blocked and on-no-hwcaps is hijacked, no if both are blocked,
#                  otherwise unknown
control() {
	CONTROL=invalid
	CONTROL_BUILT=no
	CONTROL_HWCAPS=unknown
	CONTROL_WHY="hijack.c did not build"
	CONTROL_CAUSE="the control did not build, see the log"
	: >"$1/control.tsv"
	gcc -O0 -fno-omit-frame-pointer -fcf-protection=full -o "$1/hijack" "$2/hijack.c" >>"$3" 2>&1 || return 0
	CONTROL_BUILT=yes
	_cm=$(marked "$1/hijack")
	CONTROL_WHY="marked=$_cm"
	_c_off=other
	_c_perm=other
	_c_on=other
	_c_onh=other
	for _cs in $SETTINGS on-no-hwcaps; do
		_co=$(runwith "$_cs" "$1/hijack" 2>&1)
		_crc=$?
		_cf=$(printf '%s\n' "$_co" | sed -n 's/^x86_Thread_features:[[:space:]]*//p' | head -n 1)
		_coc=other
		case $_co in
		*hijacked*) [ "$_crc" -eq 0 ] && _coc=hijacked ;;
		*) if [ "$_crc" -eq 139 ]; then case $_cf in *shstk*) _coc=blocked ;; esac; fi ;;
		esac
		printf '%s\t%s\t%s\t%s\t%s\n' "$_cs" "$_cm" "$_crc" "$_coc" "${_cf:-none}" >>"$1/control.tsv"
		case $_cs in
		off) _c_off=$_coc ;;
		permissive) _c_perm=$_coc ;;
		on) _c_on=$_coc ;;
		on-no-hwcaps) _c_onh=$_coc ;;
		esac
		CONTROL_WHY="$CONTROL_WHY $_cs=$_coc"
	done
	if [ "$_cm" != yes ]; then
		CONTROL_CAUSE="the control binary does not carry the marking, so it shows nothing about this host"
	elif [ "$_c_off" != hijacked ]; then
		CONTROL_CAUSE="the control did not run to hijacked under off, so it shows nothing about this host"
	elif [ "$_c_perm" = blocked ] && [ "$_c_on" = blocked ]; then
		CONTROL=valid
		CONTROL_CAUSE=
	else
		CONTROL_CAUSE="this host does not enforce a shadow stack"
	fi
	if [ "$_c_on" = blocked ]; then
		case $_c_onh in
		hijacked) CONTROL_HWCAPS=yes ;;
		blocked) CONTROL_HWCAPS=no ;;
		esac
	fi
	return 0
}

# control_verdict: the control's lines for the facts file.
control_verdict() {
	if [ "$CONTROL" = valid ]; then
		echo "control=valid ($CONTROL_WHY): the rows count"
	else
		echo "control=invalid ($CONTROL_WHY): $CONTROL_CAUSE; no row counts"
	fi
	echo "on_needs_hwcaps=$CONTROL_HWCAPS"
}

FEATDEF="def feat():
    for l in open('/proc/self/status'):
        if l.startswith('x86_Thread_features:'):
            return l.split(':', 1)[1].strip() or 'none'
    return 'absent'"
# The second thread waits on an event nobody sets, so it is alive at the import and at the call.
THREAD="import threading; threading.Thread(target=threading.Event().wait, daemon=True).start()"

# pyrun SETTING PYTHON THREADS IMPORT CALL [EXTENSION]: run one case in a fresh interpreter: with
# THREADS=1 a second thread is started first, then IMPORT, then CALL. EXTENSION, if given, is the
# dotted name of the extension module the package should have loaded; the case then also reports
# whether that extension is in sys.modules after the call. Needs PYERR, a scratch file. Sets:
#   RC     the exit status
#   FEATS  the shadow-stack state before the import and after the call, or "-" if not reached
#   ERRB   bytes written to stderr
#   OC     the outcome:
#          ok                   exit 0, with a shadow stack before the import and after the call
#          ok-shstk-off         exit 0, with a shadow stack before the import and none after the
#                               call: glibc switched it off
#          ok-no-shstk          exit 0, with no shadow stack before the import
#          any of those three with -fallback appended
#                               exit 0 and EXTENSION was not loaded: the package fell back to
#                               its pure-Python code instead
#          extension-unread     exit 0, EXTENSION given, and the case printed no answer for it
#          SIGSEGV at start     exit 139 before the interpreter ran the case
#          SIGSEGV at import    exit 139 before the import returned
#          SIGSEGV at call      exit 139 after the import returned
#          SIGSEGV at exit      exit 139 after the call returned
#          not-installed        ModuleNotFoundError
#          otherwise the last line naming an Error with directories removed, or rc=N
pyrun() {
	_pre=pass
	[ "$3" = 1 ] && _pre=$THREAD
	_ext=pass
	[ -n "${6:-}" ] && _ext="import sys; print('LOADED=' + ('yes' if '$6' in sys.modules else 'no'), flush=True)"
	_po=$(runwith "$1" "$2" -c "
$FEATDEF
print('BEFORE=' + feat(), flush=True)
$_pre
$4
print('IMPORTED=' + feat(), flush=True)
$5
print('AFTER=' + feat(), flush=True)
$_ext
" 2>"$PYERR")
	RC=$?
	ERRB=$(wc -c <"$PYERR" | tr -d ' ')
	_fb=$(printf '%s\n' "$_po" | sed -n 's/^BEFORE=//p' | head -n 1)
	_fi=$(printf '%s\n' "$_po" | sed -n 's/^IMPORTED=//p' | head -n 1)
	_fa=$(printf '%s\n' "$_po" | sed -n 's/^AFTER=//p' | head -n 1)
	FEATS="${_fb:--}>${_fa:--}"
	if [ "$RC" -eq 0 ]; then
		case $_fb in
		*shstk*) case $_fa in *shstk*) OC=ok ;; *) OC=ok-shstk-off ;; esac ;;
		*) OC=ok-no-shstk ;;
		esac
		if [ -n "${6:-}" ]; then
			case $(printf '%s\n' "$_po" | sed -n 's/^LOADED=//p' | head -n 1) in
			yes) ;;
			no) OC=$OC-fallback ;;
			*) OC=extension-unread ;;
			esac
		fi
	elif [ "$RC" -eq 139 ]; then
		if [ -z "$_fb" ]; then
			OC="SIGSEGV at start"
		elif [ -z "$_fi" ]; then
			OC="SIGSEGV at import"
		elif [ -z "$_fa" ]; then
			OC="SIGSEGV at call"
		else
			OC="SIGSEGV at exit"
		fi
	elif grep -q 'ModuleNotFoundError' "$PYERR"; then
		OC=not-installed
	elif grep -q 'Error' "$PYERR"; then
		OC=$(grep 'Error' "$PYERR" | tail -n 1 | sed 's|/[^ ]*/||g' | tr '\t' ' ' | cut -c 1-200)
	else
		OC="rc=$RC"
	fi
}

# pip_record VENV...: what pip installed in each venv, and the writer and tags of each installed
# wheel. The scratch directory reads WORK.
pip_record() {
	for _v in "$@"; do
		echo "== ${_v##*/}"
		PIP_NO_CACHE_DIR=1 "$_v/bin/python" -m pip --version 2>&1
		PIP_NO_CACHE_DIR=1 "$_v/bin/python" -m pip list --format=freeze 2>&1
		find "$_v" -path '*.dist-info/WHEEL' ! -path '*/_vendor/*' | sort | while IFS= read -r _f; do
			_d=${_f%/WHEEL}
			echo "wheel ${_d##*/}: $(sed -n 's/^Generator: //p; s/^Tag: //p' "$_f" | tr '\n' ' ')"
		done
	done | sed "s|$work|WORK|g"
}

# The rows of run.sh and rust.sh. They need envname, res, work and CONTROL.
start_rows() {
	printf 'env\ttest\tobject\tshstk_marked\tsetting\tthreads\trc\toutcome\tfeatures_before_after\tstderr_bytes\tcontrol\n' >"$res"
	while IFS="$(printf '\t')" read -r _s _m _rc _oc _f; do
		row control hijack "$_m" "$_s" 0 "$_rc" "$_oc" "$_f" -
	done <"$work/control.tsv"
}
row() { printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$envname" "$@" "$CONTROL" >>"$res"; }
so() { find "$1" -name "$2" -type f 2>/dev/null | sort | head -n 1; }
imp() { # NAME PYTHON OBJECT IMPORT CALL [EXTENSION]
	_im=$(marked "$3")
	for _is in $SETTINGS; do
		for _it in 0 1; do
			pyrun "$_is" "$2" "$_it" "$4" "$5" "${6:-}"
			row import "$1" "$_im" "$_is" "$_it" "$RC" "$OC" "$FEATS" "$ERRB"
		done
	done
}
# coverage OBJECTS: the cases run against the cases expected, into the facts. Sets COVERED to
# yes when every object has one row under every setting with and without a thread, and none of
# the objects is missing.
coverage() {
	_want=$(($1 * $(echo $SETTINGS | wc -w) * 2))
	_got=$(awk -F '\t' '$2 == "import" && !seen[$3, $5, $6]++' "$res" | wc -l | tr -d ' ')
	_miss=$(awk -F '\t' '$2 == "import" && ($4 == "missing" || $4 == "unreadable") { print $3 }' "$res" | sort -u | tr '\n' ' ')
	_none=$(awk -F '\t' '$2 == "import" && ($8 == "ok-no-shstk" || $8 == "ok-no-shstk-fallback")' "$res" | wc -l | tr -d ' ')
	echo "cases=$_got expected=$_want objects_missing=${_miss:-none} ok_no_shstk_rows=$_none" >>"$facts"
	COVERED=no
	if [ "$_got" -eq "$_want" ] && [ -z "$_miss" ]; then COVERED=yes; fi
}

# finish FAILED COVERED: print the outputs and exit. 4 if a build or an install failed, a case is
# missing or the control did not build; otherwise 3 if the control failed; otherwise 0.
finish() {
	if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
		{
			echo "### $envname: ${res##*/}"
			echo '```'
			cat "$facts"
			echo '```'
			awk -F '\t' '{ gsub(/\|/, "\\|") }
				NR == 1 { h = "|"; s = "|"; for (i = 2; i <= NF; i++) { h = h " " $i " |"; s = s "---|" } print h; print s; next }
				{ r = "|"; for (i = 2; i <= NF; i++) r = r " " $i " |"; print r }' "$res"
		} >>"$GITHUB_STEP_SUMMARY"
	fi
	cat "$facts"
	column -t -s "$(printf '\t')" "$res" 2>/dev/null || cat "$res"
	if [ "$1" -ne 0 ] || [ "$2" != yes ] || [ "$CONTROL_BUILT" != yes ]; then exit 4; fi
	[ "$CONTROL" = valid ] || exit 3
	exit 0
}
