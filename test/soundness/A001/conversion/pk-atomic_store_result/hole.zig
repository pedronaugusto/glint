// A001: a value `@fromBackingInt` makes as an atomic's stored value, its type the receiver's
// instance's (a governed id), while another instance of the same atomic holds the package's own
// enum: a finding.
const aegis = @import("aegis");
const Detection = enum(u32) { pending = 0, _ };
const Ticket = aegis.id.Id(struct {}, u32);
var detected: aegis.Atomic(Detection) = .init(.pending);
var issued: aegis.Atomic(Ticket) = .init(.fromRaw(0));
pub fn mark(word: u32) void {
    detected.store(@fromBackingInt(@intCast(word)), .monotonic);
}
pub fn set(word: u64) void {
    issued.store(@fromBackingInt(@intCast(word)), .monotonic);
}
