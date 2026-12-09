$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

# Run separately from the gate: diagnostic success never changes the test result.
$vswhere = Join-Path ([Environment]::GetFolderPath("ProgramFilesX86")) "Microsoft Visual Studio/Installer/vswhere.exe"
$dumpbin = & $vswhere -latest -products "*" -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -find "VC\Tools\MSVC\**\bin\Hostx64\x64\dumpbin.exe" | Select-Object -First 1
if (-not $dumpbin) { throw "Could not locate Visual Studio dumpbin.exe." }

Push-Location (Split-Path -Parent $PSScriptRoot)
try {
  # Use Cargo's current executable path, not a possibly stale cache glob.
  $artifacts = @(cargo test --workspace --all-targets --locked --no-run --message-format=json)
  if ($LASTEXITCODE -ne 0) { throw "Could not resolve the desktop test executable." }
  $tests = @(
    $artifacts | ForEach-Object { ConvertFrom-Json -InputObject $_ } | Where-Object {
      $_.reason -eq "compiler-artifact" -and $_.target.name -eq "ssdev_desktop_core" -and
      $_.profile.test -and $_.executable
    }
  )
  if ($tests.Count -ne 1) { throw "Expected one desktop test executable, found $($tests.Count)." }
  $exe = $tests[0].executable
  $version = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion"
  Write-Host "Windows build: $($version.CurrentBuild).$($version.UBR)"
  Write-Host "Desktop test executable: $exe"
  $imports = @(& $dumpbin /nologo /imports $exe)
  if ($LASTEXITCODE -ne 0) { throw "dumpbin could not read the desktop test imports." }
  $imports | Write-Output

  # Resolve system imports without running the failed test or loading repo DLLs.
  Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class SystemImportProbe {
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    public static extern IntPtr LoadLibraryExW(string name, IntPtr file, uint flags);
    [DllImport("kernel32.dll", CharSet=CharSet.Ansi, ExactSpelling=true)]
    public static extern IntPtr GetProcAddress(IntPtr module, string name);
    [DllImport("kernel32.dll", ExactSpelling=true)]
    public static extern bool FreeLibrary(IntPtr module);
}
'@
  $module = [IntPtr]::Zero
  $dll = ""
  $checked = 0
  $missing = 0
  try {
    foreach ($line in $imports) {
      if ($line -match '^\s+([\w.-]+\.dll)\s*$') {
        if ($module -ne [IntPtr]::Zero) { [void][SystemImportProbe]::FreeLibrary($module) }
        $dll = $Matches[1]
        # LOAD_LIBRARY_SEARCH_SYSTEM32 (including system API-set mappings).
        $module = [SystemImportProbe]::LoadLibraryExW($dll, [IntPtr]::Zero, 0x800)
        if ($module -eq [IntPtr]::Zero) { Write-Host "Not resolved in System32: $dll" }
      } elseif ($module -ne [IntPtr]::Zero -and $line -match '^\s+[0-9A-F]+\s+([A-Za-z_?@]\S*)\s*$') {
        $symbol = $Matches[1]
        $checked++
        if ([SystemImportProbe]::GetProcAddress($module, $symbol) -eq [IntPtr]::Zero) {
          $missing++
          Write-Warning "Named import not found in system DLL: $dll!$symbol"
        }
      }
    }
  } finally {
    if ($module -ne [IntPtr]::Zero) { [void][SystemImportProbe]::FreeLibrary($module) }
  }
  Write-Host "System DLL named imports checked: $checked; not found: $missing. Non-system and ordinal imports require separate inspection."
} finally {
  Pop-Location
}
