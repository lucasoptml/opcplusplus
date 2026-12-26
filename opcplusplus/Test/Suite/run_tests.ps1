param(
    [string]$ExePath = "",
    [switch]$RequireCppCompile
)

$ErrorActionPreference = "Stop"

$SuiteDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Resolve-Path (Join-Path $SuiteDir "..\..\..")

if ([string]::IsNullOrWhiteSpace($ExePath)) {
    $ExePath = Join-Path $RepoRoot "opcplusplus\Distribution\bin\win32\Release\opcplusplus.exe"
}
$ExePath = (Resolve-Path $ExePath).Path

if (!(Test-Path $ExePath)) {
    throw "Compiler executable not found: $ExePath"
}

Write-Host "Running opC++ test suite against: $ExePath"

$script:Passed = 0
$script:Failed = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (!$Condition) {
        throw "Assertion failed: $Message"
    }
}

function Invoke-TestCase {
    param([string]$Name, [scriptblock]$Body)
    try {
        & $Body
        $script:Passed++
        Write-Host "  [PASS] $Name"
    }
    catch {
        $script:Failed++
        Write-Host "  [FAIL] $Name : $($_.Exception.Message)"
    }
}

$WorkRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("opcpp_suite_" + [System.Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $WorkRoot | Out-Null

try {
    # Copy fixture files into isolated temp workspace so source files/timestamps are untouched
    Copy-Item (Join-Path $SuiteDir "Oh") (Join-Path $WorkRoot "Oh") -Recurse
    Copy-Item (Join-Path $SuiteDir "Sub") (Join-Path $WorkRoot "Sub") -Recurse
    Copy-Item (Join-Path $SuiteDir "main.cpp") (Join-Path $WorkRoot "main.cpp")

    # -------------------------------------------------------------------------
    # Test 1: Trailing-slash -gd, multi-dir -ohd, opinclude, -globmode, -printxml
    # -------------------------------------------------------------------------
    Invoke-TestCase "Trailing-slash -gd, multi-dir -ohd, globmode, and XML output" {
        Push-Location $WorkRoot
        try {
            $out = & $ExePath -printxml -globmode -verbose -force `
                -ohd "Oh/" -ohd "Sub/Oh/" -d "." `
                -gd "Generated/Suite/" -doh "Oh/TestDialect.doh" 2>&1
            $rc = $LASTEXITCODE
            Assert-True ($rc -eq 0) "Expected exit code 0, got $rc.`n$($out -join "`n")"

            $oohIndex = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Generated\Suite\Generated.oohindex"))
            $ocppIndex = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Generated\Suite\Generated.ocppindex"))

            Assert-True ($oohIndex.Contains('#ifndef __Generated_Suite_Generated_oohindex__')) "Header index guard mismatch"
            Assert-True ($ocppIndex.Contains('#ifndef __Generated_Suite_Generated_ocppindex__')) "Source index guard mismatch"
            Assert-True (!$oohIndex.Contains('\')) "Header index must not contain backslashes"
            Assert-True (!$ocppIndex.Contains('\')) "Source index must not contain backslashes"

            Assert-True ($oohIndex.Contains('#include "Oh/TestDialect.doh.ooh"')) "Missing dialect include in header index"
            Assert-True ($oohIndex.Contains('#include "Oh/Base.oh.ooh"')) "Missing Oh/Base.oh.ooh in header index"
            Assert-True ($oohIndex.Contains('#include "Sub/Oh/Derived.oh.ooh"')) "Missing Sub/Oh/Derived.oh.ooh in header index"
            Assert-True ($oohIndex.Contains('OPCOMPILING_OOH_HEADING(Sub/Oh/Derived.oh)')) "Missing Sub/Oh/Derived.oh macro in header index"

            Assert-True ($ocppIndex.Contains('#include "Oh/Base.oh.ocpp"')) "Missing Oh/Base.oh.ocpp in source index"
            Assert-True ($ocppIndex.Contains('#include "Sub/Oh/Derived.oh.ocpp"')) "Missing Sub/Oh/Derived.oh.ocpp in source index"

            # Check generated .ooh file paths, include guards, #include, and #line depth tags
            $derivedOoh = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Generated\Suite\Sub\Oh\Derived.oh.ooh"))
            Assert-True ($derivedOoh.Contains('File:          Generated/Suite/Sub/Oh/Derived.oh.ooh')) "Derived.oh.ooh File banner mismatch"
            Assert-True ($derivedOoh.Contains('#ifndef __GENERATED_SUITE_SUB_OH_DERIVED_OH_OOH__HEADING')) "Derived.oh.ooh guard mismatch"
            Assert-True ($derivedOoh.Contains('#include "Generated/Suite/Oh/Base.oh.ooh"')) "opinclude generated path mismatch"
            Assert-True ($derivedOoh -match '#line 1 "[^"\\]+/Sub/Oh/Derived\.oh"//\[2,4\]') "Derived.oh.ooh #line path or [2,4] depth mismatch"

            $baseOoh = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Generated\Suite\Oh\Base.oh.ooh"))
            Assert-True ($baseOoh -match '#line 1 "[^"\\]+/Oh/Base\.oh"//\[2,3\]') "Base.oh.ooh #line path or [2,3] depth mismatch"

            # Check .depend uses forward slashes
            $derivedDepend = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Generated\Suite\Sub\Oh\Derived.oh.depend"))
            Assert-True ($derivedDepend.Contains("Oh/Base.oh")) "Derived.oh.depend missing Oh/Base.oh"
            Assert-True (!$derivedDepend.Contains('\')) "Derived.oh.depend must not contain backslashes"

            # Check XML stylesheet URI uses forward slashes and no double Css//
            $xmlHead = ([System.IO.File]::ReadAllLines((Join-Path $WorkRoot "Generated\Suite\Sub\Oh\Derived.oh.xml")) | Select-Object -First 6) -join "`n"
            Assert-True ($xmlHead -match 'file://[^"<\r\n]+/Css/visualize\.xsl') "XML stylesheet URI mismatch"
            Assert-True (!($xmlHead -match 'file://[^"<\r\n]*\\')) "XML file:// URI must not contain backslashes"
            Assert-True (!$xmlHead.Contains('Css//')) "XML file:// URI must not contain Css//"
        }
        finally {
            Pop-Location
        }
    }

    # -------------------------------------------------------------------------
    # Test 2: Compile and execute generated C++ reflection harness
    # -------------------------------------------------------------------------
    $clCmd = Get-Command cl.exe -ErrorAction SilentlyContinue
    if ($clCmd -or $RequireCppCompile) {
        Invoke-TestCase "Compile and run C++ harness against generated files" {
            Assert-True ($null -ne $clCmd) "cl.exe not found in PATH"
            Push-Location $WorkRoot
            try {
                $testExe = Join-Path $WorkRoot "suite_harness.exe"
                $clOut = & cl.exe /nologo /EHsc /I . /I "Generated/Suite" main.cpp "/Fe:$testExe" 2>&1
                $clRc = $LASTEXITCODE
                Assert-True ($clRc -eq 0) "cl.exe failed (exit $clRc):`n$($clOut -join "`n")"

                $runOut = & $testExe 2>&1
                $runRc = $LASTEXITCODE
                Assert-True ($runRc -eq 0) "Generated C++ test binary failed (exit $runRc):`n$($runOut -join "`n")"
                Assert-True (($runOut -join "`n").Contains("opC++ generated reflection test passed")) "Unexpected test binary output"
            }
            finally {
                Pop-Location
            }
        }
    }
    else {
        Write-Host "  [SKIP] Compile and run C++ harness (cl.exe not in PATH; run from VS DevCmd or pass -RequireCppCompile)"
    }

    # -------------------------------------------------------------------------
    # Test 3: Incremental rebuild, dependency tracking, and -clean
    # -------------------------------------------------------------------------
    Invoke-TestCase "Incremental up-to-date skip, -dependencies trigger, and -clean" {
        Push-Location $WorkRoot
        try {
            $depFile = Join-Path $WorkRoot "project.dep"
            Set-Content $depFile "v1"

            # Initial build with -dependencies
            $out1 = & $ExePath -globmode -verbose -ohd "Oh/" -ohd "Sub/Oh/" -d "." `
                -gd "Generated/Incr/" -doh "Oh/TestDialect.doh" -dependencies "project.dep" 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Initial incremental build failed"
            Assert-True (Test-Path "Generated/Incr/project.dep.target") "Missing dependency .target file"

            # Second run without -force should skip recompiling and skip globbing
            $out2 = (& $ExePath -globmode -verbose -ohd "Oh/" -ohd "Sub/Oh/" -d "." `
                -gd "Generated/Incr/" -doh "Oh/TestDialect.doh" -dependencies "project.dep" 2>&1) -join "`n"
            Assert-True ($LASTEXITCODE -eq 0) "Second incremental build failed"
            Assert-True ($out2.Contains("oohindex up to date, skipping")) "Expected oohindex to be skipped when up to date"
            Assert-True (!$out2.Contains("Compiling Oh/Base.oh")) "Expected Oh/Base.oh to be skipped when up to date"

            # Touching -dependencies file forces recompile
            Start-Sleep -Milliseconds 1100
            Set-Content $depFile "v2"
            $out3 = (& $ExePath -globmode -verbose -ohd "Oh/" -ohd "Sub/Oh/" -d "." `
                -gd "Generated/Incr/" -doh "Oh/TestDialect.doh" -dependencies "project.dep" 2>&1) -join "`n"
            Assert-True ($LASTEXITCODE -eq 0) "Dependency-triggered rebuild failed"
            Assert-True ($out3.Contains("Dependency is out of date, forcing recompile")) "Expected dependency rebuild notice"

            # Touching included Oh/Base.oh triggers rebuild of Sub/Oh/Derived.oh via .depend
            Start-Sleep -Milliseconds 1100
            (Get-Item "Oh/Base.oh").LastWriteTime = Get-Date
            $out4 = (& $ExePath -globmode -verbose -ohd "Oh/" -ohd "Sub/Oh/" -d "." `
                -gd "Generated/Incr/" -doh "Oh/TestDialect.doh" -dependencies "project.dep" 2>&1) -join "`n"
            Assert-True ($LASTEXITCODE -eq 0) "Included-file rebuild failed"
            Assert-True ($out4.Contains("Compiling Sub/Oh/Derived.oh")) "Expected Derived.oh to rebuild when included Base.oh changed"

            # -clean removes generated files, indexes, and target
            $out5 = & $ExePath -clean -ohd "Oh/" -ohd "Sub/Oh/" -d "." `
                -gd "Generated/Incr/" -doh "Oh/TestDialect.doh" -dependencies "project.dep" 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "-clean failed"
            Assert-True (!(Test-Path "Generated/Incr/Generated.oohindex")) "-clean did not remove Generated.oohindex"
            Assert-True (!(Test-Path "Generated/Incr/Generated.ocppindex")) "-clean did not remove Generated.ocppindex"
            Assert-True (!(Test-Path "Generated/Incr/Oh/Base.oh.ooh")) "-clean did not remove Base.oh.ooh"
            Assert-True (!(Test-Path "Generated/Incr/project.dep.target")) "-clean did not remove project.dep.target"
        }
        finally {
            Pop-Location
        }
    }

    # -------------------------------------------------------------------------
    # Test 4: Default -gd ("Generated/"), -gd ".", and -gd "./GenDot/"
    # -------------------------------------------------------------------------
    Invoke-TestCase "Default -gd, dot -gd, and dot-slash -gd" {
        $defaultDir = Join-Path $WorkRoot "DefaultTest"
        New-Item -ItemType Directory -Path $defaultDir | Out-Null
        Copy-Item (Join-Path $WorkRoot "Oh") (Join-Path $defaultDir "Oh") -Recurse
        Copy-Item (Join-Path $WorkRoot "Sub") (Join-Path $defaultDir "Sub") -Recurse

        Push-Location $defaultDir
        try {
            # Default -gd (omitted -> "Generated/")
            $out = & $ExePath -globmode -ohd "Oh/" -ohd "Sub/Oh/" -d "." -doh "Oh/TestDialect.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Default -gd failed"
            $idx = [System.IO.File]::ReadAllText((Join-Path $defaultDir "Generated\Generated.oohindex"))
            Assert-True ($idx.Contains('#include "Oh/Base.oh.ooh"')) "Default -gd index missing Oh/Base.oh.ooh"
            Assert-True ($idx.Contains('#include "Sub/Oh/Derived.oh.ooh"')) "Default -gd index missing Sub/Oh/Derived.oh.ooh"
            Assert-True (!$idx.Contains('\')) "Default -gd index must not contain backslashes"

            # -gd "./GenDot/"
            $out2 = & $ExePath -globmode -ohd "Oh/" -ohd "Sub/Oh/" -d "." -gd "./GenDot/" -doh "Oh/TestDialect.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "-gd ./GenDot/ failed"
            $idx2 = [System.IO.File]::ReadAllText((Join-Path $defaultDir "GenDot\Generated.oohindex"))
            Assert-True ($idx2.Contains('#include "Oh/Base.oh.ooh"')) "./GenDot/ index missing Oh/Base.oh.ooh"

            # -gd "."
            $dotOnly = Join-Path $WorkRoot "DotOnly"
            New-Item -ItemType Directory -Path $dotOnly | Out-Null
            Copy-Item (Join-Path $WorkRoot "Oh\Base.oh") (Join-Path $dotOnly "Base.oh")
            Copy-Item (Join-Path $WorkRoot "Oh\TestDialect.doh") (Join-Path $dotOnly "TestDialect.doh")
            Push-Location $dotOnly
            try {
                $out3 = & $ExePath -globmode -oh "Base.oh" -gd "." -doh "TestDialect.doh" -force 2>&1
                Assert-True ($LASTEXITCODE -eq 0) "-gd . failed"
                $idx3 = [System.IO.File]::ReadAllText((Join-Path $dotOnly "Generated.oohindex"))
                Assert-True ($idx3.Contains('#include "Base.oh.ooh"')) "-gd . index missing Base.oh.ooh"
            }
            finally {
                Pop-Location
            }
        }
        finally {
            Pop-Location
        }
    }

    # -------------------------------------------------------------------------
    # Test 5: Parent-relative ../ paths (ToGeneratedPath <-> FromGeneratedPath)
    # -------------------------------------------------------------------------
    Invoke-TestCase "Parent-relative ../ input paths and globbing round-trip" {
        Push-Location (Join-Path $WorkRoot "Sub")
        try {
            $out = & $ExePath -globmode -oh "../Oh/Base.oh" -doh "../Oh/TestDialect.doh" -gd "Generated/Parent/" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Parent-relative build failed"
            Assert-True (Test-Path "Generated/Parent/_/Oh/Base.oh.ooh") "Expected _/Oh/Base.oh.ooh output path"

            $idx = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Sub\Generated\Parent\Generated.oohindex"))
            Assert-True ($idx.Contains('#include "_/Oh/TestDialect.doh.ooh"')) "Missing dialect _/ include in parent-relative index"
            Assert-True ($idx.Contains('OPCOMPILING_OOH_HEADING(../Oh/Base.oh)')) "Globber failed to round-trip _/ back to ../Oh/Base.oh"
            Assert-True (!$idx.Contains('\')) "Parent-relative index must not contain backslashes"
        }
        finally {
            Pop-Location
        }
    }

    # -------------------------------------------------------------------------
    # Test 6: Regex modifier validation and normalized error paths
    # -------------------------------------------------------------------------
    Invoke-TestCase "Regex modifier rejection and normalized error path output" {
        $badOh = Join-Path $WorkRoot "Oh\BadModifier.oh"
        Set-Content $badOh "opclass Bad { tag(123invalid) int x; };"

        Push-Location (Join-Path $WorkRoot "Sub")
        try {
            $errOut = (& $ExePath -oh "../Oh/BadModifier.oh" -doh "../Oh/TestDialect.doh" -gd "Generated/Err/" -force 2>&1) -join "`n"
            $rc = $LASTEXITCODE
            Assert-True ($rc -ne 0) "Expected non-zero exit code for invalid regex modifier value"
            $expectedPath = Join-Path $WorkRoot "Oh\BadModifier.oh"
            Assert-True ($errOut.Contains("$expectedPath(1) : error :")) "Expected normalized native error path '$expectedPath(1) : error :' in:`n$errOut"
        }
        finally {
            Pop-Location
        }
    }
}
finally {
    if (Test-Path $WorkRoot) {
        Remove-Item $WorkRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host ""
Write-Host "Summary: $($script:Passed) passed, $($script:Failed) failed"
if ($script:Failed -gt 0) {
    exit 1
}
exit 0
