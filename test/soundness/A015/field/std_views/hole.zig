// A015: a reader over a file whose owner is a field holding the file by value: the reader
// borrows it, and the owner nothing checks is the file's field, a finding.
const aegis = @import("aegis");
const std = @import("std");
pub const Session = struct {
    file: std.Io.File,
    reader: std.Io.File.Reader,
};
