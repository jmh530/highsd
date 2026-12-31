# Build the documentation site

The site combines the [first solve](../README.md#a-first-solve), the
[model guide](../docs/guide.md) and the API reference generated from
the Ddoc comments in `source/highsd`. You can open the result directly in
a browser, including search and the interactive plot on the home page.

## Preview a checkout

Install DMD and DUB and follow the [native setup guide](../docs/native.md)
to set `HIGHS_INCLUDE_DIR`. It should contain `HConfig.h` and the
`interfaces` directory. Run the command for your shell from the highsd
repository root. DUB downloads [ddoc-site](https://code.dlang.org/packages/ddoc-site)
on first use. The site generator needs the configured headers and a C
preprocessor. It does not link the HiGHS library.

### Linux

```sh
dmd=$(command -v dmd)
C_INCLUDE_PATH="$HIGHS_INCLUDE_DIR${C_INCLUDE_PATH:+:$C_INCLUDE_PATH}" \
    dub run ddoc-site@0.3.0 --compiler="$dmd" -- build --output build/site \
    --compiler "$dmd" --import "$HIGHS_INCLUDE_DIR/interfaces"
```

### Windows PowerShell

```powershell
$dmd = (Get-Command dmd).Source
$previous = $env:INCLUDE
try {
    $env:INCLUDE = "$env:HIGHS_INCLUDE_DIR;$previous"
    dub run ddoc-site@0.3.0 --compiler="$dmd" -- build --output build/site `
        --compiler "$dmd" --import "$env:HIGHS_INCLUDE_DIR/interfaces"
} finally {
    $env:INCLUDE = $previous
}
```

The first `--compiler` builds the generator. The second selects the compiler
for Ddoc. DMD uses `--import` to find `highs_c_api.h` in `interfaces`.
The C preprocessor uses `C_INCLUDE_PATH` or `INCLUDE` to find the nested
headers, including `HConfig.h`, from the directory above it.

Open `build/site/index.html`. Press **/** and search for `Solver.changeColCosts`
to jump to the overloads for changing several costs. Try **Limit y to 2**
on the home page and compare the minimum with the
[second solve](../README.md#modify-and-solve-again).

Use a fresh output directory for each build, such as `build/site-2`.
The generator checks internal links and refuses to overwrite an existing
directory. To build only the [API pages](../docs/guide.md#api-reference)
with DMD or LDC, you can use DUB offline.

## Maintain the site

[ddoc-site.json](../ddoc-site.json) lists the pages in navigation order.
The home page starts with [the plot and introduction](intro.html) and
continues from **A first solve** in the README. If the example changes,
check the feasible regions, objective lines and both minima in the plot.
Edit the guides and Ddoc comments in place. Keep generated files out of Git.

The [documentation workflow](../.github/workflows/docs.yml) checks pull
requests and pushes to `master`. It runs CMake to generate `HConfig.h`
and uses the matching HiGHS 1.16.1 source headers. The workflow selects
32-bit indices. Your local preview reflects your own headers.

## Publish an approved update

The site documents the selected revision of `master`, which can include
changes since the latest DUB release. To publish from `jmh530/highsd`,
select **GitHub Actions** as the Pages source in the repository settings.
Run the **Documentation** workflow on `master` with **Publish the site
from master to GitHub Pages** checked. Ordinary pushes and pull requests
only build and check the site.
