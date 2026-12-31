// Z070 twin: the same done the way the rule leaves
const builtin = @import("builtin");
const std = @import("std");
pub const tag = builtin.os.tag;
pub const Allocator = std.mem.Allocator;
