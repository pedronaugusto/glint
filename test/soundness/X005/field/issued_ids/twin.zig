// .layouts twin: a map that issues the ids and keeps the names dense
const module = @import("module");
const Tag = struct {};
const Map = module.Dense([]const u8, Tag);
pub const Names = struct {
    names: Map,
    pub fn add(self: *Names, name: []const u8) !Map.Key {
        return self.names.insert(name);
    }
};
