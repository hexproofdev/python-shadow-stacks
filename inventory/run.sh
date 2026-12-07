#!/bin/sh
# Shadow-stack marking in one manylinux x86_64 wheel of the newest release of each of the N
# most-downloaded PyPI projects, by hugovk's top-pypi-packages list. one.sh says which wheel.
#
#   run.sh N OUTDIR [JOBS]
#
# Needs curl, jq, unzip, readelf and xargs. Writes OUTDIR/downloads.tsv, OUTDIR/wheels.tsv,
# OUTDIR/objects.tsv and OUTDIR/meta.txt, then prints agg.sh's summary. Wheels are downloaded one
# at a time per job and deleted after reading. A wheel is unpacked, never run.
#
# The list and each project's newest release are read live, so the result belongs to the day of
# the run: meta.txt records the list's own date, its sha256, when the run started and ended, and
# how many projects ended in each status.
#
# Exits 1 if the list cannot be fetched or holds fewer than N projects, if the rows that came
# back are not one per project, or if more than one project in a hundred could not be fetched or
# unpacked.
set -u
[ $# -ge 2 ] && [ -n "$2" ] || { echo "usage: run.sh N OUTDIR [JOBS]" >&2; exit 2; }
n=$1 out=$2 jobs=${3:-8}
here=$(cd "$(dirname "$0")" && pwd)
for c in curl jq unzip readelf xargs od sha256sum; do
	command -v "$c" >/dev/null 2>&1 || { echo "missing tool: $c" >&2; exit 2; }
done
rm -rf "$out/obj" "$out/whl" "$out/w"
mkdir -p "$out/obj" "$out/whl" "$out/w"
curl -sfL -o "$out/top.json" https://hugovk.github.io/top-pypi-packages/top-pypi-packages.min.json ||
	{ echo "could not fetch the list" >&2; exit 1; }
jq -r ".rows[:$n][] | [.project, .download_count] | @tsv" "$out/top.json" >"$out/top.tsv" ||
	{ echo "the list is not in the expected format" >&2; exit 1; }
awk -F '\t' '{ print NR "\t" $1 "\t" $2 }' "$out/top.tsv" >"$out/downloads.tsv"
rm -f "$out/top.tsv"
fed=$(wc -l <"$out/downloads.tsv" | tr -d ' ')
[ "$fed" -eq "$n" ] || { echo "asked for $n projects and the list gave $fed" >&2; exit 1; }
{
	echo "list=https://hugovk.github.io/top-pypi-packages/top-pypi-packages.min.json"
	echo "list_last_update=$(jq -r .last_update "$out/top.json")"
	echo "list_sha256=$(sha256sum "$out/top.json" | cut -d ' ' -f 1)"
	echo "projects_fed=$fed"
	echo "readelf=$(readelf --version | head -n 1)"
	echo "started_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
} >"$out/meta.txt"
cut -f 1,2 "$out/downloads.tsv" | tr '\t' ' ' |
	xargs -P "$jobs" -L 1 sh -c 'sh "$0" "$2" "$3" "$1"' "$here/one.sh" "$out"
# By rank. A project with no wheel read has no object file.
: >"$out/wheels.tsv"
: >"$out/objects.tsv"
r=1
while [ "$r" -le "$fed" ]; do
	if [ -f "$out/whl/$r.tsv" ]; then cat "$out/whl/$r.tsv" >>"$out/wheels.tsv"; fi
	if [ -f "$out/obj/$r.tsv" ]; then cat "$out/obj/$r.tsv" >>"$out/objects.tsv"; fi
	r=$((r + 1))
done
got=$(cut -f 1 "$out/wheels.tsv" | sort -u | wc -l | tr -d ' ')
lost=$(awk -F '\t' '$3 == "json-failed" || $3 == "download-failed" || $3 == "unzip-failed"' "$out/wheels.tsv" | wc -l | tr -d ' ')
{
	echo "ended_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
	echo "wheel_rows=$got"
	cut -f 3 "$out/wheels.tsv" | sort | uniq -c | awk '{ print "status_" $2 "=" $1 }'
	awk -F '\t' '{ n++ } $4 == 1 { m++ } $4 == "-" { u++ } END { print "objects=" n + 0; print "objects_marked=" m + 0; print "objects_unreadable=" u + 0 }' "$out/objects.tsv"
} >>"$out/meta.txt"
rm -rf "$out/obj" "$out/whl" "$out/w"
sh "$here/agg.sh" "$out"
if [ "$got" -ne "$fed" ]; then
	echo "fed $fed projects and got rows for $got: the summary above is incomplete" >&2
	exit 1
fi
if [ $((lost * 100)) -gt "$fed" ]; then
	echo "$lost of $fed projects could not be fetched or unpacked: the summary above is incomplete" >&2
	exit 1
fi
