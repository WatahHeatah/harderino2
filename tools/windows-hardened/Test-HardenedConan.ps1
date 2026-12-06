# Compile test drivers against the exact static archives built by Conan.
$conanOutput = Join-Path $hard 'conan'
function Get-PackageFolder([string] $File, [string] $Package) {
    $folder = Get-Content "$conanOutput/$File" |
        Select-String "set\($($Package)_PACKAGE_FOLDER_RELEASE `"([^`"]+)`"\)" |
        Select-Object -First 1
    if (-not $folder) { throw "Cannot resolve the hardened $Package package." }
    $folder.Matches[0].Groups[1].Value
}

$zlibPackage = Get-PackageFolder 'ZLIB-release-x86_64-data.cmake' 'zlib'
$hunspell = Get-PackageFolder 'hunspell-release-x86_64-data.cmake' 'hunspell'
$folder = Join-Path $work 'conan-checks'
New-Item -ItemType Directory -Force $folder | Out-Null
$cl = (Get-Command cl.exe).Source
$options = @('/nologo','/O2','/Ob2','/MD') + ($hardCompilerFlags -split ' ')
$link = @('/link') + ($hardLinkerFlags -split ' ')
$rootZlib = Join-Path (Split-Path $zlibPackage) 'b/src'
$hunspellCorpus = Join-Path (Split-Path $hunspell) 'b/src/tests'

@'
#include <hunspell/hunspell.h>
#include <fstream>
#include <iostream>
#include <string>

int main(int argc, char** argv) {
    if (argc != 3) return 1;
    const std::string base = std::string(argv[1]) + "/" + argv[2];
    Hunhandle* spell = Hunspell_create((base + ".aff").c_str(), (base + ".dic").c_str());
    if (!spell) return 1;
    int checked = 0;
    int failed = 0;
    for (const auto* extension : {".good", ".wrong"}) {
        std::ifstream words(base + extension);
        if (!words) {
            ++failed;
            continue;
        }
        for (std::string word; std::getline(words, word);) {
            if (word.empty()) continue;
            ++checked;
            const bool expected = std::string(extension) == ".good";
            if ((Hunspell_spell(spell, word.c_str()) != 0) != expected) {
                std::cerr << "Unexpected spell result for " << word << '\n';
                ++failed;
            }
        }
    }
    Hunspell_destroy(spell);
    std::cout << checked << " upstream words checked, " << failed << " failures\n";
    return !checked || failed;
}
'@ | Set-Content -LiteralPath "$folder/check-hunspell.cpp" -Encoding ascii

Push-Location $folder
try {
    Invoke-DependencyCommand $cl ($options + @("/I$zlibPackage/include", "$rootZlib/test/example.c",
        "$zlibPackage/lib/zlib.lib", '/Fe:zlib-example.exe') + $link) 'zlib-test-build.log'
    Invoke-DependencyCommand "$folder/zlib-example.exe" @('test.gz') 'zlib-test.log'
    Invoke-DependencyCommand $cl ($options + @('/EHsc','/DHUNSPELL_STATIC',"/I$hunspell/include",
        'check-hunspell.cpp',"$hunspell/lib/hunspell.lib",'/Fe:check-hunspell.exe') + $link) 'hunspell-test-build.log'
    Invoke-DependencyCommand "$folder/check-hunspell.exe" @($hunspellCorpus,'base') 'hunspell-test.log'
} finally {
    Pop-Location
}
