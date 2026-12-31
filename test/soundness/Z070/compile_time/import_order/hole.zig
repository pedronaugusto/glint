// Z070: the reported form
const std = @import("std");
const builtin = @import("builtin");
pub const tag = builtin.os.tag;
pub const Allocator = std.mem.Allocator;
