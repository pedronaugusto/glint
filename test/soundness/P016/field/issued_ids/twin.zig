// P016 twin: aegis's DenseSlotMap issues the ids and keeps the names dense
const aegis = @import("aegis");
const Tag = struct {};
const Map = aegis.handle.DenseSlotMap([]const u8, Tag);
pub const Names = struct {
    names: Map,
    pub fn add(self: *Names, name: []const u8) !Map.Key {
        var held = name;
        return self.names.insert(&held);
    }
};
