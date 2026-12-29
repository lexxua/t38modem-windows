<#
.SYNOPSIS
  Builds t38modem for Windows x64 on PTLib 2.20.1 / OPAL 3.20.1 with the
  SpanDSP fax plugin (T.38 <-> G.711 gateway) and the G.722 plugin.

.DESCRIPTION
  Steps (each can be skipped with -From <step>):
    deps     vcpkg: openssl + expat for x64-windows
    ptlib    MergeSym (x64) + ptlib_2022.sln
    opal     opal_dll_2022.vcxproj
    spandsp  seed spandsp (patched), libjpeg, libtiff; build SpanDSP fax plugin
    g722     G.722 codec plugin
    t38modem apply Windows patch, build t38modem.exe
    pack     collect everything into dist\t38modem-win

  Requirements: Visual Studio 2022 (Build Tools are enough) with the C++
  workload, Git for Windows, .NET Framework 4.7.2 Developer Pack (OPAL's
  build pulls in a C# helper project), internet access for vcpkg/libjpeg.

.EXAMPLE
  git clone --recursive https://github.com/lexxua/t38modem-windows
  cd t38modem-windows
  powershell -ExecutionPolicy Bypass -File build.ps1
#>
param(
  [string]$VcpkgRoot = "",
  [ValidateSet("deps", "ptlib", "opal", "spandsp", "g722", "t38modem", "pack")]
  [string]$From = "deps",
  [string]$Configuration = "Release"
)

$ErrorActionPreference = "Stop"
# Windows PowerShell turns stderr output of native tools into errors when it is
# redirected, which "Stop" would make fatal. Native tools run through Exec,
# with exit codes checked explicitly.
function Exec([scriptblock]$Block) { $ErrorActionPreference = "Continue"; & $Block }
$Root = $PSScriptRoot
if (-not $VcpkgRoot) { $VcpkgRoot = Join-Path $Root "external\vcpkg" }
$Logs = Join-Path $Root "logs"
New-Item -ItemType Directory -Force $Logs | Out-Null

$Steps = "deps", "ptlib", "opal", "spandsp", "g722", "t38modem", "pack"
function Want($s) { $Steps.IndexOf($s) -ge $Steps.IndexOf($From) }

function Find-MSBuild {
  $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
  if (Test-Path $vswhere) {
    $p = & $vswhere -latest -products * -requires Microsoft.Component.MSBuild -find "MSBuild\**\Bin\MSBuild.exe" | Select-Object -First 1
    if ($p) { return $p }
  }
  throw "MSBuild not found. Install Visual Studio 2022 or Build Tools 2022 with the C++ workload."
}
$MSBuild = Find-MSBuild
$Git = (Get-Command git -ErrorAction SilentlyContinue).Source
if (-not $Git) { $Git = "C:\Program Files\Git\cmd\git.exe" }
if (-not (Test-Path $Git)) { throw "git not found" }

function Invoke-MSBuild([string]$Name, [string]$Project, [string[]]$Extra = @(), [int]$Retries = 0) {
  $ErrorActionPreference = "Continue"
  $vb = Join-Path $VcpkgRoot "scripts\buildsystems\msbuild"
  # vcpkg integration is imported per build only, no global "vcpkg integrate install".
  $a = @($Project, "-t:build", "-verbosity:minimal", "-m", "-nologo",
    "-property:Configuration=$Configuration", "-property:Platform=x64",
    "-property:ForceImportBeforeCppTargets=$vb\vcpkg.props",
    "-property:ForceImportAfterCppTargets=$vb\vcpkg.targets",
    "-property:VcpkgRoot=$VcpkgRoot\",
    "-property:VcpkgEnableManifest=false",
    "-property:VcpkgTriplet=x64-windows") + $Extra
  $log = Join-Path $Logs "$Name.log"
  Write-Host "==> $Name ($Project)"
  & $MSBuild @a > $log 2>&1
  $rc = $LASTEXITCODE
  while ($rc -ne 0 -and $Retries -gt 0) {
    # ptlib_2022.sln: the samples do not declare their dependency on PTLib, so a
    # parallel build can link them before ptlib64.lib exists (LNK1181). An
    # incremental rerun fixes it.
    $Retries--
    Write-Host "    failed (exit=$rc), retrying incrementally"
    & $MSBuild @a > "$log.retry" 2>&1
    $rc = $LASTEXITCODE
    $log = "$log.retry"
  }
  $pat = ": (fatal )?error [A-Z]+[0-9]+"
  $errs = (Select-String -Path $log -Pattern $pat | Measure-Object).Count
  if ($rc -ne 0) {
    Select-String -Path $log -Pattern $pat | Select-Object -First 20 | ForEach-Object { Write-Host $_.Line }
    throw "$Name failed (exit=$rc, errors=$errs), see $log"
  }
  Write-Host "    ok ($log)"
}

function Apply-Patch([string]$Repo, [string]$Patch) {
  $ErrorActionPreference = "Continue"
  # Git for Windows checks out with core.autocrlf=true, so the sources have CRLF
  # while the patches have LF: --ignore-whitespace makes the context match.
  & $Git -C $Repo apply --ignore-whitespace --check --reverse $Patch 2>$null
  if ($LASTEXITCODE -eq 0) { Write-Host "    already applied: $(Split-Path -Leaf $Patch)"; return }
  & $Git -C $Repo apply --ignore-whitespace $Patch
  if ($LASTEXITCODE -ne 0) { throw "cannot apply $Patch to $Repo" }
  Write-Host "    applied: $(Split-Path -Leaf $Patch)"
}

foreach ($m in "ptlib", "opal", "t38modem", "spandsp") {
  if (-not (Test-Path (Join-Path $Root "$m\.git"))) {
    throw "submodule $m missing, run: git submodule update --init"
  }
}

$PTLib = Join-Path $Root "ptlib"
$Opal = Join-Path $Root "opal"
$env:PTLIBDIR = $PTLib
$env:OPALDIR = $Opal
$env:Path = "$PTLib\lib;$env:Path"

# ---------------------------------------------------------------- deps
if (Want "deps") {
  Write-Host "==> vcpkg (openssl, expat)"
  if (-not (Test-Path (Join-Path $VcpkgRoot ".git"))) {
    Exec { & $Git clone -q https://github.com/microsoft/vcpkg.git $VcpkgRoot }
    if ($LASTEXITCODE -ne 0) { throw "vcpkg clone failed" }
  }
  if (-not (Test-Path (Join-Path $VcpkgRoot "vcpkg.exe"))) {
    Exec { & (Join-Path $VcpkgRoot "bootstrap-vcpkg.bat") -disableMetrics > (Join-Path $Logs "vcpkg_bootstrap.log") 2>&1 }
    if ($LASTEXITCODE -ne 0) { throw "vcpkg bootstrap failed" }
  }
  Exec { & (Join-Path $VcpkgRoot "vcpkg.exe") install openssl:x64-windows expat:x64-windows --disable-metrics > (Join-Path $Logs "vcpkg_install.log") 2>&1 }
  if ($LASTEXITCODE -ne 0) { throw "vcpkg install failed, see logs\vcpkg_install.log" }

  $refasm = "${env:ProgramFiles(x86)}\Reference Assemblies\Microsoft\Framework\.NETFramework\v4.7.2\mscorlib.dll"
  if (-not (Test-Path $refasm)) {
    throw ".NET Framework 4.7.2 Developer Pack is missing (MSB3644 in the OPAL build). " +
          "Install it from https://go.microsoft.com/fwlink/?linkid=874338 and run again."
  }
}

# ---------------------------------------------------------------- ptlib
if (Want "ptlib") {
  # MergeSym is only enabled for Release|Win32 in the solution, and Win32 would need
  # 32 bit OpenSSL. Build it as x64 first and put it on PATH.
  Invoke-MSBuild "mergesym" (Join-Path $PTLib "tools\MergeSym\MergeSym_2022.vcxproj")
  $ms = Get-ChildItem $PTLib -Recurse -Filter MergeSym.exe | Where-Object { $_.DirectoryName -ne "$PTLib\lib" } | Select-Object -First 1
  if (-not $ms) { throw "MergeSym.exe not found after build" }
  Copy-Item $ms.FullName (Join-Path $PTLib "lib\MergeSym.exe") -Force
  Invoke-MSBuild "ptlib" (Join-Path $PTLib "ptlib_2022.sln") -Retries 1
  if (-not (Test-Path "$PTLib\lib\ptlib64.dll")) { throw "ptlib64.dll missing" }
}

# ---------------------------------------------------------------- opal
if (Want "opal") {
  # The solution groups projects in folders, so -t:OPAL_DLL is not found; build the project.
  Invoke-MSBuild "opal" (Join-Path $Opal "src\win32\opal_dll_2022.vcxproj") @("-property:SolutionDir=$Opal\")
  if (-not (Test-Path "$Opal\lib\opal64.dll")) { throw "opal64.dll missing" }
}

# ---------------------------------------------------------------- spandsp plugin
if (Want "spandsp") {
  $fax = Join-Path $Opal "plugins\fax\fax_spandsp"

  Write-Host "==> spandsp sources"
  Apply-Patch (Join-Path $Root "spandsp") (Join-Path $Root "patches\spandsp-t38-gateway-indicator-pending.patch")
  $sp = Join-Path $fax "spandsp"
  Exec { robocopy (Join-Path $Root "spandsp") $sp /MIR /NFL /NDL /NJH /NJS /NP /XD .git | Out-Null }
  if ($LASTEXITCODE -ge 8) { throw "robocopy spandsp failed ($LASTEXITCODE)" }
  # The plugin's pre-build step skips everything when spandsp\ exists, including
  # copying the MSVC headers, so do it here.
  Copy-Item "$sp\src\msvc\config.h" "$sp\src\config.h" -Force
  Copy-Item "$sp\src\msvc\spandsp.h" "$sp\src\spandsp.h" -Force

  # libjpeg: the pre-build download from files.freeswitch.org returns 404, use IJG.
  if (-not (Test-Path "$fax\jpeg\jconfig.h")) {
    Write-Host "==> libjpeg 8d"
    $dl = Join-Path $Root "external\dl"
    New-Item -ItemType Directory -Force $dl | Out-Null
    $tgz = Join-Path $dl "jpegsrc.v8d.tar.gz"
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    if (-not (Test-Path $tgz)) { Invoke-WebRequest -UseBasicParsing https://www.ijg.org/files/jpegsrc.v8d.tar.gz -OutFile $tgz }
    $h = (Get-FileHash $tgz -Algorithm SHA256).Hash
    if ($h -ne "FDC4D4C11338AD028A7D23FB53F5BB9354671392A67FB1B52E0C32A7121891F8") { throw "jpegsrc.v8d.tar.gz sha256 mismatch: $h" }
    if (Test-Path "$fax\jpeg-8d") { Remove-Item -Recurse -Force "$fax\jpeg-8d" }
    Exec { tar -xzf $tgz -C $fax }
    if ($LASTEXITCODE -ne 0) { throw "tar jpeg failed" }
    Rename-Item "$fax\jpeg-8d" jpeg
    Copy-Item "$fax\jpeg\jconfig.vc" "$fax\jpeg\jconfig.h"
  }

  # libtiff 3.8.2 bundled with OPAL
  if (-not (Test-Path "$fax\tiff\libtiff\tif_config.h")) {
    Write-Host "==> libtiff 3.8.2"
    if (Test-Path "$fax\tiff-3.8.2") { Copy-Item -Recurse "$fax\tiff-3.8.2" "$fax\tiff" }
    else { Exec { tar -xzf "$fax\tiff-3.8.2.tar.gz" -C $fax }; Rename-Item "$fax\tiff-3.8.2" tiff }
    Copy-Item "$fax\tiff\libtiff\tiffconf.h.vc" "$fax\tiff\libtiff\tiffconf.h" -Force
    Copy-Item "$fax\tiff\libtiff\tif_config.h.vc" "$fax\tiff\libtiff\tif_config.h" -Force
  }

  Invoke-MSBuild "spandsp" (Join-Path $fax "spandsp_fax_2022.vcxproj") @("-property:SolutionDir=$Opal\plugins\")
}

# ---------------------------------------------------------------- g722
if (Want "g722") {
  Invoke-MSBuild "g722" (Join-Path $Opal "plugins\audio\G722\g722_2022.vcxproj") @("-property:SolutionDir=$Opal\plugins\")
}

# ---------------------------------------------------------------- t38modem
if (Want "t38modem") {
  $t = Join-Path $Root "t38modem"
  Write-Host "==> t38modem sources"
  Apply-Patch $t (Join-Path $Root "patches\t38modem-windows.patch")
  Copy-Item (Join-Path $Root "msvc\t38modem_2022.vcxproj") (Join-Path $t "opal\t38modem_2022.vcxproj") -Force
  Invoke-MSBuild "t38modem" (Join-Path $t "opal\t38modem_2022.vcxproj")
}

# ---------------------------------------------------------------- pack
if (Want "pack") {
  $D = Join-Path $Root "dist\t38modem-win"
  Write-Host "==> pack $D"
  if (Test-Path $D) { Remove-Item -Recurse -Force $D }
  New-Item -ItemType Directory -Force $D, "$D\plugins" | Out-Null
  $bin = Join-Path $Root "t38modem\opal\x64\$Configuration"
  $plug = Join-Path $Opal "bin\plugins\x64\$Configuration"
  $vcbin = Join-Path $VcpkgRoot "installed\x64-windows\bin"

  Copy-Item "$bin\t38modem.exe", "$bin\t38modem.pdb", "$PTLib\lib\ptlib64.dll", "$Opal\lib\opal64.dll" $D
  foreach ($dll in "libssl-3-x64.dll", "libcrypto-3-x64.dll", "libexpat.dll") {
    $src = @("$PTLib\lib\$dll", "$vcbin\$dll") | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $src) { throw "$dll not found" }
    Copy-Item $src $D
  }
  # spandsp.dll is a load time dependency of the plugin. PTLib loads plugins with
  # LOAD_WITH_ALTERED_SEARCH_PATH, so the loader looks in plugins\, not next to the exe.
  # Without it there the plugin fails with 0x7e and G.711 fax calls end with 488.
  Copy-Item "$plug\spandsp.dll" "$D\plugins"
  Copy-Item "$plug\SpanDSPFax_ptplugin.dll", "$plug\G722_ptplugin.dll" "$D\plugins"

  # MSVC runtime (redistributable)
  $crt = Get-ChildItem "${env:ProgramFiles(x86)}\Microsoft Visual Studio\2022", "$env:ProgramFiles\Microsoft Visual Studio\2022" -Recurse -Directory -Filter "Microsoft.VC143.CRT" -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match "\\x64\\Microsoft.VC143.CRT$" -and $_.FullName -notmatch "onecore" } | Select-Object -First 1
  # The plugins need the runtime too and, like spandsp.dll, it must be in plugins\.
  if ($crt) { foreach ($dir in $D, "$D\plugins") { Copy-Item "$($crt.FullName)\vcruntime140.dll", "$($crt.FullName)\vcruntime140_1.dll", "$($crt.FullName)\msvcp140.dll" $dir } }
  else { Write-Warning "Microsoft.VC143.CRT not found, the target needs the VC++ 2015-2022 x64 redistributable" }

  Copy-Item (Join-Path $Root "README-run.txt") "$D\README.txt"
  New-Item -ItemType Directory -Force "$D\licenses" | Out-Null
  Copy-Item (Join-Path $Root "LICENSE") "$D\licenses\build-scripts-LICENSE.txt"
  Copy-Item (Join-Path $Root "THIRD-PARTY.md") "$D\licenses\THIRD-PARTY.md"
  Copy-Item (Join-Path $Root "patches\*.patch") "$D\licenses\"
  # Full license texts of everything inside the zip.
  $fax = Join-Path $Opal "plugins\fax\fax_spandsp"
  $lic = [ordered]@{
    "MPL-1.0_ptlib_opal_t38modem.htm" = "$PTLib\mpl-1.0.htm"
    "spandsp_LGPL-2.1_COPYING.txt"     = (Join-Path $Root "spandsp\COPYING")
    "openssl_LICENSE.txt"              = "$VcpkgRoot\installed\x64-windows\share\openssl\copyright"
    "expat_COPYING.txt"                = "$VcpkgRoot\installed\x64-windows\share\expat\copyright"
    "libtiff_COPYRIGHT.txt"            = "$fax\tiff\COPYRIGHT"
    "libjpeg_README.txt"               = "$fax\jpeg\README"
  }
  foreach ($k in $lic.Keys) {
    if (-not (Test-Path $lic[$k])) { throw "license file missing: $($lic[$k])" }
    Copy-Item $lic[$k] "$D\licenses\$k"
  }

  $env:PTLIBPLUGINDIR = "$D\plugins"
  $ver = Exec { & "$D\t38modem.exe" --version 2>&1 | Select-Object -First 3 }
  $ver | ForEach-Object { Write-Host "    $_" }
  Compress-Archive -Path "$D\*" -DestinationPath (Join-Path $Root "dist\t38modem-win-x64.zip") -Force
  Write-Host "done: dist\t38modem-win-x64.zip"
}
