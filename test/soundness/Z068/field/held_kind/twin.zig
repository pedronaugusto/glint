// Z068 twin: the field's enum is std's, which grows by an update
const std = @import("std");
pub const Item = struct {
    kind: std.Io.File.Kind,
    pub fn folder(item: *const Item) bool {
        return switch (item.kind) {
            std.Io.File.Kind.directory => true,
            else => false,
        };
    }
};
