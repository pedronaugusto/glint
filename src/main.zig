//! Standalone CLI: a complete run with nothing at gate, a finding at gate, or a tool or input failure.
const std = @import("std");
const cli = @import("glint").cli;

pub fn main(init: std.process.Init) !void {
    var buffer: [8192]u8 = undefined;
    var output = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    var error_buffer: [4096]u8 = undefined;
    var errors = std.Io.File.stderr().writerStreaming(init.io, &error_buffer);
    const colour = try cli.colours(init.io, .stdout(), init.environ_map);
    const status = cli.executeArgs(init.gpa, init.io, init.minimal.args, &output.interface, &errors.interface, .{ .colour = colour, .environ = init.environ_map }) catch |err| switch (err) {
        // A write that failed has its cause on its file's writer: a cancel in either ends main as one.
        error.WriteFailed => {
            if (output.err) |cause| if (cause == error.Canceled) return error.Canceled;
            if (errors.err) |cause| if (cause == error.Canceled) return error.Canceled;
            std.process.exit(2);
        },
        else => {
            // A refused line or configuration has its message written already.
            if (err != error.InvalidArguments and err != error.InvalidConfiguration) try failure(&errors, err);
            std.process.exit(2);
        },
    };
    if (status != 0) std.process.exit(status);
}

/// Reports a failure on `errors`; a write that fails gives the file's own error, a cancel among it.
fn failure(errors: *std.Io.File.Writer, err: anyerror) (std.Io.File.Writer.Error || error{WriteFailed})!void {
    errors.interface.print("glint: input/tool failure: {s}\n", .{@errorName(err)}) catch return errors.err orelse error.WriteFailed;
    errors.interface.flush() catch return errors.err orelse error.WriteFailed;
}
