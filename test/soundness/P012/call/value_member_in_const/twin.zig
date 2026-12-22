// P012 twin: a call of two arguments whose first is a const holding a member of a value: no message.
const List = struct { items: [4]u8 };
const Owner = struct { list: *List };
fn set(list: *List, byte: u8) void {
    list.items[0] = byte;
}
pub fn put(self: *Owner, byte: u8) void {
    const list = self.list;
    set(list, byte);
}
