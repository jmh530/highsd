# Building HiGHS

Use a matching shared library and development headers from [HiGHS 1.16.1](https://github.com/ERGO-Code/HiGHS/releases/tag/v1.16.1).
Unpack the release outside the checkout. Run these commands from the extracted
source directory with an absolute installation prefix. Use a prefix without
spaces for ImportC preprocessor arguments. On Windows use Visual Studio 2022
with the C++ workload, adding `-G "Visual Studio 17 2022" -A x64` to configure.

```sh
cmake -S . -B build -DCMAKE_INSTALL_PREFIX=/absolute/path/to/prefix -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DBUILD_SHARED_EXTRAS_LIB=OFF -DBUILD_TESTING=OFF -DBUILD_EXAMPLES=OFF -DBUILD_CXX_EXE=OFF -DHIPO=OFF -DZLIB=OFF -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF -DHIGHSINT64=OFF
cmake --build build --config Release --parallel 4
cmake --install build --config Release
```

Use a separate build directory and prefix for `-DHIGHSINT64=ON`. Rebuild D
code and all consumers with `--force` when changing headers or integer widths.
Keep just the matching library on the runtime search path.

## Windows x64 (PowerShell)

```powershell
$prefix = 'C:\local\highs'
$env:HIGHS_INCLUDE_DIR = "$prefix\include\highs"
$env:HIGHS_LIB_DIR = "$prefix\lib"
$env:PATH = "$prefix\bin;$env:PATH"
dub test --compiler=dmd --skip-registry=all
```

On MSVC 14.35, link.exe crashed while generating debug symbols for the
DMD consumer. Set `$env:_LINK_ = '/DEBUG:NONE'` in a temporary PowerShell
session if affected. This disables PDB generation and keeps D runtime checks.
The upstream DLL also exports CRT symbols. If a consumer gets duplicate
`printf` definitions, generate an import library limited to the C API in an
x64 Developer PowerShell session and use it instead of the default one.

```powershell
$env:HIGHS_LIB_DIR = "$prefix\capi"
New-Item -ItemType Directory -Force $env:HIGHS_LIB_DIR | Out-Null
$symbols = dumpbin /exports "$prefix\bin\highs.dll" | ForEach-Object {
    if ($_ -match '^\s*\d+\s+\w+\s+\w+\s+(Highs_\w+)\b') { $Matches[1] }
}
@('LIBRARY highs.dll', 'EXPORTS') + $symbols | Set-Content -Encoding ascii "$prefix\capi\highs.def"
lib.exe /machine:x64 "/def:$prefix\capi\highs.def" "/out:$prefix\capi\highs.lib"
```

## Linux x86-64

```sh
prefix=/absolute/path/to/prefix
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
