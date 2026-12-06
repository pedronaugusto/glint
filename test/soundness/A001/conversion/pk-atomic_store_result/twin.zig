// A001: a value `@fromBackingInt` makes as an atomic's stored value, its type the receiver's
// instance's (the package's own enum), while another instance of the same atomic holds a governed
// id: none.
const aegis = @import("aegis");
const Detection = enum(u32) { pending = 0, _ };
const Ticket = aegis.id.Id(struct {}, u32);
var detected: aegis.Atomic(Detection) = .init(.pending);
var issued: aegis.Atomic(Ticket) = .init(.fromRaw(0));
pub fn mark(word: u32) void {
    detected.store(@fromBackingInt(@intCast(word)), .monotonic);
}
pub fn next() Ticket {
    const at = issued.load(.monotonic);
    issued.store(.fromRaw(at.raw() + 1), .monotonic);
    return at;
}
