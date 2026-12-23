//! Where a build puts the roots glint reads types from: what `addCompiledRoots` declares and what a
//! program that runs the step reads. Plain data, so the build script imports it too.

/// The step that compiles a package's roots, run configured for x86_64 Linux
/// (`zig build compiled-roots -Dtarget=x86_64-linux`).
pub const step_name = "compiled-roots";
/// Where under the install prefix the roots are, each `<n>-<name>.o`.
pub const directory = "compiled-roots";
