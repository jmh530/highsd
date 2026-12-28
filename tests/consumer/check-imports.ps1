# Run after building the consumer with the stock Windows DLL and import library.
param([string]$Executable = "$PSScriptRoot\build\highsd-consumer.exe")
$ErrorActionPreference = 'Stop'

$table = & dumpbin.exe /nologo /imports:highs.dll $Executable
if ($LASTEXITCODE) { throw "Cannot inspect $Executable" }

# Each named import has a hexadecimal hint and a symbol name.
$imports = @(
    foreach ($line in $table) {
        if ($line -cmatch '^\s+[0-9A-F]+\s+([A-Za-z_?@]\S*)\s*$') { $Matches[1] }
    }
)
if ($imports -cnotcontains 'Highs_version') {
    throw "Missing Highs_version import in $Executable"
}
$unexpected = $imports -cnotmatch '^Highs_'
if ($unexpected) {
    throw "Unexpected imports from highs.dll in $Executable - $unexpected"
}
Write-Output "Verified $($imports.Count) HiGHS C imports in $Executable"
