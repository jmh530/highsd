# Building HiGHS

Use headers, the import or link library and the shared library from the same
[HiGHS 1.16.1](https://github.com/ERGO-Code/HiGHS/releases/tag/v1.16.1) installation.
Unpack the release outside the checkout. Use an absolute installation prefix
without spaces for the ImportC preprocessor. Use a separate build directory
and prefix for `-DHIGHSINT64=ON`. Rebuild D code and downstream applications
with `--force` when changing headers, integer width or linker.

## Windows x64 (PowerShell)

Use Visual Studio 2022 with the C++ workload and CMake 3.19 or newer.
DMD 2.114.0 and LDC 1.43.0 both find the installed MSVC 14.44 x64 linker
automatically. See [debug symbols](#debug-symbols) if an older toolset is selected.

Run from the highsd checkout. Adjust the three paths for your machine.

```powershell
$src = 'C:\local\HiGHS-1.16.1'
$build = 'C:\local\build-highs'
$prefix = 'C:\local\highs'
$hook = (Resolve-Path .\tools\windows-c-api.cmake).Path
cmake -S $src -B $build -G "Visual Studio 17 2022" -A x64 `
    "-DCMAKE_PROJECT_HIGHS_INCLUDE:FILEPATH=$hook" "-DCMAKE_INSTALL_PREFIX=$prefix" `
    -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DHIGHSINT64=OFF `
    -DBUILD_SHARED_EXTRAS_LIB=OFF -DBUILD_TESTING=OFF -DBUILD_EXAMPLES=OFF `
    -DBUILD_CXX_EXE=OFF -DHIPO=OFF -DZLIB=OFF -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF
cmake --build $build --config Release --parallel 4
cmake --install $build --config Release
```

The [CMake hook](../tools/windows-c-api.cmake) creates a dedicated C API
installation. Upstream enables [automatic DLL exports](https://cmake.org/cmake/help/latest/prop_tgt/WINDOWS_EXPORT_ALL_SYMBOLS.html)
on MSVC, which can pull in duplicate CRT definitions such as `printf` and
cause LNK2005 in LDC applications. This also occurs with MSVC 14.44 in
both debug and release builds. The hook disables that target property
and derives the export list from the 183 public C functions in the release
header. The resulting DLL and import library omit C++ and CRT symbols.
Keep a separate upstream installation if you also need the C++ interface.

In each new session select that installation and check the consumer.

```powershell
$prefix = 'C:\local\highs'
$env:HIGHS_INCLUDE_DIR = "$prefix\include\highs"
$env:HIGHS_LIB_DIR = "$prefix\lib"
$env:PATH = "$prefix\bin;$env:PATH"
dub test --compiler=dmd --skip-registry=all
dub run --root=tests/consumer --compiler=dmd --skip-registry=all
dub run --root=tests/consumer --compiler=ldc2 --skip-registry=all
```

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

With MSVC 14.35, DMD 2.112.0, DMD 2.113.0 and LDC 1.43.0 also passed.
The consumer intentionally calls the CRT alongside HiGHS to catch duplicate
symbols in both debug and release builds.

## Linux x86-64

Run from the extracted HiGHS source directory, then return to the highsd
checkout for the DUB commands.

```sh
prefix=/absolute/path/to/prefix
cmake -S . -B build -DCMAKE_INSTALL_PREFIX="$prefix" \
    -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DHIGHSINT64=OFF \
    -DBUILD_SHARED_EXTRAS_LIB=OFF -DBUILD_TESTING=OFF -DBUILD_EXAMPLES=OFF \
    -DBUILD_CXX_EXE=OFF -DHIPO=OFF -DZLIB=OFF -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF
cmake --build build --config Release --parallel 4
cmake --install build --config Release
```

```sh
export HIGHS_INCLUDE_DIR="$prefix/include/highs"
export LIBRARY_PATH="$prefix/lib:${LIBRARY_PATH:-}"
export LD_LIBRARY_PATH="$prefix/lib:${LD_LIBRARY_PATH:-}"
dub test --compiler=ldc2 --skip-registry=all
```

With pkg-config, select the matching installation before running DUB.
The upstream includedir already includes the final `highs` directory.
Check that both paths point to the same prefix. The generated `highs.pc`
contains absolute paths and moving the installation can leave stale flags.

```sh
export PKG_CONFIG_PATH="$prefix/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
export HIGHS_INCLUDE_DIR="$(pkg-config --variable=includedir highs)"
pkg-config --cflags --libs highs
```

When using a distribution package, verify it supplies the complete header tree
and shared library for the same release. A Windows installation cannot serve
as a WSL installation.

## How the import works

DUB's `importPaths` points the D compiler at `interfaces/highs_c_api.h`.
`cImportPaths` gives the preprocessor its parent include root for
`lp_data/HighsCallbackStruct.h`, `util/HighsType.h`, `util/HighsInt.h` and
the generated `HConfig.h`. The latter selects the width of `HighsInt`.
Only the C declarations go through ImportC. CMake compiles the C++ implementation.

Use `import highsd.raw;` for upstream calls including the native one-shot
functions. Check the installation with
`dub run --root=tests/consumer --skip-registry=all` from the highsd checkout.
