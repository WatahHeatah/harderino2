$env:Path = "$qt/bin;$hard/$openSslName/bin;$env:Path"
$env:QT_PLUGIN_PATH = Join-Path $qt 'plugins'
$env:QT_QPA_PLATFORM = 'offscreen'
$testTargets = [ordered]@{
    qtbase = @('tst_qbytearray','tst_qregularexpression','tst_qcryptographichash',
        'tst_qimagereader','tst_qimagewriter','tst_qsslcipher','tst_qsslkey','tst_qnetworkrequest')
    qtsvg = @('tst_qsvgrenderer','tst_qsvgdevice','tst_qsvgplugin','tst_qicon_svg','tst_qsvggenerator')
    qtimageformats = @('tst_qdds','tst_qicns','tst_qtga','tst_qtiff','tst_qwbmp','tst_qwebp')
}
$failed = @()
foreach ($module in $testTargets.Keys) {
    $out = Join-Path $work $module
    $targets = $testTargets[$module]
    try {
        Invoke-DependencyCommand $cmake (@('--build',$out,'--parallel',"$Jobs",'--target') + $targets) "$module-test-build.log"
        Invoke-DependencyCommand $ctest @('--test-dir',$out,'-R',("^($($targets -join '|'))$"),
            '--output-on-failure','--no-tests=error','--parallel','1',
            '--output-junit',"$hardLogs/$module-test.junit.xml") "$module-test.log"
    } catch {
        $failed += $module
        Write-Warning $_
    }
}
if ($failed) { throw "Qt dependency tests need attention in: $($failed -join ', ')." }
