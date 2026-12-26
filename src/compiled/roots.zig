//! Where a build puts the roots glint reads types from: what `addCompiledRoots` declares and what a
//! program that runs the step reads. Plain data, so the build script imports it too.

/// The step that compiles a package's roots, run once for each system the package has code for
/// (`zig build compiled-roots -Dtarget=x86_64-linux`, `-Dtarget=x86_64-windows -Dofmt=elf`).
pub const step_name = "compiled-roots";
/// Where under the install prefix the roots are, each `<n>-<name>.o`.
pub const directory = "compiled-roots";
