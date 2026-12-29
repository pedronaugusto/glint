// Z068: the enum is a field's type
const Kind = enum { byte, half, word };
pub const Item = struct {
    kind: Kind,
    pub fn wide(item: *const Item) bool {
        return switch (item.kind) {
            Kind.word => true,
            else => false,
        };
    }
};
