#!/bin/sh
# Can a shared library built in this image carry the SHSTK marking? Run it inside a manylinux
# image:
#
#   podman run --rm -v "$PWD/manylinux:/k:ro,z" quay.io/pypa/manylinux2014_x86_64 sh /k/link.sh
#
# Prints the image's identity and the marking of the four startup files the linker adds to every
# shared library, then builds one library five ways and prints the marking of each:
#   1. compiled with -fcf-protection. -z cet-report=warning makes the linker name every input
#      that lacks the marking.
#   2. compiled with -fcf-protection and linked with -z ibt -z shstk
#   3. compiled with -fcf-protection=none and linked with -z ibt -z shstk: the linker marks what
#      it is told to mark, whatever the code is
#   4. no flag on the command line, and a gcc spec file that adds -fcf-protection to every
#      compilation
#   5. the same, with a spec file that also passes -z ibt -z shstk to the linker
#
# Exits 1 if a startup file is missing or a build failed.
set -u
w=$(mktemp -d)
trap 'rm -rf "$w"' EXIT
cd "$w" || exit 1
bad=0
note() { # LABEL FILE
	if [ ! -f "$2" ]; then
		_n=missing
	elif _n=$(readelf -n "$2" 2>&1); then
		# readelf exits 0 on a damaged file and says "readelf: Error".
		case $_n in
		*'readelf: Error'*) _n=unreadable ;;
		*) _n=$(printf '%s\n' "$_n" | grep -o 'x86 feature:.*' || echo "no x86 feature note") ;;
		esac
	else
		_n=unreadable
	fi
	case $_n in missing | unreadable) bad=1 ;; esac
	echo "$1: $_n"
}
build() { # LABEL OUTPUT FLAGS...
	_l=$1 _o=$2
	shift 2
	gcc -O2 -fPIC -shared "$@" -o "$_o" t.c 2>&1 | sed 's/^/  /'
	note "$_l" "$_o"
}
echo 'int f(int x) { return x + 1; }' >t.c
echo "image: $(. /etc/os-release && echo "$PRETTY_NAME") ${AUDITWHEEL_PLAT:-}"
gcc --version | head -n 1
ld --version | head -n 1
for o in crti.o crtn.o crtbeginS.o crtendS.o; do
	f=$(gcc -print-file-name=$o)
	note "$f" "$f"
done
build "built with -fcf-protection" a.so -fcf-protection -Wl,-z,cet-report=warning
build "built with -fcf-protection, linked with -z ibt -z shstk" b.so -fcf-protection -Wl,-z,ibt -Wl,-z,shstk
build "built with -fcf-protection=none, linked with -z ibt -z shstk" c.so -fcf-protection=none -Wl,-z,ibt -Wl,-z,shstk
# A spec file changes what gcc does when no flag is given. The first adds the compile flag
# unless the command line has one; the second also adds the two linker options.
printf '*cc1_options:\n+ %%{!fcf-protection*:-fcf-protection=full}\n\n' >compile.specs
{ cat compile.specs; printf '*link:\n+ -z ibt -z shstk\n\n'; } >compile-link.specs
build "built with no flag and a spec file that adds -fcf-protection" d.so -specs=compile.specs
build "built with no flag and a spec file that adds -fcf-protection and -z ibt -z shstk" e.so -specs=compile-link.specs
exit "$bad"
