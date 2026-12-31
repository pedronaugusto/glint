# glint design

glint is a linter for Zig, practical as Clippy is: it proves nothing. It reads source with Zig's own parser and
lowering (std.zig.Ast and AstGen/ZIR), binds each name lexically, takes the types of what a site reads from the
DWARF the compiler wrote for the package's builds (below), and reports two kinds of rule.

## What glint claims

A rule is one of two kinds, and says which:

- **Ban.** A construct is not used outside a declared seam. The construct is named by its syntax, or by the
  declaration a reference resolves to. Every site is a finding: there is no excuse, no proof that a site is
  harmless, and no analysis to fool. A ban must never miss, and it reads nothing but its construct, so it
  cannot. A reference spelling a banned name that glint does not resolve is never a pass: it is a run error where
  the reason is glint's own, and counted where what it names is outside every ban's language (Unknowns, below),
  unless nothing by that name could stand there (a call no such function takes). An enum literal
  or a struct-init label never spells a declaration, and a computed `@field` spells nothing: over a governed
  holder it is the reflection finding, once; over a holder that declares a `.replaces` target (or an alias of
  one) that is no field, it is counted, as only compile-time evaluation names the member.
- **Hygiene.** Dead code, unused imports, naming, length, deprecations. A hygiene rule reports only what it is
  certain of and claims nothing about what it does not report. A miss harms nobody; a wrong report is the only
  defect.

A run ends in one of three ways: findings, reports, or a run error. There is no "undecided" result and no
partial pass: what glint cannot read is a run error that names the file and what to do (below). A site a ban
cannot answer from what the run holds is counted per rule, by its reason (outside the ban's language, or not
reached by any compiled root), and never filled in: it is no finding and no pass, for a ban and for hygiene alike.
Soundness is relative to the claim: every claim glint makes is one it can decide.

## Who defends what

| Layer | Catches | How |
|---|---|---|
| ReleaseSafe | bounds, overflow, `unreachable`, null, a bad enum or union access | runtime panic |
| aegis | use after free, lock misuse and order, ownership, must-use results, hostile input, secrets | types that check themselves |
| fuzzing, the testing allocator | panics on hostile input, leaks | each package's tests |
| glint | going around aegis; a raw construct where a package declares its type as the answer; operations Zig leaves unchecked; hygiene | bans and hygiene rules |

## Rules

Each construct list is closed: it is the whole set of forms the rule reads. Builtins are checked against the
Zig 0.17 langref's list, and syntax against its grammar. "Test code" means lexically inside a `test` block or
the branch of an `if` that only a test build takes (`builtin.is_test` of `@import("builtin")`, `!` read too), or an input classified as a test (by its name, or by the configuration's `test_support` and `test_inputs`).
Nothing else counts: a file or a helper reached only from tests is production code.

A rule marked "off by default" runs only where a setting or the command line names it, under every profile. Every
other rule below runs under the `reviewed` profile; which of them `standard`, `strict` and `core` run, and at which
level, is said under Configuration, and `none` runs nothing unasked. The configuration keys a rule reads are named
in its row with their defaults: `max_line_length` (Z024), `max_function_lines` (P003), `max_stack_array` (Z038), `max_parameters` and
`max_nesting` (P013).

### glint's own rules

`glint --explain ID` prints a rule's row, so this table is the one text of what a rule claims (`<br>` starts a paragraph
there), and `glint --rules` lists every rule with its level.

| ID | Kind | Claim and construct list |
|---|---|---|
| Z001 | hygiene | A function not named in camelCase (`fn read_all`). One whose result does not resolve is no finding, as it may be a type. A name an `extern` or an `export` fixes is kept. |
| Z005 | hygiene | A function that returns `type` not named in TitleCase (`fn list(T: type) type`), as a call of it names a type. |
| Z006 | hygiene | A `const` or `var` that holds a value and is not named in snake_case (`const maxDepth = 4;`). An alias of a function may be camelCase too, and one of a function that returns `type` TitleCase; what holds a type is not read. A value whose kind does not resolve is no finding. A name an `extern` or an `export` fixes is kept, and so is one generic code reads on its type parameter where a type outside the files checked declares it too. |
| Z009 | hygiene | A file with fields of its own, which makes it a struct, whose name is not TitleCase (`list.zig` for `List.zig`). |
| Z014 | hygiene | A `const` that names an error set written in place, not in TitleCase (`const errors = error{Bad};`). |
| Z031 | hygiene | A function, `const` or `var` named with a leading underscore (`_state`). What has no `pub` is private already, and the underscore says nothing of what it is. A name an `extern` or an `export` fixes is kept. |
| Z032 | hygiene | An acronym in capitals in the name of a function or a type (`readXML`, `XMLParser`): it is written as a word (`readXml`, `XmlParser`). A name an `extern` or an `export` fixes is kept. |
| Z003 | hygiene | Input that std's parser or lowering rejects. A form the release dropped (`a ** n`) is fixed where the rewrite keeps its meaning (`[_]T{e} ** n` -> `@as([n]T, @splat(e))`); any other site is reported with what to write by hand. |
| Z024 | hygiene | A line longer than the configured byte length (`max_line_length`, default 100). |
| Z034 | hygiene | Two binary operators the next Zig refuses to order without parentheses (a product and a remainder, two bitwise operators, arithmetic and bitwise, `and` and `or`, `orelse` or `catch` with any other), or a chained shift or remainder. The fix parenthesizes as 0.17 groups. |
| P003 | hygiene | A function longer than the configured line count (`max_function_lines`, default 120); of a function that returns a type, the lines of the longest container it writes are not counted. An exception (`function_exceptions`) names a function, the file it is in and its reason; one naming no function of that file, or a file that is not there, is a run error. |
| Z011 | hygiene | A reference to a declaration whose doc comment, or a paragraph of it, begins "deprecated" (then the line's end, punctuation, or a word that goes on to say why or what instead: "in favor of", "since", "use"; not "Deprecated names a file spells") or "this function is deprecated", or has a line that begins so with a capital: a name that resolves to one, through the file's aliases and the holder's type (`list.getLastOrNull()`, `std.fs.path.join`), the function a value holds where its name is written (`&old`, `const f = old;`), or a call whose callee does where no name shows it (a choice of callees counts only when every alternative is deprecated). A reference by a deprecated name that does not resolve is no finding, and is counted not reached where no compiled root holds it.<br>Fix: a member read of a deprecated alias reads the current declaration it stands for (its value's, through every deprecated alias on the way, where the file may name it; else the one its doc comment names in backticks, where that is the same container or function; none for an alias that writes a type of its own), by its name where it is the alias's container's, else spelled through the import the file makes of its package. An alias whose value is an enum literal stands for that field of the type it is written with, and an enum literal naming an alias takes the current name in the same type (`.ReleaseSafe` -> `.safe`).<br>A call of a deprecated function whose one statement, `return f(...)` or `f(...);`, calls the declaration its doc comment names becomes that call with the call's arguments in place of the parameters (`std.fmt.allocPrint(a, f, x)` -> `a.print(f, x)`), as Go's `//go:fix inline` inlines a forward: where the body holds no capture, jump, `@This`, `@src`, `@returnAddress` or `@frameAddress`, a receiver the call binds is only read through, an argument with effects is evaluated once, on every way through the body, and in its order (the body then making no call of its own between them), an argument stands as written only where the body gives its parameter to a place of the parameter's own type as the two signatures write it or reads through a value that has one, and is converted to it anywhere else (`@as(u8, @truncate(v))`; no fix where the type is more than the language's names, pointers and optionals), the two results are of one type, what those effects or a call of the body's own may change (a `var`, a member, what the body reads through a parameter) is read on the side of them it was read on, and each other name is spelled through an import the file makes.<br>A forward whose statement catches every error its replacement returns as null (`return f(x) catch null`, or a switch each of whose prongs is `null`) makes `old(x) orelse y` into `f(x) catch y`, and any other read, or any read where `f`'s payload is itself optional, into `f(x) catch null`.<br>What Zig 0.17 deprecates that no source says how to follow is the release's set (src/Migrations.zig): a literal of `Build.LazyPath.cwd_relative` becomes the graph's `cwdRelativePath`, through the `*std.Build` its function takes and where no address is taken around it; std's `mem.copyForwards` and `mem.copyBackwards`, where the std read declares them `(comptime T: type, dest: []T, source: []const T)`, become `@memmove(dest[0..source.len], source)` where the type and the source have no effects; a member of the compiler's `@import("builtin")`, which no run reads, through the import and lexical aliases, is renamed (`os`, `cpu`, `abi` -> `target.os`, `target.cpu`, `target.abi`; `object_format` -> `target.ofmt`; `mode` -> `optimize`), each rename checked against the compiler glint is built with.<br>std's `debug.runtime_safety` is the root module's mode, and becomes the module's own, `@import("builtin").optimize.runtimeSafety()`, in a test, which runs in the root module, or where the file's reads outside its tests all gate the module's own checks: each an `if`'s condition or a part of one `and` joins, there or through a private constant, whose branch leaves by no jump and whose `else` is none, `void` or `{}`, an assertion among what they gate (src/SafetyRead.zig). Any other read is reported with no fix. |
| Z012 | hygiene | A type written by name in a public surface signature (parameter, return, a `pub const` annotation, a surface field) that resolves to a private container written in place with no public alias. The walk goes through parentheses, `?`, `E!`, pointers, slices, arrays, and a function prototype or container written in place. Calls, made types, comptime choices, builtins and inferred types are not read.<br>The public surface is what the roots of the modules the package exports reach through `pub` declarations (a public alias's target included, a private alias exporting nothing; preflight states the roots, the command line `--exported FILE`): a container a private function makes, a file reached only through a private alias or a test block, and every file-level declaration when no root is stated, say nothing. |
| Z013 | hygiene | A private `const X = @import("...")` whose name the file spells nowhere else: no identifier, member token, `.X` literal, or `@field` string. A file holding a computed `@field` name reports none. |
| Z016 | hygiene | A call resolving to std's `debug.assert` whose argument, as written (parentheses and `comptime` stripped), is `a and b`. Nothing is followed. |
| D001 | hygiene | A private function or variable at file or container level whose name its file spells nowhere outside its own declaration. Any spelling is a use, but an identifier that resolves to another declaration. A file holding a computed `@field` name reports none. A declaration that only dead code names is used. |
| Z026 | ban | A discarded error needs a written reason. An error handler (`catch`, an `if`'s or a `while`'s `else \|e\|`) whose body is empty: a block of empty statements (`{}`, a bare `break` to its own label, `_ = X` with no call), `void{}`, `@as(void, …)` of an empty one, an `if` or `switch` whose every branch is empty, `return`/`continue`/`break` with no operand. Also `catch unreachable`, and a handler that only traps: a block whose one statement is `unreachable`, a `switch` whose every prong is.<br>A handler that returns a value, or calls anything, is not empty; this rule does not judge what it does with the error. `orelse unreachable` is not Z026's: a null is no error, and the safe build traps it. Test code is exempt. |
| P005 | hygiene | A reference that resolves to std's `debug.print`, outside test code, on the `replaces` engine. A reference that does not resolve is silent. |
| P006 | ban | A reference that resolves to a declaration (or an extern symbol) the project's `disallowed` list names, outside the packages the entry names as owners, on the `replaces` engine. An entry whose declaration is not in its source, or whose source is a `.zig` file the run was not given, is a run error; one naming a module no file of the run imports holds nothing, as nothing there can reach it, so that one configuration serves every run over a package's files. |
| P007 | ban | An operation Zig leaves unchecked, outside a seam, in production code: inline `asm`; `@setRuntimeSafety` off in a build that keeps the checks, or on a value the build mode does not decide; the pointer conversions no build checks (`@ptrCast`, `@alignCast`, `@constCast`, `@volatileCast`, `@addrSpaceCast`, `@ptrFromInt`); an `extern` declaration and `@extern`; `noalias`; `@setFloatMode(.optimized)`; C variadic arguments (`@cVaStart`, `@cVaArg`, `@cVaCopy`, `@cVaEnd`); arithmetic on, indexing or slicing of a many-item or C pointer (the `.ptr` of a slice or of a pointer to an array is one); std's `mem.bytesAsValue` and `mem.bytesAsSlice`; any member of `std.c`, `std.os.linux`, `std.os.windows` or `std.posix.system`, one of them by target; and an `@import` of an external module (`--external NAME`: translate-c's C bindings, a Run step's output), which glint reads none of, so a C function reached through it would be no site: the import is the one site, and a seam answers it.<br>A chain of casts written one inside another is one site, the outermost.<br>Not read: the interface idiom, `@fieldParentPtr` bare or with the `@alignCast` around it, one claim in either spelling: neither proves the field pointer was taken from that parent, the `@alignCast` only adds a runtime check where Zig already proved the alignment, and it is std's own interface idiom, which glint cannot tell from a misuse; and `@ptrCast`/`@alignCast` from `*anyopaque` to a single-item pointer, either one optional or not; a cast to a slice or a many-item pointer stays a site.<br>What the program runs only as it compiles is not read, but for assembly, `@extern` and `@ptrFromInt`, whose symbol or address the program uses as it runs. |
| P008 | hygiene | Two or more identifying integers of one type meeting in one public signature or one public struct, where nothing keeps one from standing for the other, read from the shape alone.<br>Two names are one integer when their types resolve to it, are spelled alike and are an integer whatever the build chooses, or one is an integer in every build that the other's per-build choice includes (both are it in the build that picks it).<br>Not caught: ids whose type a caller binds (a `comptime T: type` parameter's, an `anytype` one's: `generic`), a type that does not resolve, and two per-build choices whose parts meet (each build chooses on its own). A union's fields are not read: one of them is active. |
| P009 | hygiene | A pointer into a function's own frame carried out of the call in one statement: `return &local`, `return &local.f` or `&local[i]` of a part the local holds by value (a path through a pointer or a slice it holds, `&cursor.node.v`, reaches memory that is not the frame's), or a slice of a local array; and such an address assigned straight to a container's variable or a field of a pointer parameter, or given to `@atomicStore`, unless a defer of the function assigns that place again or names the local after, or a later statement of the store's block, or one around it, assigns it again with no `return`, `try` or jump out between; a store in the program's `main` is none, whose locals live as long as it does.<br>A local is a runtime `var` the function declares, or a `const` whose value is known only at run time.<br>The address of a literal of run-time values is one too (`&.{ term(a, n) }`, `&[_]T{n}`, `&S{ .v = n }`), and the statement carries each part of its value an aggregate literal holds or a choice gives: an `if`'s or a `switch`'s results, the `break`s out of a labeled block or loop, both sides of `orelse` and `catch` (`return .{ .@"or" = &.{ ... } }`, `return switch (n) { ..., else => &.{n} }`); a part under `comptime` is a constant. Test code is read too. A run-time value names a parameter not `comptime`, a `var` or such a `const` of the body, or calls a function of the file that is not `inline` and returns no type; a name read for its type, size or an array's `len` is not one.<br>Nothing is followed: an alias, a pointer local, a callee, a constant, a literal of compile-time values, an `inline fn`'s literal or a comptime frame is silent, never a report; the frame of a function the run reads only compile-time calls of (`pub const squares = table(16);`) is one. |
| Z035 | hygiene | Two operands written alike: `a OP a` for `and`, `or`, `-`, `^`, `|`, `&`; for a comparison only where `a`'s declaration writes an integer or `bool` type (a float's `x != x` is its NaN test). A place assigned itself, and `a = b; b = a;`, a swap with no temporary, unless `b` names `a` (`x = parent[x]; parent[x] = x;`), whose first store moves the second place. An operand that reads a member or an element through a pointer to volatile memory (`regs.status = regs.status`), by the type its declaration writes, is not read; one whose type is not known is undecided. |
| Z036 | hygiene | An `if` / `else if` chain repeating an earlier condition token for token, or an `if` whose `else` body is written as its `then` body, unless the bodies read where they are written (`@src()`, `@returnAddress()`). A condition read through a pointer to volatile memory is not read, as Z035's operands. |
| Z037 | hygiene | Arithmetic done narrow and then widened: `@as(u64, a * b)`, `@as(u64, a << n)`, `const x: u64 = a * b`, where the operands' declarations write narrower integer types. A product the compiler computes is not read: it refuses the overflow, as it does in a function the program calls only as it compiles. Nor is a product by a `u0`, a `u1` or a constant 0 or 1, which cannot overflow. |
| Z038 | hygiene | A local `var [N]T` (N a literal or literal arithmetic, T a primitive of stated size) over the configured byte limit (`max_stack_array`, default 64 KiB): the frame may not fit a thread's stack. A function the program calls only as it compiles has none. |
| Z039 | hygiene | A comparison fixed by its operand's type: an unsigned value (a slice's or array's `len`, or a name whose declaration writes an unsigned type) compared with a written `0` by `<` or `>=`. In generic code a type the caller chooses is not read: another instance may be signed. |
| Z040 | hygiene | `std.testing.expect(a == b)` where a side is a value literal (a number, character, string, `null`, `true` or `false`): `expectEqual` prints both values. Where exactly one side is a literal, the fix rewrites it to `expectEqual(literal, other)`. An enum literal, or no literal side, is not read: `u == .tag` reads a tagged union's tag, which `expectEqual` does not compile. `!=` is not read.<br>Beside `null` the other side is an optional whose payload `expectEqual` compares, by the compilation's type of it or, where it gives none, a written `?T` of a primitive or a pointer: a payload that holds a union with no tag, which `expectEqual` does not compile for, is left. |
| Z041 | hygiene | A partial read's or write's count discarded: `_ = X(...)` or `_ = try X(...)` where every callee is one of std's functions that may move fewer bytes than asked (a closed list against Zig 0.17's std). |
| Z042 | hygiene | `std.testing.expectEqual(expected, actual)` called with a literal second and none first (`expectEqual(count, 3)`): when it fails, it prints the value the test computed as the one it expected. A literal is a number, character, string or enum literal, `null`, `true`, `false` or `undefined`. |
| Z043 | hygiene | A loop whose body ends, at its own level, in a `break` or a `return`, with nothing in it that starts the next pass (a `continue` of it, a `break` out of the body's own label): it runs once at most, which an `if` or a labeled block says. |
| Z044 | hygiene | A function that calls itself by its own name before any statement that calls, branches, loops or returns, so nothing can stop it: every call recurses until the stack overflows. The call is a statement, or what one returns, tries, discards or declares; its arguments run no code, but another such call. |
| Z045 | hygiene, off by default | A public declaration without a doc comment, on the public surface: the run's module roots and the `pub` import chains from them. |
| Z046 | hygiene, off by default | A container's field or an enum's tag not named in snake_case, or in camelCase where it holds a function, as Zig's style guide names them. Not read: a field of type `type`, a tuple's, those of an `extern` or `packed` container, a name written `@"..."`, and an error's name. |
| Z047 | hygiene | A condition written as a literal: `if (true)`, `if (false)`, `while (false)`, through parentheses. `while (true)` and comptime-known names are not read. |
| Z048 | hygiene | A float compared with `==` or `!=` to a decimal literal its type cannot hold exactly (`x == 0.1`, `x` declared `f64`). |
| Z049 | hygiene | A comparison with NaN: an operand that is a call of std's `math.nan`, under any comparison operator. |
| Z050 | not built | Not built: std's `Io.Condition.wait` loops past spurious wakeups itself, so a wait outside a loop is not certainly wrong. |
| Z051 | hygiene | A loop counter narrower than its bound: `while (i < n) : (i += 1)` where `i`'s declaration writes an integer type whose largest value is below that of `n`'s (a `u31` counts to any `i32`). A loop that runs as the program compiles, one in a function called only then included, is not read. |
| Z052 | hygiene | `const x: T = undefined;` read anywhere but inside `@TypeOf`. An array's `.len` (its own or a part's) and an address taken in it (`&x`, `x[0..]`) read no byte of it; a `.len` whose holder's type is not known is no finding. Nor is a constant of a type that holds no byte (`void`, `[0]T`, a struct of no fields), or of one that may hold none (a type parameter). |
| Z053 | hygiene | An `errdefer` in a function whose written return type cannot be an error union (a primitive, a pointer, an optional, an array). One in a test inside such a function is the test's. |
| Z054 | hygiene, off by default | In `build.zig`, a module with a hard-coded `.optimize` or `.target` where the script also reads `standardOptimizeOption` or `standardTargetOptions`. |
| Z055 | hygiene, off by default | A parameter written `anytype` in a public function on the public surface. |
| Z056 | hygiene, off by default | An `if` or `else` body written `{}` with nothing inside, not even a comment. Loops and `switch` prongs are not read, nor an `if` whose value is used, where `{}` is the value of `void`. |
| Z057 | hygiene | A compound assignment (`+=`, `-=`, `*=`, `\|=`, `<<=` and the rest) whose right side calls a function handed the place the left side updates: Zig loads the left side before the call, so what the call writes there is lost (`at.* += (try f(bytes, at)).bytes`). The left side is a name followed by field accesses, dereferences and indexes whose index runs no code; a call is handed it when an argument is `&q` for the left side or a place it is written through, a pointer the left side dereferences, or the name it starts with where that name's declaration writes a pointer type and the left side reaches through it.<br>Reported whether or not the function's body writes there, but not where it takes the place by a pointer to a constant (`b[0] ^= sum(b)`, `fn sum(s: []const u8)`), unless the left side dereferences a pointer held there (`p.*.n += f(&p)`).<br>Not read: an alias the syntax does not show (a pointer copied into another name or held in a field, a method's receiver) and a plain `x = x + f(&x)`. |
| Z058 | hygiene | A file opened write-only, then read through the same handle in the same function: the handle has no read access, and the read fails on every system.<br>Write-only is std's `Io.Dir.createFile` or `createFileAbsolute` given a literal options struct with no `.read = true`, or `Io.Dir.openFile` or `openFileAbsolute` a literal with `.mode = .write_only`; the handle is the local the call initializes, past `try` and `catch`, a `const` or a `var` nothing writes again.<br>Read: `readStreaming`, `readPositional`, `readPositionalAll`, `reader`, `readerStreaming` called through that local.<br>Not read: `length`, `setLength`, `sync`, `setTimestamps`, `setPermissions` and the writes (no read access needed); `stat`, which Windows alone refuses, and which an `Io` of the program's own (a simulated disk) may answer; options that are no literal, or a `.read` or `.mode` set to no literal; a callee that is not std's; a `var` assigned again or whose address is taken; a handle handed to a call, stored in a field or returned; a read the code expects to fail: it, or a use of the reader it makes, in an argument of `std.testing.expectError` or in a statement that names `error.AccessDenied`, or `error.NotOpenForReading` named in its function.<br>The fix: `.read = true` (or `.mode = .read_write`). |
| Z059 | hygiene | A directory opened without `.iterate = true`, then iterated: std's documentation forbids it, and on Linux and FreeBSD the handle is an `O_PATH` descriptor whose first read fails (`error.Unexpected`), where macOS reads it.<br>The open is std's `Io.Dir.openDir` or `openDirAbsolute` given a literal options struct whose `iterate` is unset or fixed false, or `Io.Dir.createDirPathOpen` one whose `open_options` is; the handle is held as Z058's is.<br>Reported at each use of that local: `iterate`, `iterateAssumeFirstIteration`, `walk`, `walkSelectively`, `setPermissions` and `setOwner` called through it, and a call handed it whose callee is one function that makes such a call through that parameter in one of its body's own statements, after no `return`.<br>Not read: options that are no literal, an `iterate` not fixed, a callee that does not resolve, a walk the callee makes under a condition or hands on, a handle stored or returned; a use on a system that allows it, so one compiled for macOS alone, its function or the branch it is in (Linux and FreeBSD refuse each use, Windows the four that read; roots that name no system are Linux's); a use the code expects to fail: it, or a use of the iterator it makes, in an argument of `std.testing.expectError` or in a statement that names `error.Unexpected` or `error.AccessDenied`.<br>The fix: `.iterate = true` (in `.open_options` for `createDirPathOpen`). |
| Z060 | hygiene | A descriptor duplicated onto a number the source fixes (`dup2(socket, 200)`), which closes whatever the process holds at that number and says nothing.<br>The call is std's `c.dup2`, `c.dup3`, `os.linux.dup2`, `os.linux.dup3` or `Io.Threaded.dup2`, `posix.system`'s among them, or an `extern` the program declares by either name; the number is a literal, a `const` written as one, or either inside `@as`. `fcntl` with `F.DUPFD_CLOEXEC` takes the lowest free number from the one it is given.<br>Silent on 0, 1 and 2, the standard streams, and in a function or test that itself calls a `fork` or an `exec`, whose child lays its descriptors out by number. Not read: a number computed or given by a caller. |
| Z062 | hygiene | `x catch \|e\| return e`, which is `try x`: the handler is only `return` of the error it caught, in a test or a function written to return an error union (`!T`, `E!T`). `x` is a call, a name, a member or an element, or stands in parentheses. A handler in a block, or with a comment in it, is left. |
| Z063 | hygiene | `return try f()`, which is `return f()`: the function called and the one that returns are each written to return an error union, their payloads written alike with primitives (`void`, `[]const u8`).<br>Any other payload is left, as the value may coerce to the result where the error union does not (`!u8` to `!u16`), and so is a call of the function itself. |
| Z064 | hygiene | `x == true` of a bool, which is `x`, and `x == false`, which is `!x`; `!=` the other way round. `x` is a bool by its form (a comparison, `and`, `or`, `!`), by its declaration or its function's written result, or by its compiled type in every build.<br>An optional bool is not one. What a type parameter may decide is undecided, and an `expect` of such a comparison is Z040's. |
| Z065 | hygiene | `@as(T, v)` where `v` has the type `T` as it stands: the value of a declaration written `: T`, what a function written to return `T` returns, or a name whose declaration writes the primitive `T`, as an operand or a value.<br>The two types are written alike, with names and what makes pointers, slices, arrays and optionals of them. An error union's payload is left. |
| Z067 | hygiene | A private function written `!T` that never returns an error, so each `try` and `catch` of its calls handles nothing.<br>Read from the source, for every system and option at once: its text holds no `try`, and each `return` gives nothing or a value whose form is no error (a literal, a comparison, arithmetic, a pointer or slice, a name declared with such a type, a call of a function written to return one). Its name is used in the file only to call it. Not read: a function used as a value, one that shares its name with another function or field of the file, a `pub` or exported one, and a file that names declarations by a computed string. |
| Z068 | hygiene | An `else` in a `switch` over an enum the checked files declare: a tag added later takes that prong and no compiler error says so. The finding names the tags the `else` covers today.<br>For a package that wants every case named: most `else` are meant (`else => false`), and it reports those too, so no profile turns it on. Not reported: an enum of std or of another package, one with `_`, an `else` with a capture or `inline`, one that is a `@compileError`, a switch over a tagged union, and test code. |
| Z069 | hygiene | An assignment whose untyped literal (`.{ ... }`) reads the place it is assigned to, after that place has changed. Zig 0.17 builds such a literal in place, field by field, in the order written.<br>An optional or an error union is marked as holding a value, and a tagged union takes its new tag, before the first field is worked out: `e.o = .{ .n = if (e.o) \|p\| p.n + 1 else 0 }` never takes the `else`. A field or element is in place before the next is worked out: `p.* = .{ .x = p.y, .y = p.x }` and `a, b = .{ b, a }` leave both the same.<br>The literal is built in place where it is the value assigned, or one an `if`, a `switch`, `orelse`, `catch`, a labeled block or a loop gives, and so is each untyped literal inside it. Read before the store, and right: a literal with its type written (`P{ ... }`), one inside `@as`, `@unionInit` or a call's arguments, what a called function returns, and the operand of the `if` or `switch` around the literal.<br>A read is the same path from the same declaration (`p.*.x` and `p.?.x` are `p.x`), or one the function a call names makes through the parameter it is handed, in a statement of its own that every run reaches.<br>Not reported: a field that reads itself or a later one, or is written with its own value; a union's payload under the tag it takes; `.?`, and a test whose other side is `unreachable`; an address (`&p.x`) and an array's `.len`. Not read: an alias, a capture by pointer, an element whose index is no literal, a value that assigns to a name the target uses, and what a called function calls.<br>The answer: read it in a statement before, or write the literal's type. |
| Z070 | hygiene, off by default | A file's imports out of order: in lines that follow one another the packages first, then the files, each by the alphabet. A blank line, a comment or `pub` parts a group from the next, and an import with a comment of its own is in none. The fix writes the group in order; with a comment straight above the group there is none, as the comment may be its first import's. |
| Z071 | hygiene, off by default | The fields of a struct or a union, or an enum's tags, out of the alphabet's order within lines that follow one another; a blank line or a comment that is no doc comment begins another group. Not read: `extern` and `packed` containers, tuples, an enum with a tag type or a value written, test code. |
| Z072 | hygiene, off by default | Code left in a comment: `//` lines that parse as whole statements or declarations. Not reported: code after a line that ends in a colon, indented under the words before it, followed by words, or between lines of three backticks. |
| Z073 | hygiene, off by default | A comment that begins with `TODO`, `FIXME`, `XXX` or `HACK` and names no issue on its line (`#12`, a URL). |
| Z074 | hygiene, off by default | A public function on the public surface whose error set is inferred (`!T`), `main` and a function that takes an `anytype` aside. |
| P013 | hygiene, off by default | A function with more parameters than `max_parameters` (default 7), an `extern` one aside, whose library sets them, or deeper `if`/`while`/`for`/`switch` nesting than `max_nesting` (default 5). |
| P010 | ban, off by default | An unwrap that can trap needs a written reason: `.?` and `orelse unreachable`, outside test blocks. |
| P011 | ban, off by default | `undefined` outside a test needs a written reason. |
| P012 | ban, off by default | Debugging left in the code needs a written reason: `@breakpoint()`, and a `@panic` (or std's `debug.panic`) whose message marks it unfinished: a string literal, or literals joined by `++`, starting with `todo`, `fixme`, `unimplemented` or `not implemented`, written in place or as a `const`'s value reached through the consts that alias it. A call, a `comptime` block, a parameter, a `var` or a member of a value (`const list = self.list;`) is no such message. |
| P014 | hygiene | Standard output or standard error written through a positional writer: a call whose every callee is std's `Io.File.writer`, whose receiver is a call whose every callee is std's `Io.File.stdout` or `Io.File.stderr`, as written or as the value of a `const` in the same file it names, through parentheses, `try`, `orelse`, `catch` and an `if`'s or a `switch`'s results.<br>A receiver that is a stream in one branch is reported. A `var`, a parameter and a field are not followed, and what glint does not know is silent. Test code is read too. The answer is `writerStreaming`, or ensign's streaming stdout and stderr. |

### Rules a package declares

A package declares its rules in `lint_rules` (below), and they join a run wherever the program reaches the
package, each on by its own `.default`. glint names no package and holds no package's rules: aegis's are
entries of the vocabulary, under the ids aegis declares. As aegis declares them today:

| ID | Kind | Reads | Construct |
|---|---|---|---|
| A001 | ban | governed | Any touch of a governed type's internal field, a struct literal naming one, and any cast or reflection over a governed type, outside aegis. Reflection is a reflective builtin, or a governed type or value named to one of std's readers of a value (every function that takes a format and its arguments, Io.Writer.printValue, json.fmt, json and zon stringify, autoHash, expectEqual, mem.eql, asBytes, toBytes, meta.eql) or makers of a type (mem.zeroes, bytesToValue, meta.fieldInfo and the rest), two tables in `Governed.zig`; any other std call is none. A print reads a literal format's placeholders: a governed argument printed only by `{f}` or `{*}` is none. |
| A004 | hygiene | exits | An exit's result (`raw` on int.Checked, Saturating, Ranged, id.Id, and units' Count, Bytes, Bits, Duration, Instant) given straight to the arithmetic Zig checks (`+ - * / %`, negation, their assignments), a comparison or a narrowing cast; bits, shifts, wrapping and saturating arithmetic check nothing to lose. |
| A007 | ban | replaces | std's Io.Mutex, Io.RwLock, Io.Condition and futex functions, Io.Event, atomic.Value and the atomic builtins, atomic.Mutex, each with aegis's answer. Io.Semaphore has no answer and is not banned. |
| A008 | ban | replaces | crypto.secureZero, timing_safe.eql and compare, and every key type by its declaration (a reference ban: even `Secret(KeyPair)` names it). |
| A009 | ban | replaces | The input seam: std's input sources (Io.Reader's reading functions and `buffer`, File's and Dir's reads, process.run, posix.read, aegis's own.readFile) called only in a declared input seam. |
| A011 | ban | replaces | Io.Duration's and Io.Timestamp's raw-integer functions and fields, and std.time's `*_per_*` constants. |
| A012 | ban, off by default | replaces | A std container that grows without a stated limit, where the project selects it: bounded's types hold a capacity the program states. |
| A013 | ban | replaces | std's `debug.assert`, answered by aegis's assert. |
| A015 | ban | replaces | Io.File, Io.Dir, net.Stream, net.Server and process.Child held by value in a struct field: as its type, through optionals, arrays and error unions, or in the compiled by-value members of a container no selected file declares (std's `EnumArray(E, File)`, another package's), never into aegis's answers; such a container holds it as an owner only as a built type, a type function's instance, or where one of its functions closes it (`testing.TmpDir`), and one that never closes it holds a borrow (`process.Child.Cwd`, `Io.File.Reader`). A type `@Struct`, `@Union` or `@Tuple` builds is read by its compiled members, its site the field type written in place, else the builtin; one the compilation emits no type for is counted. |
| A021 | ban, off by default | replaces | An unordered acquisition on aegis's guards, where the project selects ordering. |

## The package vocabulary (version 3)

`pub const lint_rules = .{ .version = 3, .include = .{...}, .rules = .{...}, .governed = .{...}, .replaces = .{...},
.layouts = .{...} };` is a struct literal in a module root. glint reads it from its syntax, and resolves every reference in it by
declaration.

- `.rules`: `.{ .id, .name, .kind = .ban | .hygiene, .reads = .governed | .exits | .replaces | .layouts, .default, .purpose }`.
  The package names its own ids. A run refuses one id two packages declare, and names the id and both files.
  Two revisions of one package in a program (its name and fingerprint the same) are one package: an id both
  declare is one rule. A file is held to the entries of the revisions it reaches. The rule's name, kind,
  purpose and default are those of the revision nearest the linted files, by the modules imported by name on
  the way: nothing glint is given says which revision is the newer, and the nearest is the one the project chose.
- `.governed`: `.{ .type = T, .internal = .{ .field, ... }, .exits = .{ .member, ... } }`. `T` is a declaration,
  or `.{ .generic = F, .member = .Name }` for every instance of a type function's member. Every internal field
  is named `<package>_<name>` (aegis's `aegis_state`), so a reference glint cannot resolve still names the field;
  one without the prefix is a malformed entry in the declarer. A type function's forms may differ (one returns
  `Keyed` or `Indexed` by an option): each name is a member of at least one form and is governed on every form
  that has it; a name on no form is unresolved, and one some form holds as another kind is malformed.
- `.replaces`: `.{ .rule, <target>, .held = .field (optional), .with, .drop_in (optional), .why }`. The target is exactly one of:
  - `.decl = D`;
  - `.members = C, .except = .{...}` (every function declared directly in `C`, so a new one is caught);
  - `.field = .{ .type, .name }`;
  - `.builtin = .@"@name"`;
  - `.symbol = "name"` (an extern's link name).

  `.held = .field` counts the target only as a struct field's type held by value. The declaring package itself
  may use what it replaces.

  `.drop_in = D` names the one of `.with` that takes a call of the target one for one: its parameters are the
  target's, each type as written, then at most one `comptime []const u8`, which `--fix` fills with the call's
  arguments as written (`std.debug.assert(n < 9)` becomes `assert.invariant(n < 9, "n < 9")`). Each site then
  carries a fix: the call, or a private alias of the target together with every call through it, and an import
  of the package where the file has none, under the module name the package's other files use. Any other answer
  is a malformed entry: no fix is made from a guess at how the answer is called.

- `.layouts` (version 3): `.{ .rule, .layout, .keys (with .keyed_by), .with, .why }`, a layout of data the package
  has an answer for. A site is reported once, in the entry's own words, `.why`: glint names no package. The rule
  that reads it is hygiene, since a layout is its author's to choose, and it binds each file that reaches the
  package but the package's own. `.layout` is one of:
  - `.freed_each`: a teardown that frees each element on its own: a `for` whose capture a call in its body
    destroys or frees (an array of owned pointers or slices), or a `while` over a map's iterator whose body frees
    the entry's `key_ptr.*`, or a `keyIterator`'s `key.*` (a map that owns a copy of every key). Purely syntactic.
  - `.keyed_by`: a std hash map (a call std's `AutoHashMap`, `AutoHashMapUnmanaged`, `HashMap`, `HashMapUnmanaged`,
    `array_hash_map.Auto` or `array_hash_map.Custom` makes) whose key type resolves, through aliases, to one of
    `.keys`: a declaration, or `.{ .generic = F, .member = .Key }`, the member of every form of the type function
    that has it. A key a type function gives under another name by a choice on its options is not followed yet.
  - `.issued_keys`: an insert (`put`, `getOrPut` and their kin) into such a map, whose receiver resolves to a field
    or variable declared with its type, or a `const` given it, and whose key is a place the same function steps up
    by a compile-time integer (`+=`, `+%=`), as written, through `@enumFromInt`, `@intCast`, `@truncate` or `@as`,
    or a local `const` made from it. A map `.keyed_by` names under the same rule is reported as that alone.

  A receiver, a key type or a step that does not resolve is no finding (a field through a parameter is the
  compilation's to type), and is counted not reached where no compiled root holds it.

Versions 2 and 3 are both read: 3 adds `.layouts` and nothing else, and a root and what it includes are of one
version. A `lint_rules` of any other is read as no rules, its version a finding in the declarer. A part of
`lint_rules` glint cannot read is a malformed entry where it is written, and the declaring package's run is a
run error.

## Configuration, seams and suppression

A package's lint is its `glint.json` and its `build.zig.zon`, read by one type, `Policy`, for the command line, a
gate and an editor. The command line finds them: those of the package the first path given is in, the nearest
directory up from it that holds either; `--config` names another `glint.json`, and `--reviewed` reads none. Neither is required: with no `glint.json` every key has its default, and with no manifest every
file is held to what a package ships, which the run says once. A key glint does not have, a value it cannot take
and a manifest Zig would refuse each end the run, named.

```json
{
  "profile": "strict",
  "rules": [{ "id": "Z006", "level": "gate" }, { "id": "P011", "level": "report" }],
  "paths": ["tools"],
  "seams": [
    { "file": "src/uring.zig", "rules": ["A007", "P007"], "reason": "kernel-shared ring words" },
    { "module": "src/backend/", "rules": ["P007"], "reason": "the backends are the runtime's OS seam" }
  ],
  "function_exceptions": [{ "path": "src/fold.zig", "function": "fold", "lines": 180, "reason": "one block of asm" }],
  "test_inputs": [{ "path": "tests/*.zig" }, { "module": "fixtures/" }]
}
```

| Key | Default | What it holds |
|---|---|---|
| `profile` | `standard` | where every level starts (below) |
| `rules` | `[]` | `{id, level}`, over the profile: `off`, `report` or `gate`. A package's rule and a linter's own go by name; one set below its profile is said in the run. The name of a package that declares bans sets the level of those on by default; one off by default (aegis's A012 and A021) is switched on by its own entry alone. A rule's own entry goes over its package's, in any order |
| `sources` | `["src"]` | the directories function length (P003) is checked in |
| `paths` | `[]` | files and directories a gate lints beside what ships, `build.zig`, `examples`, `ci`, `conformance` and `bench` |
| `test_support` | `["src/testing/**"]` | what tests use. A file named `*_test.zig`, `test_*.zig` or `tests.zig` at any depth is a test unnamed |
| `max_line_length`, `max_function_lines`, `max_parameters`, `max_nesting`, `max_stack_array` | 100, 120, 7, 5, 65536 | the limits of Z024, P003, P013 and Z038 |
| `function_exceptions` | `[]` | `{path, function, lines, reason}`: one function's own limit |
| `vendored` | `[]` | `{path, upstream, verification, sha256}`: a file kept as its upstream wrote it |
| `strict_suppressions`, `metrics` | true in `standard` and `strict` | whether a suppression that suppresses nothing makes a run incomplete; whether each file's functions and assertions are counted |
| `seams`, `test_inputs` | `[]` | below |
| `known` | none | the file of known findings, below |
| `disallowed` | `[]` | `{source, declaration, reason, replacement, scope, owners}`: a declaration P006 keeps out. `source` is a module as programs import it, or a file; with none, `declaration` is an extern's symbol. `scope` `production` leaves out test code (`all` by default); `owners` are the packages that may use it |

**Profiles.** `standard` gates Z003, Z011, Z013, Z026, Z034, P005, P006, P014, Z044, Z049,
Z052, Z053, Z058 and Z059, and reports P003, P007, P008, P009, D001, Z001, Z005, Z006, Z009, Z012, Z014, Z016,
Z031, Z032 and Z069. `strict` is `standard` with P007, P008, P009 and Z069 at gate. `core` is Z003 and Z013 at gate. `reviewed` reports every rule not off by default. `none` starts with no rule.
In each but `none`, a rule a package declares on runs too. A ban on the internals of its governed types (`.reads =
.governed`, aegis's A001) speaks of code that uses them, and is at gate. A ban on what the package replaces speaks
of the whole program, which may use one type of the package and not be held to the rest: it is reported in `core`
and `standard` and at gate in `strict`. Hygiene is reported, and so is every one of them in `reviewed`.

**A ban that only reports** is one line in the text report of `core` and `standard`: its number of sites, what it
finds, and `--only ID`, which shows each. Every other format gives each site, and so does the text of a run whose
command line names the ban. A site of it that glint does not
resolve is counted (`unread` in JSON and SARIF) where at gate it would be a run error, and it fails no release. A
project is held to a package's bans by the package's name in `rules`: `{"id": "aegis", "level": "gate"}`.

**A directory.** `glint .` checks the files a gate checks, and `glint src/net` those of them below it, with the
rest of the package read beside them, so a file has the findings it has in the whole. glint runs no build: a module
only the build maps is left out, a rule that module may declare is let stand where the package names it, and no
suppression and no seam is called stale. What was left out so is said after the report, on standard error, and is
`not_seen` in JSON and `notSeen` in SARIF. The exit code is that of what was read. A package's lint is its build's
lint step, which maps the modules and compiles the roots.

**What ships.** P007, P008, P009 and every rule a package declares hold what `.paths` ships, not the tools and
benchmarks beside it. A rule named on the command line holds in every file given.

**A vendored file** is left out of the style and dead code rules, whose text is its upstream's. While its bytes have
the digest, whatever is found in it is reported and fails nothing, its verification answering for it, and no fix
writes it.

A **seam** names a file, a pattern or a directory, the rules it holds, and a written reason; it is declared in the
configuration, never inline. The report counts each seam's sites, so a seam cannot grow unseen, and a seam is
stale where its rules ran and it held nothing. **`test_inputs`** names the inputs read as test code, by
pattern or directory, for every caller: the command line and preflight alike.

A pattern (`file` of a seam, `path` of a test input) is one of sweep's, in git's syntax, matched against the whole
path from the configuration's directory: `*` and `?` stay within a part, `**/` stands for whole parts, `[` opens a
class and `\` escapes. A name alone is the file at the root: `build.zig` is the package's own, `**/build.zig` one at
any depth. A leading `./` says nothing more, and a directory `.` is the whole package. A file is matched by where it
is, with no link or `..` on the way (`Project.Input.path`), however the command line names it. A pattern sweep
refuses ends the run, which names it and what is wrong with it.

A single site is answered by one comment, inline or on the line before:

```zig
// glint-ignore: Z026 -- the cache is advisory; a failed write leaves the old entry
cache.store(key, value) catch {};
```

It names one or more rules (`// glint-ignore: P007, A007 -- <reason>`), each covering one site on its line, and
needs a non-empty reason. A malformed comment is reported where it is written, and every suppression is
counted. There is no other form: any other comment is a comment. A suppression naming a rule glint does not
have is malformed. `--fix` drops from a suppression each rule that ran and met no site under it, and removes one
naming none left. No fix writes a suppression a site did not already have.

**Known findings.** A package that takes glint up with findings in it may list them in a file its glint.json names
(`"known": "glint-known.json"`), which `--write-known` makes once, of what fails a run or a release:

```json
{
  "findings": [
    {"rule": "Z026", "file": "src/cache.zig", "code": "cache.store(key, value) catch {};", "count": 2}
  ]
}
```

An entry is a rule, a file, the finding's line of code without its indentation, and how many there are, so it
stands where lines above it come and go. What it holds fails nothing, at a release neither, and the report's last
line counts it by rule. The file only shrinks. More of a line than its entry counts is a new finding, and as
nothing tells which, all of them stand and the report names each place. An entry of which fewer are left makes the
run incomplete until the file says so, which `--fix` writes. That is said only where it is certain: the rule ran
on the file, no module was left out, and no site on that line of code was left undecided or not reached. A rule
asked for by `--only` gives every finding it has. A finding that is right to keep is a suppression or a seam, whose
reason is written; an entry here is one not yet looked at.

## Model and run

`Project.init` takes explicit source bytes, labels, test classification and import edges; the engine opens no
paths and never runs the checked project's build or comptime code. The run's reader (`Typed.zig`) binds
references by their spelling in the AST (`binding.zig`, lexical scope alone) and takes every type from the
compiler (below); what it cannot answer stays unknown, and no rule takes an unknown for a
finding. A site no compiled root holds is counted for every rule; any other unknown is, under a ban, counted
outside its language or a run error (`Context.unknownAt`), and under hygiene silent (`Context.undecidedAt`). Reports are text, JSON version 1, or SARIF 2.1.0, ordered deterministically.
Text has two forms: `text`, for a reader, shows under each finding its line of source with the place marked, and
`line` is one line a finding, for an editor or a log. Colour is written to a terminal alone, and not where `NO_COLOR`
is set; what of a source line a terminal would obey (a control character, a mark that turns text around) is a `?`.

**Unknowns.** What the reader cannot answer carries its reason, and the reason says whether the run is incomplete
(`failure`: glint's own, on code the run holds whole) or the value is outside every ban's language by
definition (`outside`: a ban covers resolved callees and types). A ban counts both per rule, never as a verdict;
a failure is reported by name.

| Reason | Meaning | What it covers |
|---|---|---|
| `invalid_front_end`, `missing_mapping` | failure | A file std's parser or lowering rejects; an import no mapping names (both run errors). |
| `unresolved`, `unsupported`, `cycle`, `budget` | failure | A reference glint does not resolve, a construct it does not read, a query that meets itself, a budget spent. |
| `generic` | outside | A value a type or `anytype` parameter decides where each binding is made: a consumer's call, or none in the project. What is read of it (its information, its members, a call through it) stays generic. A binding made through the function itself is generic, never a cycle. |
| `comptime_dependent` | outside | A value only compile-time evaluation decides, which glint never runs: a type `@Struct`, `@Union` or `@Tuple` builds from a computed list (a list written out, or every field one type, is read); a `var` whose given values are all types; a member read off a computed type. |
| `zig_own` | outside | The compiler's per-build `builtin` and the `root` std reads. |
| `computed_import` | outside | An `@import` whose name is computed as it compiles. |
| `absent` | outside | Code this build does not compile: an import of a module the build does not have; a parameter no function of a reflected choice has; an element past the end of a tuple literal; a switch prong's capture naming no kind the subject may be; `field_types` of a type with no field; a part of a choice Zig refuses the access on. |
| `external` | outside | Bytes a build step makes (translate-c's output, a Run step's file), and a call through a pointer `@extern` gives: foreign code glint never holds. The `extern` declaration itself is P007's, governed by its seams. |
| `unseen` | outside | A module only the package's build maps, in a run on a directory: the run leaves it out and names it (`Project.Input.unseen`, `Report.not_seen`). |
| `not_reached` | outside | A site whose enclosing declaration no compiled root (`--compiled`) holds: a function no root's build reaches, one only another target's build compiles, or any where no root is given. The compiler established nothing of it. |
| `untyped` | outside | A type the compiler fixes and its DWARF does not give: an expression's own, a value's fixed as it compiles, a result location's. |
| `erased_callee` | outside | A call through a function value whose targets the program has only as it runs: one a field, a parameter or a `var` holds (or a capture of one), or a call's result whose functions are not read. A `const` naming functions, a call each of whose returns names functions, and a call on a receiver a `const` holds whose initializer is a literal of named functions (`StaticStringMap.initComptime(.{ .{ "x", f }, ... }).get(k)`) are the choice of those functions, each read as a callee. |

**Soundness suite.** Each rule's `expected.zon` lists the cases glint does not pass yet (`open`) and, for a
hygiene rule, the holes its stated scope leaves out (`outside`): such a hole must stay clean, and one that starts
flagging fails the run until the list says so. The rule's row above says why it is silent there. A case whose
site the rule counts outside its language (`counted`) or in code no compiled root holds (`not_reached`) is neither
missed nor passed: the list of that name holds each one, and a case set apart on no list fails the run.

**Run errors.** glint refuses to run, naming what to fix, where it cannot read what it was given:

- a file std's parser or lowering rejects: the file and the error;
- an import no module mapping names: the import, the file, and how to map it (`--module NAME=FILE`, or the
  build's module graph through preflight, which maps the options modules, the roots a WriteFiles step embeds and
  the generated roots by their text); an import under a comptime branch the build does not take is nothing;
- a file over a budget: 16 MiB, brackets 256 deep, or 1,024 tokens in the statements open at once, a closed
  bracket counted as one;
- a configuration glint cannot read, `--reviewed` beside one, a rule it does not have, a P003 exception naming no
  function or no file, a P006 entry whose declaration is not in its source.

A module whose bytes the configuration holds (sources, copied files, a WriteFiles step's contents, an options
module) is read and linted; a module whose bytes exist only after a build step runs (translate-c's output, a Run
step's output file) is external (`Project.Input.external`, `--external NAME`): its import resolves to it, what is
read through it is unknown, it is never linted, it is no run error, and a ban counts a name spelling one of its
targets there as outside its language.

Exit 0 means a completed run with no finding at gate, 1 a completed run with one, and 2 a run error or an
argument, configuration, input, tool, output or cancellation failure. A `--result` record binds an invocation id, the exit
class and the exact flushed output (`Completion.verify`).

**Front end.** Every Zig file goes through the installed Zig's std.zig.Ast and AstGen, the lowering
`zig ast-check` uses, and glint's model is built over the ZIR with the AST's spans and comments kept. A file std
cannot lower is a run error, and so is one whose lowering std would crash on: a float literal
`std.zig.parseNumberLiteral` accepts and `std.fmt.parseFloat` refuses (`0x.p1`) is refused before AstGen sees it.
A `.zon` input (`Project.Input.kind`, set by the CLI from the extension and by preflight from the module graph)
is parsed as ZON and never lowered: it is data, no rule runs on it, and an `@import` of it resolves to its root
expression, read by the readers an untyped `.{ ... }` literal written in place goes through. A declared type
gives it its type (`const k: K = @import("k.zon")` is a `K`).

**Types from the compiler.** Given the binaries the package's build compiled (`--compiled [SYSTEM=]BINARY`, repeated:
a root built with Zig's self-hosted x86_64 backend, `-ofmt=elf -fno-llvm -fno-lld`, its files named relative to
the package; roots are x86_64 ELF objects, of any system, and one of another machine is refused), a site's types
are the compiler's:

- The reader (`src/compiled/zig-0.17/Dwarf.zig`, one directory per Zig version) reads the ELF's `.debug_info`,
  `.debug_abbrev`, string sections and line programs' file tables as untrusted input: every count and offset
  checked, a file that breaks one refused whole, and a fuzz target over it. It names std.dwarf's constants and
  nothing of the compiler, and yields glint's records: declarations with their container (`ZIG_parent`), each
  instance's locals and parameters with their types and comptime values, types with their members, inlined
  calls.
- The join (`Compiled.zig`) keys a declaration by its file and the line of its first token, as the AST gives
  it. A site is answered within its enclosing declaration: a local or parameter by the types the instances of
  its function gave it. A site whose enclosing declaration no root holds is not reached.
- A container written as a branch of a choice (`const Saved = if (windows) struct { ... } else struct { ... };`) is
  compiled under a name and a file with no line, which its declaration imports. It is the one branch nothing it
  holds refutes: its kind, its fields' names, the primitives written for them, its declarations and their lines
  (`compiled/Answers.zig`, `chosen`). Where more than one is left its sites are undecided, and what a branch the
  root does not take declares is not reached. Nor is a read of a member the holder's one type lacks
  (`Typed.refusal`): the roots compiled, so it is in code they leave out, another system's prong or a branch a
  condition fixed at compile time does not take.
- Systems (`Runner.Options.compiled`, `Compiled.system`): the rules run once for each system the roots name, over
  that system's roots alone, so no rule reads two systems' types of one site. The run joins what they find: one
  finding however many systems it holds on, naming them where it does not hold on every one; its fix kept only
  where every other system leaves the site out of its roots or gives it the same fix; a site not reached where
  none holds it, and outside where any cannot decide it. Roots that name no system are judged together, as one.
  The systems are judged in Zig's order of them, whatever order they are given in, and one at a time
  (`Runner.begin`, `judge`, `finish`): the command line reads a system's roots, judges it and lets them go, so
  its memory is the largest system's, not all of theirs. What the join asks of a system later, which functions
  and declarations its roots do not hold (`Runner.unheld`), is kept.
- What a rule sees: a rule reaches the run's reader only through its `RuleContext` (`Typed.Door`, recovered by
  `@fieldParentPtr`, so a rule naming Typed does not compile), and not reached lives in one place, the
  context's site query, which answers `.not_reached`. A rule that asks it of a site it looks for, a ban or hygiene, counts
  it in the report (`Context.unknownAt`, `Context.undecidedAt`). A syntactic finding stands in every file, reached or not. What the run maps is no
  site question: an `@import`'s module or file is read in every file, as a file-scope import is comptime-only
  and in no root's DWARF.
- Without roots no site has a type: each one a rule reads the type of is counted as not reached, under a ban and
  under hygiene. The compiler's types are the only ones a rule reads: glint infers none from the source.

The soundness suite runs compiled alone: each case compiled as a plain object and as its tests, both read.

**Fixes.** `--fix` applies each finding's fix: Z003's rewrite of a form the release dropped, Z011's of a deprecated
name or a call to a forward, Z034's parentheses, Z040's `expectEqual`, and a package replacement's `.drop_in` call;
and it drops from a suppression each rule that met no site under it. A finding carries a fix only where the source,
and for Z011 the compiler's types, show that the program computes what it did, a `.drop_in` by its package's word.
A fix is made whole or not at all: of two that overlap the first is made, and the other is the next run's.
A fixed file is replaced whole, by a rename, and only while it holds the bytes the run read: one changed
under the run is left as it is, and the run ends as an input failure (exit 2).

**Speed.** No numeric target: `bench/` is compiled by CI and run by hand, and no timing is gated.

## Who owns what

| Concern | Owner |
|---|---|
| Parsing, scopes, import and call resolution, test context; code rules (bans, hygiene, a package's declared rules); assertion and function metrics | glint |
| Dependency, layer, ownership and cycle graphs, other languages | gantry, which reads Zig itself |
| Which files a package ships and keeps, rule levels, seams | `glint.json` and `build.zig.zon`, read by glint's `Policy` |
| Which files on disk those are, for a gate and for `glint DIR` | glint's `PackageFiles` |
| Running the tools, the hardened jobs, the gate | preflight |

glint uses aegis, sweep (path patterns), ensign (its command line) and airlock (writing a fixed file). It has no
edge to gantry or preflight, its CLI runs without either, and it names no package: a package declares its rules in
`lint_rules` and glint reads them. A run fails on the findings at gate: the bans a project selects, and the hygiene
it gates. There are no blanket warnings-as-errors.

**Prior art.** From TigerStyle and its tidy: dead private declarations (D001, with Z013 the import case),
disallowed declarations as one rule with a reason and a replacement (P006), split compound assertions (Z016),
function length (P003); not its bans on recursion, `usize` or allocation after startup, assertion counts as a
gate, or unit suffixes (aegis's units carry the unit in the type). From Clippy: confidence apart from severity,
which is the two kinds. From zlint: scopes, references and node links over the AST.

## What glint does not claim

- That a program is safe, cannot panic, or keeps any property at run time. ReleaseSafe, aegis's types, the
  testing allocator and fuzzing carry those.
- Anything about what the program computes: no flow, no ranges, no lifetimes beyond P009's shape, no taint.
- Anything about generic or comptime code beyond its syntax and what the compiler wrote of its instances:
  glint never evaluates comptime code, infers a type, or runs the build.
- Anything about code no compiled root holds, where roots are given: it is not reached, counted, never filled.
- Anything about a module no CI target provides: glint reads the modules the run maps. A file only another
  target's build reaches is linted where that target's modules are mapped, and nowhere else.
- That a hygiene rule's silence means the construct is absent. Only a ban's silence is a claim.
- That a seam's or a suppression's reason is true. glint counts them; review judges them.
