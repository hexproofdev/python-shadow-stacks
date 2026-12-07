#!/bin/sh
# one.sh RANK PROJECT DATADIR: read one wheel of the project's newest release and write one line
# per ELF object to DATADIR/obj/RANK.tsv and one wheel line to DATADIR/whl/RANK.tsv.
#
# The wheel is a manylinux x86_64 one: cp313 if there is one, then abi3, then the highest other
# cp3XY-cp3XY, then py3-none (free-threaded tags are never taken). Several files can match the
# same tag, such as a manylinux2014 and a manylinux_2_28 build: for cp313, abi3 and py3-none the
# first in the order of PyPI's JSON is read, for the highest other CPython version the last.
# PyPI does not document that order.
#
# Object line: rank, project, path, shstk, canary, fortify, relro, now, .comment strings. The
# marks are readelf lower bounds: shstk = the SHSTK property, canary = imports __stack_chk_fail,
# fortify = imports a __*_chk function, relro = GNU_RELRO segment, now = BIND_NOW or FLAGS_1 NOW.
# Each mark is 1 or 0; all five are "-" if readelf could not read the object.
#
# Wheel line: rank, project, status, file name, size, Generator, sha256, upload time. The status
# is one of:
#   read                   the wheel was read
#   no-linux-binary-wheel  the newest release has no manylinux x86_64 wheel with one of the tags
#                          above: a pure-Python project, one built for other platforms only, or
#                          one with a source distribution only
#   skipped-size           the wheel is over 300 MB
#   json-failed            PyPI's JSON could not be fetched or has no list of files
#   download-failed        the download failed or its sha256 differs from the one PyPI lists
#   unzip-failed
set -u
rank=$1 p=$2 data=$3
MAX=300000000
warned() { case $1 in *'readelf: Warning'*) return 0 ;; esac; return 1; }
wl=$data/whl/$rank.tsv
j=$(curl -sfL --retry 3 "https://pypi.org/pypi/$p/json") || { printf '%s\t%s\tjson-failed\t-\t-\n' "$rank" "$p" >"$wl"; exit 0; }
sel=$(printf '%s' "$j" | jq -r '[.urls[] | select(.packagetype=="bdist_wheel") | select(.filename|test("manylinux[^.]*x86_64")) ]
	| (map(select(.filename|test("-cp313-cp313-"))) + map(select(.filename|test("-abi3-")))
	   + (map(select(.filename|test("-cp3[0-9]+-cp3[0-9]+-"))) | sort_by(.filename|capture("-cp3(?<v>[0-9]+)-").v|tonumber) | reverse)
	   + map(select(.filename|test("py3-none-")))) | first // empty | "\(.url)\t\(.filename)\t\(.size)\t\(.digests.sha256)\t\(.upload_time_iso_8601)"' 2>/dev/null) ||
	{ printf '%s\t%s\tjson-failed\t-\t-\n' "$rank" "$p" >"$wl"; exit 0; }
if [ -z "$sel" ]; then printf '%s\t%s\tno-linux-binary-wheel\t-\t-\n' "$rank" "$p" >"$wl"; exit 0; fi
url=$(printf '%s' "$sel" | cut -f1); fn=$(printf '%s' "$sel" | cut -f2); sz=$(printf '%s' "$sel" | cut -f3)
sha=$(printf '%s' "$sel" | cut -f4); up=$(printf '%s' "$sel" | cut -f5)
if [ "$sz" -gt "$MAX" ]; then printf '%s\t%s\tskipped-size\t%s\t%s\n' "$rank" "$p" "$fn" "$sz" >"$wl"; exit 0; fi
w=$data/w/$rank; rm -rf "$w"; mkdir -p "$w"
if ! curl -sfL --retry 3 -o "$w/x.whl" "$url" || [ "$(sha256sum "$w/x.whl" | cut -d ' ' -f 1)" != "$sha" ]; then
	printf '%s\t%s\tdownload-failed\t%s\t%s\n' "$rank" "$p" "$fn" "$sz" >"$wl"; rm -rf "$w"; exit 0
fi
# unzip exits 1 for a warning and 2 or more for an error.
unzip -q "$w/x.whl" -d "$w/x" 2>/dev/null
if [ $? -ge 2 ]; then printf '%s\t%s\tunzip-failed\t%s\t%s\n' "$rank" "$p" "$fn" "$sz" >"$wl"; rm -rf "$w"; exit 0; fi
ol=$data/obj/$rank.tsv; : >"$ol"
find "$w/x" -type f \( -name '*.so' -o -name '*.so.*' \) | sort | while IFS= read -r f; do
	[ "$(head -c 4 "$f" | od -An -c | tr -d ' \n')" = '177ELF' ] || continue
	rel=${f#"$w/x/"}
	cm=$(readelf -p .comment "$f" 2>/dev/null | sed -n 's/^ *\[ *[0-9a-f]*\] *//p' | sed -E 's/^(rustc version [0-9.]+).*/\1/; s/^(.*clang version [0-9.]+).*/\1/; s/^(Linker: [A-Za-z]+ [0-9.]+).*/\1/' | sort -u | tr '\n' ';' | cut -c 1-300)
	# readelf exits 0 on a damaged file and says "readelf: Error". It exits 1 with only a
	# "readelf: Warning" when, say, one vendor note is malformed and the rest was read: that
	# object counts as read. Any other failure makes the object unreadable.
	ok=1
	n=$(readelf -n "$f" 2>&1) || warned "$n" || ok=0
	d=$(readelf -dW "$f" 2>&1) || warned "$d" || ok=0
	l=$(readelf -lW "$f" 2>&1) || warned "$l" || ok=0
	s=$(readelf --dyn-syms -W "$f" 2>&1) || warned "$s" || ok=0
	case "$n$d$l$s" in *'readelf: Error'*) ok=0 ;; esac
	if [ "$ok" -eq 1 ]; then
		printf '%s\n' "$n" | grep -q 'x86 feature:.*SHSTK' && shstk=1 || shstk=0
		printf '%s\n' "$s" | grep -q ' UND __stack_chk_fail' && can=1 || can=0
		printf '%s\n' "$s" | grep -E ' UND __[a-z_0-9]+_chk(@|$)' | grep -vq __stack_chk_fail && fort=1 || fort=0
		printf '%s\n' "$l" | grep -q GNU_RELRO && relro=1 || relro=0
		printf '%s\n' "$d" | grep -qE '\(FLAGS\).*BIND_NOW|\(FLAGS_1\).*NOW' && now=1 || now=0
	else
		shstk=- can=- fort=- relro=- now=-
	fi
	printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$rank" "$p" "$rel" "$shstk" "$can" "$fort" "$relro" "$now" "$cm" >>"$ol"
done
# The build backend as the wheel names it (dist-info/WHEEL Generator:). The build environment
# (CFLAGS, the image's flags) is recorded nowhere in a wheel; only its result is read here.
gen=$(cat "$w"/x/*.dist-info/WHEEL 2>/dev/null | sed -n 's/^Generator: *//p' | head -n 1)
printf '%s\t%s\tread\t%s\t%s\t%s\t%s\t%s\n' "$rank" "$p" "$fn" "$sz" "${gen:-none}" "$sha" "$up" >"$wl"
rm -rf "$w"
