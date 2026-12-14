# python-shadow-stacks

Scripts that measure how x86_64 user shadow stacks interact with Python extensions, and how many PyPI wheels carry the shadow-stack marking. Shadow stacks (SHSTK) are one half of Intel's Control-flow Enforcement Technology (CET), and AMD processors implement them too.

An object is marked when it carries the SHSTK property in its `.note.gnu.property` section. The compiler writes it when given `-fcf-protection`, and the linker keeps it only if every object it links has it. glibc reads that property to decide whether a process gets a shadow stack.

Fedora plans to enable shadow stacks in Fedora 46 ([Change](https://fedoraproject.org/wiki/Changes/ShadowStack)), and FESCo approved that on the condition that PyPI wheel compatibility is fixed before the contingency deadline ([ticket 3636](https://forge.fedoraproject.org/fesco/tickets/issues/3636)). These scripts measure where that stands.

## What the runs showed

The workflow ran on 2026-12-07, the inventory on 2026-12-06, and the package rows on 2026-12-14. The sections below say how each part works and where its files are.

### An unmarked extension under each glibc setting

These are the cases on a host that enforces shadow stacks, with a marked interpreter. The unmarked extensions were the PyPI wheels of markupsafe, msgpack and greenlet, a Rust module built with upstream's stable rustc and, on Fedora, a local meson-python build. Ubuntu's `gcc` adds `-fcf-protection` with no flag given, so that build is marked there.

`unset` sets no tunable. `off`, `permissive` and `on` are the modes of `glibc.cpu.x86_shstk`. `hwcaps-only` leaves the mode at the default the glibc was built with. The test glibc is the one of Fedora's Change; its default is `permissive`, by its package changelog ("x86_64: Activate CET in permissive mode (RHBZ#2458434)").

| Setting | Fedora 45's own glibc 2.44, Ubuntu 26.04's 2.43 | test glibc 2.44.9000 |
|---|---|---|
| `unset` | no shadow stack | imported, shadow stack switched off; refused if a second thread was running |
| `off` | no shadow stack | no shadow stack |
| `permissive` | imported, shadow stack switched off; refused if a second thread was running | imported, shadow stack switched off; refused if a second thread was running |
| `hwcaps-only` | refused, with or without a second thread | imported, shadow stack switched off; refused if a second thread was running |
| `on` | imported, shadow stack stayed on | imported, shadow stack stayed on |

"Refused" is the `ImportError` that ends `rebuild shared object with SHSTK support enabled`. The switch-off is silent: exit status 0 and nothing on stderr, in all 43 such cases of the workflow run of 2026-12-07. `on` does not refuse: the glibc manual says it "always turns on SHSTK regardless of whether SHSTK is enabled in the executable and its dependent shared libraries" ([manual](https://sourceware.org/glibc/manual/latest/html_node/Hardware-Capability-Tunables.html)).

The marked extensions, greenlet aside, imported and ran with the shadow stack on under every setting that starts one.

### The extensions imported as packages

The table above is of each extension module imported directly. An application imports the package instead. markupsafe 3.0.4 and msgpack 1.2.4 catch a failed import of their extension and use their pure-Python code. In the two Fedora 45 containers, with Fedora's glibc and with the test glibc, `import markupsafe` and `import msgpack` succeeded in all 12 cases where the direct import was refused (6 per glibc): exit status 0, nothing on stderr, the extension not loaded and the shadow stack still on (`ok-fallback`). In every other case the package did what the direct import did, including the cases where glibc switched the shadow stack off with the extension loaded (`ok-shstk-off`). A refusal therefore reaches the application as an `ImportError` only where nothing catches it. These two packages lose their compiled code instead, with nothing on stderr. Other packages with a fallback were not measured.

The rows of `markupsafe-package` and `msgpack-package` were added after the workflow run of 2026-12-07, and its files do not have them. They come from `shstk/run.sh` as of the commit that added them, run on 2026-12-14 in the two Fedora 45 containers of the table above (Fedora's glibc 2.44-2.fc45, the test glibc 2.44.9000-99.fc45) on a host that enforces shadow stacks. The full rows of `run.sh` from that run, controls included, and the versions it installed are in `results/2026-12-14/`, without the facts files, which record the host.

The workflow ran on the commit that added the rows, as [workflow run 49251706628](https://github.com/hexproofdev/python-shadow-stacks/actions/runs/49251706628), and every control was valid on the first attempt. Its four Fedora jobs have the same rows as `results/2026-12-14/`. On the Ubuntu 26.04 runner, with Ubuntu's glibc 2.43, the two packages did the same: all 6 refused direct imports succeeded as `ok-fallback`, and the other 14 cases matched their direct import. That run's files are not committed.

### Crashes

greenlet switches stacks itself, and its shadow-stack support is an open request ([greenlet#454](https://github.com/python-greenlet/greenlet/issues/454)). What crashed, each time killed at the call into greenlet:
- greenlet built from source, which is marked, under every setting that starts a shadow stack;
- the greenlet wheel from PyPI, which is unmarked, under `on`;
- Fedora's `python3-greenlet` package under `on`, the only setting that gave its interpreter a shadow stack.

No other case crashed.

### The manylinux images

In manylinux2014 the four startup files that `gcc` passes to the linker for every shared library carry no note, and a library compiled with `-fcf-protection` comes out unmarked, whether the flag comes from the command line or from a gcc spec file. In manylinux_2_28 and manylinux_2_34 the files and the library are marked either way. In all three, linking with `-z ibt -z shstk` marks the library, from the command line or from the spec file.

### PyPI wheels

Of the 15,000 most-downloaded PyPI projects, 2,148 had a manylinux x86_64 wheel that was read.
- 1,659 of the 2,148 wheels hold an extension module.
- 25 of the 1,659 have every extension module marked, and 19 of those 25 have every other object in the wheel marked too. numpy, pandas, cryptography, pydantic-core and greenlet are among those with no marked object.
- By the tool that wrote the wheel: setuptools 15 of 929, scikit-build-core 2 of 158, meson-python 0 of 46, maturin 0 of 451.
- 582 of the 1,659 carry the compiler string of the manylinux2014 image.
- 499 of the 1,659 have Rust in the wheel, and none of those has every extension module marked. Upstream's stable rustc does not emit the note, because the flag for it is still unstable ([rust#93754](https://github.com/rust-lang/rust/issues/93754)). Fedora's rustc emits it by default ([packaging commit](https://src.fedoraproject.org/rpms/rust/c/20d7dc90f16d8870a467634d0357c2cabba93803) of 2026-07-22): the same PyO3 module came out marked with Fedora's rustc 1.100.0 and unmarked with rustup's stable 1.100.1.

### Local builds

On Fedora, `gcc` and `clang` add `-fcf-protection` only inside RPM builds. Fedora's Python records the flag in `sysconfig`, with `-fexceptions`; since Fedora 39 those are the only flags Fedora adds there ([Change](https://fedoraproject.org/wiki/Changes/Python_Extension_Flags_Reduction)). setuptools passes them on and meson-python does not: the same C function came out marked from setuptools and unmarked from meson-python, and marked from meson-python once `CFLAGS=-fcf-protection` was set. Ubuntu's `gcc` adds the flag with no flag given, so both builds are marked there; its `clang` does not.

## Shadow stacks and Python extensions (`shstk/`)

The scripts answer three questions:
- does an extension carry the marking;
- what does glibc do when an unmarked one is imported;
- which builds crash.

| Script | What it does |
|---|---|
| `run.sh ENV OUTDIR` | Builds one C function as an extension three ways, installs three wheels from PyPI, and builds greenlet from source. Imports and calls each one under every setting. Imports markupsafe and msgpack a second time, as packages. |
| `pkgs.sh ENV OUTDIR` | Installs seven of Fedora's own RPM-built extensions and imports and calls each one under every setting, with the system `python3`. |
| `rust.sh ENV OUTDIR` | Builds one Rust function as an extension twice, with the distribution's rustc and with upstream's stable rustc, and imports and calls each build under every setting. |

The objects, as the rows name them:

| Object | What it is |
|---|---|
| `interpreter` | the interpreter alone, with no import |
| `setuptools-local` | `ext-st`, built by setuptools, which passes the compiler the flags the interpreter recorded |
| `meson-python-local` | the same function in `ext-ms`, built by meson-python, which does not |
| `meson-python-local+CFLAGS` | `ext-ms` built with `CFLAGS=-fcf-protection` |
| `markupsafe-wheel`, `msgpack-wheel`, `greenlet-wheel` | the wheels PyPI serves for this interpreter |
| `markupsafe-package`, `msgpack-package` | the same two wheels, importing the package instead of its extension module; an outcome ending `-fallback` means the extension was not loaded |
| `greenlet-source` | greenlet built from its source distribution, by setuptools |
| `maturin-distro-rustc` | `ext-rs`, a PyO3 module built by maturin with `/usr/bin/rustc` |
| `maturin-upstream-rustc` | `ext-rs` built with the stable toolchain that rustup installs |

Each case is one fresh interpreter, run once, with and without a second thread already running.

The settings are values of `GLIBC_TUNABLES`:

| Setting | `GLIBC_TUNABLES` | Meaning |
|---|---|---|
| `unset` | not set | the distribution's own behaviour |
| `off`, `permissive`, `on` | `glibc.cpu.hwcaps=SHSTK:glibc.cpu.x86_shstk=MODE` | the three modes glibc offers |
| `hwcaps-only` | `glibc.cpu.hwcaps=SHSTK` | the mode is left at the default glibc was built with |
| `on-no-hwcaps` | `glibc.cpu.x86_shstk=on` | control only: shows whether this glibc needs the `hwcaps` part |

Whether a glibc needs the `hwcaps` part is a property of its build, and the facts file gives it as `on_needs_hwcaps`. Fedora 45's own glibc 2.44 and Ubuntu's 2.39 and 2.43 need it: the control runs to `hijacked` under `on-no-hwcaps`. The test glibc 2.44.9000 does not: the control is killed under `on-no-hwcaps`, and under `unset` too.

### The control

The host must enforce shadow stacks. Its kernel must list `user_shstk` in `/proc/cpuinfo`, and that alone does not settle it, so every script first runs a control: `hijack.c`, built with `-fcf-protection`, overwrites its own return address. The control passes when the binary is marked, runs to `hijacked` under `off`, and is `blocked` (killed by SIGSEGV with the shadow stack on) under `permissive` and under `on`. It does not tell those two modes apart; the import rows do.

The verdict is in the facts file (`facts.txt`, `pkgs-facts.txt`, `rust-facts.txt`) and in the last column of every row. With `control=invalid` no row counts, the facts line says what failed, and the script exits 3. A script exits 4 if a build or an install failed or a case is missing, whatever the control said.

### The interpreter

`PYTHON` names the interpreter for `run.sh` and `rust.sh`, default `python3`. It must itself be marked, along with every library it links, or its processes start without a shadow stack unless `on` forces one. `on` did so for Fedora's Python 3.15, whose library is unmarked, and did not for Ubuntu 24.04's Python 3.12, whose binary is. The facts file records the marking of each and sums it up as `interpreter_marked`.

On Fedora 45, `python3.14` is marked. The system `python3` is 3.15, and its `libpython3.15.so.1.0` is not marked. `pkgs.sh` always uses the system `python3`, so there only the rows under `on` test anything, and the rest read `ok-no-shstk`. The scripts record that the library is unmarked, not why; [cpython#149697](https://github.com/python/cpython/issues/149697) describes one cause in builds with the JIT, and Fedora's patch for it is an [open pull request](https://github.com/fedora-python/cpython/pull/149).

### Running it

The scripts install packages from the network with dnf, pip, cargo and rustup, at whatever version is current, and run code from those packages. A result therefore belongs to its day, and the facts and versions files record what was installed. Use a container for that reason.

The control crashes on purpose, and the greenlet cases crash under some settings: about twenty processes in a run of the three scripts are killed by SIGSEGV. The kernel logs each such fault at emergency level, which a default rsyslog configuration writes to every logged-in terminal of the host. A container does not stop that, so run it where nobody else is logged in.

Rootless Podman's default network needs the kernel's tun device. Where `/dev/net/tun` is missing, `podman run` fails with `Failed to open() /dev/net/tun: No such file or directory`. Add `--network host` to each `podman run` below. That shares the host's network with the container; the scripts use the network only to download packages.

With Podman, from the top of a checkout, and Fedora's own glibc (`stock` in directory and job names):

```sh
mkdir -p out-stock
podman run --rm -v "$PWD/shstk:/k:ro,z" -v "$PWD/out-stock:/o:z" -e PYTHON=python3.14 registry.fedoraproject.org/fedora:45 sh -c '
  dnf -y -q install gcc gcc-c++ clang binutils python3.14 python3.14-devel rust cargo redhat-rpm-config findutils util-linux || exit 1
  for s in run pkgs rust; do sh /k/$s.sh fedora45-stock /o; echo "$s.sh exit $?"; done'
```

With the test glibc (`copr` in directory and job names). It comes from a COPR, a personal repository outside Fedora's own, and replaces the C library, so these three commands belong inside the container only:

```sh
mkdir -p out-copr
podman run --rm -v "$PWD/shstk:/k:ro,z" -v "$PWD/out-copr:/o:z" -e PYTHON=python3.14 registry.fedoraproject.org/fedora:45 sh -c '
  dnf -y -q install gcc gcc-c++ clang binutils python3.14 python3.14-devel rust cargo redhat-rpm-config findutils util-linux || exit 1
  dnf -y -q install dnf5-plugins && dnf -y copr enable submachine/glibc-x86_64-SHSTK-Testing && dnf -y upgrade --refresh "glibc*" || exit 1
  for s in run pkgs rust; do sh /k/$s.sh fedora45-copr /o; echo "$s.sh exit $?"; done'
```

`.github/workflows/shstk.yml` runs the three scripts in Fedora 45 containers on GitHub's runners, and `run.sh` on the runners themselves. It also runs `manylinux/link.sh` (below) in the three manylinux images. A job cannot choose its host, and a host may not enforce shadow stacks. A job whose `run.sh` control failed ends with a warning and stays green; check each job's facts files. A valid control is not enough either: a job whose interpreter is unmarked can test nothing.

### The workflow run of 2026-12-07

`results/2026-12-07/` holds the files of [workflow run 47725321564](https://github.com/hexproofdev/python-shadow-stacks/actions/runs/47725321564) on commit `1d86c6b`, one directory per job, as each job uploaded them. Two jobs first landed on a host that does not enforce shadow stacks, an Intel Xeon 6975P-C each time, and were re-run until their control was valid; their files are those of the last attempt. Every control here is valid.

How many cases of each script started with a shadow stack (`run.sh` had 80 cases in that run; with the package rows it has 100):

| Job | CPU | glibc | `run.sh` | `pkgs.sh` | `rust.sh` |
|---|---|---|---|---|---|
| `host-ubuntu-24.04` | AMD EPYC 9V74 | 2.39-0ubuntu8.12 | 0 of 80 | not run | not run |
| `host-ubuntu-26.04` | AMD EPYC 7763 | 2.43-2ubuntu2.7 | 48 of 80 | not run | not run |
| `fedora45-stock-on-ubuntu-24.04` | AMD EPYC 9V74 | 2.44-2.fc45 | 48 of 80 | 16 of 80 | 12 of 20 |
| `fedora45-stock-on-ubuntu-26.04` | AMD EPYC 9V45 | 2.44-2.fc45 | 48 of 80 | 16 of 80 | 12 of 20 |
| `fedora45-copr-on-ubuntu-24.04` | AMD EPYC 7763 | 2.44.9000-99.fc45 | 64 of 80 | 16 of 80 | 16 of 20 |
| `fedora45-copr-on-ubuntu-26.04` | AMD EPYC 7763 | 2.44.9000-99.fc45 | 64 of 80 | 16 of 80 | 16 of 20 |

The two Fedora jobs of each glibc have the same rows. The counts of `pkgs.sh` and of `host-ubuntu-24.04` are low because the interpreter is unmarked, as described above: under Fedora's `python3` 3.15 only the cases under `on` had a shadow stack, and under Ubuntu 24.04's `python3` none had, under `on` either. That job's control and facts stand.

### Reading the result files

Each script writes a facts file and rows: `facts.txt` and `results.tsv`, `pkgs-facts.txt` and `pkgs.tsv`, `rust-facts.txt` and `rust.tsv`.

A row records the object's marking, the exit status, the outcome, the shadow-stack state before the import and after the call, and the bytes written to stderr. In the state column `shstk>none` means the process had a shadow stack and lost it, and `shstk>-` that the case ended before the second reading. `pkgs.tsv` gives the marking as two counts, a module's ELF objects and how many of them are marked. `results.tsv` and `rust.tsv` start with six rows of the control; the cases are the rows whose `test` is `import`.

The outcomes:

| Outcome | Meaning |
|---|---|
| `ok` | exit 0, with a shadow stack before the import and after the call |
| `ok-shstk-off` | exit 0, with a shadow stack before the import and none after the call: glibc switched it off |
| `ok-no-shstk` | exit 0, with no shadow stack before the import. Expected under `off`, and under `unset` where the distribution enables none. Under another setting the interpreter is unmarked and the case did not test the object. |
| `ok-fallback`, `ok-shstk-off-fallback`, `ok-no-shstk-fallback` | `ok`, `ok-shstk-off` or `ok-no-shstk` on a `-package` row in which the extension module was not loaded: the package fell back to its pure-Python code. On a `-package` row without the suffix the extension was loaded. The runs of 2026-12-14 produced only `ok-fallback`. |
| `extension-unread` | a `-package` row with exit 0 that printed no answer for whether the extension was loaded |
| `SIGSEGV at start`, `at import`, `at call`, `at exit` | killed before the case began, before the import returned, before the call returned, or after it |
| `not-installed` | the module was not there to import |
| `rc=N` | exit status N, with no `Error` line on stderr |
| a line naming an `Error` | the last such line of stderr, directories removed. An `ImportError` that ends `rebuild shared object with SHSTK support enabled` is glibc refusing the object. |

Three lines of the facts file need a word. `glibc_from_repo` is dnf's name for the repository glibc came from, which is a hash for Fedora's own. `ok_no_shstk_rows` counts every row that reads `ok-no-shstk` or `ok-no-shstk-fallback`, the expected ones under `off` and `unset` included. `sysconfig_CFLAGS` is the whole of the flags the interpreter recorded for extension builds, as `sysconfig` gives them: CPython's own and the distribution's, in no fixed order and some repeated.

### What the scripts do not show

- Any Fedora release but 45, or any glibc but Fedora 45's own, the test glibc, and those of Ubuntu 24.04 and 26.04.
- Interpreters other than Fedora's and Ubuntu's own, such as python-build-standalone. `PYTHON` names one for `run.sh`.
- How a glibc was configured. Fedora 45's is built with `--enable-cet`, by its [spec file](https://src.fedoraproject.org/rpms/glibc/blob/f45/f/glibc.spec).
- Why a compiler marks or does not. The facts file records what `gcc` and `clang` do with no flag (`bare_compile_marked`) and the flags of the distribution's RPM builds (`rpm_build_cflags`).
- The CPU's microarchitecture. The facts file records the model name and `cpu_family_model`.

## Startup files in the manylinux images (`manylinux/`)

`link.sh` runs inside a manylinux image. It prints the marking of the four startup files (`crti.o`, `crtn.o`, `crtbeginS.o`, `crtendS.o`) that `gcc` passes to the linker for every shared library, then builds one library five ways and prints the marking of each. Three pass flags on the command line: compiled with `-fcf-protection`; the same, linked with `-z ibt -z shstk`; and compiled with `-fcf-protection=none` and linked with `-z ibt -z shstk`, which shows that the linker option marks the library whatever the code is. Two pass no flag and use a gcc spec file, which changes what the compiler does when no flag is given: one that adds `-fcf-protection` to every compilation, and one that also passes `-z ibt -z shstk` to the linker.

```sh
for i in manylinux2014_x86_64 manylinux_2_28_x86_64 manylinux_2_34_x86_64; do
  podman run --rm -v "$PWD/manylinux:/k:ro,z" quay.io/pypa/$i sh /k/link.sh
done
```

The workflow runs `link.sh` in the three images, each pinned by digest. `results/2026-12-07/manylinux/` holds the output of that run; the first line of each file names the image.

## Shadow-stack marking in PyPI wheels (`inventory/`)

`inventory/run.sh N OUTDIR [JOBS]` takes the N most-downloaded PyPI projects from [top-pypi-packages](https://hugovk.github.io/top-pypi-packages/) and reads one wheel of each project's newest release, if that release has a manylinux x86_64 wheel with one of the tags below. Most projects have none: they are pure Python, or built for other platforms only. Each project ends in one status, which `one.sh` lists, and `agg.sh` prints how many ended in each. A run over 15,000 projects takes about 20 minutes.

To check one object yourself, run `readelf -n FILE`: a marked one prints an `x86 feature:` line that includes `SHSTK`. To look up a project in a run, search the second column of `wheels.tsv` and `objects.tsv`, for example `awk -F '\t' '$2 == "numpy"' objects.tsv`. The header of `one.sh` names the columns.

The wheel is the CPython 3.13 one (`cp313`) if there is one, then a stable-ABI wheel (`abi3`), then the highest other CPython version, then a `py3-none` wheel. Several files can match the same tag, such as a manylinux2014 and a manylinux_2_28 build; the header of `one.sh` says which is read, and no count here says how often that matters. Wheels over 300 MB are skipped, and executables are not read. A wheel is unpacked and never run.

For every ELF object named `*.so` or `*.so.*` it records:
- the SHSTK marking;
- lower bounds for the stack protector, `_FORTIFY_SOURCE`, RELRO and immediate binding;
- the compilers named in `.comment`.

For every wheel it records the file name, its sha256, its upload time and the tool that wrote it (the `Generator:` line of its `WHEEL` file), which is not always the tool that compiled it. A wheel records no build environment, only the result. The inventory reads wheels as published, so it does not show whether `auditwheel repair` keeps the marking of a library it vendors.

The list and each project's newest release are read live, so a result belongs to its day. `meta.txt` records the list's date and sha256, the time of the run and the count of each status.

`agg.sh DATADIR` summarises by project, and its header defines each count. Its headline counts cover the projects whose wheel holds an extension module, which is an object whose file name ends `.cpython-3XY-x86_64-linux-gnu.so` or `.abi3.so`. A last section counts every ELF object, vendored libraries included.

### The inventory run of 2026-12-06

`inventory/data/2026-12-06/` holds one run over the 15,000 projects of the list dated 2026-12-01, read on 2026-12-06: `wheels.tsv`, `objects.tsv`, `downloads.tsv` and `meta.txt`. Of the 15,000 projects, 2,148 had a manylinux x86_64 wheel that was read, 12,832 had none, 16 had one over 300 MB and 4 could not be fetched.

`sh inventory/agg.sh inventory/data/2026-12-06` prints the counts given under "PyPI wheels" above.

## License

BSD-3-Clause; see `LICENSE`.
