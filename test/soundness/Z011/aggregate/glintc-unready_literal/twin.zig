// matrix: Z011 aggregate: the same, naming one 0.17 deprecates ahead of a replacement that does its job (`.protocol` cannot fuzz): not reported
const std = @import("std");
pub fn stdio() std.Build.Step.Run.StdIo {
    return .zig_test;
}
