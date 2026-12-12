$env:Path = "$qt/bin;$hard/$openSslName/bin;$env:Path"
$env:QT_PLUGIN_PATH = Join-Path $qt 'plugins'
$env:QT_QPA_PLATFORM = 'offscreen'
$qtTestName = if ($HarfBuzzVariant) { "qt-$qtVersion-$hbName" } else { "qt-$qtVersion" }
$qtTestLogs = Join-Path $dependencyRoot "logs/$nativeToolchain/$qtTestName"
$testTargets = [ordered]@{
    qtbase = @('tst_qbytearray','tst_qregularexpression','tst_qcryptographichash',
        'tst_qimagereader','tst_qimagewriter','tst_qmovie',
        'tst_qsslcipher','tst_qsslkey','tst_qnetworkrequest','tst_qwidgetsvariant')
    qtsvg = @('tst_qsvgrenderer','tst_qsvgcss','tst_qsvgplugin','tst_qicon_svg','tst_qsvggenerator')
    qtimageformats = @('tst_qicns','tst_qtga','tst_qtiff','tst_qwbmp','tst_qwebp')
}
if ($HarfBuzzVariant) {
    $testTargets.qtbase += 'tst_qstring'
}
$failed = @()
foreach ($module in $testTargets.Keys) {
    $out = Join-Path $qtWork $module
    $targets = $testTargets[$module]
    try {
        Update-HardenedLinkPool $out $cmake $LinkJobs
        Invoke-DependencyCommand $cmake (@('--build',$out,'--parallel',"$Jobs",'--target') + $targets) "$module-test-build.log"
        Invoke-DependencyCommand $ctest @('--test-dir',$out,'-R',("^($($targets -join '|'))$"),
            '--output-on-failure','--no-tests=error','--parallel','1',
            '--output-junit',"$qtTestLogs/$module-test.junit.xml") "$module-test.log"
    } catch {
        $failed += $module
        Write-Warning $_
    }
}
if ($failed) { throw "Qt dependency tests need attention in: $($failed -join ', ')." }

# This test exercises the real Windows platform plugin.
$env:QT_QPA_PLATFORM = 'windows'
$out = Join-Path $qtWork 'qtbase'
$windowsTargets = @('tst_qwindowswindowclassregistry','tst_qfontmetrics')
if ($HarfBuzzVariant) {
    $windowsTargets += @('tst_qcomplextext','tst_qfont','tst_qfontengine','tst_qfontdatabase')
}
Invoke-DependencyCommand $cmake (@('--build',$out,'--parallel',"$Jobs",'--target') + $windowsTargets) `
    'qtbase-windows-test-build.log'
Invoke-DependencyCommand $ctest @('--test-dir',$out,'-R',("^($($windowsTargets -join '|'))$"),
    '--output-on-failure','--no-tests=error',
    '--output-junit',"$qtTestLogs/qtbase-windows-test.junit.xml") 'qtbase-windows-test.log'
