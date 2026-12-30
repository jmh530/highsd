# Installing HiGHS for highsd

[Windows x64](#windows-x64-powershell) · [Linux x86-64](#linux-x86-64) ·
[Troubleshooting](#troubleshooting) · [First solve](../README.md#a-first-solve)

DUB builds the D wrapper. Install the HiGHS shared library separately
and keep its development headers available when compiling D code.
The example commands use DMD on Windows and LDC on Linux. Substitute
`--compiler=dmd` or `--compiler=ldc2` to match your installation.

Use headers, the import or link library and the shared library from the same
[HiGHS 1.16.1](https://github.com/ERGO-Code/HiGHS/releases/tag/v1.16.1) installation.
Unpack the release outside your project. Use an absolute installation prefix
without spaces for the ImportC preprocessor. The commands below select
32-bit indices on a 64-bit machine. For 64-bit indices change
`-DHIGHSINT64=OFF` to `-DHIGHSINT64=ON` and use a separate build directory
and prefix. Rebuild D code and downstream applications with `--force`
when changing headers, integer width or linker.

## Windows x64 (PowerShell)

Use Visual Studio 2022 with the C++ workload. The
[Visual Studio 17 2022 generator](https://cmake.org/cmake/help/latest/generator/Visual%20Studio%2017%202022.html)
requires CMake 3.21 or newer. If `cmake --help` omits this generator,
use `Get-Command cmake -All` to check which installation PowerShell selects.
DMD 2.114.0 and LDC 1.43.0 both find the installed MSVC 14.44 x64 linker
automatically. See [debug symbols](#debug-symbols) if an older toolset is selected.

The standard upstream shared build works with highsd. If you already have
the matching headers, `highs.lib` and `highs.dll`, skip the build.
Otherwise adjust the three paths for your machine.

```powershell
$src = 'C:\local\HiGHS-1.16.1'
$build = 'C:\local\build-highs'
$prefix = 'C:\local\highs'
cmake -S $src -B $build -G "Visual Studio 17 2022" -A x64 `
    "-DCMAKE_INSTALL_PREFIX=$prefix" `
    -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DHIGHSINT64=OFF `
    -DBUILD_SHARED_EXTRAS_LIB=OFF -DBUILD_TESTING=OFF -DBUILD_EXAMPLES=OFF `
    -DBUILD_CXX_EXE=OFF -DHIPO=OFF -DZLIB=OFF -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF
cmake --build $build --config Release --parallel 4
cmake --install $build --config Release
```

In each new PowerShell session, select the installation.

```powershell
$prefix = 'C:\local\highs'
$env:HIGHS_INCLUDE_DIR = "$prefix\include\highs"
$env:HIGHS_LIB_DIR = "$prefix\lib"
$env:PATH = "$prefix\bin;$env:PATH"
```

You can now [use highsd in your application](../README.md#use-highsd-in-your-own-application).
If you cloned highsd, you can also check the installation from the checkout.

```powershell
dub test --compiler=dmd --skip-registry=all
dub run --root=tests/consumer --compiler=dmd --skip-registry=all
```

With the default build, the consumer prints `HiGHS 1.16.1 / 32-bit HighsInt`.

### LDC and paths with spaces

On Windows, DUB 1.42.0 with LDC 1.43.0 can report
`unrecognized file extension obj` followed by `-vcolumns` in two cases.

- For `dub run`, the error can occur when the full path to the application
  contains spaces, even with a relative argument such as
  `--root=../first-solve`. From the highsd checkout, use `--root=example`
  for the bundled example. For the standalone application in the README,
  run `dub run --compiler=ldc2` inside `first-solve`.
- For `dub test`, a DUB cache outside the checkout can trigger the same
  error if its path contains spaces. This can happen even without
  `--root`. From the highsd checkout, try a project-local cache in a
  fresh PowerShell session after selecting HiGHS.

```powershell
$env:DUB_HOME = Join-Path $PWD '.dub\verification'
dub test --compiler=ldc2 --skip-registry=all --force
```

### Windows import library

HiGHS 1.16.1 enables [automatic DLL exports](https://cmake.org/cmake/help/latest/prop_tgt/WINDOWS_EXPORT_ALL_SYMBOLS.html)
on MSVC. Its import library also offers C runtime functions including
`printf` and `snprintf`. The [DUB recipe](../dub.json) lists
`legacy_stdio_definitions` before `highs` so the [linker searches the
Microsoft stdio library first](https://learn.microsoft.com/en-us/cpp/build/reference/link-input-files).
Let highsd supply both libraries. Adding `highs.lib` separately as a source
file in a consumer can bring back duplicate definitions (LNK2005).

[HiGHS issue #4051](https://github.com/ERGO-Code/HiGHS/issues/4051)
shows how to reproduce both the link error and a successful link that
silently imports `printf` from `highs.dll`.
[HiGHS PR #4053](https://github.com/ERGO-Code/HiGHS/pull/4053) proposes
excluding these stdio functions from the DLL exports.

If you need a DLL that exports only the 183 public C functions, the
optional [CMake hook](../tools/windows-c-api.cmake) restricts the export
table for this release. Use a separate build directory and prefix and
add `"-DCMAKE_PROJECT_HIGHS_INCLUDE:FILEPATH=$hook"` to the configure
command with `$hook` set to the absolute path of that file. This build
omits the C++ interface.

#### Rechecking the workaround on HiGHS upgrades

Commit [`3da25ab`](https://github.com/jmh530/highsd/commit/3da25ab0250d773d66072589a2aa2f59af7814b5)
changed the Windows library order to fix duplicate stdio
definitions with the stock HiGHS 1.16.1 build, including on MSVC 14.44.
When updating HiGHS, check the **stock DLL** in Developer PowerShell.
The optional CMake hook hides the upstream exports under investigation.

```powershell
dumpbin /exports "$prefix\bin\highs.dll" |
    Select-String '\s(Highs_version|printf|fprintf|snprintf|vsnprintf|sscanf)\b'
```

`Highs_version` should appear. If the stdio names disappear, try removing
only `legacy_stdio_definitions` from `libs-windows` in [dub.json](../dub.json).
Run the [verification suite](guide.md#verification) with DMD and LDC for
both integer widths. After each debug and release consumer build, run
[`check-imports.ps1`](../tests/consumer/check-imports.ps1) to catch silent
imports of runtime functions from HiGHS.

Remove the workaround only if those checks pass for every supported
HiGHS release, including older versions still in scope. Keep the import
check to catch regressions.

### Debug symbols

DMD 2.114.0 with MSVC 14.35.32215 can crash in `mspdbcore.dll` during
debug linking, even for an empty D program. Update the Visual Studio 2022
C++ toolset and open a fresh shell to clear any session overrides in
`LINKCMD64` or `_LINK_`. With linker 14.44.35230 the consumer builds
with source lines for both the application and the library in its PDB.

If DMD still selects an older linker, open an x64 Developer PowerShell
for the newer toolset and select its linker for the current session.

```powershell
$linker = Join-Path $env:VCToolsInstallDir 'bin\Hostx64\x64\link.exe'
(Get-Item $linker).VersionInfo.FileVersion
$env:LINKCMD64 = $linker
```

With MSVC 14.35, DMD 2.112.0, DMD 2.113.0 and LDC 1.43.0 also passed
with the C API DLL.

## Linux x86-64

Install a C++ toolchain and CMake. If you already have HiGHS 1.16.1 with
its development headers, skip the build. Otherwise run these commands
from the extracted HiGHS source directory.

```sh
prefix=/absolute/path/to/prefix
cmake -S . -B build -DCMAKE_INSTALL_PREFIX="$prefix" \
    -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=ON -DHIGHSINT64=OFF \
    -DBUILD_SHARED_EXTRAS_LIB=OFF -DBUILD_TESTING=OFF -DBUILD_EXAMPLES=OFF \
    -DBUILD_CXX_EXE=OFF -DHIPO=OFF -DZLIB=OFF -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF
cmake --build build --config Release --parallel 4
cmake --install build --config Release
```

Set the paths in each new shell, replacing the example prefix with your
installation directory. If the library is in `lib64`, use that directory
in both library paths.

```sh
prefix=/absolute/path/to/prefix
export HIGHS_INCLUDE_DIR="$prefix/include/highs"
export LIBRARY_PATH="$prefix/lib${LIBRARY_PATH:+:$LIBRARY_PATH}"
export LD_LIBRARY_PATH="$prefix/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
```

You can now [use highsd in your application](../README.md#use-highsd-in-your-own-application).
If you cloned highsd, you can also check the installation from the checkout.

```sh
dub test --compiler=ldc2 --skip-registry=all
dub run --root=tests/consumer --compiler=ldc2 --skip-registry=all
```

If you have a Linux installation of `pkg-config`, you can also inspect
the paths recorded in `highs.pc`. Its `includedir` already ends in
`include/highs`. Check that the paths match your installation. The file
contains absolute paths, which can become stale if you move the installation.
The generated flags can split at spaces in the original installation path,
even when you reach the directory through a shorter symbolic link.

```sh
export PKG_CONFIG_PATH="$prefix/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
pkg-config --variable=includedir highs
pkg-config --cflags --libs highs
```

When using a distribution package, verify it supplies the complete header
tree and shared library for the same release. In WSL, use Linux builds
of HiGHS and the D toolchain. If `command -v pkg-config` points to a
Windows installation, use the explicit paths above.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| D cannot import `highs_c_api` | `HIGHS_INCLUDE_DIR` should contain `interfaces/highs_c_api.h`. |
| The C preprocessor cannot find `HConfig.h` | Select the installed `include/highs` directory. CMake generates this header during the native build. |
| The linker cannot find HiGHS | Check that `HIGHS_LIB_DIR` contains `highs.lib` on Windows, or `LIBRARY_PATH` includes the directory containing `libhighs.so` on Linux. |
| The program cannot load the DLL or shared object | Check `PATH` on Windows or `LD_LIBRARY_PATH` on Linux. This failure can occur before D code runs. |
| `Code.incompatibleLibrary` | Check for another HiGHS version or integer width earlier in the loader search path. Rebuild the D application with `--force`. |
| LNK2005 for `printf` | Check the [Windows library order](#windows-import-library). |
| LDC reports `unrecognized file extension obj` followed by `-vcolumns` on Windows | Check [the application and DUB cache paths](#ldc-and-paths-with-spaces). |

## How the import works

DUB's `importPaths` points the D compiler at `interfaces/highs_c_api.h`.
`cImportPaths` gives the preprocessor its parent include root for
`lp_data/HighsCallbackStruct.h`, `util/HighsType.h`, `util/HighsInt.h` and
the generated `HConfig.h`. The latter selects the width of `HighsInt`.
Only the C declarations go through ImportC. CMake compiles the C++ implementation.

Use `import highsd.raw;` for upstream calls including the native one-shot
functions. Check the installation with
`dub run --root=tests/consumer --skip-registry=all` from the highsd checkout.
