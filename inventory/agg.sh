#!/bin/sh
# agg.sh DATADIR: summarise DATADIR/wheels.tsv and DATADIR/objects.tsv, which run.sh writes, by
# project. One wheel was read per project, so a project and its wheel are the same unit here.
# With DATADIR/downloads.tsv present, a count of projects also gets the share those projects
# have of the downloads of all the projects whose wheel holds an extension module.
#
# Definitions:
#   extension module  an object whose file name ends .cpython-3XY-x86_64-linux-gnu.so or .abi3.so.
#                     This is a test of the name: a wheel's other objects, with a plain .so name
#                     or vendored under .libs, are not extension modules here, and the last
#                     section counts them
#   marked            the object carries the SHSTK property. An object readelf could not read
#                     counts as not marked, and is reported
#   wheel writer      the Generator: line of dist-info/WHEEL, version removed: the tool that
#                     wrote the wheel, which is not always the one that compiled it. bdist_wheel
#                     is counted as setuptools. meson-python writes "meson".
#   manylinux2014     an object in the wheel, vendored ones included, names the compiler of the
#                     manylinux2014 image in .comment: "GCC: (GNU) 10.2.1 ... (Red Hat". This is
#                     a test of that string, not of the image the wheel was built in
#   Rust              an object in the wheel, vendored ones included, names rustc in .comment
#   own object        an object outside the wheel's .libs directories
#
# Exits 1 if a row of objects.tsv does not have nine fields.
set -u
[ $# -eq 1 ] || { echo "usage: agg.sh DATADIR" >&2; exit 2; }
D=$1
[ -s "$D/wheels.tsv" ] && [ -f "$D/objects.tsv" ] || { echo "no wheels.tsv and objects.tsv in $D" >&2; exit 2; }
dl=$D/downloads.tsv
[ -f "$dl" ] || dl=/dev/null

echo "== projects, by what was read"
cut -f 3 "$D/wheels.tsv" | sort | uniq -c | sort -k 1,1nr
awk -F '\t' -v DL="$dl" '
function pct(x, of) { return of > 0 ? sprintf("%.2f%%", 100 * x / of) : "-" }
function share(x) { return dlall > 0 ? " (" pct(x, dlall) " of the downloads of these projects)" : "" }
BEGIN { while ((getline line < DL) > 0) { split(line, a, "\t"); dls[a[2]] = a[3] } }
FILENAME == ARGV[1] {
	if ($3 == "read") {
		nread++
		g = $6; sub(/ \(.*/, "", g); sub(/ [0-9][0-9.a-z-]*$/, "", g)
		if (g == "bdist_wheel") g = "setuptools"
		if (g == "meson") g = "meson-python"
		gen[$2] = g
		file[$2] = $4
	}
	next
}
NF != 9 { bad++; next }
{
	p = $2; b = $3; sub(/.*\//, "", b)
	if ($4 == "-") { unread++; up[p] = 1 }
	n[p]++; s[p] += ($4 == 1)
	if ($3 !~ /\.libs\//) { on[p]++; os[p] += ($4 == 1); oc[p] += ($5 == 1); of[p] += ($6 == 1); orl[p] += ($7 == 1); ow[p] += ($8 == 1) }
	if ($9 ~ /rustc/) rust[p] = 1
	if ($9 ~ /GCC: \(GNU\) 10\.2\.1 [0-9]+ \(Red Hat/) m2014[p] = 1
	if (b ~ /\.(cpython-3[0-9]+[a-z]*-x86_64-linux-gnu|abi3)\.so$/) { en[p]++; es[p] += ($4 == 1) }
}
END {
	for (p in up) UP++
	for (p in n) {
		P++; if (s[p] == n[p]) full++; if (s[p] > 0) any++
		if (on[p] > 0) {
			O++; if (os[p] == on[p]) ofull++
			if (oc[p] == on[p]) can++; if (of[p] > 0) fort++; if (orl[p] == on[p]) rel++; if (ow[p] == on[p]) now++
		}
		if (!(p in en)) continue
		E++; dlall += dls[p]
		if (es[p] == en[p]) { efull++; dlfull += dls[p]; list[p] = 1; if (s[p] == n[p]) eall++ }
		if (es[p] > 0) eany++
		if (p in m2014) { M++; dlm += dls[p]; if (file[p] ~ /manylinux(2014|_2_17|1)_/) Mt++ }
		if (p in rust) { R++; dlr += dls[p]; if (es[p] == en[p]) Rfull++; if (s[p] > 0) Rany++ }
		W[gen[p]]++; if (es[p] == en[p]) WF[gen[p]]++
	}
	printf "wheels read with no ELF object: %d\n", nread - P
	printf "wheels read with ELF objects and no extension module: %d\n", P - E
	printf "ELF objects readelf could not read: %d, in %d projects\n", unread, UP
	print "== projects whose wheel holds an extension module"
	printf "projects: %d\n", E
	printf "every extension module marked: %d (%s of the projects)%s\n", efull, pct(efull, E), share(dlfull)
	printf "  of those, every ELF object in the wheel marked: %d\n", eall
	printf "any extension module marked: %d\n", eany
	printf "manylinux2014 compiler string in the wheel: %d%s\n", M, share(dlm)
	printf "  of those, with a manylinux2014, manylinux_2_17 or manylinux1 tag in the file name: %d\n", Mt
	printf "Rust in the wheel: %d%s\n", R, share(dlr)
	printf "  of those, every extension module marked: %d; any object marked: %d\n", Rfull, Rany
	print "== the same projects by wheel writer: projects, every extension module marked"
	for (g in W) printf "%5d %4d  %s\n", W[g], WF[g] + 0, g | "sort -k 1,1nr -k 3"
	close("sort -k 1,1nr -k 3")
	print "== projects with every extension module marked: modules, wheel writer, other objects not marked"
	for (p in list) printf "  %s (%d, %s, %d)\n", p, en[p], gen[p], n[p] - s[p] | "sort"
	close("sort")
	print "== every ELF object, extension module or not"
	printf "projects with an ELF object: %d; every object marked: %d; any marked: %d\n", P, full, any
	printf "projects with own objects: %d; every own object marked: %d\n", O, ofull
	printf "of those, by own objects: stack protector in every one %d; fortify in any %d; RELRO in every one %d; bind-now in every one %d\n", can, fort, rel, now
	if (bad > 0) { printf "%d rows of objects.tsv do not have nine fields: the counts above are incomplete\n", bad; exit 1 }
}' "$D/wheels.tsv" "$D/objects.tsv"
