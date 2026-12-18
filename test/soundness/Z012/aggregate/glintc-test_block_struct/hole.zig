// Z012: a public case table's field names the private Gap.
const Gap = struct {
    pub const Act = enum { advance, wake };
};
pub const Case = struct { acts: []const Gap.Act, canceled: bool = false };
