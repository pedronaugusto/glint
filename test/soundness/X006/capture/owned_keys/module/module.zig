pub const Options = struct { generation: ?type = null };

/// A pool: its handle a key with a generation where `options` names one, else a bare index.
pub fn Slots(comptime T: type, comptime Tag: type, comptime options: Options) type {
    return if (options.generation) |Generation| Keyed(T, Tag, Generation) else Indexed(T, Tag);
}

fn Indexed(comptime T: type, comptime Tag: type) type {
    return struct {
        values: []T,

        pub const Handle = enum(u32) {
            _,
            pub const Brand = Tag;
        };
    };
}

fn Keyed(comptime T: type, comptime Tag: type, comptime Generation: type) type {
    return struct {
        values: []T,

        pub const Key = struct {
            index: u32,
            generation: Generation,
            pub const Brand = Tag;
        };
        pub const Handle = Key;
    };
}

/// A map that issues its keys and keeps its values dense.
pub fn Dense(comptime T: type, comptime Tag: type) type {
    return struct {
        const Self = @This();
        const Primary = Slots(u32, Tag, .{ .generation = u64 });
        pub const Key = Primary.Key;

        values: []T,
        keys: []Key,
        len: u32 = 0,

        pub fn insert(self: *Self, value: T) error{Full}!Key {
            if (self.len == self.values.len) return error.Full;
            const key: Key = .{ .index = self.len, .generation = 0 };
            self.values[key.index] = value;
            self.keys[key.index] = key;
            self.len += 1;
            return key;
        }
    };
}

pub const lint_rules = .{
    .version = 3,
    .rules = .{
        .{ .id = .X005, .name = "maps keyed by handles", .kind = .hygiene, .reads = .layouts, .default = false, .purpose = "a std hash map keyed by issued ids or another container's keys" },
        .{ .id = .X006, .name = "elements freed one by one", .kind = .hygiene, .reads = .layouts, .default = true, .purpose = "a container whose teardown frees each element on its own" },
    },
    .layouts = .{
        .{ .rule = .X005, .layout = .keyed_by, .keys = .{
            .{ .generic = Slots, .member = .Key },
            .{ .generic = Dense, .member = .Key },
        }, .with = Dense, .why = "each key carries its slot: hold the value there" },
        .{ .rule = .X005, .layout = .issued_keys, .with = Dense, .why = "the map issues the key itself and keeps the values dense" },
        .{ .rule = .X006, .layout = .freed_each, .with = .{ Slots, Dense }, .why = "one pool holds the elements in one allocation" },
    },
};
