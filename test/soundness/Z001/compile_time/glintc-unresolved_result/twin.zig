// Z001: a result type that does not resolve (a member of what a caller hands) may be `type`: silent.
pub fn First(items: anytype) @TypeOf(items).Item {
    return items.first();
}
