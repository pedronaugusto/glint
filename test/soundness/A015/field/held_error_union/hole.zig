// A015: a stream held by value in an error union.
const aegis = @import("aegis");
const std = @import("std");
pub const Connecting = struct { result: anyerror!std.Io.net.Stream };
