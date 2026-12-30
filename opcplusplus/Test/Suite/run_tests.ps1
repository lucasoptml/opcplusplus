param(
    [string]$ExePath = "",
    [switch]$RequireCppCompile
)

$ErrorActionPreference = "Stop"

$SuiteDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = (Resolve-Path (Join-Path $SuiteDir "..\..\..")).Path
$DialectDir = Join-Path $RepoRoot "opcplusplus\Distribution\opcpp\dialects"
$IsWin = ($env:OS -eq "Windows_NT") -or ($PSVersionTable.Platform -eq "Win32NT") -or ($null -eq $PSVersionTable.Platform)

if ([string]::IsNullOrWhiteSpace($ExePath)) {
    if ($IsWin) {
        $ExePath = Join-Path $RepoRoot "opcplusplus\Distribution\bin\win32\Release\opcplusplus.exe"
    }
    else {
        $ExePath = Join-Path $RepoRoot "build\opcplusplus"
    }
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

function Find-CppCompiler {
    if ($IsWin) {
        $cl = Get-Command cl.exe -ErrorAction SilentlyContinue
        if ($cl) { return @{ Kind = "msvc"; Cmd = $cl.Source } }
    }
    foreach ($name in @("clang++", "g++", "c++")) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd) { return @{ Kind = "posix"; Cmd = $cmd.Source } }
    }
    return $null
}

function Compile-And-Run-Cpp {
    param(
        [hashtable]$Compiler,
        [string]$SourceFile,
        [string]$OutExe,
        [string[]]$IncludeDirs,
        [string]$Standard = "",
        [string]$ExpectedOutput = "",
        [string[]]$Defines = @()
    )
    if ($Compiler.Kind -eq "msvc") {
        $args = @("/nologo", "/EHsc", "/W3")
        if ($Defines -contains "OPCPP_SIMDJSON_SOURCE") { $args += "/bigobj" }
        if ($Standard -eq "c++14") { $args += "/std:c++14" }
        elseif ($Standard -eq "c++17") { $args += "/std:c++17" }
        elseif ($Standard -eq "c++20") { $args += "/std:c++20" }
        elseif ($Standard -eq "c++23") { $args += "/std:c++latest" }
        foreach ($def in $Defines) { $args += "/D$def" }
        foreach ($inc in $IncludeDirs) { $args += "/I"; $args += $inc }
        $args += $SourceFile
        $args += "/Fe:$OutExe"
        $out = & $Compiler.Cmd @args 2>&1
    }
    else {
        $args = @("-Wall", "-Wno-unused-function", "-Wno-unused-variable")
        if ($Standard) { $args += "-std=$Standard" }
        foreach ($def in $Defines) { $args += "-D$def" }
        foreach ($inc in $IncludeDirs) { $args += "-I$inc" }
        $args += $SourceFile
        $args += "-o"
        $args += $OutExe
        $out = & $Compiler.Cmd @args 2>&1
    }
    $rc = $LASTEXITCODE
    Assert-True ($rc -eq 0) "C++ compile ($Standard) failed (exit $rc):`n$($out -join "`n")"

    $runOut = & $OutExe 2>&1
    $runRc = $LASTEXITCODE
    Assert-True ($runRc -eq 0) "Compiled test binary ($Standard) failed (exit $runRc):`n$($runOut -join "`n")"
    if (![string]::IsNullOrEmpty($ExpectedOutput)) {
        Assert-True (($runOut -join "`n").Contains($ExpectedOutput)) "Unexpected binary output ($Standard): $($runOut -join "`n")"
    }
}

$WorkRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("opcpp_suite_" + [System.Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $WorkRoot | Out-Null

try {
    # Copy fixture files into isolated temp workspace so source files/timestamps are untouched
    Copy-Item (Join-Path $SuiteDir "Oh") (Join-Path $WorkRoot "Oh") -Recurse
    Copy-Item (Join-Path $SuiteDir "Sub") (Join-Path $WorkRoot "Sub") -Recurse
    Copy-Item (Join-Path $SuiteDir "Cxx23") (Join-Path $WorkRoot "Cxx23") -Recurse
    Copy-Item (Join-Path $SuiteDir "Compact") (Join-Path $WorkRoot "Compact") -Recurse
    Copy-Item (Join-Path $SuiteDir "main.cpp") (Join-Path $WorkRoot "main.cpp")

    $CppCompiler = Find-CppCompiler
    $ExeExt = if ($IsWin) { ".exe" } else { "" }

    Invoke-TestCase "Version output, generated logo and reproducible reflected types" {
        $versionText = & $ExePath -version 2>&1
        Assert-True ($LASTEXITCODE -eq 0) "Version query failed"
        Assert-True (($versionText -join " ") -match 'opC\+\+ Compiler v\. \d+\.\d+\.\d+') "Missing compiler version"
        $retiredText = 'demo version|evaluation use|non-commercial|buy to remove|licensing restrictions'
        Assert-True (!(($versionText -join " ") -match $retiredText)) "Retired message in version output"
        $invalid = & $ExePath -license unused -version 2>&1
        Assert-True ($LASTEXITCODE -ne 0 -and ($invalid -join " ") -match 'Unknown Argument\s*:\s*license') "The retired -license option must be rejected"

        Push-Location $WorkRoot
        try {
            [IO.File]::WriteAllText((Join-Path $WorkRoot "LogoProbe.oh"), 'opstruct LogoProbe { int value; };')
            $first = @{}
            foreach ($pass in 1, 2) {
                $output = & $ExePath -oh LogoProbe.oh -gd LogoOut -d $DialectDir -doh opc++dialect.doh -force 2>&1
                Assert-True ($LASTEXITCODE -eq 0) "LogoProbe generation failed"
                Assert-True (!(($output -join " ") -match $retiredText)) "Retired message in compiler output"
                foreach ($suffix in "ooh", "ocpp") {
                    $file = "LogoOut/LogoProbe.oh.$suffix"
                    $code = [IO.File]::ReadAllText((Join-Path $WorkRoot $file))
                    Assert-True ($code.Contains('MMOZMDDDNM?')) "Missing ASCII logo in $file"
                    Assert-True ($code -notmatch $retiredText) "Retired message in $file"
                    Assert-True ($code -notmatch '\bclass LogoProbe[a-j]+\b') "Unexpected watermark class in $file"
                    if ($pass -eq 1) { $first[$suffix] = $code }
                    else { Assert-True ($first[$suffix] -ceq $code) "Regeneration changed $file" }
                }
            }
        }
        finally {
            Pop-Location
        }
    }

    # -------------------------------------------------------------------------
    # Test 1: Trailing-slash -gd, multi-dir -ohd, opinclude, -globmode, -printxml
    # -------------------------------------------------------------------------
    Invoke-TestCase "Trailing-slash -gd, multi-dir -ohd, globmode, and XML output" {
        Push-Location $WorkRoot
        try {
            $out = & $ExePath -printxml -globmode -verbose -force `
                -ohd "Oh/" -ohd "Sub/Oh/" -d "." -d $DialectDir `
                -gd "Generated/Suite/" -doh "Oh/TestDialect.doh" 2>&1
            $rc = $LASTEXITCODE
            Assert-True ($rc -eq 0) "Expected exit code 0, got $rc.`n$($out -join "`n")"

            $oohIndex = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Generated/Suite/Generated.oohindex"))
            $ocppIndex = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Generated/Suite/Generated.ocppindex"))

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
            $derivedOoh = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Generated/Suite/Sub/Oh/Derived.oh.ooh"))
            Assert-True ($derivedOoh.Contains('File:          Generated/Suite/Sub/Oh/Derived.oh.ooh')) "Derived.oh.ooh File banner mismatch"
            Assert-True ($derivedOoh.Contains('#ifndef __GENERATED_SUITE_SUB_OH_DERIVED_OH_OOH__HEADING')) "Derived.oh.ooh guard mismatch"
            Assert-True ($derivedOoh.Contains('#include "Generated/Suite/Oh/Base.oh.ooh"')) "opinclude generated path mismatch"
            Assert-True ($derivedOoh -match '#line 1 "[^"\\]+/Sub/Oh/Derived\.oh"//\[2,4\]') "Derived.oh.ooh #line path or [2,4] depth mismatch"

            $baseOoh = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Generated/Suite/Oh/Base.oh.ooh"))
            Assert-True ($baseOoh -match '#line 1 "[^"\\]+/Oh/Base\.oh"//\[2,3\]') "Base.oh.ooh #line path or [2,3] depth mismatch"

            # Check .depend uses forward slashes
            $derivedDepend = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Generated/Suite/Sub/Oh/Derived.oh.depend"))
            Assert-True ($derivedDepend.Contains("Oh/Base.oh")) "Derived.oh.depend missing Oh/Base.oh"
            Assert-True (!$derivedDepend.Contains('\')) "Derived.oh.depend must not contain backslashes"

            # Descriptions belong to the declarations, even without a map using the modifier.
            [xml]$dialect = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Generated/Suite/Oh/TestDialect.doh.xml"))
            foreach ($name in "opclass","opstruct","openum") {
                $kind = if ($name -eq "openum") { "Enumeration" } else { "Category" }
                $doc = $dialect.SelectSingleNode("//$kind[Name='$name']/Description[normalize-space()]")
                Assert-True ($null -ne $doc) "Missing description for $name"
            }
            foreach ($name in "native","transient","opreflect","opstatic","tag") {
                $doc = $dialect.SelectSingleNode("//Category[Name='opclass']/Modifier[Name='$name' and Type='Data']/Description[normalize-space()]")
                Assert-True ($null -ne $doc) "Missing data modifier description for $name"
            }

            # Check XML stylesheet URI uses forward slashes and no double Css//
            $xmlHead = ([System.IO.File]::ReadAllLines((Join-Path $WorkRoot "Generated/Suite/Sub/Oh/Derived.oh.xml")) | Select-Object -First 6) -join "`n"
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
    if ($CppCompiler -or $RequireCppCompile) {
        Invoke-TestCase "Compile and run C++ harness against generated files" {
            Assert-True ($null -ne $CppCompiler) "C++ compiler not found in PATH"
            Push-Location $WorkRoot
            try {
                $testExe = Join-Path $WorkRoot ("suite_harness" + $ExeExt)
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "main.cpp" -OutExe $testExe `
                    -IncludeDirs @(".", "Generated/Suite") -Standard "c++20" `
                    -ExpectedOutput "opC++ generated reflection test passed"
            }
            finally {
                Pop-Location
            }
        }
    }
    else {
        Write-Host "  [SKIP] Compile and run C++ harness (no C++ compiler in PATH; pass -RequireCppCompile to enforce)"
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
            $out1 = & $ExePath -globmode -verbose -ohd "Oh/" -ohd "Sub/Oh/" -d "." -d $DialectDir `
                -gd "Generated/Incr/" -doh "Oh/TestDialect.doh" -dependencies "project.dep" 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Initial incremental build failed"
            Assert-True (Test-Path "Generated/Incr/project.dep.target") "Missing dependency .target file"

            # Second run without -force should skip recompiling and skip globbing
            $out2 = (& $ExePath -globmode -verbose -ohd "Oh/" -ohd "Sub/Oh/" -d "." -d $DialectDir `
                -gd "Generated/Incr/" -doh "Oh/TestDialect.doh" -dependencies "project.dep" 2>&1) -join "`n"
            Assert-True ($LASTEXITCODE -eq 0) "Second incremental build failed"
            Assert-True ($out2.Contains("oohindex up to date, skipping")) "Expected oohindex to be skipped when up to date"
            Assert-True (!$out2.Contains("Compiling Oh/Base.oh")) "Expected Oh/Base.oh to be skipped when up to date"

            # Touching -dependencies file forces recompile
            Start-Sleep -Milliseconds 1100
            Set-Content $depFile "v2"
            $out3 = (& $ExePath -globmode -verbose -ohd "Oh/" -ohd "Sub/Oh/" -d "." -d $DialectDir `
                -gd "Generated/Incr/" -doh "Oh/TestDialect.doh" -dependencies "project.dep" 2>&1) -join "`n"
            Assert-True ($LASTEXITCODE -eq 0) "Dependency-triggered rebuild failed"
            Assert-True ($out3.Contains("Dependency is out of date, forcing recompile")) "Expected dependency rebuild notice"

            # Touching included Oh/Base.oh triggers rebuild of Sub/Oh/Derived.oh via .depend
            Start-Sleep -Milliseconds 1100
            (Get-Item "Oh/Base.oh").LastWriteTime = Get-Date
            $out4 = (& $ExePath -globmode -verbose -ohd "Oh/" -ohd "Sub/Oh/" -d "." -d $DialectDir `
                -gd "Generated/Incr/" -doh "Oh/TestDialect.doh" -dependencies "project.dep" 2>&1) -join "`n"
            Assert-True ($LASTEXITCODE -eq 0) "Included-file rebuild failed"
            Assert-True ($out4.Contains("Compiling Sub/Oh/Derived.oh")) "Expected Derived.oh to rebuild when included Base.oh changed"

            # -clean removes generated files, indexes, and target
            $out5 = & $ExePath -clean -ohd "Oh/" -ohd "Sub/Oh/" -d "." -d $DialectDir `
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
            $out = & $ExePath -globmode -ohd "Oh/" -ohd "Sub/Oh/" -d "." -d $DialectDir -doh "Oh/TestDialect.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Default -gd failed"
            $idx = [System.IO.File]::ReadAllText((Join-Path $defaultDir "Generated/Generated.oohindex"))
            Assert-True ($idx.Contains('#include "Oh/Base.oh.ooh"')) "Default -gd index missing Oh/Base.oh.ooh"
            Assert-True ($idx.Contains('#include "Sub/Oh/Derived.oh.ooh"')) "Default -gd index missing Sub/Oh/Derived.oh.ooh"
            Assert-True (!$idx.Contains('\')) "Default -gd index must not contain backslashes"

            # -gd "./GenDot/"
            $out2 = & $ExePath -globmode -ohd "Oh/" -ohd "Sub/Oh/" -d "." -d $DialectDir -gd "./GenDot/" -doh "Oh/TestDialect.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "-gd ./GenDot/ failed"
            $idx2 = [System.IO.File]::ReadAllText((Join-Path $defaultDir "GenDot/Generated.oohindex"))
            Assert-True ($idx2.Contains('#include "Oh/Base.oh.ooh"')) "./GenDot/ index missing Oh/Base.oh.ooh"

            # -gd "."
            $dotOnly = Join-Path $WorkRoot "DotOnly"
            New-Item -ItemType Directory -Path $dotOnly | Out-Null
            Copy-Item (Join-Path $WorkRoot "Oh/Base.oh") (Join-Path $dotOnly "Base.oh")
            Copy-Item (Join-Path $WorkRoot "Oh/TestDialect.doh") (Join-Path $dotOnly "TestDialect.doh")
            Push-Location $dotOnly
            try {
                $out3 = & $ExePath -globmode -oh "Base.oh" -d $DialectDir -gd "." -doh "TestDialect.doh" -force 2>&1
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
    # Test 5: Parent-relative ../ paths (ToGeneratedPath <-> FromGeneratedPath + Globber #include)
    # -------------------------------------------------------------------------
    Invoke-TestCase "Parent-relative ../ input paths, globbing round-trip, and valid #include" {
        Push-Location (Join-Path $WorkRoot "Sub")
        try {
            $out = & $ExePath -globmode -oh "../Oh/Base.oh" -d $DialectDir -doh "../Oh/TestDialect.doh" -gd "Generated/Parent/" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Parent-relative build failed"
            Assert-True (Test-Path "Generated/Parent/_/Oh/Base.oh.ooh") "Expected _/Oh/Base.oh.ooh output path"

            $idx = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Sub/Generated/Parent/Generated.oohindex"))
            $srcIdx = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Sub/Generated/Parent/Generated.ocppindex"))
            Assert-True ($idx.Contains('#include "_/Oh/TestDialect.doh.ooh"')) "Missing dialect _/ include in parent-relative index"
            Assert-True ($idx.Contains('#include "_/Oh/Base.oh.ooh"')) "Expected _/Oh/Base.oh.ooh include in parent-relative header index"
            Assert-True ($srcIdx.Contains('#include "_/Oh/Base.oh.ocpp"')) "Expected _/Oh/Base.oh.ocpp include in parent-relative source index"
            Assert-True ($idx.Contains('OPCOMPILING_OOH_HEADING(../Oh/Base.oh)')) "Globber failed to round-trip _/ back to ../Oh/Base.oh"
            Assert-True (!$idx.Contains('\')) "Parent-relative index must not contain backslashes"

            if ($CppCompiler) {
                $parentCpp = Join-Path $WorkRoot "Sub/parent_check.cpp"
                @'
#include "Generated/Parent/Generated.oohindex"
#include "Generated/Parent/Generated.ocppindex"
#include <iostream>
int main() { Vec2 v; v.x = 42.0f; std::cout << "PARENT_GLOB_OK:" << (int)v.x << std::endl; return 0; }
'@ | Set-Content $parentCpp
                $parentExe = Join-Path $WorkRoot ("Sub/parent_check" + $ExeExt)
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile $parentCpp -OutExe $parentExe `
                    -IncludeDirs @(".", "Generated/Parent") -Standard "c++20" -ExpectedOutput "PARENT_GLOB_OK:42"
            }
        }
        finally {
            Pop-Location
        }
    }

    # -------------------------------------------------------------------------
    # Test 6: Regex modifier validation and normalized error paths
    # -------------------------------------------------------------------------
    Invoke-TestCase "Regex modifier rejection and normalized error path output" {
        $badOh = Join-Path $WorkRoot "Oh/BadModifier.oh"
        Set-Content $badOh "opclass Bad { tag(123invalid) int x; };"

        Push-Location (Join-Path $WorkRoot "Sub")
        try {
            $errOut = (& $ExePath -oh "../Oh/BadModifier.oh" -d $DialectDir -doh "../Oh/TestDialect.doh" -gd "Generated/Err/" -force 2>&1) -join "`n"
            $rc = $LASTEXITCODE
            Assert-True ($rc -ne 0) "Expected non-zero exit code for invalid regex modifier value"
            $expectedPath = (Resolve-Path $badOh).Path
            $altPath = $expectedPath.Replace('\', '/')
            Assert-True ($errOut.Contains("$expectedPath(1) : error :") -or $errOut.Contains("$altPath(1) : error :")) `
                "Expected normalized error path '$expectedPath(1) : error :' in:`n$errOut"
        }
        finally {
            Pop-Location
        }
    }

    # -------------------------------------------------------------------------
    # Test 7: C++11-C++23 header syntax + modernized opc++ dialect & STL reflection
    # -------------------------------------------------------------------------
    Invoke-TestCase "C++11-C++23 header syntax, standard opc++ dialect, and extended STL reflection" {
        Push-Location $WorkRoot
        try {
            $out1 = & $ExePath -ohd "Cxx23" -gd "Generated/Cxx23" -d $DialectDir -doh "opc++dialect.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "C++23 opcplusplus compile failed (exit $LASTEXITCODE):`n$($out1 -join "`n")"

            $out2 = & $ExePath -globmode -gd "Generated/Cxx23" -d $DialectDir -doh "opc++dialect.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "C++23 opcplusplus globmode failed (exit $LASTEXITCODE):`n$($out2 -join "`n")"

            if ($CppCompiler -or $RequireCppCompile) {
                Assert-True ($null -ne $CppCompiler) "C++ compiler not found in PATH"
                $exe20 = Join-Path $WorkRoot ("cxx23_test_20" + $ExeExt)
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "Cxx23/main.cpp" -OutExe $exe20 `
                    -IncludeDirs @(".", "Generated/Cxx23") -Standard "c++20" `
                    -ExpectedOutput "opC++ C++23 and STL reflection test passed"

                $exe23 = Join-Path $WorkRoot ("cxx23_test_23" + $ExeExt)
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "Cxx23/main.cpp" -OutExe $exe23 `
                    -IncludeDirs @(".", "Generated/Cxx23") -Standard "c++23" `
                    -ExpectedOutput "opC++ C++23 and STL reflection test passed"
            }

            # Verify C++26 header syntax parsing & codegen (= delete("reason"), contracts pre/post,
            # pack indexing Ts...[0], trivially_relocatable_if_eligible / replaceable_if_eligible,
            # deducing this, #embed, P2996 reflection ^^ / [: ... :])
            $cxx26Oh = Join-Path $WorkRoot "Cxx26Syntax.oh"
            @'
#include <cstdint>
namespace suite::cxx26
{
    opclass RelocatableBox final trivially_relocatable_if_eligible replaceable_if_eligible
    {
    public:
        int Value = 0;
        [: ^^int :] SplicedVal = 7;

        RelocatableBox() = default;
        void LegacyRemoved() = delete("Use ModernMethod instead");

        int Divide(int a, int b) const noexcept pre(b != 0) post(r : r <= a)
        {
            return a / b;
        }

        auto GetSelfValue(this auto&& self)
        {
            return self.Value;
        }

        template<typename... Ts>
        static Ts...[0] FirstValue(Ts... args);
    };
}
#embed "nonexistent.bin"
'@ | Set-Content $cxx26Oh

            $out26 = & $ExePath -oh "Cxx26Syntax.oh" -gd "Generated/Cxx26" -d $DialectDir -doh "opc++dialect.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "C++26 syntax opcplusplus compile failed (exit $LASTEXITCODE):`n$($out26 -join "`n")"

            $ooh26 = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Generated/Cxx26/Cxx26Syntax.oh.ooh"))
            Assert-True ($ooh26.Contains("final trivially_relocatable_if_eligible replaceable_if_eligible")) "Missing C++26 class property specifiers in generated .ooh"
            Assert-True ($ooh26.Contains('= delete("Use ModernMethod instead")')) "Missing C++26 = delete(reason) in generated .ooh"
            Assert-True ($ooh26.Contains("pre (b != 0)") -or $ooh26.Contains("pre(b != 0)")) "Missing C++26 pre(...) contract in generated .ooh"
            Assert-True ($ooh26.Contains("post (r : r <= a)") -or $ooh26.Contains("post(r : r <= a)")) "Missing C++26 post(...) contract in generated .ooh"
            Assert-True ($ooh26.Contains("this auto&& self")) "Missing C++23/26 explicit object parameter in generated .ooh"
            Assert-True ($ooh26.Contains("Ts...[0]")) "Missing C++26 pack indexing Ts...[0] in generated .ooh"
            Assert-True ($ooh26.Contains("[: ^^int :]")) "Missing C++26 reflection splicer [: ^^int :] in generated .ooh"
            Assert-True ($ooh26.Contains('#embed "nonexistent.bin"')) "Missing C++26 #embed directive in generated .ooh"
        }
        finally {
            Pop-Location
        }
    }

    # -------------------------------------------------------------------------
    # Test 8: Tier 2 - Pure Compact dialect (minimal size + O(1) POD visitor + internal-only)
    # -------------------------------------------------------------------------
    Invoke-TestCase "Tier 2 Compact dialect (minimal tables, O(1) POD binary archiver, internal-only)" {
        Push-Location $WorkRoot
        try {
            $out1 = & $ExePath -ohd "Compact" -gd "Generated/Compact" -d "." -d $DialectDir -doh "Compact/CompactDialect.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Compact dialect ohd compile failed (exit $LASTEXITCODE):`n$($out1 -join "`n")"

            $out2 = & $ExePath -globmode -gd "Generated/Compact" -d "." -d $DialectDir -doh "Compact/CompactDialect.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Compact dialect globmode failed (exit $LASTEXITCODE):`n$($out2 -join "`n")"

            $dohOoh = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Generated/Compact/Compact/CompactDialect.doh.ooh"))
            Assert-True ($dohOoh.Contains("#define OPCPP_COMPACT_DIALECT")) "Missing #define OPCPP_COMPACT_DIALECT marker in compact dialect .ooh"
            Assert-True (!$dohOoh.Contains("#define OPCPP_DIRECT_DIALECT")) "Pure Compact dialect must NOT define OPCPP_DIRECT_DIALECT"

            $typesOcpp = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Generated/Compact/Compact/CompactTypes.oh.ocpp"))
            Assert-True (!$typesOcpp.Contains("local_direct_fields_storage")) "Pure Compact .oh.ocpp must NOT emit direct schema tables"

            # Verify zero-edit -d compact/ override path also works with standard opinclude "opc++dialect.doh"
            $compactDir = Join-Path $DialectDir "compact"
            $out3 = & $ExePath -ohd "Cxx23" -gd "Generated/CompactCxx23" -d $compactDir -d $DialectDir -doh "opc++dialect.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Compact -d override ohd compile failed (exit $LASTEXITCODE):`n$($out3 -join "`n")"
            $out4 = & $ExePath -globmode -gd "Generated/CompactCxx23" -d $compactDir -d $DialectDir -doh "opc++dialect.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Compact -d override globmode failed (exit $LASTEXITCODE):`n$($out4 -join "`n")"

            if ($CppCompiler -or $RequireCppCompile) {
                Assert-True ($null -ne $CppCompiler) "C++ compiler not found in PATH"

                $cmpExe20 = Join-Path $WorkRoot ("compact_test_20" + $ExeExt)
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "Compact/main.cpp" -OutExe $cmpExe20 `
                    -IncludeDirs @(".", "Generated/Compact") -Standard "c++20" `
                    -ExpectedOutput "opC++ compact dialect test passed"

                $cmpExe23 = Join-Path $WorkRoot ("compact_test_23" + $ExeExt)
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "Compact/main.cpp" -OutExe $cmpExe23 `
                    -IncludeDirs @(".", "Generated/Compact") -Standard "c++23" `
                    -ExpectedOutput "opC++ compact dialect test passed"

                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "Compact/main.cpp" `
                    -OutExe (Join-Path $WorkRoot ("compact_test_small" + $ExeExt)) `
                    -IncludeDirs @(".", "Generated/Compact") -Standard "c++20" `
                    -Defines @("OPCPP_SMALL_METADATA") -ExpectedOutput "opC++ compact dialect test passed"

                $cmpIntExe = Join-Path $WorkRoot ("compact_test_int" + $ExeExt)
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "Compact/main.cpp" -OutExe $cmpIntExe `
                    -IncludeDirs @(".", "Generated/Compact") -Standard "c++20" `
                    -Defines @("OPCPP_COMPACT_INTERNAL_ONLY=1") `
                    -ExpectedOutput "opC++ compact dialect test passed"

                # Also run Cxx23/main.cpp against the -d compact/ zero-edit override output
                $cxx23CmpCpp = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Cxx23/main.cpp")).Replace("Generated/Cxx23/", "Generated/CompactCxx23/")
                $cxx23CmpPath = Join-Path $WorkRoot "Cxx23/main_compact.cpp"
                [System.IO.File]::WriteAllText($cxx23CmpPath, $cxx23CmpCpp)
                $cxx23CmpExe = Join-Path $WorkRoot ("compact_cxx23" + $ExeExt)
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "Cxx23/main_compact.cpp" -OutExe $cxx23CmpExe `
                    -IncludeDirs @(".", "Generated/CompactCxx23") -Standard "c++20" `
                    -ExpectedOutput "opC++ C++23 and STL reflection test passed"
            }
        }
        finally {
            Pop-Location
        }
    }

    # -------------------------------------------------------------------------
    # Test 9: Tier 3 - Direct dialect (Compact + .rdata schema tables + direct binary archiver)
    # -------------------------------------------------------------------------
    Invoke-TestCase "Tier 3 Direct dialect (.rdata schema tables, opcpp::direct API, direct binary archiver)" {
        Push-Location $WorkRoot
        try {
            $out1 = & $ExePath -ohd "Compact" -gd "Generated/Direct" -d "." -d $DialectDir -doh "Compact/DirectDialect.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Direct dialect ohd compile failed (exit $LASTEXITCODE):`n$($out1 -join "`n")"

            $out2 = & $ExePath -globmode -gd "Generated/Direct" -d "." -d $DialectDir -doh "Compact/DirectDialect.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Direct dialect globmode failed (exit $LASTEXITCODE):`n$($out2 -join "`n")"

            $dirDohOoh = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Generated/Direct/Compact/DirectDialect.doh.ooh"))
            Assert-True ($dirDohOoh.Contains("#define OPCPP_COMPACT_DIALECT")) "Missing #define OPCPP_COMPACT_DIALECT marker in direct dialect .ooh"
            Assert-True ($dirDohOoh.Contains("#define OPCPP_DIRECT_DIALECT")) "Missing #define OPCPP_DIRECT_DIALECT marker in direct dialect .ooh"

            # Verify zero-edit -d direct/ override path also works with standard opinclude "opc++dialect.doh"
            $directDir = Join-Path $DialectDir "direct"
            $out3 = & $ExePath -ohd "Cxx23" -gd "Generated/DirectCxx23" -d $directDir -d $DialectDir -doh "opc++dialect.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Direct -d override ohd compile failed (exit $LASTEXITCODE):`n$($out3 -join "`n")"
            $out4 = & $ExePath -globmode -gd "Generated/DirectCxx23" -d $directDir -d $DialectDir -doh "opc++dialect.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Direct -d override globmode failed (exit $LASTEXITCODE):`n$($out4 -join "`n")"

            if ($CppCompiler -or $RequireCppCompile) {
                Assert-True ($null -ne $CppCompiler) "C++ compiler not found in PATH"

                $dirMainCpp = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Compact/main.cpp")).Replace("Generated/Compact/", "Generated/Direct/")
                $dirMainPath = Join-Path $WorkRoot "Compact/main_direct.cpp"
                [System.IO.File]::WriteAllText($dirMainPath, $dirMainCpp)

                $dirExe20 = Join-Path $WorkRoot ("direct_test_20" + $ExeExt)
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "Compact/main_direct.cpp" -OutExe $dirExe20 `
                    -IncludeDirs @(".", "Generated/Direct") -Standard "c++20" `
                    -ExpectedOutput "opC++ direct dialect test passed"

                $dirExe23 = Join-Path $WorkRoot ("direct_test_23" + $ExeExt)
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "Compact/main_direct.cpp" -OutExe $dirExe23 `
                    -IncludeDirs @(".", "Generated/Direct") -Standard "c++23" `
                    -ExpectedOutput "opC++ direct dialect test passed"

                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "Compact/main_direct.cpp" `
                    -OutExe (Join-Path $WorkRoot ("direct_test_small" + $ExeExt)) `
                    -IncludeDirs @(".", "Generated/Direct") -Standard "c++20" `
                    -Defines @("OPCPP_SMALL_METADATA") -ExpectedOutput "opC++ direct dialect test passed"

                $dirIntExe = Join-Path $WorkRoot ("direct_test_int" + $ExeExt)
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "Compact/main_direct.cpp" -OutExe $dirIntExe `
                    -IncludeDirs @(".", "Generated/Direct") -Standard "c++20" `
                    -Defines @("OPCPP_COMPACT_INTERNAL_ONLY=1") `
                    -ExpectedOutput "opC++ direct dialect test passed"

                # Also run Cxx23/main.cpp against the -d direct/ zero-edit override output
                $cxx23DirCpp = [System.IO.File]::ReadAllText((Join-Path $WorkRoot "Cxx23/main.cpp")).Replace("Generated/Cxx23/", "Generated/DirectCxx23/")
                $cxx23DirPath = Join-Path $WorkRoot "Cxx23/main_direct.cpp"
                [System.IO.File]::WriteAllText($cxx23DirPath, $cxx23DirCpp)
                $cxx23DirExe = Join-Path $WorkRoot ("direct_cxx23" + $ExeExt)
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "Cxx23/main_direct.cpp" -OutExe $cxx23DirExe `
                    -IncludeDirs @(".", "Generated/DirectCxx23") -Standard "c++20" `
                    -ExpectedOutput "opC++ C++23 and STL reflection test passed"
            }
        }
        finally {
            Pop-Location
        }
    }

    # -------------------------------------------------------------------------
    Invoke-TestCase "Direct field lookup and visitors without binary codecs" {
        Push-Location $WorkRoot
        try {
            $out = & $ExePath -ohd Compact -d $DialectDir -doh opc++directdialect.doh -gd Generated/Metadata -globmode -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Metadata generation failed`n$out"
            if ($CppCompiler) {
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "Compact/metadata.cpp" `
                    -OutExe (Join-Path $WorkRoot ("direct_metadata" + $ExeExt)) `
                    -IncludeDirs @("Generated/Metadata") -Standard "c++20" -Defines @("OPCPP_DIRECT_NO_BINARY") `
                    -ExpectedOutput "Direct metadata test passed"
            }
        }
        finally { Pop-Location }
    }

    # -------------------------------------------------------------------------
    # Test 10: Tier 1 - Standard dialect binary_archiver.doh round-trip and legacy archive presence
    # -------------------------------------------------------------------------
    Invoke-TestCase "Tier 1 Standard dialect binary_archiver.doh round-trip and legacy archive check" {
        Assert-True (Test-Path (Join-Path $DialectDir "visitors/binary_archiver_legacy_visitor.doh")) "Missing archived visitors/binary_archiver_legacy_visitor.doh"
        Assert-True (Test-Path (Join-Path $DialectDir "visitors/binary_archiver_direct.doh")) "Missing visitors/binary_archiver_direct.doh"

        $stdBinDir = Join-Path $WorkRoot "StdBin"
        New-Item -ItemType Directory -Path $stdBinDir | Out-Null

        [System.IO.File]::WriteAllText((Join-Path $stdBinDir "StdBinDialect.doh"), "opinclude ""opc++dialect.doh""`nopinclude ""visitors/binary_archiver.doh""`nopinclude ""visitors/clone_object.doh""`n", (New-Object System.Text.UTF8Encoding($false)))

        [System.IO.File]::WriteAllText((Join-Path $stdBinDir "Types.oh"), @'
#include <string>
#include <vector>
namespace suite::stdbin
{
    opstruct Vec3 { public: float x = 0.0f; float y = 0.0f; float z = 0.0f; Vec3() = default; Vec3(float ix, float iy, float iz) : x(ix), y(iy), z(iz) {} };
    opclass Item
    {
    public:
        int Id = 0;
        transient int Temp = 0;
        std::string Name;
        std::vector<unsigned char> Bytes;
        std::vector<suite::stdbin::Vec3> Points;
        Item() = default;
        virtual ~Item() = default;
    };
}
'@, (New-Object System.Text.UTF8Encoding($false)))

        [System.IO.File]::WriteAllText((Join-Path $stdBinDir "main.cpp"), @'
#include <cassert>
#include <iostream>
#include <sstream>
#include "Generated/StdBin/Generated.oohindex"
#include "Generated/StdBin/Generated.ocppindex"

int main()
{
    using namespace suite::stdbin;
    using namespace opcpp::visitors;

    Item src;
    src.Id = 42;
    src.Temp = 999;
    src.Name = "StandardDialectBinary";
    src.Bytes = {1, 2, 3, 4, 5};
    src.Points = {{1.0f, 2.0f, 3.0f}, {4.0f, 5.0f, 6.0f}};

    // Flat buffer round-trip
    binary_buffer_writer writer;
    binary_save_archiver<binary_buffer_writer> saver(writer);
    saver << src;

    binary_buffer_reader reader(writer);
    binary_load_archiver<binary_buffer_reader> loader(reader);
    Item dst;
    loader >> dst;
    assert(loader.ok() && reader.remaining() == 0);
    assert(dst.Id == 42 && dst.Temp == 0 && dst.Name == "StandardDialectBinary");
    assert(dst.Bytes == src.Bytes);
    assert(dst.Points.size() == 2 && dst.Points[1].z == 6.0f);

    // std::streambuf / std::stringstream round-trip + clone_object
    std::stringstream ss(std::ios::in | std::ios::out | std::ios::binary);
    binary_save_archiver<std::streambuf> ssSaver(ss);
    ssSaver << src;
    binary_load_archiver<std::stringstream> ssLoader(ss);
    Item dst2;
    ssLoader >> dst2;
    assert(dst2.Id == 42 && dst2.Temp == 0 && dst2.Bytes == src.Bytes);

    Item* cloned = opcpp::functions::clone_object(&src);
    assert(cloned != nullptr && cloned->Id == 42 && cloned->Temp == 0 && cloned->Points.size() == 2);
    delete cloned;

    std::cout << "opC++ standard binary archiver test passed" << std::endl;
    return 0;
}
'@, (New-Object System.Text.UTF8Encoding($false)))

        Push-Location $WorkRoot
        try {
            $out1 = & $ExePath -ohd "StdBin" -gd "Generated/StdBin" -d "." -d $DialectDir -doh "StdBin/StdBinDialect.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "StdBin ohd compile failed:`n$($out1 -join "`n")"
            $out2 = & $ExePath -globmode -gd "Generated/StdBin" -d "." -d $DialectDir -doh "StdBin/StdBinDialect.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "StdBin globmode failed:`n$($out2 -join "`n")"

            if ($CppCompiler -or $RequireCppCompile) {
                Assert-True ($null -ne $CppCompiler) "C++ compiler not found in PATH"
                $exe20 = Join-Path $WorkRoot ("stdbin_test_20" + $ExeExt)
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "StdBin/main.cpp" -OutExe $exe20 `
                    -IncludeDirs @(".", "Generated/StdBin") -Standard "c++20" `
                    -ExpectedOutput "opC++ standard binary archiver test passed"
            }
        }
        finally {
            Pop-Location
        }
    }

    # Test 11: Blood-style `SoA` opstruct (without `public:`) across Standard, Compact, and Direct dialects
    Invoke-TestCase "Blood-style SoA opstruct across Standard, Compact, and Direct dialects" {
        $soaDir = Join-Path $WorkRoot "SoaTest"
        New-Item -ItemType Directory -Path $soaDir | Out-Null

        [System.IO.File]::WriteAllText((Join-Path $soaDir "Particles.oh"), @'
#include <array>
#include <cstdint>
#include <string>

// Non-SoA opstruct: no `public:` needed (defaults to public like C++ struct), zero SoA code emitted
opstruct PlainPoint
{
    float x = 0.0f;
    float y = 0.0f;
};

// Identifier named `SoA` as a struct name must still work
opstruct SoA
{
    int value = 0;
};

// Prefix form with `op struct`
SoA op struct Star
{
    std::uint8_t x = 0;
    std::uint8_t y = 0;
    bool         bright = false;
};

// Middle form with `opstruct`
opstruct SoA Bullet
{
    float px = 0.0f;
    float py = 0.0f;
    int   damage = 0;
};

// Middle form with `op struct`
op struct SoA Marker
{
    int id = 0;
    const char* label = nullptr;
};

// Attribute form `[[opcpp::SoA]]` + informational attribute pass-through
[[opcpp::SoA, opcpp::category_info("fx")]]
opstruct Spark
{
    [[opcpp::ui_range(0, 100)]] float energy = 1.0f;
    [[opcpp::transient]]        float cached_decay = 0.0f;
};

namespace game
{
    namespace sim
    {
        // Prefix form with `opstruct`, nested enum, transient, static, native, bool, std::string, std::array, plus a private field
        SoA opstruct Particle
        {
            enum Kind { Fire = 1, Smoke = 2, Spark = 3 };

            float               x = 0.0f;
            float               y = 0.0f;
            float               z = 0.0f;
            int                 id = 0;
            bool                alive = true;
            Kind                kind = Fire;
            std::string         tag;
            std::array<float, 3> color = {1.0f, 1.0f, 1.0f};
            transient float     cached_speed = 0.0f;
            static int          spawn_counter;
            native int          native_only = 99;
        private:
            int                 secret_gen = 0;
        public:
            int GetSecret() const { return secret_gen; }
            void SetSecret(int v) { secret_gen = v; }
        };

        // Immediately use Particle::SoA & opcpp::SoA<Particle> in the SAME .oh file!
        opclass ParticleSystem
        {
        public:
            native Particle::SoA               active;
            native opcpp::SoA<Particle>        staging;
            int                                SoA = 7;

            void Advance(opcpp::SoAView<Particle> view, float dt)
            {
                for (auto p : view)
                {
                    if (p.alive)
                    {
                        p.x += dt;
                        p.cached_speed = dt * 2.0f;
                    }
                }
            }
        };
    }
}

// Nested C++17 namespace syntax with `opstruct [[opcpp::SoA]]`
namespace physics::broadphase
{
    opstruct [[opcpp::SoA]] Aabb
    {
        float min_x = 0.0f;
        float max_x = 0.0f;
        int   body_id = 0;
    };
}
'@, (New-Object System.Text.UTF8Encoding($false)))

        [System.IO.File]::WriteAllText((Join-Path $soaDir "main.cpp"), @'
#include <algorithm>
#include <cassert>
#include <cmath>
#include <iostream>
#include <span>
#include <stdexcept>
#include <type_traits>
#include "Generated/SoaOut/Generated.oohindex"
#include "Generated/SoaOut/Generated.ocppindex"

int game::sim::Particle::spawn_counter = 0;

static void step_view(opcpp::SoAView<game::sim::Particle> v, float dx)
{
    for (size_t i = 0; i < v.size(); ++i)
        v[i].x += dx;
}

static float sum_x(opcpp::SoAConstView<game::sim::Particle> cv)
{
    float total = 0.0f;
    for (auto p : cv)
        total += p.x;
    return total;
}

int main()
{
    using game::sim::Particle;
    using game::sim::ParticleSystem;
    using physics::broadphase::Aabb;

    // 1. Traits & type identity checks
    static_assert(!opcpp::SoATraits<PlainPoint>::enabled, "PlainPoint must not be SoA");
    static_assert(!opcpp::is_soa_v<PlainPoint>, "is_soa_v must be false for non-SoA opstruct");
    static_assert(!opcpp::is_soa_v<int>, "is_soa_v must be false for built-in types");
    static_assert(!opcpp::is_soa_v<SoA>, "struct literally named `SoA` without modifier must not be SoA");

    static_assert(opcpp::is_soa_v<Star>, "Star must be SoA");
    static_assert(opcpp::is_soa_v<Bullet>, "Bullet must be SoA");
    static_assert(opcpp::is_soa_v<Marker>, "Marker must be SoA");
    static_assert(opcpp::is_soa_v<Spark>, "Spark ([[opcpp::SoA]]) must be SoA");
    static_assert(opcpp::is_soa_v<Particle>, "Particle must be SoA");
    static_assert(opcpp::is_soa_v<Aabb>, "Aabb (opstruct [[opcpp::SoA]]) must be SoA");

    static_assert(std::is_same_v<Particle::SoA, opcpp::SoA<Particle>>);
    static_assert(std::is_same_v<Particle::SoA::View, opcpp::SoAView<Particle>>);
    static_assert(std::is_same_v<Particle::SoA::ConstView, opcpp::SoAConstView<Particle>>);
    static_assert(std::is_same_v<Particle::SoA::Ref, opcpp::SoARef<Particle>>);
    static_assert(std::is_same_v<Particle::SoA::ConstRef, opcpp::SoAConstRef<Particle>>);
    static_assert(std::is_same_v<Particle::SoA::Iter, Particle::SoA::iterator>);
    static_assert(std::is_same_v<Particle::SoA::ConstIter, Particle::SoA::const_iterator>);
    static_assert(opcpp::SoATraits<Particle>::field_count == 10); // excludes static + native, includes private secret_gen

    // Verify opstruct default public visibility (no `public:` written in Particles.oh)
    PlainPoint pt;
    pt.x = 1.5f;
    pt.y = 2.5f;
    assert(pt.x == 1.5f && pt.y == 2.5f);

    // 2. Own container via ParticleSystem (proving in-header completeness)
    ParticleSystem sys;
    assert(sys.SoA == 7);
    auto& parts = sys.active;
    parts.reserve(16);
    assert(parts.empty() && parts.capacity() >= 16);

    // Variadic per-column emplace_back (no temporary Particle needed!)
    parts.emplace_back(3.0f, 1.0f, 0.0f, 10, true, Particle::Fire, "alpha", std::array<float, 3>{1.f, 0.f, 0.f}, 0.5f, 101);
    parts.emplace_back(1.0f, 2.0f, 0.0f, 20, false, Particle::Smoke, "beta", std::array<float, 3>{0.f, 1.f, 0.f}, 1.5f, 202);

    // Blood-style `push` & C++ `push_back` (copy & move, including private field via friend access)
    Particle p3;
    p3.x = 2.0f; p3.y = 3.0f; p3.z = 4.0f; p3.id = 30;
    p3.alive = true; p3.kind = Particle::Spark; p3.tag = "gamma";
    p3.color = {0.f, 0.f, 1.f}; p3.cached_speed = 2.5f; p3.SetSecret(303);
    parts.push(p3);

    Particle p4 = p3;
    p4.x = 0.5f; p4.id = 40; p4.tag = "delta"; p4.SetSecret(404);
    parts.push_back(std::move(p4));

    assert(parts.size() == 4);
    assert(parts.x.size() == 4 && parts.alive.size() == 4 && parts.tag.size() == 4);
    assert(parts[0].tag == "alpha" && parts[1].alive == false && parts[2].kind == Particle::Spark && parts[3].id == 40);
    assert(parts[2].secret_gen == 303 && parts[3].secret_gen == 404);

    // 3. Direct column std::span access
    std::span<float> xs = parts.x_span();
    assert(xs.size() == 4 && xs[0] == 3.0f && xs[3] == 0.5f);

    // 4. Proxy ref mutation, structured bindings, materialization, assignment
    {
        auto [x, y, z, id, alive, kind, tag, color, speed, secret] = parts[1];
        assert(id == 20 && !alive && tag == "beta" && secret == 202);
        alive = true;
        x = 5.0f;
        secret = 222;
    }
    assert(parts[1].alive == true && parts[1].x == 5.0f && parts[1].secret_gen == 222);

    Particle materialized = parts[2];
    assert(materialized.id == 30 && materialized.tag == "gamma" && materialized.z == 4.0f && materialized.GetSecret() == 303);

    // Bounds check throws out_of_range
    bool caught = false;
    try { (void)parts.at(99); } catch (const std::out_of_range&) { caught = true; }
    assert(caught);

    // 5. View & ConstView, subview, Advance, std::sort on SoA iterators!
    Particle::SoA::View v = parts;
    step_view(v.subview(1, 2), 10.0f); // affects indices 1 and 2
    assert(parts[0].x == 3.0f && parts[1].x == 15.0f && parts[2].x == 12.0f && parts[3].x == 0.5f);

    sys.Advance(parts, 1.0f);
    assert(parts[0].x == 4.0f && parts[0].cached_speed == 2.0f);

    float sx = sum_x(parts);
    assert(std::fabs(sx - (4.0f + 16.0f + 13.0f + 1.5f)) < 1e-4f);

    // std::sort directly on SoA random-access proxy iterators!
    std::sort(parts.begin(), parts.end(), [](const auto& a, const auto& b) { return a.x < b.x; });
    assert(parts[0].id == 40 && parts[1].id == 10 && parts[2].id == 30 && parts[3].id == 20);
    assert(parts[0].tag == "delta" && parts[3].tag == "beta");

    // Iterator arrow proxy
    auto it = parts.begin();
    assert(it->id == 40 && (it + 2)->id == 30);

    // 6. swap_remove, insert, erase, resize, pop_back
    parts.swap_remove(1); // moves index 3 (id=20) into index 1, pops back
    assert(parts.size() == 3 && parts[0].id == 40 && parts[1].id == 20 && parts[2].id == 30);

    parts.insert(1, p3);
    assert(parts.size() == 4 && parts[1].id == 30 && parts[2].id == 20);
    parts.erase(1);
    assert(parts.size() == 3 && parts[1].id == 20);
    parts.emplace_back();
    assert(parts.size() == 4);
    parts.pop_back();
    assert(parts.size() == 3);

    // 7. Blood-style Star raw external parallel arrays via SoA::View (zero std::vector allocation!)
    std::uint8_t raw_x[3] = { 10, 20, 30 };
    std::uint8_t raw_y[3] = { 40, 50, 60 };
    opcpp::soa_detail::soa_bool raw_b[3] = { true, false, true };
    Star::SoA::View ext_view(raw_x, raw_y, raw_b, 3);
    assert(ext_view.size() == 3 && ext_view[1].x == 20 && !ext_view[1].bright);
    ext_view[1].bright = true;
    ext_view[1].y = 99;
    assert(raw_b[1] == true && raw_y[1] == 99);
    Star::SoA::ConstView ext_cview = ext_view.last(2);
    assert(ext_cview.size() == 2 && ext_cview[0].y == 99 && ext_cview[1].x == 30);

    // 8. Middle-modifier & attribute-modifier structs (`opstruct SoA Bullet`, `op struct SoA Marker`, `[[opcpp::SoA]] opstruct Spark`)
    Bullet::SoA bullets;
    bullets.emplace_back(1.0f, 2.0f, 50);
    bullets.emplace_back(3.0f, 4.0f, 75);
    assert(bullets.size() == 2 && bullets.damage[1] == 75);

    Marker::SoA markers;
    markers.emplace_back(1, "spawn");
    markers.emplace_back(2, "goal");
    assert(markers.size() == 2 && std::string(markers[1].label) == "goal");

    Spark::SoA sparks;
    sparks.emplace_back(42.0f, 0.5f);
    assert(sparks.size() == 1 && sparks[0].energy == 42.0f);

    // 9. Nested C++17 namespace `opstruct [[opcpp::SoA]]` via template aliases
    opcpp::SoA<Aabb> boxes;
    boxes.emplace_back(5.0f, 10.0f, 7);
    boxes.emplace_back(-2.0f, 3.0f, 2);
    opcpp::SoAView<Aabb> bv = boxes;
    assert(bv.size() == 2 && bv[0].body_id == 7 && bv[1].max_x == 3.0f);
    std::sort(bv.begin(), bv.end(), [](const auto& a, const auto& b) { return a.min_x < b.min_x; });
    assert(boxes[0].body_id == 2 && boxes[1].body_id == 7);

    // Apply row proxies across the same public, private, transient and bool columns.
    parts.each([](auto row) { row.secret_gen = row.id; row.alive = true; });
    parts.each_disjoint(1, 2, [](auto row) { row.cached_speed = float(row.id); });
    const auto& frozen = parts;
    size_t visited = 0;
    frozen.each([&](auto row) {
        static_assert(std::is_same_v<decltype(row), Particle::SoA::ConstRef>);
        assert(row.alive && row.secret_gen == row.id);
        if (visited > 0) assert(row.cached_speed == float(row.id));
        ++visited;
    });
    assert(visited == 3);
    ext_view.last(2).each_disjoint([](auto row) { row.x += 1; });
    assert(raw_x[0] == 10 && raw_x[1] == 21 && raw_x[2] == 31);
    // Deliberately aliased external columns use ordinary iteration.
    Star::SoA::View overlapping(raw_x, raw_x, raw_b, 3);
    overlapping.each(0, 1, [](auto row) { ++row.x; ++row.y; });
    assert(raw_x[0] == 12);
    caught = false;
    try { parts.each_disjoint(1, size_t(-1), [](auto) {}); }
    catch (const std::out_of_range&) { caught = true; }
    assert(caught);

    // 10. Coexistence with opC++ reflection
    assert(opcpp::registration::get_struct_type<Particle>::get() != nullptr);
    assert(&p3.get_type() == opcpp::registration::get_struct_type<Particle>::get());
#ifdef OPCPP_DIRECT_DIALECT
    const opcpp::direct::type_desc* desc = opcpp::direct::get_type_desc<Bullet>();
    assert(desc != nullptr && desc->field_count == 3);
    // Verify [[opcpp::transient]] was promoted into a real opC++ transient modifier on Spark!
    const opcpp::direct::type_desc* sparkDesc = opcpp::direct::get_type_desc<Spark>();
    assert(sparkDesc != nullptr && sparkDesc->field_count == 2);
    assert((sparkDesc->fields[1].flags & opcpp::direct::FF_Transient) != 0);
#endif

    std::cout << "opC++ SoA test passed" << std::endl;
    return 0;
}
'@, (New-Object System.Text.UTF8Encoding($false)))

        foreach ($tier in @(
            @{ Name = "Standard"; Doh = "opc++dialect.doh" },
            @{ Name = "Compact";  Doh = "opc++compactdialect.doh" },
            @{ Name = "Direct";   Doh = "opc++directdialect.doh" }
        )) {
            $genRel = "Generated/SoaOut"
            $genAbs = Join-Path $WorkRoot $genRel
            if (Test-Path $genAbs) { Remove-Item $genAbs -Recurse -Force }

            Push-Location $WorkRoot
            try {
                $out1 = & $ExePath -ohd "SoaTest" -gd $genRel -d "." -d $DialectDir -doh $tier.Doh -force 2>&1
                Assert-True ($LASTEXITCODE -eq 0) "SoA ($($tier.Name)) ohd compile failed:`n$($out1 -join "`n")"
                $out2 = & $ExePath -globmode -gd $genRel -d "." -d $DialectDir -doh $tier.Doh -force 2>&1
                Assert-True ($LASTEXITCODE -eq 0) "SoA ($($tier.Name)) globmode failed:`n$($out2 -join "`n")"

                # Verify non-SoA opstruct emitted ZERO SoA code
                $oohText = Get-Content (Join-Path $genAbs "SoaTest/Particles.oh.ooh") -Raw
                Assert-True ($oohText -notmatch "PlainPoint::SoA") "PlainPoint unexpectedly got SoA code in $($tier.Name)!"
                Assert-True ($oohText -match "struct .*Particle::SoA") "Particle::SoA missing in $($tier.Name)!"

                if ($CppCompiler -or $RequireCppCompile) {
                    Assert-True ($null -ne $CppCompiler) "C++ compiler not found in PATH"
                    $exe20 = Join-Path $WorkRoot ("soa_" + $tier.Name.ToLower() + "_20" + $ExeExt)
                    Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "SoaTest/main.cpp" -OutExe $exe20 `
                        -IncludeDirs @(".", $genRel) -Standard "c++20" `
                        -ExpectedOutput "opC++ SoA test passed"

                    if ($tier.Name -eq "Direct") {
                        $exe23 = Join-Path $WorkRoot ("soa_direct_23" + $ExeExt)
                        Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "SoaTest/main.cpp" -OutExe $exe23 `
                            -IncludeDirs @(".", $genRel) -Standard "c++23" `
                            -ExpectedOutput "opC++ SoA test passed"
                    }
                }
            }
            finally {
                Pop-Location
            }
        }
    }

    Invoke-TestCase "Direct ECS archetypes, migration and compile-time access analysis" {
        $ecsDir = Join-Path $WorkRoot "ECS"
        Copy-Item -LiteralPath (Join-Path $SuiteDir "ECS") -Destination $ecsDir -Recurse
        Push-Location $ecsDir
        try {
            $layers = "opc++directdialect.doh,features/ecs1.doh"
            $log = & $ExePath -d $DialectDir -doh $layers -oh types.oh -gd Gen -globmode -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "ECS generation failed`n$($log -join "`n")"
            $ooh = Get-Content "Gen/types.oh.ooh" -Raw
            Assert-True ($ooh.Contains("opcpp_ecs_bindings") -and $ooh.Contains("opcpp_ecs_probe")) "ECS bindings or probe missing"
            Assert-True (!$ooh.Contains("struct opcpp_ecs_proxy")) "ECS 1 should not generate proxies"
            if ($CppCompiler) {
                $headers = Join-Path $RepoRoot "opcplusplus/Distribution/opcpp/headers"
                foreach ($mode in @("normal", "trace", "8", "16")) {
                    $defines = @()
                    if ($mode -eq "trace") { $defines += "OPCPP_ECS_TRACE" }
                    if ($mode -in @("8", "16")) { $defines = @("OPCPP_SMALL_METADATA", "OPCPP_ECS_CLASS_ID_BITS=$mode") }
                    Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "test.cpp" `
                        -OutExe (Join-Path $ecsDir ("ecs-" + $mode + $ExeExt)) `
                        -IncludeDirs @("Gen", $headers) -Standard "c++20" `
                        -Defines $defines -ExpectedOutput "opC++ ECS test passed"
                }
            }
            foreach ($bad in @(
                @{ Rule = "ecs_value"; Code = "system opstruct Bad { float x; };" },
                @{ Rule = "ecs_base"; Code = "opstruct Base { int x; }; system opstruct Bad : public Base { int& y; };" }
            )) {
                [IO.File]::WriteAllText((Join-Path $ecsDir "bad.oh"), $bad.Code)
                $log = & $ExePath -d $DialectDir -doh $layers -oh bad.oh -gd BadGen -globmode -force 2>&1
                Assert-True (($LASTEXITCODE -ne 0) -and (($log -join "`n") -match $bad.Rule)) "Expected $($bad.Rule) diagnostic"
            }
        }
        finally { Pop-Location }
    }

    Invoke-TestCase "Optional access checks, indexed Flow and checked proxy methods" {
        $dir = Join-Path $WorkRoot "Safety"
        Copy-Item -LiteralPath (Join-Path $SuiteDir "Safety") -Destination $dir -Recurse
        Push-Location $dir
        try {
            $headers = Join-Path $RepoRoot "opcplusplus/Distribution/opcpp/headers"
            $base = "opc++directdialect.doh"
            $log = & $ExePath -d $DialectDir -doh $base -oh types.oh -gd Plain -globmode -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Plain generation failed`n$log"
            foreach ($file in "Plain/types.oh.ooh", "Plain/types.oh.ocpp") {
                Assert-True (!(Get-Content $file -Raw).Contains("::opcpp::safety::")) "Checks leaked into $file"
            }
            foreach ($dialect in $base, "opc++compactdialect.doh", "opc++dialect.doh") {
                $log = & $ExePath -d $DialectDir -doh "$dialect,features/safety.doh" -oh types.oh -gd Gen -globmode -force 2>&1
                Assert-True ($LASTEXITCODE -eq 0) "Safety generation failed for $dialect`n$log"
                if ($CppCompiler) {
                    Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "test.cpp" -Standard "c++20" `
                        -OutExe (Join-Path $dir ("safety-" + $dialect + $ExeExt)) `
                        -IncludeDirs @("Gen", $headers) -ExpectedOutput "opC++ safety passed"
                    if ($dialect -eq $base) {
                        Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "test.cpp" -Standard "c++20" `
                            -OutExe (Join-Path $dir ("disabled" + $ExeExt)) -Defines @("OPCPP_DISABLE_ACCESS_CHECKS") `
                            -IncludeDirs @("Gen", $headers) -ExpectedOutput "opC++ safety passed"
                    }
                }
            }

            $layers = "$base,features/ecs.doh,features/ecs_flow.doh,features/checked_access.doh,features/safety.doh"
            $log = & $ExePath -d $DialectDir -doh $layers -oh flow.oh -gd Flow -globmode -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Safety and Flow generation failed`n$log"
            if ($CppCompiler) {
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "flow.cpp" -Standard "c++20" `
                    -OutExe (Join-Path $dir ("indexed" + $ExeExt)) -IncludeDirs @("Flow", $headers) `
                    -ExpectedOutput "opC++ safety flow passed"

                # Selecting strict analysis for Unsafe must reject its unguarded optional pointer.
                if ($CppCompiler.Kind -eq "msvc") {
                    $args = @("/nologo", "/std:c++20", "/EHsc", "/Zs", "/DOPCPP_TEST_UNGUARDED", "/IFlow", "/I$headers")
                } else {
                    $args = @("-std=c++20", "-fsyntax-only", "-DOPCPP_TEST_UNGUARDED", "-IFlow", "-I$headers")
                }
                $log = & $CppCompiler.Cmd @args flow.cpp 2>&1
                Assert-True ($LASTEXITCODE -ne 0 -and "$log".Contains("guard optional bindings before access")) "Missing unguarded access diagnostic`n$log"
            }
        }
        finally { Pop-Location }
    }

    Invoke-TestCase "Lazy function_body_flow, source warnings and consteval analysis" {
        $flowDir = Join-Path $WorkRoot "Flow"
        Copy-Item -LiteralPath (Join-Path $SuiteDir "ECS/Flow") -Destination $flowDir -Recurse
        Push-Location $flowDir
        try {
            $layers = "opc++directdialect.doh,features/ecs.doh"
            $common = @("-d", $DialectDir, "-d", ".", "-oh", "generated.oh", "-globmode", "-force", "-printxml", "-notations")
            $log = & $ExePath @common -doh "$layers,presence.doh" -gd Passive 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Presence-only generation failed`n$log"
            $xml = Get-Content "Passive/generated.oh.xml" -Raw
            $ooh = Get-Content "Passive/generated.oh.ooh" -Raw
            Assert-True ($ooh.Contains('"function definition"')) "The availability check did not match"
            Assert-True ($xml.Contains("<Name>function_body</Name>")) "Missing raw body"
            Assert-True (!$xml.Contains("<Name>function_body_flow</Name>") -and !("$log".Contains("OPCPP1001"))) "Flow was requested eagerly"

            $auto = "$layers,features/ecs_flow.doh"
            $log = & $ExePath @common -doh "$auto,repeat.doh" -gd Gen 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Automatic flow generation failed`n$log"
            $line = (Select-String -LiteralPath "generated.oh" -SimpleMatch 'stats.score += external_points();' | Select-Object -First 1).LineNumber
            $message = "generated.oh($line) : warning OPCPP1001: Callback::update - unknown effects of call to 'external_points'"
            Assert-True ("$log".Contains($message)) "Missing call-site warning`n$log"
            Assert-True ([regex]::Matches("$log", "warning OPCPP1001").Count -eq 1) "Repeated or overridden flow emitted a warning"
            $ooh = Get-Content "Gen/generated.oh.ooh" -Raw
            Assert-True ($ooh.Contains("second_description")) "Missing repeated flow mapping"
            if ($CppCompiler) {
                $headers = Join-Path $RepoRoot "opcplusplus/Distribution/opcpp/headers"
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "generated.cpp" `
                    -OutExe (Join-Path $flowDir ("flow" + $ExeExt)) `
                    -IncludeDirs @("Gen", $headers) -Standard "c++20" -ExpectedOutput "opC++ generated flow passed"
            }

            $log = & $ExePath @common -doh $auto -gd Quiet -silent 2>&1
            Assert-True ($LASTEXITCODE -eq 0 -and !("$log".Contains("OPCPP1001"))) "Silent mode emitted a warning or failed"
            $ooh = Get-Content "Quiet/generated.oh.ooh" -Raw
            Assert-True ($ooh.Contains('flow.External("unknown effects')) "Silent mode lost the fallback reason"
        }
        finally { Pop-Location }
    }

    Invoke-TestCase "ECS proxy fields, methods, migration and checked lifetimes" {
        $proxyDir = Join-Path $WorkRoot "Proxy"
        Copy-Item -LiteralPath (Join-Path $SuiteDir "ECS/Proxy") -Destination $proxyDir -Recurse
        Push-Location $proxyDir
        try {
            $layers = "opc++directdialect.doh,features/ecs2.doh"
            $log = & $ExePath -d $DialectDir -doh $layers -oh proxy.oh -gd Gen -globmode -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "ECS proxy generation failed`n$log"
            $ooh = Get-Content "Gen/proxy.oh.ooh" -Raw
            Assert-True ($ooh.Contains("struct opcpp_ecs_proxy")) "Missing generated ECS proxy"
            if ($CppCompiler) {
                $headers = Join-Path $RepoRoot "opcplusplus/Distribution/opcpp/headers"
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "proxy.cpp" `
                    -OutExe (Join-Path $proxyDir ("proxy" + $ExeExt)) `
                    -IncludeDirs @("Gen", $headers) -Standard "c++20" -ExpectedOutput "opC++ ECS proxy passed"
            }

            $log = & $ExePath -d $DialectDir -doh "$layers,features/checked_access.doh" -oh proxy.oh -gd Checked -globmode -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Checked access generation failed`n$log"
            if ($CppCompiler) {
                foreach ($mode in @("checked", "unchecked")) {
                    $defines = @()
                    if ($mode -eq "unchecked") { $defines += "OPCPP_DISABLE_ACCESS_CHECKS" }
                    Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "access.cpp" `
                        -OutExe (Join-Path $proxyDir ($mode + $ExeExt)) -Defines $defines `
                        -IncludeDirs @("Checked", $headers) -Standard "c++20" -ExpectedOutput "opC++ checked access passed"
                }
            }

            $log = & $ExePath -d $DialectDir -doh "$layers,features/ecs_flow.doh" -oh proxy.oh -gd Flow -globmode -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "ECS proxy and flow generation failed`n$log"
            Assert-True ("$log".Contains("HitNeighbor::update - unknown effects of call to 'Hit'")) "Cross-entity call needs external effects"
        }
        finally { Pop-Location }
    }

    # Test 12: Compile-time disallow validation for invalid `SoA opstruct` constructs
    Invoke-TestCase "SoA compile-time disallow diagnostics (inheritance, bitfields, refs, C-arrays, const)" {
        $badCases = @(
            @{ Name = "Inherit"; Code = "opstruct Base { int a; };`nSoA opstruct Bad : public Base { int b; };`n"; Expect = "cannot use inheritance" },
            @{ Name = "Bits";    Code = "SoA opstruct Bad { int flags : 4; };`n"; Expect = "Bitfield members are not supported" },
            @{ Name = "Ref";     Code = "SoA opstruct Bad { int& r; };`n"; Expect = "Reference members are not supported" },
            @{ Name = "Array";   Code = "SoA opstruct Bad { float a[3]; };`n"; Expect = "C-style array members are not supported" },
            @{ Name = "Const";   Code = "SoA opstruct Bad { const int c; };`n"; Expect = "Const data members are not supported" }
        )

        foreach ($bc in $badCases) {
            $dir = Join-Path $WorkRoot ("SoaBad_" + $bc.Name)
            New-Item -ItemType Directory -Path $dir | Out-Null
            $ohPath = Join-Path $dir "Bad.oh"
            [System.IO.File]::WriteAllText($ohPath, $bc.Code, (New-Object System.Text.UTF8Encoding($false)))

            Push-Location $WorkRoot
            try {
                $out = & $ExePath -oh "SoaBad_$($bc.Name)/Bad.oh" -gd "Generated/SoaBad_$($bc.Name)" -d "." -d $DialectDir -doh "opc++dialect.doh" -force 2>&1
                $text = ($out -join "`n")
                Assert-True ($LASTEXITCODE -ne 0) "Expected SoA disallow error for $($bc.Name), but compiler succeeded"
                Assert-True ($text -match [regex]::Escape($bc.Expect)) "Expected '$($bc.Expect)' for $($bc.Name), got:`n$text"
            }
            finally {
                Pop-Location
            }
        }
    }

    # Test 13: [[opcpp::...]] dialect & informational attribute pass-through and -noattributes flag (including .doh-written [[...]])
    Invoke-TestCase "Dialect and informational [[opcpp::...]] attributes pass-through and -noattributes flag" {
        $attrDir = Join-Path $WorkRoot "AttrTest"
        New-Item -ItemType Directory -Path $attrDir | Out-Null

        [System.IO.File]::WriteAllText((Join-Path $attrDir "custom_attr.doh"), @'
opinclude "opc++directdialect.doh"

code heading
{
	#if defined(OPCPP_CXX20) && !defined(OPCPP_NO_ATTRIBUTES)
		#define ATTR_TEST_UNLIKELY [[unlikely]]
	#else
		#define ATTR_TEST_UNLIKELY
	#endif

	struct [[opcpp::generated]] DohCodeHelper
	{
		[[nodiscard]] static int ok(int i)
		{
			static const int table[2] = { 10, 20 };
			if (i < 0 || i > 1) ATTR_TEST_UNLIKELY
				return -1;
			return table[i];
		}
	};
}

opdefine ATTR_TEST_OPDEFINE_ND
{
	[[nodiscard]]
}

namespace attr_ns
{
	struct [[opcpp::generated]] DohNsHelper
	{
		[[nodiscard]] static int val([[maybe_unused]] int unused) { return 42; }
	};
}

category opstruct
{
	location post
	{
		note custom_tag;
	}
};

note opstruct::post::custom_tag(scope, class_name)
{
	struct [[opcpp::generated, opcpp::tagged_type(scope::class_name)]] class_name@_Tag
	{
		[[nodiscard]] static int id() { return 7; }
	};
}
'@, (New-Object System.Text.UTF8Encoding($false)))

        [System.IO.File]::WriteAllText((Join-Path $attrDir "Attrs.oh"), @'
openum Color { Red, Green, Blue };

[[opcpp::SoA, opcpp::editor_group("Particles")]]
opstruct AttrParticle
{
    [[opcpp::ui_range(0, 10)]] float x = 0.0f;
    transient float                  cached = 0.0f;
    [[opcpp::native]] int            raw_flag = 0;
};

opclass [[opcpp::scriptable]] AttrEntity
{
public:
    opreflect("entity_hp") int hp = 100;
    [[opcpp::transient]] int   scratch = 0;
    opstatic int               count = 0;
    uninline int               GetHp() const { return hp; }
};
'@, (New-Object System.Text.UTF8Encoding($false)))

        [System.IO.File]::WriteAllText((Join-Path $attrDir "main.cpp"), @'
#include <cassert>
#include <iostream>
#include "Generated/AttrOut/Generated.oohindex"
#include "Generated/AttrOut/Generated.ocppindex"

OPCPP_STAGE inline void step(AttrParticle& p) { p.x += 1; }
OPCPP_PIPELINE inline void run_step(AttrParticle& p) { step(p); }

int main()
{
    static_assert(opcpp::is_soa_v<AttrParticle>);
    AttrParticle p;
    run_step(p);
    assert(p.x == 1.0f);
    AttrParticle::SoA ps;
    ps.emplace_back(5.0f, 1.0f);
    assert(ps.size() == 1 && ps[0].x == 5.0f);
    assert(DohCodeHelper::ok(1) == 20 && DohCodeHelper::ok(9) == -1);
    assert(attr_ns::DohNsHelper::val(0) == 42);
    assert(AttrParticle_Tag::id() == 7);
    AttrEntity e;
    assert(e.GetHp() == 100 && AttrEntity::count == 0);
    std::cout << "opC++ attributes test passed" << std::endl;
    return 0;
}
'@, (New-Object System.Text.UTF8Encoding($false)))

        Push-Location $WorkRoot
        try {
            # 1) Default mode: emits [[opcpp::...]] & .doh-written [[...]] attributes + warning pragma
            $genRel = "Generated/AttrOut"
            $genAbs = Join-Path $WorkRoot $genRel
            if (Test-Path $genAbs) { Remove-Item $genAbs -Recurse -Force }

            $out1 = & $ExePath -ohd "AttrTest" -gd $genRel -d "." -d $DialectDir -doh "AttrTest/custom_attr.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "AttrTest default compile failed:`n$($out1 -join "`n")"
            $out2 = & $ExePath -globmode -gd $genRel -d "." -d $DialectDir -doh "AttrTest/custom_attr.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "AttrTest default globmode failed:`n$($out2 -join "`n")"

            $ooh = Get-Content (Join-Path $genAbs "AttrTest/Attrs.oh.ooh") -Raw
            $ocpp = Get-Content (Join-Path $genAbs "AttrTest/Attrs.oh.ocpp") -Raw
            $dohOoh = Get-Content (Join-Path $genAbs "AttrTest/custom_attr.doh.ooh") -Raw
            Assert-True ($ooh.Contains("OPCPP_ATTRIBUTES_PRAGMA")) "Missing OPCPP_ATTRIBUTES_PRAGMA in .oh.ooh default mode"
            Assert-True ($dohOoh.Contains("OPCPP_ATTRIBUTES_PRAGMA")) "Missing OPCPP_ATTRIBUTES_PRAGMA in .doh.ooh default mode"
            Assert-True ($dohOoh.Contains("[[opcpp::generated]]")) "Missing [[opcpp::generated]] in .doh.ooh default mode"
            Assert-True ($dohOoh.Contains("[[nodiscard]]")) "Missing [[nodiscard]] in .doh.ooh default mode"
            Assert-True ($dohOoh.Contains("[[maybe_unused]]")) "Missing [[maybe_unused]] in .doh.ooh default mode"
            Assert-True ($dohOoh.Contains("[[unlikely]]")) "Missing [[unlikely]] in .doh.ooh default mode"
            Assert-True ($dohOoh.Contains("OPCPP_UNLIKELY")) "Missing OPCPP_UNLIKELY macro in .doh.ooh default mode"
            Assert-True ($dohOoh.Contains("OPCPP_COLD")) "Missing OPCPP_COLD macro in .doh.ooh default mode"
            Assert-True ($ooh.Contains("[[nodiscard]] inline View view()")) "Missing [[nodiscard]] on generated SoA::view()"
            Assert-True ($ooh.Contains("[[opcpp::generated, opcpp::soa_of(::AttrParticle)]]")) "Missing [[opcpp::generated, opcpp::soa_of(::AttrParticle)]] on AttrParticle::SoA"
            Assert-True ($ooh.Contains('struct OPCPP_ANNOTATE("opcpp.soa.v1") [[opcpp::generated]] View')) "Missing [[opcpp::generated]] on SoA::View"
            Assert-True ($ooh.Contains("[[opcpp::generated, opcpp::reflection_for(::AttrParticle)]]")) "Missing [[opcpp::reflection_for(::AttrParticle)]] in .oh.ooh"
            Assert-True ($ooh.Contains("[[opcpp::generated, opcpp::reflection_for(::AttrEntity)]]")) "Missing [[opcpp::reflection_for(::AttrEntity)]] in .oh.ooh"
            Assert-True ($ocpp.Contains("[[opcpp::generated, opcpp::reflection_for(::AttrParticle)]]")) "Missing [[opcpp::reflection_for(::AttrParticle)]] in .oh.ocpp"
            Assert-True ($ocpp.Contains("[[opcpp::generated, opcpp::reflection_for(::AttrEntity)]]")) "Missing [[opcpp::reflection_for(::AttrEntity)]] in .oh.ocpp"
            Assert-True ($ooh.Contains("[[opcpp::generated]] void visit_data_members")) "Missing [[opcpp::generated]] on visit_data_members"
            Assert-True ($ooh.Contains("[[opcpp::generated]] opcpp::registration::class_type& get_type();")) "Missing [[opcpp::generated]] on get_type"
            Assert-True ($ooh.Contains("[[opcpp::generated, opcpp::tagged_type(::AttrParticle)]]")) "Missing expanded .doh note [[opcpp::tagged_type(::AttrParticle)]]"
            Assert-True ($ooh.Contains("[[opcpp::openum]]")) "Missing [[opcpp::openum]]"
            Assert-True ($ooh.Contains("[[opcpp::opstruct, opcpp::SoA]]")) "Missing [[opcpp::opstruct, opcpp::SoA]]"
            Assert-True ($ooh.Contains('[[opcpp::editor_group("Particles")]]')) "Missing informational [[opcpp::editor_group]]"
            Assert-True ($ooh.Contains("[[opcpp::ui_range(0, 10)]]")) "Missing informational [[opcpp::ui_range]]"
            Assert-True ($ooh.Contains("[[opcpp::transient]]")) "Missing [[opcpp::transient]]"
            Assert-True ($ooh.Contains("[[opcpp::native]]")) "Missing [[opcpp::native]]"
            Assert-True ($ooh.Contains("[[opcpp::opclass]]")) "Missing [[opcpp::opclass]]"
            Assert-True ($ooh.Contains("[[opcpp::scriptable]]")) "Missing informational [[opcpp::scriptable]]"
            Assert-True ($ooh.Contains('[[opcpp::opreflect("entity_hp")]]')) "Missing [[opcpp::opreflect]]"
            Assert-True ($ooh.Contains("[[opcpp::opstatic]]")) "Missing [[opcpp::opstatic]]"
            Assert-True ($ooh.Contains("[[opcpp::uninline]]")) "Missing [[opcpp::uninline]]"

            if ($CppCompiler -or $RequireCppCompile) {
                Assert-True ($null -ne $CppCompiler) "C++ compiler not found in PATH"
                $exe1 = Join-Path $WorkRoot ("attr_default" + $ExeExt)
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "AttrTest/main.cpp" -OutExe $exe1 `
                    -IncludeDirs @(".", $genRel) -Standard "c++20" `
                    -ExpectedOutput "opC++ attributes test passed"

                $exe17 = Join-Path $WorkRoot ("attr_default_17" + $ExeExt)
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "AttrTest/main.cpp" -OutExe $exe17 `
                    -IncludeDirs @(".", $genRel) -Standard "c++17" `
                    -ExpectedOutput "opC++ attributes test passed"
            }

            # 2) -noattributes mode: suppresses ALL [[...]] attributes & pragma in .oh AND .doh outputs for C++98 compatibility
            Remove-Item $genAbs -Recurse -Force
            $out3 = & $ExePath -noattributes -ohd "AttrTest" -gd $genRel -d "." -d $DialectDir -doh "AttrTest/custom_attr.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "AttrTest -noattributes compile failed:`n$($out3 -join "`n")"
            $out4 = & $ExePath -noattributes -globmode -gd $genRel -d "." -d $DialectDir -doh "AttrTest/custom_attr.doh" -force 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "AttrTest -noattributes globmode failed:`n$($out4 -join "`n")"

            $oohNoAttr = Get-Content (Join-Path $genAbs "AttrTest/Attrs.oh.ooh") -Raw
            $dohOohNoAttr = Get-Content (Join-Path $genAbs "AttrTest/custom_attr.doh.ooh") -Raw
            Assert-True (!$oohNoAttr.Contains("OPCPP_ATTRIBUTES_PRAGMA")) "OPCPP_ATTRIBUTES_PRAGMA must not appear in .oh.ooh under -noattributes"
            Assert-True (!$dohOohNoAttr.Contains("OPCPP_ATTRIBUTES_PRAGMA")) "OPCPP_ATTRIBUTES_PRAGMA must not appear in .doh.ooh under -noattributes"
            Assert-True ($oohNoAttr.Contains("OPCPP_NO_ATTRIBUTES")) "OPCPP_NO_ATTRIBUTES must be defined in .oh.ooh under -noattributes"
            Assert-True ($dohOohNoAttr.Contains("OPCPP_NO_ATTRIBUTES")) "OPCPP_NO_ATTRIBUTES must be defined in .doh.ooh under -noattributes"
            foreach ($genFile in (Get-ChildItem -Path $genAbs -Recurse -File -Include *.ooh,*.ocpp)) {
                $genContent = Get-Content $genFile.FullName -Raw
                Assert-True (!$genContent.Contains("[[")) "Found unstripped [[ in $($genFile.FullName) under -noattributes"
            }
            Assert-True ($oohNoAttr -match 'struct\s+OPCPP_ANNOTATE\("opcpp\.soa_owner\.v1"\)\s+AttrParticle::SoA') "[[opcpp::SoA]] input must still activate SoA under -noattributes"
            Assert-True ($dohOohNoAttr.Contains("table[i]")) "Normal array subscript table[i] must remain intact under -noattributes"

            if ($CppCompiler -or $RequireCppCompile) {
                $exe2 = Join-Path $WorkRoot ("attr_noattr" + $ExeExt)
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "AttrTest/main.cpp" -OutExe $exe2 -Defines @("OPCPP_ENABLE_ANNOTATIONS") `
                    -IncludeDirs @(".", $genRel) -Standard "c++20" `
                    -ExpectedOutput "opC++ attributes test passed"
            }
        }
        finally {
            Pop-Location
        }
    }

    Invoke-TestCase "Standard supports legacy targets and restores attributes on a target change" {
        $dir = Join-Path $WorkRoot "Legacy"
        New-Item -ItemType Directory -Path $dir | Out-Null
        Push-Location $dir
        try {
            @'
openum Color { Red, Green, Blue };
opstruct Point { int x; int y; };
opclass Actor { public: Point position; Color color; };
opclass Player : public Actor { public: int health; bool active : 1; };
'@ | Set-Content -Encoding Ascii Legacy.oh
            @'
#include "Generated.oohindex"
#include "Generated.ocppindex"
struct Activate : opcpp::base::visitor_base
{
    void visit(opcpp::accessors::bool_info& info) { info.get_bool() = true; }
};
int main()
{
    Player player;
    player.active = false;
    Activate activate;
    player.visit_data_members(activate);
    if (!player.active) return 1;
    player.position.x = 9;
    player.health = 42;
    Actor* actor = &player;
    Player* cast = opcpp::casting::class_cast<Player>(actor);
    return !cast || cast->health != 42 || cast->position.x != 9;
}
'@ | Set-Content -Encoding Ascii main.cpp
            $inputs = @("-d", $DialectDir, "-doh", "opc++dialect.doh", "-oh", "Legacy.oh", "-gd", "Gen", "-globmode")
            foreach ($std in @("c++98", "c++03")) {
                $log = & $ExePath @inputs --cpp-standard $std 2>&1
                Assert-True ($LASTEXITCODE -eq 0) "Generation for $std failed`n$log"
                $header = Get-Content Gen/Legacy.oh.ooh -Raw
                Assert-True (!$header.Contains("[[opcpp::")) "Unexpected attributes for $std"
                if ($CppCompiler.Kind -eq "posix") {
                    Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "main.cpp" -Standard $std `
                        -IncludeDirs @("Gen", (Join-Path $DialectDir "../headers")) -OutExe (Join-Path $dir "legacy$ExeExt")
                }
            }
            $log = & $ExePath @inputs 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Default generation failed`n$log"
            Assert-True ((Get-Content Gen/Legacy.oh.ooh -Raw).Contains("[[opcpp::")) "Legacy output was reused"
            if ($CppCompiler) {
                Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "main.cpp" -Standard "c++20" `
                    -IncludeDirs @("Gen", (Join-Path $DialectDir "../headers")) -OutExe (Join-Path $dir "standard$ExeExt")
            }
        }
        finally { Pop-Location }
    }

    Invoke-TestCase "Dialect capabilities, nested providers, descriptions and read-only discovery" {
        $dir = Join-Path $WorkRoot "Capability Catalog"
        New-Item -ItemType Directory -Path $dir | Out-Null
        Push-Location $dir
        try {
            $utf8 = [Text.UTF8Encoding]::new($false)
            $files = @{
                "Support.doh" = 'compatibility(c++98); description("Enable scoring & stats.") implements(scoring, stats);'
                "Old.doh" = 'compatibility(C++03); implements(legacy);'
                "Unspecified.doh" = 'implements(extra);'
                "Project.doh" = 'opinclude "opc++directdialect.doh"' + "`n" + 'opinclude "Support.doh"'
                "Extra.doh" = 'compatibility(c++17); requires(scoring, stats);' + "`n" + 'description("Display the score.") implements(hud);'
                "Ignored.doh" = '// implements(comment);' + "`n" + 'code heading { const char* text = "implements(fake);"; }'
                "Probe.oh" = 'opstruct Probe { int value; };'
            }
            foreach ($entry in $files.GetEnumerator()) {
                [IO.File]::WriteAllText((Join-Path $dir $entry.Key), $entry.Value, $utf8)
            }
            $search = @("-nostandardincludes", "-d", $DialectDir, "-d", ".")
            $json = & $ExePath --available-features-json @search -doh "Project.doh,features/ecs.doh"
            Assert-True ($LASTEXITCODE -eq 0) "Could not discover nested providers"
            $catalog = ($json -join "`n") | ConvertFrom-Json
            $extra = $catalog.features | Where-Object name -eq "Extra.doh"
            $proxy = $catalog.features | Where-Object name -eq "features/ecs2.doh"
            Assert-True ($catalog.schemaVersion -eq 1 -and $catalog.capabilities -contains "direct") "Missing transitive Direct capability"
            Assert-True ($extra.compatible -and $extra.description -eq "Display the score." -and $extra.requires.Count -eq 2) "Custom feature metadata missing"
            Assert-True ($proxy.selected -and $proxy.descriptions.ecs_proxy -match "proxies") "Latest ECS must include ECS 2"
            Assert-True ($catalog.capabilities -contains "ecs" -and $catalog.capabilities -contains "ecs_proxy") "Incomplete ECS alias"
            Assert-True (!($catalog.features.name -contains "Ignored.doh")) "A comment or code block registered a feature"
            Assert-True (!(Test-Path Generated)) "Discovery created an output directory"
            Assert-True ($catalog.minimumCpp -eq "c++20" -and $catalog.targetCpp -eq "c++latest") "Missing composition minimum"
            $unspecified = $catalog.features | Where-Object name -eq "Unspecified.doh"
            Assert-True ($unspecified.compatible -and $null -eq $unspecified.minimumCpp) "Undeclared minimum must be blank"

            $json = & $ExePath --available-features-json @search -doh "Support.doh,Old.doh" --cpp-standard c++98
            Assert-True ($LASTEXITCODE -eq 1) "C++03 should exceed a C++98 target"
            $legacy = ($json -join "`n") | ConvertFrom-Json
            Assert-True ($legacy.minimumCpp -eq "c++03" -and $legacy.targetCpp -eq "c++98") "Incorrect ordering of legacy standards"

            $json = & $ExePath --available-features-json @search -doh Project.doh --cpp-standard C++17
            Assert-True ($LASTEXITCODE -eq 0) "Direct should support a C++17 target"
            $filtered = ($json -join "`n") | ConvertFrom-Json
            $ecs = $filtered.features | Where-Object name -eq "features/ecs.doh"
            $xmlFeature = $filtered.features | Where-Object name -eq "features/fast_xml.doh"
            Assert-True (!$ecs.compatible -and $ecs.minimumCpp -eq "c++20" -and $xmlFeature.compatible) "Wrong C++17 feature selection"
            Assert-True (($filtered.features | Where-Object name -eq "Unspecified.doh").compatible) "Missing declaration should impose no constraint"

            $json = & $ExePath --available-features-json @search -doh "opc++dialect.doh"
            $standard = ($json -join "`n") | ConvertFrom-Json
            $ecs = $standard.features | Where-Object name -eq "features/ecs.doh"
            Assert-True (!$ecs.compatible -and $ecs.missing -contains "direct") "Standard must not satisfy Direct"
            $listing = & $ExePath --available-features @search
            Assert-True ("$listing".Contains("Display the score.") -and "$listing".Contains("features/ecs_flow.doh")) "Incomplete feature listing"

            $log = & $ExePath @search -doh "Project.doh,Extra.doh" -oh Probe.oh -gd Gen -force -printxml 2>&1
            Assert-True ($LASTEXITCODE -eq 0) "Could not compile ordered features`n$log"
            $xml = Get-Content "Gen/Extra.doh.xml" -Raw
            Assert-True ($xml.Contains("<Requires>") -and $xml.Contains("<Implements>") -and $xml.Contains("Display the score.")) "Capability XML missing"
            Assert-True ($xml.Contains("<Compatibility>c++17</Compatibility>")) "Missing compatibility XML"
            $log = & $ExePath @search -doh "Project.doh,Extra.doh" -oh Probe.oh -gd Gen --cpp-standard c++14 2>&1
            Assert-True ($LASTEXITCODE -ne 0 -and "$log".Contains("Dialect requires c++17")) "Target check skipped on current output`n$log"
            [IO.File]::WriteAllText((Join-Path $dir "Invalid.doh"), 'compatibility(c++19);', $utf8)
            foreach ($bad in @(
                @{ Roots = "Invalid.doh"; Message = "Expected one C++ standard" },
                @{ Roots = "Extra.doh,Project.doh"; Message = "Missing dialect capability 'scoring'" },
                @{ Roots = "Project.doh,Support.doh"; Message = "capability 'scoring' is already implemented" },
                @{ Roots = "opc++directdialect.doh,features/ecs_flow.doh"; Message = "Missing dialect capability 'ecs'" }
            )) {
                $log = & $ExePath @search -doh $bad.Roots -oh Probe.oh -gd Invalid -force 2>&1
                Assert-True ($LASTEXITCODE -ne 0 -and "$log".Contains($bad.Message)) "Expected $($bad.Message)`n$log"
            }
        }
        finally { Pop-Location }
    }

    Invoke-TestCase "Ordered dialect roots, duplicate paths, and incremental layer removal" {
        $dir = Join-Path $WorkRoot "OrderedRoots"
        New-Item -ItemType Directory -Path $dir | Out-Null
        Push-Location $dir
        try {
            [IO.File]::WriteAllText("$dir/Input.oh", 'opstruct Sample { int id; };')
            [IO.File]::WriteAllText("$dir/Z.doh", 'opinclude "opc++directdialect.doh"')
            foreach ($letter in "B", "A") {
                $layer = "category opstruct { location body { note mark$letter; } };" +
                         "note opstruct::body::mark$letter() { static constexpr int Layer$letter = 1; }"
                [IO.File]::WriteAllText("$dir/$letter.doh", $layer)
            }
            foreach ($roots in "Z.doh,B.doh,A.doh,./Z.doh", "Z.doh,A.doh,B.doh", "Z.doh") {
                $log = & $ExePath -d $DialectDir -doh $roots -oh Input.oh -gd Out -globmode 2>&1
                Assert-True ($LASTEXITCODE -eq 0) "Generation failed for $roots $log"
                $body = Get-Content Out/Input.oh.ooh -Raw
                foreach ($ext in "ooh", "ocpp") {
                    $index = Get-Content "Out/Generated.$($ext)index" -Raw
                    $matchesInOrder = [regex]::Matches($index, '#include "([ZBA])\.doh\.')
                    $first = ($matchesInOrder | Select-Object -First 3 | ForEach-Object { $_.Groups[1].Value }) -join ""
                    if ($roots -eq "Z.doh") {
                        Assert-True ($index -notmatch '"[AB]\.doh\.') "Removed root retained in $ext index"
                    } else {
                        $expected = if ($roots.StartsWith("Z.doh,B")) { "ZBA" } else { "ZAB" }
                        Assert-True ($first -eq $expected) "Wrong $ext include order for $roots"
                    }
                }
                if ($roots -eq "Z.doh") {
                    Assert-True ($body -notmatch 'Layer[AB]') "Removed layer survived an incremental build"
                } else {
                    Assert-True ($body.Contains('LayerA') -and $body.Contains('LayerB')) "Missing generated members"
                    Assert-True (($body.IndexOf('LayerB') -lt $body.IndexOf('LayerA')) -eq $roots.StartsWith("Z.doh,B")) "Wrong member order"
                    Assert-True (@($log | Select-String 'Reading dialect Z\.doh').Count -eq 1) "Duplicate root"
                }
            }
            & $ExePath -d $DialectDir -doh Z.doh -oh Input.oh -gd Out -clean | Out-Null
            Assert-True (!(Test-Path Out/Generated.dialects)) "Clean left stale dialect selection"
        } finally { Pop-Location }
    }

    # The JSON tables and TinyXML-2 visitor must coexist in every dialect.
    Invoke-TestCase "JSON and TinyXML-2 round trips (Standard, Compact, Direct, with and without optional layers)" {
        $archiveDir = Join-Path $WorkRoot "Archives"
        Copy-Item -LiteralPath (Join-Path $SuiteDir "Archives") -Destination $archiveDir -Recurse
        $headers = Join-Path $RepoRoot "opcplusplus/Distribution/opcpp/headers"
        Push-Location $archiveDir
        try {
            foreach ($variant in "opc++dialect.doh", "opc++compactdialect.doh", "opc++directdialect.doh",
                                  "fast-opc++dialect.doh", "fast-opc++compactdialect.doh", "fast-opc++directdialect.doh") {
                $entry = $variant -replace '^fast-', ''
                $generated = "Generated/$variant"
                $defines = @("OPCPP_SIMDJSON_SOURCE")
                $visitors = @("visitors/json_archiver.doh", "visitors/xml_archiver.doh")
                if ($variant.StartsWith("fast-")) {
                    $visitors = @("features/fast_json.doh", "features/fast_xml.doh")
                    $defines += "OPCPP_VERIFY_ARRAYS"
                    $defines += "OPCPP_VERIFY_TAGS"
                    if ($entry -eq "opc++directdialect.doh") {
                        $defines += "OPCPP_VERIFY_FAST"
                    }
                }
                $layers = @($entry) + $visitors + @("Adapters.doh")
                $roots = $layers -join ","
                if ($variant -ne "fast-opc++directdialect.doh") {
                    $dialect = ($layers | ForEach-Object { 'opinclude "' + $_ + '"' }) -join "`n"
                    [IO.File]::WriteAllText((Join-Path $archiveDir "Project.doh"), $dialect + "`n")
                    $roots = "Project.doh"
                }
                $models = if ($variant.StartsWith("fast-")) { "Example.oh,Document.oh" } else { "Example.oh" }
                $log = & $ExePath -d $DialectDir -doh $roots -oh $models -force -globmode -gd $generated 2>&1
                Assert-True ($LASTEXITCODE -eq 0) "Archive generation failed for $variant`n$($log -join "`n")"
                if ($CppCompiler) {
                    Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "main.cpp" `
                        -OutExe (Join-Path $archiveDir ("archive-" + $variant + $ExeExt)) `
                        -IncludeDirs @(".", $generated, $headers) -Standard "c++20" `
                        -Defines $defines -ExpectedOutput "Archive round trip OK"
                    if ($variant -eq "fast-opc++directdialect.doh") {
                        Compile-And-Run-Cpp -Compiler $CppCompiler -SourceFile "main.cpp" `
                            -OutExe (Join-Path $archiveDir ("archive-no-binary" + $ExeExt)) `
                            -IncludeDirs @(".", $generated, $headers) -Standard "c++20" `
                            -Defines ($defines + "OPCPP_DIRECT_NO_BINARY") -ExpectedOutput "Archive round trip OK"
                    }
                }
            }
        }
        finally { Pop-Location }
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
