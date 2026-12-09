$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

# Native commands must fail the gate even when PowerShell does not throw.
function Invoke-CheckedNative {
  $command = $args[0]
  $arguments = @($args | Select-Object -Skip 1)
  & $command @arguments
  if ($LASTEXITCODE -ne 0) {
    throw "Native command failed (exit $LASTEXITCODE): $($args -join ' ')"
  }
}

$workspace = Split-Path -Parent $PSScriptRoot
$targets = @("i686-pc-windows-msvc", "x86_64-pc-windows-msvc")
# PowerShell consumes a bare -- before forwarding args to a script function.
$cargoSeparator = "--"

Push-Location $workspace
try {
  foreach ($target in $targets) {
    Invoke-CheckedNative rustup target add $target
  }

  Invoke-CheckedNative cargo fmt --all --check
  Invoke-CheckedNative cargo test --workspace --all-targets --locked
  Invoke-CheckedNative cargo clippy --workspace --all-targets --locked $cargoSeparator -D warnings

  foreach ($target in $targets) {
    Invoke-CheckedNative cargo clippy --locked `
      -p ssdev-process-policy `
      -p ssdev-cutover-evidence `
      -p ssdev-release-manifest `
      -p ssdev-release-signing `
      -p webplus-ipc `
      -p webplus-native `
      -p webplus-plugin-host `
      -p webplus-native-fixture `
      -p webplus-plugin-config `
      -p webplus-plugin-package `
      -p webplus-plugin-trust `
      -p ssdev-plugin-tool `
      -p ssdev-desktop-doctor `
      -p ssdev-windows-system-example `
      -p rhn-printing-plugin `
      -p webplus-protocol `
      --all-targets `
      --target $target `
      $cargoSeparator -D warnings
    Invoke-CheckedNative cargo check --locked -p ssdev-process-policy --target $target
    Invoke-CheckedNative cargo build --locked --release -p webplus-plugin-host --target $target
    Invoke-CheckedNative cargo build --locked -p webplus-native-fixture --target $target
    Invoke-CheckedNative cargo build --locked -p ssdev-windows-system-example --target $target
    Invoke-CheckedNative cargo build --locked -p rhn-printing-plugin --target $target

    $fixture = Join-Path $workspace "target/$target/debug/webplus_native_fixture.dll"
    Invoke-CheckedNative cargo run --locked -p webplus-native --example dll_roundtrip --target $target $cargoSeparator $fixture
    Invoke-CheckedNative cargo run --locked -p webplus-native --example com_roundtrip --target $target
    $systemExample = Join-Path $workspace "target/$target/debug/ssdev_windows_system_example.dll"
    $systemApi = if ($target -eq "i686-pc-windows-msvc") {
      Join-Path $workspace "examples/windows-system-plugin/api.x86.json"
    } else {
      Join-Path $workspace "examples/windows-system-plugin/api.x64.json"
    }
    Invoke-CheckedNative cargo run --locked -p webplus-native --example windows_system_roundtrip --target $target $cargoSeparator $systemExample $systemApi
    $printingPlugin = Join-Path $workspace "target/$target/debug/rhn_printing_plugin.dll"
    $printingApi = if ($target -eq "i686-pc-windows-msvc") {
      Join-Path $workspace "plugins/rhn-printing/api.x86.json"
    } else {
      Join-Path $workspace "plugins/rhn-printing/api.x64.json"
    }
    Invoke-CheckedNative cargo run --locked -p webplus-native --example rhn_printing_roundtrip --target $target $cargoSeparator $printingPlugin $printingApi

    $pluginHostPath = Join-Path $workspace "target/$target/release/webplus-plugin-host.exe"
    Invoke-CheckedNative cargo run --locked -p webplus-controller --example host_roundtrip --target $target $cargoSeparator $pluginHostPath $fixture
  }

  ./scripts/test-plugin-matrix-ci.ps1 `
    -X86Host (Join-Path $workspace "target/i686-pc-windows-msvc/release/webplus-plugin-host.exe") `
    -X64Host (Join-Path $workspace "target/x86_64-pc-windows-msvc/release/webplus-plugin-host.exe")
} finally {
  Pop-Location
}
