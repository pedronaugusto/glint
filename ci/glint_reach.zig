//! A root that has the compiler analyze glint's every public declaration, and what each
//! reaches, so that the object built from it carries the DWARF glint's own checks read
//! (`check-rule-readers` with `--compiled`): the soundness runner's members root, for glint.
const std = @import("std");
const glint = @import("glint");

fn reach(comptime T: type, comptime depth: u8) void {
    inline for (comptime std.meta.declarations(T)) |name| {
        if (@TypeOf(@field(T, name)) != type) {
            _ = &@field(T, name);
        } else if (depth > 0) switch (@typeInfo(@field(T, name))) {
            .@"struct", .@"union", .@"enum", .@"opaque" => reach(@field(T, name), depth - 1),
            else => {},
        };
    }
}

comptime {
    @setEvalBranchQuota(10_000_000);
    reach(glint, 3);
}
