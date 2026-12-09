#[path = "src/command_permissions.rs"]
#[allow(dead_code)]
// This build target only consumes APP_COMMANDS; runtime and contract tests consume the subsets.
mod command_permissions;

fn main() {
    let mut attributes = tauri_build::Attributes::new()
        .app_manifest(tauri_build::AppManifest::new().commands(command_permissions::APP_COMMANDS));

    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows")
        && std::env::var("CARGO_CFG_TARGET_ENV").as_deref() == Ok("msvc")
    {
        // Tauri's resource compiler only attaches the resource to binary
        // targets here, not lib tests. Embed the Common Controls dependency
        // independently at link time
        // so TaskDialogIndirect resolves before main, including in lib tests.
        // Keep Tauri's icons/version resources and avoid duplicate manifests.
        attributes = attributes
            .windows_attributes(tauri_build::WindowsAttributes::new_without_app_manifest());
        println!("cargo:rustc-link-arg=/MANIFEST:EMBED");
        println!("cargo:rustc-link-arg=/MANIFESTUAC:NO");
        println!(
            "cargo:rustc-link-arg=/MANIFESTDEPENDENCY:type='win32' name='Microsoft.Windows.Common-Controls' version='6.0.0.0' processorArchitecture='*' publicKeyToken='6595b64144ccf1df' language='*'"
        );
    }

    tauri_build::try_build(attributes).expect("failed to build Tauri application metadata");
}
