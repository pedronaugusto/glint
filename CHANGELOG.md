# Changelog

All notable changes are documented here, following Keep a Changelog 1.1.0.

## [Unreleased]

### Changed

- Z011 reports every reference to a deprecated declaration, not only a call: a name that resolves to one through the file's aliases and the holder's type (`list.getLastOrNull()`, `std.fs.path.join`, `std.builtin.OptimizeMode`), and the function a value holds where its name is written (`&old`, `const f = old;`), as Go's SA1019 and rustc's `deprecated` lint do. A call whose callee resolves where no name shows it still counts by its callee. Only a name some declaration of the run deprecates is resolved.

### Added

- Z011 fixes a member read of a deprecated alias: it reads the current declaration the alias stands for, followed through every deprecated alias on the way (`std.DynamicBitSetUnmanaged` -> `bit_set.Dynamic`), or, where the alias's value is no declaration (`pub const path = @import("fs/path.zig");`), the one its doc comment names in backticks, where that is current and the same value (`std.fs.path` -> `std.Io.Dir.path`). It is written by its name where it is the alias's container's (`l.getLastOrNull()` -> `l.last()`), else spelled through the import the file makes of its package (`std.fs.max_path_bytes` -> `std.Io.Dir.max_path_bytes`). `glint --fix` applies it.
- Z011 fixes a call of a deprecated function that only forwards to the declaration its doc comment names: the call becomes the function's one statement with the call's arguments in place of its parameters, as Go's `//go:fix inline` does (`std.fmt.allocPrint(a, f, x)` -> `a.print(f, x)`, `std.fmt.bufPrint(b, f, x)` -> `std.mem.print(b, f, x)`, `run.addPrefixedArtifactArg(p, c)` -> `run.addArtifactArg2(c, .{ .prefix = p })`, `b.dupe(s)` -> `b.graph.dupeString(s)`). The body is what the call does, so no table says so: the fix is made where the rewrite keeps the call's meaning (no capture, jump or builtin that reads where it is written in the body, an argument with effects evaluated once and in its order).
- `glint.cli.Options.fixed` (`glint.cli.Fixed`): where `--fix` puts the files it fixes, in place of writing them, for a caller that shows fixes.
- A soundness case may hold `fixed.zig`, the file `--fix` must make of its hole, judged with the case's compiled facts.
- glint's own code follows Zig 0.17's deprecations, written by its Z011 fixes.

## [0.9.0] - 2026-12-01

### Breaking

- A rule reaches the run's facts only through its context: `RuleContext.facts` is gone, and a `RuleContext` is built with `held` (`RuleContext.hold(&facts)`) where it took `facts`. Every query a rule asks is a `RuleContext` method (`c.resolveIn`, `c.definition`, `c.castType`, `c.comptimeValue`, `c.valuesOf`, ...); with compiled roots, those that answer a site's resolved declaration answer `.not_reached` where no root reaches it, and a syntactic finding stands in every file.
- `glint.binding.Unknown` has a new tag, `Unknown.not_reached`: code no compiled root holds (`--compiled`), counted as outside like `Unknown.external`. An exhaustive switch over it names it.
- Types are the compiler's alone: glint's source-side type reader is gone, and every type a rule reads comes from the compiled roots' DWARF (`--compiled`) at what the source binds by its spelling. Without compiled roots no type is the compiler's: a ban's site that needs one is counted not reached, hygiene says nothing, and a syntactic finding stands. `glint.Value` holds what the compilation gives: `Value.unknown`, `Value.primitive`, `Value.container`, `Value.instance`, `Value.function`, `Value.pointer`, `Value.array`, `Value.optional`, `Value.error_union` (each by its element or payload, as before; an error union's error set is not read), `Value.error_set` and `Value.alternatives`. `Value.error_set` holds the error set's name as the compilation gives it (`anyerror`, or `error{A,B}` with Zig's own order), one name whatever declaration names it, where it held nothing. `Value.scalar`, `Value.literal`, `Value.reified`, `Value.reflected` and `Value.fn_type` are removed, and `Value.pointer`'s size is always given.
- `glint.binding.Unknown` has a new tag, `Unknown.untyped`: a type the compiler fixes where its compilation gives none for the site (an expression's own type, a value fixed at compile time, a result location's), counted as outside. An exhaustive switch over it names it.
- `fact_budget` is gone: `glint.Config.fact_budget`, `glint.cli.Arguments.fact_budget` (`--fact-budget`) and `glint.cli.Configuration.fact_budget` (glint.json's `fact_budget`). Types are read whole from the compilation, with no budget, and a file's analysis no longer runs out of one. A glint.json that sets it is refused as an unknown field, and the flag as an unknown option: remove them (preflight 0.20.0 passes none).
- A package's declared rule names its declaring root: `glint.RuleDefinition.Declared` requires `root`, the position of the module root that declares the rule among the project's files, where a rule definition built by hand gave `package`, `kind`, `reads` and `default`. A declared rule binds the files whose module graph reaches that root.

- `glint.Symbol` and `glint.Unknown` are `glint.binding.Decl` and `glint.binding.Unknown`, each one name: `glint.binding` is the binder's query surface (what the source binds by its spelling alone, with no types, no compile and no rule run): `definition`, the declaration an identifier or a member access names; `origin`, the one an alias leads to; `member` and `rootOf`, a namespace's members; with `Bound`, `Named`, `Namespace` and `Error`. A language server's definition and references read it (comlink). Their fields and tags are unchanged, under the new names: `Symbol.file` and `Symbol.index` are `binding.Decl`'s; `Unknown.absent`, `Unknown.budget`, `Unknown.comptime_dependent`, `Unknown.computed_import`, `Unknown.cycle`, `Unknown.erased_callee`, `Unknown.generic`, `Unknown.invalid_front_end`, `Unknown.missing_mapping`, `Unknown.unresolved`, `Unknown.unsupported`, `Unknown.zig_own` and `Unknown.meaning` are `binding.Unknown`'s; `Is.unknown`, `RuleContext.accepts`, `RuleContext.atDefinition`, `RuleContext.atDefinitionFixed` and `RuleContext.unknownAt` hold or take them as `binding.Unknown` and `binding.Decl`.

### Added

- **New rule:** Z058, hygiene on by default: a file opened write-only, then `stat` or a read through the same handle in the same function. A read fails on every system, and Windows refuses the stat too, as the handle lacks read-attributes access. Write-only is std's `createFile`/`createFileAbsolute` given literal options with no `.read = true`, or `openFile`/`openFileAbsolute` a literal `.mode = .write_only`. The fix: `.read = true` (`.mode = .read_write`), or `length()` for the size.
- `glint.Compiled`, what a compiled root established, and `Compiled.load(gpa, io, path, root)`, which reads one from its binary (Zig's self-hosted x86_64 build, `-fno-llvm -fno-lld`): read whole within `Compiled.limit`, its DWARF parsed as untrusted input, its files named under the package's directory. glint's `--compiled` loads through it, and a host that runs glint as a library passes what it loads as `RunOptions.compiled`: preflight's lint ran with no compiled root, the type `RunOptions.compiled` names being glint's alone, so every site a ban decides by a type was not reached under it.
- `glint.samePath`: whether two paths are one with `/` or a Windows `\` between their parts, on every host alike, as glint compares a file's name against what names it. A caller matching an input's name (a project rule's allowance by file) compares as glint does.
- `cli.configure` reads a configuration document (`--config`, a repository's glint.json) as glint does: `cli.Configured` holds its profile's rules, code options and rule settings by name, and `cli.ConfigureError` says why a document is refused. A caller reads glint.json through it rather than parsing `cli.Configuration` itself.

### Changed

- Pins ensign 0.4.1 (as 0.8.1 did).
- A package's `lint_rules` is read by what its source binds, with no types: a reference names a declaration through names, `@import`s, aliases and the containers the source writes (a type function's returns, through a call of another type function; each branch of a `switch` or an `if` choosing a type per target). A reference through a member of a value names nothing the source binds and is unresolved, a problem in the declaring package's own run.
- A package's declared rules bind only the files whose module graph reaches the module root declaring them: a file's module is the files that reach it through imports of a file's path, and its graph every file those reach. A program that imports another package, a tool beside a library, and production code that only a test imports beside the package are outside its rules, where any import of the package anywhere in the run joined them to every file (ensign's EN001 judged shakedown's fuzz program and warp's build/asset.zig; airlock's AR001, a dev-only import, reached reactor and shakedown).
- The program reads its arguments through ensign (`parseArgs`), as the family's programs do, where it copied them with std's `toSlice` and parsed the copy: `cli.executeArgs` is its entry, and `cli.execute` takes a slice as before.
- The README describes 0.9.0: types from the compiled roots (`--compiled`), a site no root holds counted as not reached, what preflight's lint roots, a package's rules binding where it is imported, and a rule glint does not have refused by name (it promised a replacement table glint never had).
- P007 reports an `@import` of an external module (`--external NAME`, `Project.Input.external`: translate-c's C bindings, a Run step's output), one site a seam answers: glint reads none of it, so C reached through it was no site and passed. A package that imports one declares it in a seam with its reason.
- Z057 and P014 are hygiene, no longer bans, and so is the new Z058: each names forms it does not follow (an alias the syntax does not show; a `var`, a parameter or a field; options that are no literal), and a ban never misses. Each reports what it shows and its silence claims nothing: under the family's policy they report where they failed the run, and P014's site whose value glint does not know is silent where it was counted or a run error.
- The reader types more sites from the compiled roots, each once counted untyped:
  - A literal's call (`.init(a)`) by the type of the place its value is written to, where the place is any of: a declaration, an assignment's target, a function's result, the parameter of the one function a call passes it to, or a struct literal's field. The value may reach the place through an `if` or `switch` branch, the fallback of `orelse` or `catch`, `try` or parentheses, and is looked up through an optional or error union around the type.
  - A container written in place as a field's, a parameter's, a variable's or a result's type (`kind: enum { ... }`, `Error!union(enum) { ... }`, `[16]struct { ... }`), which the compilation names with no line: its members read from the compilation's entry for it. So too a name the source binds to such a container's declaration (a function's own `const Major = enum { ... }`, written as `m: Major`), and an enum written in place in a function's expression (`std.meta.stringToEnum(enum { a, b }, s)`, which Zig names `function__enum_N`): the one enum written in that function whose fields are the compiled enumerators, in order.
  - A function's `const` by the type the compilation gives its local, before its value is read (`const n = if (c) f() else 0;` is the `usize` the compiler holds); one it holds none for (an alias, a type) reads as before.
  - A slice expression (`x[a..b]`): a slice of `x`'s elements, or a pointer to an array of them where both bounds are fixed at compile time (or no end on an array).
  - A capture the compiler emits no local for, by its operand:
    - `catch |err|`'s and `else |err|`'s error, of the error set the called function's result holds;
    - `if`'s and `while`'s payload;
    - `for`'s element, or a range's `usize`.
  - The error set of a call's error union.
  - A generic function's result, and its error set, by the instances the call may be: every compiled instance of it (its own uncompiled entry, whose result Zig gives as `anytype`, is none), those the call's compile-time arguments pick where it names them by enum literal (`slice.items(.kind)`: the compilation keeps each instance's comptime values), a method's those of the receiver's instance; one type where they all give one (`std.json.parseFromSlice(T, ...)`'s errors).
  - A type function that returns its own call as well as a container (std's `array_list.Aligned`).
- Z039 reads its operands through the compilation: the value is unsigned where the compilation types it an unsigned integer in every build (any field or expression, where only a slice's or an array's `len` was read), and the `0` is one fixed at compile time (a `const` written as `0` too). Where the compilation gives no type, a name whose declaration writes an unsigned integer type reads as before.
- Z058 reads std by what each name resolves to: the opener (`Io.Dir.createFile`, ...), the options' `read` and `mode` fields and the `write_only` tag as std's declarations, a `read` or `mode` fixed at compile time (a `const` too), and `stat` and the reads as calls of std's `Io.File` methods. A `var` handle is not read (the function may assign it another file).
- Z054 reads a module's options by std's declarations: `optimize` and `target` as `Build.Module.CreateOptions`' fields, and an optimize mode fixed at compile time (a `const` holding one too) as hard-coded.
- P007 reads `@setFloatMode`'s mode as std's `builtin.FloatMode.optimized` by what it resolves to; one that does not resolve is counted. A slice's `.ptr` is the many-item pointer the compilation types: in a plain run its arithmetic is counted not reached, where a parameter's written slice type made it a finding.
- A value one build's choice gives (a per-target `switch` or `if` of types) is read part by part: an element, a dereference, a capture's payload, a sum and a slice of a choice are the choice of each part's; Z006's and P007's readers, A001's governed holders and P009's held local read each part, and P009 reports a local held in its own memory in every build.
- A suppression over a site its rule counts and does not decide (outside the rule's language, or code no compiled root holds) is met, not stale: its reason stands for the run that decides the site, and that run reports the suppression stale where the site resolves clean.
- So too a suppression over a hygiene rule's site the rule cannot decide (what it reads there does not resolve: an aegis `.exits` rule's call whose callee does not, or a narrowing cast whose widths the run does not read): the site stays silent and uncounted, as hygiene is, but the suppression met it, and is stale only where a run decides the site clean. A project rule says so with `RuleContext.undecidedAt` (`RuleContext.Sink.undecided`, whose default judges nothing).

### Fixed

- A package's `lint_rules` is declaration data, never a use: no rule reports a site inside its initializer. A table naming what its rule replaces (`.decl = std.posix.read`, `std.json`, a whole-file read) tripped the rules that ban that declaration (P006, P007, another package's replaces rule) at the table itself. What glint cannot read of a table is still reported as the table's own problem.
- A local is typed by its own declaration where its function declares the name more than once (two loops' `|entry|`, two branches' `const item`): the compilation names a local by its function and name alone, so each such local took every one's type, a member read through it failed on the others' (preflight's lint: 14 sites incomplete) and a ban could decide it on the wrong one. Each compiled local is now the declaration whose region, from the declaration to its scope's end, holds its lexical block's code, by the line programs' positions (line and column), which glint now reads with each block's addresses. A local it cannot place is unknown, never another's. A member read through each build's alternatives leaves out a part Zig refuses it on: a value of a container that declares no such member, a slice's member but `len` and `ptr`, an array's but `len`.
- A file's container declarations read as held where the compilation emits them though a container a test or function of the file declares came first in its DWARF: such a container names its file and no line, as the file's structure does, and its declaration stub was taken for the file (airlock's `Scan.test.<name>.Run`), so `Scan.filled` and `Scan.testing` counted not reached. A file's structure is a definition, the shortest name among its file's.
- P014 reports a standard stream a function of the program returns as a literal's call (`fn out() std.Io.File { return .stdout(); }`, then `out().writer(...)`): the literal's callee now resolves by the function's result type, where it was unknown and the site silent. A009's, A001's and P007's cases read the same way: two holes counted are now reported, seven twins counted are now clean (P007's `s[5..6][0]` through a slice is a pointer to an array, its index checked; its sum of a `const` chosen by an `if` is a number's).
- A value of a file's own struct (std's `Io.File`) read untyped where the compilation emitted an enum written in place in that file (`Io.File.Permissions__enum_0`) before the file's struct: the enum was taken for the file's. A file's struct is now a structure named with no in-place mark.
- P012 reads a `@panic` message written as string literals joined by `++` as the one text the compiler makes of them: `@panic("TO" ++ "DO")` was not reported.
- Z006 reports a type-cased declaration in a type function's container that an instance of it holds as a value (`fn Library(comptime R: u8) type { return struct { pub const Role = R; }; }`, where `Library(5).Role` is a `u8`): the compilation gives the declaration's type only per instance, which the reader now maps to the declaration, where it was silent. One whose every instance holds a type (`comptime R: type`) is a type and stays clean.
- glint ran out of stack on a literal's call in a `const`'s per-build choice (airlock's `Lock.zig`): the call was typed by its place, the same `const`, whose value is the choice again, round after round. A `const` as a place is now the compilation's type, never its value, and a `const` reached again while its value is followed is a cycle, counted.
- On Windows every type read unknown (the rule readers' three Windows failures): the compiled roots' files and glint's inputs (`D:\a\...`) never joined, as a file was looked up by POSIX absolute paths alone. Files are now named by the host's resolution with `/` on every host.
- The rule readers' tests failed with FileNotFound in the machine legs (riscv64 under QEMU, FreeBSD under KVM): they compile their fixtures with the build's own compiler and Zig's lib sources, at paths the guest does not hold. A test now skips, naming the compiler or the lib sources it lacks and their path, only when one is not on the machine; a machine that holds them runs it, and any other failure to reach them fails it.
- A member of a per-build choice whose parts name different declarations (`std.posix.errno` = `system.errno`, `std.posix.system.fcntl`, `std.os.linux.syscall3`, std's AES `impl` that a labeled block breaks out with) is each build's declaration: a call through it binds each part's function, and an alias chain through it ends at each part's, where the run was incomplete. A member of a value a choice holds (`c.basePoint.mul`) is read as a method of its compiled type, and a function's `const` whose value the binder does not read takes the compilation's type.
- A name a labeled block gives where its one statement breaks out with a namespace (`const F = blk: { break :blk std.Io.File; };`) holds that namespace, as the binder reads any alias: A007's, A008's, A012's, A013's, A015's and P006's cases through one, counted, are decided (six holes reported, one twin clean).
- A `switch` or `if` branch naming a member that a namespace glint wholly knows declares none of (Zig 0.17's `std.c.POLL`, whose `.windows => ws2_32.POLL` names a `POLL` `ws2_32` does not declare) is no build's, as an `@compileError` branch is: reading `std.posix.POLL.IN` made the run incomplete. A namespace in a file that did not lower, or a type built at compile time, is read as before.
- A declaration that the program's and its tests' compilations both hold, typed by each as its own instance of one type function's container (a field `fresh: aegis.Atomic(Count)` of a tested struct), read untyped: the two roots' answers were taken for two types. Each is now read as a part, and a method called on such a value answers each instance's result, an `inline fn`'s too (`s.fresh.load(.monotonic).raw()`, where A004's bare value was silent and a suppression of it stale).
- A package's ban on a call's argument (an aegis `.replaces` entry) counts a target passed to a call whose callee does not resolve (a `var` owner's method), where it reported it (cloak's false A008).
- P007 reads no raw binding in a branch an `@hasDecl` guard keeps from every build (`if (@hasDecl(H, "name"))` where `H` declares none), where it reported one.

## [0.8.0] - 2026-11-25

### Breaking

0.8.0. glint reports two kinds of rule, bans and hygiene, and proves nothing: a run ends in findings, reports
or a run error that says what glint could not read. The proof engines are gone, and with them the "undecided"
result and the compiled aegis pack; aegis declares its own rules. docs/design.md lists every rule's claim and
closed construct list. In short, for a configuration written for 0.7:
- **Rules removed:** A002, A003, A005, A006, A010, A017, A018 and A020. Remove them; no alias restores them.
- **Rules aegis declares:** A001, A004, A007-A009, A011-A013, A015 and A021, wherever the program reaches aegis.
- **Rules renamed:** A019 is P007, A016 is P008, A014 is P009, glint's own. Write the new id in `--only`,
  `--report`, `--gate`, `--disable`, a configuration's `rules`, seams and every `glint-ignore`; an old id is no
  rule glint has.
- **New rules:** Z035-Z056 hygiene (Z045, Z046, Z054, Z055, Z056 off by default; Z050 not built), P010-P012 bans
  and P013 a metric, all four off by default. P014, a ban on by default: standard output or standard error
  written through std's positional `Io.File.writer`, which writes at an offset from 0, over a file the output is
  redirected to (`>>` among them); `writerStreaming` (or ensign's streaming stdout and stderr) writes where the
  stream is. Found by riverrun, whose output appended to a file lost bytes.
- **One suppression form**, `// glint-ignore: <rule>, ... -- <reason>`; the `// aegis:` escape is read no more
  (an `// aegis:` comment is a comment): write each as a `glint-ignore`. Files and directories are answered by `seams` in the configuration, test code named by
  `test_inputs`.
- **Profiles:** `core` (Z003, Z013), `reviewed`, `none`; `--aegis` and the `aegis` profile are gone.
- **Reading under a ban:** an unresolved reference is a finding only where its name belongs to no other
  declaration the program reaches; enum literals and struct-init labels spell nothing, nor does a computed
  `@field` (over a governed holder it is the reflection finding, once). A package names its governed internal
  fields `<package>_<name>`.
- **Hygiene reports only what it shows:** P008 is hygiene, no longer a ban. P008 reports two ids only where
  their types resolve to one integer in every build; a type that does not resolve or a choice that meets the
  other's in some build is silent, where each was reported ("may be one integer"). P009 reports what one
  statement shows: `return &local` or a slice of a local array, and a local's address stored straight into a
  container variable, a field of a pointer parameter or `@atomicStore`'s place; it follows no alias, pointer or
  callee, and passes a store a defer undoes. A rule
  a package declares as hygiene over `.governed` is silent on a reference it cannot resolve, as one over
  `.replaces` already was.
- **One home for seams:** `glint.json` holds seams, test inputs (exempting for every caller) and options;
  preflight passes it through and keeps only `rules` in its own `glint` block. 0.7's `// unreachable: <why>` is a
  comment: write `// glint-ignore: Z026 -- <why>`.
- **Run errors** in place of undecided coverage: a file that does not parse, an unmapped import, a P003 exception
  or P006 entry naming nothing.
- `run` and `runConfigured` are one `run(gpa, project, options)`: its `Options` (`glint.RunOptions`) holds the `config` beside the project rules, per-file settings and `io`. Write `run(gpa, project, .{ .config = config })` for `run(gpa, project, config)` and `run(gpa, project, .{ .config = config, .project_rules = rules })` for `runConfigured(gpa, project, config, .{ .project_rules = rules })`; a default configuration is `.{}`.
- `cli.execute`, `cli.executeConfigured` and `cli.executeStored` are one `cli.execute(gpa, io, args, writer, problems, options)`, its `cli.Options` holding `project_rules` and `store`, and it fails with the named `cli.ExecuteError`. Write `.{}` as the last argument for `execute`, `.{ .project_rules = rules }` for `executeConfigured` and `.{ .store = store }` for `executeStored`.
- The rules a package declares in `lint_rules` version 2 run on generic engines, and glint names no package's rule: one that reads `.replaces` reports a reference, builtin, extern symbol or held field type resolving into an entry's target; one that reads `.governed` a touch of an internal field (read, write, literal, field builtin) and any cast or reflection over a governed type; one that reads `.exits` (hygiene) an exit's result given straight to the arithmetic Zig checks (`+ - * / %`, negation, their assignments), a comparison or `@intCast`/`@truncate`; bits, shifts and wrapping or saturating arithmetic check nothing to lose and are none. Outside the declaring package and outside a seam; under a ban a reference spelling a target's name that does not resolve is a finding.
- The compiled aegis pack is gone, and glint names no package: aegis declares A001, A004, A007-A009, A011-A013, A015 and A021 itself; A010, A012 (input-sized work) and A020 went with the flow engine; A014, A016 and A019 are glint's own P009 (a pointer into the frame carried out of the call), P008 (identifying integers of one type) and P007 (operations Zig leaves unchecked). P007 also bans std's raw OS and C bindings (`std.c`, `std.os.linux`, `std.os.windows`), `@extern`, `noalias`, `@setFloatMode(.optimized)`, arithmetic on and indexing of many-item and C pointers, and `std.mem.bytesAsValue`/`bytesAsSlice`. The old suite columns are retired; each rule aegis declares has one reported site and one it must not report against the pinned aegis.
- One suppression form for every rule: `// glint-ignore: <rule>, ... -- <reason>`, each rule it names one site on its line. The aegis escape (`// aegis: <reason>(<rule>, ...): <why>`) is read no more: an `// aegis:` comment is a comment. Write each as a suppression, naming A014, A016 and A019 by today's names. The report's `escapes` are gone.
- `lint_rules` version 1 (`.roles`, `.pairs`, `.door`, `.deprecated`, the old `.replaces`) is read no more, and with it `glint.Library`, `RuleContext.role`, `inLibrary` and `drift`; P006 reads the project's configured entries alone. `--aegis` and the `aegis` profile are gone: a package's rules join the run wherever the program reaches it, each on by its own default.
- Assertion metrics count `std.debug.assert` and each declaration a package names in its place (a `.with` of an entry replacing it).
- A configuration naming a rule 0.8 removed is refused as not a rule glint has: A002, A003, A005, A006, A010, A017, A018 and A020 are gone, remove them; A001, A004, A007, A008, A009, A011, A012, A013, A015 and A021 are aegis's, declared in its `lint_rules`, rules wherever the program reaches aegis. A014, A016 and A019 are glint's P009, P008 and P007: write those.
- A `.replaces` entry's `.drop_in` names the answer, one of its `.with`, that takes a call of the target one for one: the target's parameters as written, then at most one `comptime` `[]const u8`, which `--fix` fills with the call's arguments as written (`std.debug.assert(n < 9)` becomes `assert.invariant(n < 9, "n < 9")`). The fix writes each call, a private container alias with every call through it, and the import of the package a file lacks under the one name its package's other files use. A drop-in that is no such answer is malformed. A use through an alias the run reports is no second site of a `.replaces` rule: the alias is.
- A rule that reads `.governed` reads `@backingInt`, `@fromBackingInt` and `@addrSpaceCast` as casts, and a governed type, or a value or pointer of one, named to one of std's declarations in two tables, each row with its reason, as a finding: the readers of a value's fields or bytes (the `std.fmt` print family and `Io.Writer.print`, `std.json` and `std.zon` stringify, `std.hash.autoHash`, `std.testing.expectEqual`, `std.mem.eql`, `asBytes`, `sliceAsBytes`, `toBytes`, `std.meta.eql`) and the makers and reflectors of a type (`std.mem.zeroes`, `zeroInit`, `bytesToValue`, `bytesAsValue`, `bytesAsSlice`, `std.meta.fields`, `fieldInfo`, `FieldEnum`, `fieldNames`, `tags`, `Tag`). Any other std call is none (an allocator's `free`, `ArrayList(Id)`), and no callee's body or format string is read. A `.held = .field` entry holds through arrays and error unions as through optionals; a target's std aliases (`std.ArrayListUnmanaged`) are its names. A rule that reads `.exits` calls a cast narrowing only into a type that cannot hold every value of the exit's, both widths known.
- A governed type function's `.internal` and `.exits` names are each a member of at least one of the forms it returns, governed on every form that has it: a field on the keyed form alone (aegis's `SlotPool`) is no longer unresolved. A name on no form is unresolved, one a form holds as another kind malformed.
- P007 reads a slice of a many-item or C pointer as it reads an index; `@extern`, `@ptrFromInt` and assembly wherever they are written (a file-scope address or symbol is used where the program runs; global assembly defines what it calls); `@addrSpaceCast` with the pointer casts; the C variadic builtins; and a raw binding where any build's choice may be one (`std.posix.system` and its aliases) or `@field` names a member of one. A binding is its namespace: a constant std's portable layer takes from it (`std.posix.E.AGAIN`) is none.
- Names resolve as Zig types them where a run stopped at them: a slice of a slice or many-item pointer holds its elements (`err[0..n]` of `[][4]f32`), a slice of a build's choice leaves out the part Zig cannot slice (`if (diagnostics) [32]Held else void`), a dereferenced string literal is bytes (`"chroncdx".*`), a choice of numbers is a number (an `if` of a call and `0`, an `Int` bound as `i32` or `i64`), and a block with no label gives no value (a prong ending in `std.process.exit`). A001's std rows that take the type first (`std.mem.eql`, the makers) are decided by that type: `std.mem.eql(u8, a, b)` names no governed value. A print row reads a literal format's placeholders: a governed argument printed only by `{f}` (its type's own `format`) or `{*}` is none; any other placeholder, or a format not written as a literal, is a finding. Also read now: an error value (`error.Name`) is a value of an error set; a switch prong's capture of a `@Union`-built value is one of its field types (std's `Io.Operation.Result`); a tuple literal's type's `field_types` are its parts' types (an `anytype` tuple's). A generic parameter a caller binds with a value glint does not read, and a `@FieldType` it does not read, are each instantiation's (outside, counted); an enum literal whose place glint does not read spells nothing under a ban (`@prefetch`'s `.{ .rw = .write }`).
- Z026 reads a handler that only traps however written (`catch { unreachable; }`, a `switch` every prong of which is `unreachable`) as `catch unreachable`; P010 reads `if (x) |v| v else unreachable` as `x.?`. P008 reads an optional id as its integer, and a container's `comptime` block reaches nothing from outside the file. Z037 is silent on two operands the program states as it compiles, Z051 on a constant bound the counter holds through its last step, and Z052 on an undefined array constant read only as its `.len`.
- A suppression that meets a second site of its rule on its line hides neither site. One naming a rule 0.8 removed is told what to write instead, as a configuration is, and so is a configuration naming the `aegis` or `family` profile. A part of a `lint_rules` glint cannot read is reported as `lint_rules:`, not `suppression:`.
- `--fix` leaves an older-form escape that no record names for its owner, writes no rule a run only guesses it covered, drops a removed rule an escape names and writes a renamed one's successor (by the removed-rule table); reads 0.7's `// unreachable:` reason on the line before a site as well as on its line, and leaves one reason over two sites on a line for its owner. It counts the sites it fixed, not its edits (`Fix.Changed.sites`).
- Seams and test inputs resolve a relative input name against the working directory glint runs in (`Config.names_from`), then match it from the configuration's directory, so a run in, above or below that directory reads one path; only an absolute name matched.
- `Project.Import`: several edges of one name from one file in one compilation are a choice, each module that compiles the file binding the name to its own target, and an import of it reads as any of them; only the same edge twice is `error.DuplicateMapping`. `Project.importedAll` takes an allocator and gives every target, where it filled a two-slot buffer.
- `--fix` drops from a suppression each rule that ran and met no site under it, keeping its reason, and removes one that names none left; a suppression of a rule the run did not run is left.
- A drop-in fix that rewrites the last use of a file's private container-level import removes the import too (`const std = @import("std");` once its one `std.debug.assert` is `aegis.assert.invariant`), as Zig refuses an unused one; an import used elsewhere, or public, stays.
- `glint.json` takes `seams` (a file, a glob or a directory, the rules it holds, a reason; each counted in the report, stale where its rules ran and it held nothing) and `test_inputs` (a path glob or a directory, read as test code). The report counts the files with an import no module mapping names.
- A part of a `lint_rules` glint cannot read is a malformed entry where it is written, and the declaring package's run is incomplete; it was an A001 finding.
- P005 (production debug print) is a hygiene rule on the replaces engine: a reference that does not resolve is silent.
- `Report.gateFindings` is gone: count the diagnostics at `.gate`.
- P006 no longer judges the declaring package's own files that none of its modules reaches (a benchmark measuring the raw call it replaces).
- Z026 has no excuses: an empty error handler (`catch`, an `if`'s or a `while`'s `else |e|` whose body is the closed list in docs/design.md) needs a written reason wherever it is, an `errdefer`, an error path, a cancel or a write to standard error included; so does `catch unreachable`. A handler that returns a value or calls anything is not empty. `orelse unreachable` is no discarded error and is not Z026's. A reason written at one of the shapes 0.7 excused now suppresses something again.
- Test code is lexical: inside a `test` block, or an input classified as a test (the configuration's `test_inputs`, or the caller's classification: preflight's by file name). A file or a private helper reached only from tests is production code (`RuleContext.inTest`).
- `glint.Unknown`'s `glint.Unknown.std_internal` is `glint.Unknown.zig_own`: Zig's own per-build file, the compiler's `builtin` any file imports or the `root` std reads.
- glint's ids are its own types, not aegis's `id.Id`: `Project.FileId` is a non-exhaustive `enum(u32)`, and `Declaration.Id`, `Scope.Id` and `Reference.Id` are new. A file's id is a `Project.FileId` in `FileConfig.file`, `Fix.Changed.file`, `Project.Handle.file`, `Report.Coverage.file`, `Report.Metrics.File.file`, `Report.Span.file`, `Symbol.file`, `RuleContext.file`, `RuleContext.configOf` and `RuleContext.inLibrary`; a declaration's is a `Declaration.Id` in `Reference.declaration`, `Symbol.index` and `Scope.names`; a scope's is a `Scope.Id` in `Declaration.scope` and `Scope.parent`.
- `Project` holds each file as one `Project.Source` (its id, input, file and model) in `Project.sources`, read by `Project.at`, in place of `Project.files`, `Project.models` and `Project.inputs`; `Project.imports` are its import edges. `Project.Import.from` and `Project.Import.target` are the positions of the inputs `Project.init` is given, made ids by `Project.fileAt`. `Project.handle` cannot fail, and `Project.absent` and `Project.imported` take a `Project.FileId`.
- An interface's functions take the interface by pointer and reach their state by `@fieldParentPtr`: `RuleContext.Sink.config`, `RuleContext.Sink.coverage` and `RuleContext.Sink.diagnostic` take a `*RuleContext.Sink`, which has no `RuleContext.Sink.data`; `token.Observer.token` and `token.Observer.boundary` take a `*token.Observer`, which has no `token.Observer.context`, and `token.scan` and `token.scanSentinel` take a `?*token.Observer`.
- `--files-from` reads its list as input: each path is relative with no `..` part, a file under the directory glint runs in; another is `error.FileListPathOutside`, before any file opens. A list is a file, which a repository may hold.
- `RuleContext.Sink` has no `data`: its callbacks take the sink itself (`diagnostic: *const fn (*Sink, ...)`, `coverage`, `config` alike), and `RuleContext.sink` is a `*Sink`. Its owner embeds the sink in its own state and gets that back with `@fieldParentPtr`; the `*anyopaque` it cast back is gone.
- `token.Observer` has no `context`: its callbacks take the observer itself (`token: *const fn (*Observer, Token) error{OutOfMemory}!void`, `boundary: ?*const fn (*Observer) void`), and `scan`/`scanSentinel` take a `?*Observer`. A caller embeds its observer and gets its own state back with `@fieldParentPtr`, where an `*anyopaque` made it cast the pointer back and carry an escape for the cast.
- `Fix.apply` takes `Fix.Options`. An escape in the older form is named only from a record of a run before (`--escapes-before FILE`, `Fix.escapeRecord`: the report's text or preflight's `escapes.txt`), with the rules the record lists for that escape that find something on its line now; one the record does not hold stays malformed for its owner. The rename wrote every rule that fired on the line in the fixing run, findings new since included.
- `Fix.escapeOf` is gone: no fix turns a `// safe:` comment into a suppression, its reason chosen by the tool. A reason is the author's to state; where the author wrote one in 0.7's `// unreachable: <why>` at a `catch unreachable`, `--fix` carries it into `// glint-ignore: Z026 -- <why>`.
- `glint.Value.pointer` holds a `glint.Pointer`, `.{ .child, .size }`, not a `*const glint.Value`: a pointer's size (`glint.Size`, std's `std.builtin.Type.Pointer.Size`: one, many, slice, c) is part of its type, null where what makes it does not say (a slicing). Read its target as `.pointer.child.*`; make one with `Facts.pointerTo(child, size)`. Two pointers of different sizes are two types, and a switch or an `if` on `@typeInfo(P).pointer.size` takes the prong the size names (std's `absorbSentinel` reads `[]T` as a slice).
- `glint.Report.Metrics.Kind` has no `glint.Report.Metrics.Kind.pre` and `glint.Report.Metrics.Kind.post`: aegis 0.3 has no `assert.pre` or `assert.post` (they were `assert.invariant` under two more names), so `invariant` counts every always-on contract.
- `glint.RuleGroup` is gone (a rule's `Definition.group` is filled by literal, `.zig_style`), and so are `Project.loweredReferences` and `Project.loweredCoverage`: nothing outside glint's own tests named them. The std-ZIR reference index they read stays, glint's own. `Rule.group` and `RuleDefinition.group` are `Rule.Group`, which has the same tags (`RuleGroup.correctness`, `RuleGroup.zig_style`, `RuleGroup.family_policy` become `.correctness`, `.zig_style`, `.family_policy`).
- `Config.enabled` is a `Rule.Set` (`std.bit_set.Array(usize, 1 << 16)`), where it was `[64]bool`: it holds glint's own rules (ids below 1000) and every rule a package declares (from 1000). Set a rule with `enabled.set(@intFromEnum(rule))`.
- `cli.Configuration.profile` is the profile's name (`"core"`, `"reviewed"`, `"none"`), not an enum: any other, 0.7's `"family"` and `"aegis"` among them, is refused as a profile glint does not have.
- `Fix.apply(a, project, report)` takes no options: `--fix` applies the findings' fixes and drops a suppression's rule that met no site, and rewrites no older suppression form (`Fix.Options` is gone, below).
- `Report.Metrics.Kind` counts `.std_assert` and `.replacement` (a declaration a package names in `std.debug.assert`'s place): `Report.Metrics.Kind.debug`, `Report.Metrics.Kind.debug_check`, `Report.Metrics.Kind.invariant` and `Report.Metrics.Kind.never` named aegis's assertions, which aegis now declares as `.with` answers.

### Added

- Z057, a ban on by default: a compound assignment whose right side calls a function handed the place the left side updates (`at.* += (try f(bytes, at)).bytes`, `x += f(&x)`, `p.n += f(p)` with `p: *S`). Zig loads the left side before the call, so what the call writes there is lost; packages met it in probe. Name the call's result in a statement before. An alias the syntax does not show is not read.
- `glint.suppression_keyword`: the word a suppression opens with (`// <suppression_keyword>: <rule>, ... -- <reason>`), spelled once in glint's source, for a caller that writes or finds one. glint's own messages, help, fixes and tests read it from there.
- `Project.Input.exported` (`--exported FILE`): the root of a module the package exports. Z012 reads the public surface as what these roots reach through `pub` declarations, a public alias's target included; a file reached only through a private alias or a test block, a container a private function makes, and, with no root stated, every file-level declaration are no surface, and Z012 says nothing of them (it reported a `pub` declaration in any file).
- `Project.Input.external` (`--external NAME`): a module whose bytes exist only after a build step runs (translate-c's output, a Run step's output file). Its import resolves to it, what is read through it is unknown (`Facts.Unknown.external`), it is never linted and no run error, and a ban still reports a name spelling one of its targets.
- `glint.stdCall` and `glint.Is`: whether a call calls std's declaration at a path (`mem.eql`), read by what its callee resolves to, for a project's own rules: yes where every function it may call is that one, no where none is, unknown and why where its callee does not resolve and may be it.
- `zig build check-rule-readers` (development, in preflight's extra checks): RULE_READERS, a compiled rule of glint's own lint, reports where one of its rules reads a value, a write, a call or a type around the shared queries (`Facts.resolve`, `Facts.accesses`, `Facts.calls`, Governed): std's text comparisons given a name a declaration may have, and a node's syntax tag tested against one that writes a value. It reports and does not gate; it gates once its list is empty.

### Changed

- Pins aegis 0.4.0 and ensign 0.4.0, their releases: every graph holds one hash of each, and the aegis rules glint reads are the release's.
- Development: glint's own CI is held to preflight's family policy (`"policy": "family"` in ci/preflight.json) and runs the hardened profile (`"hardened": true` in ci/workflow.json).
- `addLint` maps std (`--zig-lib-path`, the build's Zig library) for every run it makes: an import no run maps is a run error in 0.8, and every Zig file reaches std. Map a project's own modules with `--module NAME=FILE` in `.args`.
- A table's own id is read by its structure, never its name: a non-exhaustive `enum(Repr) { _ }` declared directly in a container whose values a table of that container's values is indexed by (`t[@backingInt(id)]`). Such an index is within the table only where every make of that id in the program (`@fromBackingInt`, `@enumFromInt`) counts the table's entries; where one does not, or one is made by `@bitCast` or `@ptrCast` or by a conversion whose type does not resolve, the position is undecided, neither cleared nor a finding by the id's shape. An id of a container no table of which it indexes is no table's: making it from an integer is no A009 site.
- `zig build check-rule-readers` (development) reads every rule-side source, from the tree: all of `src/` but the test roots, the files the layer table puts in the layers that hold no rules, and the shared query `Governed` (ci/layer_files.zig, which layers.zig reads too), so a new file is counted unless it is placed outside the rules. Each report is installed whole under `zig-out/rule-readers/` and their totals per rule, class and file are printed: the build runner cut the report it printed, so counts read off it were short.

### Removed

- The compiled aegis pack, `AegisPack`, whose rules aegis now declares in its own `lint_rules` (version 2), read from aegis wherever the program reaches it: `AegisPack.rules`, `AegisPack.danger`, and each rule's id, `AegisPack.access`, `AegisPack.copies`, `AegisPack.cleanup`, `AegisPack.scalar`, `AegisPack.capacity`, `AegisPack.recursion`, `AegisPack.shared_state`, `AegisPack.secrets`, `AegisPack.untrusted_input`, `AegisPack.integers`, `AegisPack.units`, `AegisPack.bounded_work`, `AegisPack.contracts`, `AegisPack.lifetimes`, `AegisPack.ownership`, `AegisPack.identity`, `AegisPack.state_machines`, `AegisPack.diagnostics`, `AegisPack.unsafe_set`, `AegisPack.cancellation`, `AegisPack.lock_order`. A rule aegis declares has an id from 1000 in the run's table (`RuleDefinition.declared`); glint's own A014, A016 and A019 are `Rule.P009`, `Rule.P008` and `Rule.P007`. `RuleDefinition.exception`, which marked a rule aegis's escape answered, goes with it: a package's rule is suppressed as any rule is.
- The family profile and what only its rules read: `Config.family`, `cli.Arguments.family` (`--family`), and A018's peer writers, `Config.PeerWriter` (`Config.PeerWriter.declaration`, `Config.PeerWriter.module`), `Config.peer_writers` and `cli.Configuration.peer_writers`, A018 being removed. `Config.pointer_widths` and `cli.Configuration.pointer_widths` went with A010 and the flow engine's ranges, the only readers of a target's pointer width.
- Undecided coverage, replaced by run errors (`Report.RunError`, `Report.errors`; a rule calls `RuleContext.refuse`): `Report.Coverage` (`Report.Coverage.reason`, `Report.Coverage.detail`, `Report.Coverage.rule`, `Report.Coverage.rule_name`, `Report.Coverage.start`), `Report.Coverage.Reason` (`Report.Coverage.Reason.parsed`, `Report.Coverage.Reason.invalid_syntax`, `Report.Coverage.Reason.invalid_lowering`, `Report.Coverage.Reason.unresolved`, `Report.Coverage.Reason.unsupported`, `Report.Coverage.Reason.budget_exhausted`), `Report.coverage`, `Report.Metrics.Counts.unresolved`, `RuleContext.undecided` and `RuleContext.unknown`. A run that could not read what a ban needs is incomplete, never a pass.
- The aegis escape's report, replaced by `// glint-ignore` suppressions and the seams `glint.json` names (`Report.seams`, `Report.SeamCount`): `Report.Escape` (`Report.Escape.reason`, `Report.Escape.why`, `Report.Escape.span`, `Report.Escape.covered`), `Report.Covered` (`Report.Covered.name`, `Report.Covered.span`) and `Report.escapes`.
- The table of 0.7's rule ids: `glint.RemovedRule` (`Rule.Removed`), `Rule.removed_rules` and `glint.removedRule` (`Rule.removed`). An id glint does not have is refused as "not a rule glint has", in a configuration, `--only` or a suppression, whatever it named before.
- The 0.7 suppression forms and their rewrite: the aegis escape (`// aegis: boundary(...)`), read no more; an `// aegis:` comment is a comment. `Fix.Escaped`, `Fix.escapeRecord`, `Fix.Options`, `cli.Configuration.escapes_before` and `--escapes-before` (the record of a run's escapes `--fix` named them by), and `--fix`'s rewrite of a renamed rule's id and of the `// unreachable:` reason.
- A library's drift, read from `lint_rules` version 1's roles: `RuleContext.drift` and `RuleContext.Drift` (`RuleContext.Drift.module`, `RuleContext.Drift.path`, `RuleContext.Drift.start`, `RuleContext.Drift.why`). Version 2 resolves every entry by declaration where it is written, and an entry that names nothing is a malformed entry in the declarer.

### Fixed

- glint's version has one source, `build.zig.zon`: the build hands it to glint as the `release` options module (SARIF's `tool.driver.version`, `glint.version`), and `src/version.zig` with its check against the manifest is gone, so a release that sets the manifest's version builds. The options carry the package's hash beside the version, so two glint packages of one version in one compilation (a consumer pinning two glint commits, as preflight's checks reach glint both directly and through gantry) no longer make one cached options file in two modules, which Zig refused; the benchmark imports the package's own `glint` module, not a copy with options of its own.
- P009's walk finds each value's reach once per check, and each reach it finds is one of the file's fact budget's resolutions: it found a value's reach afresh at each meeting, a local's stores rescanning the file's calls and walking each argument again eight levels deep, so a function of many calls was read past any time and memory (glint's own lint grew past 30 GiB before the system ended it). A value met again while its own reach is being found is assumed to reach none, and what is found under that assumption is kept only while it holds: a reach flowing back through a cycle of calls (`c = same(a); a = same(c); a = &local`) is found. Past the budget, the file's analysis is refused as short of it, by name. `Facts.storesAddress` and `Facts.returnsAddress` charge each reading, and each reading again after an assumption among them fell, the same way. Soundness: P009's call row gains two cases where the escape flows only through the cycle's back edge, to a global and to the return.
- P009 reads a pointer carried out of the call by any way it leaves: its return, or a store into a global or into memory that outlives the call (a parameter's, a container variable's), an atomic store's and a compare-and-exchange's included, and a call that hands a local's address to a callee storing it so. A call's result holds what its callee returns of an argument.
- P007 reads `@setFloatMode`'s mode as a compile-time value: written (`.optimized`), through a constant holding it, or by its full name (`std.builtin.FloatMode.optimized`). One no reading fixes is a generic position's (a `comptime` parameter, outside the rule) or refused, never passed. `Facts.comptimeValue` reads an enum's tag by its full name (`Kind.ranged`), as it documented: the tag's field was taken for a constant, so the tag was never known.
- P010 and Z026 read a trap however it is written: `unreachable`, a block that is only that (`orelse { unreachable; }`), a switch every prong of which traps (`Written.traps`, one for both).
- P012 reads std's formatted panic, `std.debug.panic`, whose format starts with an unfinished marker, as it reads `@panic`'s message; a call glint cannot name is refused only where its first argument is such a literal.
- P014 follows a standard stream through what the program's own functions return (`fn out() std.Io.File { return .stdout(); }`), in any file, up to eight calls deep; deeper, the run is refused by name (`budget`). std's own functions are read only as `Io.File.stdout` and `Io.File.stderr`. `Facts.returnedValues` gives what a function's own `return`s give.
- Z026 reads `return {}` and `break :blk {}`, a bare return or break with the void value written, as empty, as their bare forms.
- A rule aegis declares with `.held = .field` (A015) reads a tuple's fields, which have no name: `struct { std.Io.File, u8 }` holds the file by value.
- A rule aegis declares over governed state (A001) reads a governed value handed to a library function that reads it by reflection there or through what it hands it on to: a reflective builtin given the parameter, or, the value itself handed, its type (`const Key = @TypeOf(key)`: std's `autoHash`, json's `Stringify.value`), eight calls deep, past which the call is refused by name (`budget`). A pointer's or a slice's type is not the governed type (`Allocator.realloc`'s `@typeInfo(@TypeOf(old_mem))`). A function of std's format convention (a `comptime` `fmt` or `format` followed by `anytype` arguments: `Writer.print`, `debug.print`, `log`, `fmt.allocPrint`) is read by its literal format's placeholders: a governed value placed as `{*}` or `{f}` is not read, any other way (`{any}`) its fields are walked; a format no literal writes is refused where it may place one, never passed.
- A001's library reading past the function the program calls counts only a builtin that reads fields (`@field`, `@FieldType`, `@hasField`, `@offsetOf`, `@bitOffsetOf`): a generic asking what kind of type it was handed (`findScalar`'s `@typeInfo(T)`) reads none. A format places a governed value to walk its fields only as `{any}`, `{}`, `{?}` or `{!}`; `{d}`, `{x}`, `{e}`, `{B}` call the type's own methods. `.held = .field` (A015) reads a field written without a name as a tuple's only in a struct: an enum's (`ltr`) and a union's untyped one write their name there.
- Soundness: new cases (P007's float mode through a const and by its full name, P010's `orelse` block, P012's `std.debug.panic`, P014's stdout from a wrapper, Z026's void-value return and break, A015's tuple field, A001's `{any}`, `autoHash` and json) each with a twin; A001 gains a format no literal writes (refused) and its twin; P007's field row gains its first twin.
- P007 reads a member a container written in the program does not declare as compiled in no build (`absent`, outside the rule): Zig declares no member conditionally, so the branch an `@hasDecl` test guards is dead where the container lacks it. Through a per-build choice of containers (`if (builtin.mode == .debug) Wide else Narrow`), only a member no part declares is absent; any part that declares it keeps the branch live, read there. `+` and `-` on an unknown keep its reason, and a tuple literal's `len`, a joined one's too, is a number. Soundness: P007's compile_time row gains a container and a per-build choice, each with a hole that declares the member and a twin that does not.
- P008 reads a build's choice of types part by part, a const optional of types, and `@Int`'s written width; a generic's ids a binding decides are outside it, named `generic` (soundness's new `outside` list: a case glint by design does not read, each with its reason by the unknowns' names).
- Z006 tells a type from a value of it where a primitive stands for both (`Facts.isValue`), and P006 reads a declaration reached by its name alone: their open soundness cases are closed at their causes.
- A008 reads the operand `@as` converts as the type handed to the answer (`Secret(@as(type, T))`), and two tuple literals joined by `++` as one, the left's parts then the right's, so an element of the join resolves.
- A001 reads `@field(x, "name")` with a written name as a reference to that member, not as reflection.
- Soundness: every row of A001, A004, A008 and A009 holds a hole and its twin, or is `na` with its reason (A008's memory: a target is a name, never a value memory holds).
- A decimal float whose underscores std's `parseFloat` misreads on its slow path (Zig 0.17: past an underscore it records zeros it means to skip, and trims trailing zeros at an index that leaves the underscores out) is refused before anything reads it: the file is `invalid_lowering`, as Zig, and `invalid_syntax` as ZON. `0.0_05e94` overflowed an i32 inside std, in the check that guards lowering, and ended glint's process (release run 44602405148's fuzz job, its tape a regression of the arbitrary-bytes property); `1.0_05e94` is read as 1.00e94. The check compares the decimal std builds from the token with the one it builds from the digits alone, only where std's f128 fast path declines the literal, so `0.000_001` and `1.797_693_134_862_315_7e308` are lowered as before.
- The inexact float check (`InexactFloat`) reads a literal's decimal exponent with checked arithmetic: `10.0e-2147483648`, a literal std reads as zero, overflowed an i32 there and ended the process.
- A004 follows an exit's result through a const local it initializes, and through the const locals that alias it, to each use in the function that is arithmetic, a comparison or a narrowing cast: `const x = a.raw(); const y = b.raw(); return x + y;` laundered the bare values past the rule, which read only the call's own parent. A var, and a value handed to a call, stay outside it. Soundness: A004's assignment row gains its hole and twin (`const_local`, `const_alias`).
- P007 reads arithmetic on and slicing of a slice's `.ptr` (`b.ptr + 1`, `b.ptr[0..n]`) as on the many-item pointer it is. `@fieldParentPtr` stays unread in both spellings, bare and under `@alignCast`, and the table says why: the two make one parent-pointer claim, neither proves where the field pointer came from, and the `@alignCast` only adds a runtime check where Zig proved the alignment as it compiled; reading one spelling would push code toward the worse one, and it is std's own interface idiom.
- Z026 reads more handlers that drop the error: a block holding only an empty `comptime {}` or `defer {}` (or `errdefer`), and a `switch` on the error whose prongs are each empty or only trap (`error.A => {}, error.B => unreachable`).
- Z057 reads the address handed to the call behind a cast that keeps it (`x += f(@as(*u32, &x))`, and `@ptrCast`, `@alignCast`, `@constCast`, `@volatileCast`); an address held in a field of an argument (`x += f(.{ .p = &x })`) is stated excluded.
- The build gate (`addLint`) no longer drops a failure to remove its run's record: a cancel there ends the gate as one, and another failure ends it with its error, where the gate's verdict was kept and the failure lost. A record the linter never wrote is still no failure, and where the run itself failed, its failure is the one told.
- Z012 reads a type function's value argument (a function, a constant) by its type, never by its declaration's name, which no signature a user writes names: `pub const File = OwnedIo(Io.File, closeFile)` with a private `closeFile` of a public function type is no site; a private constant whose type is a private struct still is, as it comes back through the result's API. A type argument is read as before (`List(Entry)` with a private `Entry` is a site).
- Z012 reads a value argument (a function, a constant) of a type function's call a public constant holds by its type, not by its declaration's name: the constant is the name a user spells. `pub const File = OwnedIo(Io.File, closeFile)` with a private `closeFile` of a public function type is no site; so is a value inside the held call, a literal's field or a nested call's argument (`Keep(.{ .v = chosen })`, `Keep(Same(chosen))`); a private constant whose type is a private struct still is, as it comes back through the result's API. A type argument is read as before (`List(Entry)` with a private `Entry` is a site), and a call written in a signature (`pub fn make() Wrap(helper)`) still names a private argument.
- An array of types a block fills element by element is what its elements are given, at a container's level as in a function's reading, also where its address is a `for` loop's input written through the loop's pointer capture (`field_type.* = f_type.Result`) or read by `@Struct`, `@Union` or `@Tuple`. std's `Io.Operation.Result`, `@Union(.auto, Tag, &field_names, &field_types, ...)` over each operation's `Result`, is the union of those results instead of unknown, so a cast to `*Io.Operation.Storage` (Dispatch.zig:2165) no longer may hold any struct (std's `Allocator.VTable` among them).
- A call through a function-pointer field resolves where two shapes of std hid its stores: a cast handed to a declaration literal's call under a pointer result type (`const b: *Bucket = .of(s, @ptrCast(f))`, std's SafeAllocator) takes the called function's parameter type, the literal read through the pointer as an uncalled one is (one reading, `literalDeclaration`, which `declarationLiteral` and `parameterType` read); and a type function's member that is generic itself, reached by its name alone (`TrailerFlags(F).ptr` through a `.ptr` read off a value whose type does not resolve), waits for its type function's readings like any member, so a type function nothing evaluates makes no view of memory. `Allocator.VTable.free`'s stores were unknown in a program with its own allocator, and every free, destroy and deinit of input was undecided under A012.
- A call to a function returning `bool` is decided by its body more often, so a generic's code past `if (comptime merges(T, policy)) return;` or `if (comptime isPairs(T))` is judged only at the bindings that compile it: a `return switch (@typeInfo(T)) { ... }` or an `if` expression gives the branch the binding takes (`comptimeTruth`), and an `if` whose condition the binding does not settle (`if (kind(T) != null) return false;`) decides where both ways, each followed by what comes after it, return the same value. How many such calls are read one inside another is bounded (8), not how deep the caller's reading is: a reading more than 8 calls deep decided nothing, so strand's decoders followed routes no binding compiles (`pairsFrom` for a `u8`). A condition that asks itself on the same reading is unknown there. strand's zon tests under A002: 1,092 undecided sites to 574, no new findings.
- A crowded copy's walk (`Facts.crowdedIn`) is bounded by how many steps it reads (64), not by how many calls deep it goes (16), and keeps an answer wherever the cycles it is in close at it: an answer cut at 16 calls was kept, so a later binding read through it got the first one's cut answer.
- A generic's copy that reaches its source by more routes than are kept (`routes`) is read at each binding along the routes that binding compiles, found in its reading (`Facts.crowdedIn`: each call passing the parameter on, read where `reachedUnder` keeps it, a cycle through the same reading adding nothing, at most 16 calls deep), instead of being left undecided whatever the binding. strand's zon tests under A002: 1,558 undecided sites to 1,138.
- A generic's copy is read at each binding only along the routes that binding compiles (`Facts.reachedUnder` at each call on its path and at its source: a `switch` on the type's information that takes another prong, an `if` the bindings decide), and a copy whose value does not resolve there is a value of its place's type (`return v` in a function returning `E!T` is a `T`). An `if` expression's value takes only the branch a condition the reading decides takes (`comptimeTruth`), as a `switch`'s already did. A002/A003/A004 at bindings of strand's decoders, which went through union-only routes and decoders handed as `anytype`, are judged instead of undecided (strand's zon tests: 6,073 undecided sites to 1,558).
- A call through a function-pointer field reaches the functions the program's compilations store in it, read over everything they analyze, std's vtables among them (`Allocator`, `Io.Writer`, `Io`): the walk of what a compilation analyzes completes over std with no global give-up, a function stored only in code nothing compiles is no callee, and a public function std or a package calls only from such code is no caller's to judge. An atomic load reads what its pointer points at; a cast returned through an error union or an optional covers the type it makes.
- A build script's imports are the build runner's, never a program's: `Project.Input.compilations` (`Project.Compilations`: `program`, the default, `build` or `both`) says which compilations compile a file, as its caller's build has them. A library's modules, their drift and the governed declarations a policy or a fact names (`Governed.resolve`, `Governed.declarations`) read the program's imports alone, so a dependency's build script a build script imports by the library's name (`@import("aegis")` in a `build.zig`) is no longer a root of aegis's module, and its missing members no longer make every file that imports aegis undecided. `Project.init` refuses an import whose target a compilation of its file does not compile (`error.InvalidMapping`). A file both compilations compile reads a name the two bind apart as both: `Project.Import.compilation` names the one compilation an import holds in, an edge apiece; `@import` there resolves to both roots, and a member read takes each side's member as a comptime choice does (a finding where either flags; a side whose module lacks the member never runs the site). `Project.importedAll` gives each target; `Project.imported` gives the program's.
- A program's `@import("builtin")` is Zig's own per-build file (the target, the optimize mode, the build's options), as std's is: no file glint lacks, so it no longer makes its file incomplete, and what a comptime choice on it selects is read per branch. Z013 reads a binding of a choice of imports (`if (builtin.os.tag == .windows) @import("windows.zig") else @import("posix.zig")`) as an import; a choice of an import and anything else is undecided.
- Z012 judges the whole public surface: a public function's signature, a public constant's or variable's type, written or inferred (an alias of a function: its signature, named through the alias), and a field of every container the surface reaches. A container is held by the declaration around it whatever expression writes it (`(struct {..})`, a labeled block's break, `@as(type, ..)`, a private function's signature), so none reads as public. A type function's call is named by its callee and arguments, a function or a value argument by its declaration; a comptime choice by each branch; a part of a generic's parameter, or `@TypeOf` of one, is the caller's.
- Z016 reads `std.debug.assert` by meaning, as P005 reads `std.debug.print`, through `Governed.mayCallStd` (new: a call that may call std's declaration at a path, a per-build choice among its callees included). A choice of callees one of which is assert is now reported where it read clean, and a callee that does not resolve leaves the site undecided under Z016, not P005.
- Z012 reads each type a public signature names by what it is, so a private type can no longer hide behind a form it skipped: an array's element, a function type's parameters and result, the fields of a container written in place, a builtin's or a call's type, a made container's type function and arguments, a public declaration inside a private container, and an alias to any of these. A form it can't read leaves the signature undecided. Before, everything but a name, pointer, optional or error union read as clean.
- A cancel no longer ends glint, its build gate or the project-rules example with a tool failure (exit 2): a write whose WriteFailed hid a cancel on the file's writer ends main with error.Canceled, and the build gate's and the CLI's own writes give the writer's error where WriteFailed hid it (A020 found each).
- A finding is reported once per rule, site and cause. A rule reaching one site again (a generic's instances, its paths) repeated the finding, which multiplied counts (strand: 12525 findings on 3235 sites); the repeats now merge into it, their related places with it, and an escape takes it once. A004 reports a generic's binding once, naming each cast of the generic it makes an aegis scalar's, those casts its related places, where each cast was its own finding.
- The command line's import scanner parses each `@import` a source spells into a path inside the run's roots, resolved against the importing file's directory, before opening it: it opened the spelled path first and checked the roots after, so a source's bytes chose a file to resolve (A009 on glint's own `cli.zig`, found by the fix to fields read through several alternatives).

## [0.7.5] - 2026-10-28

### Changed

- A009 and A010 read a plain struct's field by the values the program stores in it only while nothing writes the struct's bytes where no store shows it: a value of it viewed as bytes (`std.mem.asBytes`, `bytesAsValue`) or reinterpreted (`@ptrCast`, `@bitCast`, `@memcpy`), a pointer to it handed to a function outside the program (a reader, an `extern`), or a store through a name not known as it compiles (`@field(x, name)`). Any of them drops every field of that struct to its type's range. A literal-named `@field(x, "n") = v` is a store to `n`. These were missed since 0.7.1 (input read over a struct with `readSliceAll(std.mem.asBytes(b))` left its fields at their stored values), so a package may see findings it had not.

### Fixed

- A010 reads more of what keeps arithmetic in range, from the family's rule survey:
  - a midpoint, `lo + (hi - lo) / 2`, is at most `hi`;
  - negating a value that cannot be negative cannot overflow: a magnitude (`@abs`), a conversion of one, a sum, product or positive quotient of such values, or a local initialized with one;
  - a divisor that cannot be zero: `@max(k, x)` with `k >= 1`, an inline prong's capture whose items are above zero, or a value a comparison puts above zero, or above another value that cannot be negative (the `else` of `if (csize >= len)`);
  - an inline prong's capture is bounded by its prong's items (`inline 1...7 => |period|`);
  - a `for` capture over memory has its element's type (`for (bytes) |b|` is a `u8`), so each use is judged by its own range: `@as(u4, @intCast(b >> 4))` fits, a `u8` grown by a product still overflows.
- A010 reads the length of memory input sized as input's divisor: `x % buf.len` over an empty read divides by zero, unless a comparison shows the memory is not empty (`if (buf.len == 0) return`).
- A comparison that a value differs from zero puts it at least one only where it is unsigned: a signed value other than zero may be below it (`if (d == 0) return` before `x % d` left -1, which overflows a signed minimum, unreported).
- A009 reads a sum a constant names as that sum (`const records_at = id_end + 4;` checked against the input keeps `rest[id_end..][0..4]`).
- A009 and A010 read a constant minimum as at most each of its arguments, while nothing between assigns what it is compared with, and a difference of unsigned operands as at most what it is taken from (`const n = @min(max, op - start);` before `out[op - n .. op]`, and `e.available_out -= n` after `n = @min(e.available_out, out.len)`): on warp, A009 348 to 347 and A010 721 to 717.
- A010 reads a type made from its backing integer (`@fromBackingInt`, `@enumFromInt`) as holding the operand where each value the operand can have is one of the type's: a packed type's, a non-exhaustive enum's, or the tags an exhaustive enum names from zero without a gap, read from the declaration of the type the result goes to (uplink's frame and record types, warp's xz check and zstd block kind, hold's zip hosts). A conversion given to one is into its backing integer, and a shift amount's into the log of the shifted value's width (`@as(u128, 1) << @intCast(bits)` under `bits < 128`). An exhaustive enum's unnamed values stay findings.
- A009 and A010 read an unsigned difference as at most what it is taken from less the constant it takes (`item.modes[entry.stage - 1]` with a `u2` stage other than zero: relic's resolve undo).
- A009 reads a constant margin: a cursor at most the length less a constant (`ip <= in.len - 32`, or a constant naming that difference, `in_end`) keeps the parts within the constant (`in[ip + 1 ..][0..16]`), and a named constant, in the file or another, is its value in a sum (`op + margin <= out.len`, `const margin = 258 + 16`): warp's fast loops. A saturating difference (`out.len -| margin`) is none, as it leaves the cursor anywhere below a short length.
- A012 reads a take, peek or discard on a fixed reader (`Reader.fixed`) as no work a peer sizes: it views or skips bytes the program holds and fails past them. A read that allocates stays work (relic's index extensions).
- A014 reads a local list nothing grows once its items are stored as no borrow a growth moves: no mention of it after the store, every mention a member access (no alias to grow it), no loop around the store (parley's agreed task ids). A list a field holds, which a later call grows, stays a finding.
- A015 reads a function std's `Io` calls through its vtable as returning what the caller of the operation owns: one taking `?*anyopaque` first, named as a literal's value for a slot `Io.VTable` declares (conduit's routed spawn).
- A020 reads a cancellation point a loop reaches through the project's own functions, to a depth of four: a call given an `Io` a value holds (`c.socket.io`), `checkCancel`, or a consuming read on the interface of a std reader made from an `Io` (`File.Reader`, `net.Stream.Reader`). A bare `Io.Reader` stays none, as it may be fixed over the program's bytes.
- A007 leaves `std.Io.Event`, a signal set once that guards no data of its own, and a container variable whose type the build chooses among aegis cells and `void` (`if (builtin.is_test) aegis.Atomic(T) else void`: conduit's exit signals and test hooks).
- A method called on a value whose type a generic's binding gives (`s.context.eql(a, b)` in parallax's `Interner(T, Context)`) is decided, not undecided, where every governed function of its name is a namespace's: no type has it as a method, so a binding reaches one only through an alias its type declares. A governed method of a std type stays undecided there.
- A008 finds an operation a container's alias names at the alias (`const eql = std.crypto.timing_safe.eql;`), and A011 a unit constant reached through one at its arithmetic: neither was found before.
- The fix applier makes each finding's own parenthesis where two open or close at one offset: Z034's nest (`((code -% range) >> 31) ^ 1`, warp's lzma range decoder), where it kept one.
- A009 and A010 read C integer types across the family's targets: the narrowest width where a value goes into one (`c_long` is 32 bits, as on Windows), the widest where one is read (64 bits on other 64-bit targets), and `c_char` by either sign (bay's warp frames). They were unknown, so no guard cleared them.
- A009 reads the length of an array a field or local points to (`*const [256][4]u8`), a length a constant names, a union field's through a prong's capture (`.set => |s|`), and what an allocator's `create([256]bool)` makes: a byte indexes 256 entries (relic's multi-pack index, pack index, commit graph and regular-expression sets).
- A009 and A010 read a wrapping comparison of an unsigned value less one, `x -% 1 < a`, as the value from one to the bound (warp's lz4 offsets), and a call that passes its argument through (an empty `asm` tied to it, as an optimization barrier) as that argument, a sum less a constant as its parts and the constant taken off (warp's `chainless(ip + 3)`).
- A010 reads a negation's operand by every value its variable is given (its own reads in them by induction, a negation in place `x = -x` outside a loop left out), a saturating sum, a remainder of a value at zero or above, and a value widened to a type of more bits (`-@as(i64, offset)` of an `i32`): relic's date parsers.
- A010 reads an address moved from a pointer through a constant (`const m = out.ptr + o_lit;` then `m - offset`) as an address, which A009 judges where it reaches memory (warp's zstd sequences).
- A009, A010 and A012 read a literal a parser returns (one handed to aegis `input.Untrusted.parse`) as the parse refines it: its number and `bool` fields are clean through the parse and input through a direct call of the parser, and its memory fields (`rest: []const u8`) stay input either way. Every field was read as input wherever it was stored to, so a parsed count was input wherever its struct went (warp's zstd sequences count, uplink's cache framing: 1 and 7 findings to none).
- A comparison's fact ends where the compared value's address is handed on (`advance(&i)` between `i < buf.len` and `buf[i]`): the callee may write it. It was kept, which cleared sites it should not have.

## [0.7.4] - 2026-10-28

### Fixed

- Z012 reads a `pub fn` as a public signature only where every container around it, up to the file, is held by a public or exported declaration. A method of a struct a private declaration holds is named by nobody outside the file, so the private types it takes are no finding (reactor's backend sinks, called through `anytype`, and its tests' harnesses: 19 of the 25 findings in its car).
- A009 and A010 read more of the checks a decoder makes, from warp's reports (A009 385 to 348, A010 730 to 721 on warp 3825b15):
  - a difference computed before the use, on every path to it: `a - b` of unsigned operands puts `b` at most `a` past it (`if (len > in.len - ip) return` before `in[ip..]`), where an underflow would have stopped the program at the subtraction, which A010 judges there;
  - a sum the length bounds, for each sum of its parts (`if (l1 + l2 + l3 + 6 > in.len) return` before `in[6 + l1 ..][0..l2]`), its other parts unsigned;
  - a clamp among the other assignments of its block (`if (n > r.at) { n = r.at; status = .end_of_buffer; }`);
  - a comptime parameter takes nothing its callers pass from input: the program fixes it when it is compiled (an inline prong's period as a divisor).

## [0.7.3] - 2026-10-27

### Added

- Z034: two binary operators Zig 0.18's parser refuses to order without parentheses (Zig master's "ambiguous operator precedence"), read in the tree Zig 0.17 builds. That covers a product and a remainder, two different bitwise operators, arithmetic with bitwise, `and` with `or`, `orelse` or `catch` with any other operator, and a chained shift or remainder. Its fix parenthesizes the operand as 0.17 groups it, which keeps the meaning. Not in the generic default selection: a policy reports or gates it, so a package fixes these before it moves to Zig 0.18. glint's own six sites are parenthesized.

## [0.7.2] - 2026-10-27

### Fixed

- A019's `undefined` reads count an `asm` output bound to the local (`"={eax}" (eax)`) as a write, made once the `asm` has read its inputs, so `cpuid`'s registers declared `undefined` and returned are no finding (warp's cpu.zig).
- A007 leaves a synchronization type that is only compared, itself or what its constructor makes (`T == std.Io.Mutex`, `T != std.atomic.Value(u32)` in a comptime check that refuses it), which holds none (strand's descriptor.zig and owner.zig).
- A012 leaves a size std only moves a position by (`Reader.toss` after a decode): a std parameter that no call, loop, local or return takes does the same work whatever its value. warp's lz4 escape on that line now suppresses nothing.
- A006 does not enter a function that returns a type or takes only comptime parameters (`comptime T: type, comptime seen: []const type`): no value read at run time reaches it, and its depth is the types' it is given. On strand, 10 of its 12 findings were such descriptors; `same` and `zero`, which take runtime values with the type, remain.
- A009 reads more of the guards a parser writes:
  - a strict check carried one past to a slice's bound (`if (at >= b.len or …) return` before `b[at + 1 ..]`);
  - a check that a position differs from the length, where another puts it at most the length (`at < b.len` and `at + 1 == b.len or …` before `b[at + 1]`);
  - a loop's condition past its continue expression (`while (at < b.len) : (at += 1) switch (b[at])`);
  - a position already read, by a switch's operand or a comparison (`b[i]` compared before `b[i]` is used);
  - what an aegis `assert.invariant` checked, one step through another comparison (`a <= b and b <= m.len` before `m[a..b]`);
  - where a std search put the position it found (`while (std.mem.findScalarPos(u8, b, from, x)) |at|` before `b[from..at]`);
  - a guard past an assignment in a branch the use's path does not take (`at += 1` in an `if`'s branch, the use in its `else if`), where no loop between runs both;
  - what a method of the same file checked of its receiver where its call succeeded (`switch (try self.byte())`, with `byte` returning `self.input[self.at]` only `if (self.at < self.input.len)`).
  On strand, A009 goes from 87 findings to 71. The rest are positions strand's own helpers return and writes into an output its caller sizes, which an escape names.
- A012 reads a count an aegis `bounded.Budget` reservation charged, itself or as a checked multiple (`budget.reserve(int.Checked(usize).init(@sizeOf(T)).mul(n).raw())`), as bounded by the budget.
- A003 reads a deferred call of a function that releases the owner on every path as its release (`defer session.releaseWrite(&held)`), as it read the call undeferred, and checks a guard an `orelse` gives (`tryAcquire() orelse return`) as one a `try` or `catch` gives. On cloak, the 5 undecided `BlockingGuarded` writes of its TLS session are decided, and a sixth is checked.
- The pack's tests load aegis's `assert.zig`, so a fixture's `aegis.assert.invariant` resolves as a program's does.
- A017 reports an enum state moved on its own value: a write under a switch or a condition on the field (`switch (f.state) { .start => f.state = .value, ... }`), there or where the function that writes it is called. A kind set where its value is built or read (a table's layout, a date's kind) is data, and so is a field rewritten on the records a loop walks (`for (slots) |*s|`, `&slots[at]` with `at` the loop's). On strand, csv's `mode`, toml's `kind` and zon's `arm` are no longer findings, while its parser frames and zon's `pending` remain; xenoglyph's bidi classes are no longer one.

## [0.7.1] - 2026-10-27

### Added

- `Config.pointer_widths` (JSON `pointer_widths`): the pointer widths of the targets the package builds for, 16, 32 or 64 bits. A010 and the ranges the flow rules read hold a value at each, so a `u32` count times a small constant widened to `usize` is a finding only for a package with a 32-bit target; empty reads both 32 and 64 bits, as before.
- A flow finding names the read its input came from: `(input from src/fs/fs.zig:1708 `aegis.own.readFile`)`, the first read found walking back from the site through the expression's parts that carry input, a local's initializer, assignments and filling reads, the program's callees' returns, the arguments a parameter's callers give it, and what the program stores into a field anywhere. Where the read is inside a function the program calls for its result (a file reader it wraps), the finding also names that call: `(input from src/fs/fs.zig:1708 `aegis.own.readFile` via src/odb/midx.zig:81 `fs.readFileAlloc`)`, the caller whose parser it belongs to. A package fixes input once per source at its parser by grouping findings by it (on relic, 652 of 998 flow findings name one, 180 of them one config read).

### Changed

- Pins aegis 0.2.1, the 0.2 line: `SecretBytes` holds no allocator.
- A005 reads aegis 0.2.0's unmanaged `SecretBytes.adopt(allocation, live_len)`: an adoption is decided where the allocation is a whole byte allocation handed over alone. It no longer asks that the allocator that made it be the one passed beside it; the owner holds none, and the allocator its `deinit` is given is the caller's to keep.
- Pins ensign 0.3.1.

### Fixed

A009 and A010 were mostly false alarms on relic (none of 40 sampled sites was real). Each class is fixed where the ranges and the input fact are read:
- A guard that dominates the use now holds in more of the forms a parser writes:
  - a constant added to a checked position (`if (fanout + 1024 > bytes.len) return` before `bytes[fanout + 255 * 4 ..]`);
  - a constant local naming a checked value or a length (`const off: usize = @intCast(at);`, `const n = buf.len;`);
  - a clamp (`if (start > n) start = n;`);
  - character literals (`if (c < '0' or c > '9') return` before `c - '0'`);
  - a signed value held at zero or above before it is converted to an unsigned type (`if (secs < 0) return`, `if (value > 0) @intCast(value)`);
  - a slice start held at most its own end (`b[end - size .. end]` where `size` was checked against what is left, `b[at..size]` after `if (at >= size) return`).
  - `std.math.maxInt(T)` of an integer type as the constant it is (`if (n < 1 or n > std.math.maxInt(u32)) return` before `@as(u32, @intCast(n))`), so a configuration value checked against its destination's range converts without a finding.
- A variable is bounded by every value it is given, each read where it is given, and `x orelse return …` by `x` alone, so an offset checked against the length in a loop and kept stays checked. A use inside the assignment that changes the value (`word &= word - 1`) is read before the store, and `@abs` is unsigned.
- A field of a plain struct the program declares is bounded by its default and every value the program stores in it, each read where it is stored (`.fanout_at = fanout` after the length check), so arithmetic on a parsed index's offsets reads the check. A field changed in place, whose address is taken, of an `extern` or `packed` struct (which a reinterpretation fills), or of a struct named as a call's argument (which reflection may fill) is still bounded by its type alone. A fact about `x + k` bounds `x` too.
- `@max(x, 0)`, `@mod(x, k)` by a positive `k` and `x & mask` are at zero or above, so converting them to an unsigned type reads no sign.
- A loop is no finding of A009 where each pass consumes input, advances a slice past what it took, or checks for cancelation, so a peer's count runs it no longer than its data or the caller allows; nor is `while (x != 0)` that clears a bit of `x` or shifts it, which ends within `x`'s width.
- What a file or directory handle answers of itself (a `stat`, a directory's names, a handle it opens) is the system's, no peer's input, even where input made the handle.
- A010 leaves float arithmetic: a float overflows to an infinity and divides by zero to one, never stopping the program, so `1e9 / s` on a sample from input is no finding (shakedown's bench).
- A parser is read as reading input: what `input.Untrusted.readForParse` gives, and the value parameter of the parser `Untrusted.parse` calls, are input, and only the refined result `parse` returns is clean. Both read as clean, so a boundary hid every check in its parser: an unchecked `bytes[readInt(...)]` in a parser was no finding (relic-b's repro). Packages that parse through `Untrusted` see their parsers' findings again.
- A006 names each call untrusted input reaches that does not resolve, by file, line and spelling (`src/odb/pack.zig:171 `computed.eql``), where it gave only their count: an unresolved call is settled by giving it a type, which needs to know which.
- A002 decides a copy whose types are reflected out of std or out of a choice of functions (shakedown's file shim over `std.Io.VTable`'s slots, its parameters `params[i].?`, passed on as a tuple a generic copies). A type std computes from `root` or `builtin` (what `root.std_options` and the target choose) is std's own, which no aegis role is, where it was unresolved. An index past every function of the choice (`params[6]` of a table whose functions take at most six) is code Zig compiles in no build, where it was unsupported.
- A019 no longer finds `@intFromPtr`, which is never undefined behavior, nor `@alignCast(@fieldParentPtr(…))`, the parent of an interface field (std's own reader and writer pattern), aligned by construction. Every other `@alignCast` is still a site: a consumer may build the package ReleaseFast, where nothing checks it. (review-io: uplink.)
- A020 counts a call on a reader or writer made from the function's `Io` (`file.reader(io, &buffer)`, through `&reader.interface` too) as the loop's cancellation point: its refill or drain goes through that `Io`. A reader passed in, or one `Reader.fixed` made, is still none. (review-io: chronicle.)
- A012 reads a size an aegis `bounded.Limit` checked (`try limit.check(n)`, `limit.check(n) catch return …`, `if (limit.exceeds(n)) return …`) as bounded by it, as its message asks. (bay's blob limit.)

## [0.7.0] - 2026-10-25

### Breaking

- The aegis pack's danger rules (aegis's design §7, enforcement): each finds the sites where a danger exists and aegis's type is the answer, from what the code resolves to.
  - A007 shared state: std's synchronization (`Io.Mutex`, `Io.RwLock`, `Io.Condition`, `Io.Semaphore`, `Io.Event`, `atomic.Value`, `atomic.Mutex`) where the program holds it (a pointer that borrows one is no site), the atomic builtins, a mutable container-level `var` of another type and not of an aegis type.
  - A008 secrets: `crypto.secureZero`, `crypto.timing_safe.eql` and `compare`, a std.crypto `SecretKey` or `KeyPair` held by value (not compared as a type).
  - A009 input: input that indexes or slices input's memory or names a `Dir` path, and a number from input that picks an entry of the program's own table or bounds a loop, before an aegis `input.Untrusted` parser refines it.
  - A010 integers: `@intCast`, `@intFromFloat`, `@enumFromInt` and `@fromBackingInt` of input, a sum, product or negation of a number from input, a difference that input can underflow, and division by input. The program's own conversions are the safe build's to check, and `@truncate` keeps bits by intent.
  - A011 units: time crossing to and from std as a raw integer, and arithmetic with a `std.time` constant; two raw nanosecond counts compared or subtracted, or one compared with zero, keep their unit.
  - A012 bounded work: an allocation, a container's growth or a read sized by a number from input, and a read with no limit.
  - A013 contracts input reaches: a `std.debug.assert` whose condition holds input, an `unreachable` on a branch input chooses, a `catch` or `orelse unreachable` on a call that reads input or is given it. An invariant no input reaches is the program's to state.
  - A014 lifetimes: E001's frame escapes, and a borrow of a std container's storage stored in a field.
  - A015 ownership: a std `File`, `Dir`, `net.Stream`, `net.Server` or `process.Child` held by value in a field its file releases (on the field itself or a capture of it), or returned, outside `own.Owned`. A field nothing releases borrows its caller's handle.
  - A016 identity: two identifying integers of one type in one public signature or struct.
  - A017 state machines: an enum field written in two or more functions and switched on.
  - A018 diagnostics: an error's name written to a writer that reaches a peer: `net.Stream`'s, and the functions `Config.peer_writers` names (each a module and a declaration path; JSON `peer_writers`).
  - A019 the unsafe set: `@setRuntimeSafety(false)`, the pointer conversions, `extern`, `asm`, and a local read while still `undefined` (an array's `.len` reads none of it, `@field(local, name) =` writes).
  - A021 lock order: a second lock taken while a guard of an aegis owner is held, unless both acquisitions are ranked through `Order` (one function's own acquisitions).
  - A020 cancellation: a loop on input or without bound, in a function given an `Io`, that gives that `Io` to nothing.
- The input and peer facts (`Taint.zig`), computed once for the program: input is what a `Reader`, `File` or `Dir` read gives and what `process.run` collects from a child; a peer writer is what a `net.Stream` gives. A read on a line with an aegis escape is one the program declares its own (a file it wrote), listed at the escape. Input is data, or a number a peer chooses past a byte's range (std's `readInt`, `parseInt`, `takeInt` of more than 16 bits, or bytes shifted together, or a product that grows its own target). Positions std finds in data, read counts, `.len`, `.ptr`, bit counts and values under a clean bound are clean; a mask, a remainder, a truncation and wrapping arithmetic keep a number to data. The fact flows through locals, captures, the program's own fields, the program's calls by their summaries, and std's data functions; a method adds to a receiver it takes by mutable pointer. A call that does not resolve makes a sink undecided.
- Integer ranges (`Range.zig`): how large a value can be, from its type, a decode's width, `@as`, a conversion's destination, its operations, a constant, what a function returns and the comparisons that hold where it is read, at 32-bit and 64-bit `usize`. A010 leaves arithmetic that cannot overflow or go below zero, `@intCast` into a type that holds the range, and pointer arithmetic; A009 leaves positions checked against the memory's length and indexes below a fixed array's length; a number held to 16 bits is data to the loop, table and work sinks; A012 leaves a size checked against a clean limit and a fixed reader's unlimited read. A std method's `usize` answer is a count of memory.
- One escape for the pack: `// aegis: <reason>: <why>` on the site's line or the line before, the reason `no-danger`, `design`, `hot-loop`, `internal` or `boundary`. It covers every pack finding on its line; a `glint-ignore` naming a pack rule is refused, and the categories of the old pack form go. `Report.escapes` lists each escape with the findings it covered; text prints `escape:` lines and JSON an `escapes` list.
- P001, P002, P004 and E001 are retired into the pack (A010 and A019, A019, A013, A014), with `// safe:` and `// unreachable:`, `Config.casts` and `Config.cast_scope`.
- A malformed suppression or escape is reported at its comment (`Report.malformed`; text `suppression: FILE:LINE:COL: malformed: WHY`) and makes the run incomplete, where it ended the run with `error.MalformedSuppression` and no site. `Suppression.parseConfigured` takes the list it appends them to.

### Added

- The input fact starts at aegis's whole-file reads, `own.readFile` and `own.readFileSentinel`, as at std's `Dir.readFileAlloc`: a file's bytes are input whichever reads them.
- A003 reads `SecretBytes.Writer.init(&owner)` as a borrow of the owner, as a guard's lend is: the writer releases nothing and the owner keeps its release (`errdefer`, `return`), so secret text read from a stream into the owner through its writer is decided.
- A003 follows `own.Owned.move`: a move kept by what is returned, by storage the function does not hold, or by a local it binds (followed from there) hands the owner on, a struct or array literal holding it included, and `if (owner) |o| o.move() else null` of an optional one. A release after the move, or an `errdefer` that releases it on an error exit after it, the same literal's included, is a finding; a move anywhere else is undecided, never a member use. A call given the owner's address takes it also when it is handled by `catch`, bound or returned, and where the function moves or releases it on every return and leaves it held on every error exit, it takes it only where it returns: the caller's `errdefer` covers its errors.
- A019 reads `@setRuntimeSafety` on the build mode in each mode (`Model.modes`): a comparison of `builtin.mode` with a mode, through the builtin import's, the mode's and a constant's aliases, with `!`, `and` and `or`. It finds the modes whose checks the call turns off (`@setRuntimeSafety(mode == .debug)`, fiat-crypto's form: off in safe builds), none where it keeps them, and a fast or small build loses nothing to it; a condition on anything else stays undecided.
- A001 reads aegis 0.1.18's Budget count of open reservations (`unsettled`) as the budget's private state, as its ceiling and charge are.
- `own.Lent` is in the operation contract, a copy that releases nothing. The input fact passes through an owner's and a loan's methods (`init`, `lend`, `get`, `borrow`, `move`): a handle or bytes from input wrapped in `own.Owned` are as much input as bare, where any aegis call gave a clean value.
- Fixes: a finding may carry edits of its file (`Diagnostic.fix`, `RuleContext.fixedAt`), and `glint.Fix.apply` gives each file's bytes after a run's fixes. A013 makes its sites' `std.debug.assert(c)` `aegis.assert.invariant(c, "c")` (through a private alias too, the aegis import added); a pack finding's line that states its reason the older way (`// safe: why`, `// unreachable: why`) gets the escape, as does the pack's old suppression (`// glint-ignore: A001 -- design: why`, its category the reason); an escape that covers nothing is removed. `--fix` applies them; the report is the run before.
- `Facts.memo(T)`, per-run state a rule computes once for the project, its type its key, and `Facts.memberUses`, the member accesses of a name across the selected files. `Governed.zig` is the one resolver of a declaration named by its path: P006's and the danger rules'.

### Fixed

- The command line and the build gate read a file whole through `aegis.own.readFile`, so a cancel that lands on the file's length is returned: std's `Dir.readFileAlloc` read on.

## [0.6.0] - 2026-10-24

### Breaking

- `Project.InitError` and `RunError` gain `error.Canceled`, which `Project.init` and `runConfigured` return when their `Options.io` reports a cancel. A switch over either names it.

### Added

- `Project.Options.io` and `runConfigured`'s `Options.io`: the caller's `Io`, asked for a cancel before each file is parsed and lowered and before each file's rules run, so a canceled analysis ends with `Canceled` at the next file where it ran the whole project out. The command line passes its own. Without one, nothing is asked, as before.

## [0.5.2] - 2026-10-24

### Changed

- Pins aegis 0.1.17 and ensign 0.2.4.

## [0.5.1] - 2026-10-22

### Fixed

- A002 read a generic's pass-on of something it reads through its parameter (what calling it, or a method of it, returns, what it points to) as a copy of the parameter itself, decided at the binding by the argument: a function or a pointer there, never an owner, so a handler returning an owner whose result the generic copies was no finding, and the lint said it was complete. Such a copy is now read at each binding with the binding's arguments, through the generics that pass the parameter on (up to four routes to one copy; past them the binding is undecided). A function declared in a generic (a container's method it returns) reads the generic's parameters as the generic does: parley's typed tool handler, whose result its `call` writes out, is decided where `addTool` is bound.

## [0.5.0] - 2026-10-21

### Breaking

- glint's command line is read by ensign 0.2.3 from a declaration (`cli.Arguments`), as `glint-build-gate`'s is: generated help (`--help`), `--version`, completions' spelling, and a mistake named with the nearest option (`unknown option '--onyl'; did you mean '--only'?`). The starting rules are one of `--only` (repeated), `--reviewed`, `--family` and `--config`, and `--report`, `--gate` and `--disable` set levels over them whatever their order; a later value of one option replaces an earlier one. `--enable` goes: it was `--report`. `--result` and `--run-id` come before every other argument, so a line glint refuses still leaves its record (`argument_failure`); `glint-build-gate` passes them so. `cli.execute` and `cli.executeConfigured` take a `problems` writer for a refused line's message, and return `error.InvalidArguments` for one.

### Added

- A003 witnesses: a member of a local owner used where every path has released or transferred it, and an `errdefer` that releases the owner again on an error exit after its cleanup or transfer.
- `Report.stale`: each suppression that suppressed nothing, by the rule it names and its comment's site (`stale_suppressions` stays their number). The text report prints each (`suppression: FILE:LINE:COL: RULE suppresses nothing`, where it printed a count); JSON and SARIF carry the list beside the count. Only suppressions of rules the run checks count: a run that leaves a rule out shows nothing about its suppressions.

### Changed

- A003 reads the owner stored by value where the function does not hold it (`slot.* = fresh`, `h.proxy_secret = kept`, into a container's variable) as a transfer by assignment, as aegis has it: the place's holder releases it. A field of a local value stays undecided. An unlabeled block of its own is walked statement by statement, and branches that leave the owner in different states go on apart while a local flag set to a literal in those branches tells them apart (`if (same) { slot.* = made; swapped = true; } ... if (swapped) return; made.release();`): cloak's ticket-key rotation, relic's credential slots and proxy secret.
- A003 walks an unlabeled `switch`'s prongs as branches (a `catch |err| switch (err)` handler that releases on one prong: relic's secret file read), and reads the owner given by value to a function outside the program's own sources (`try map.put(gpa, key, kept)` of a std map) as moved into the call where nothing names it after; a use after the call stays undecided, as does a call to a function of the program's own.
- A002 decides a generic's copies of its `anytype` parameter where the argument is bound, as it does a type parameter's. A `comptime` parameter's value holds nothing at run time: its copies are no owner's (aegis's `units` digit count, bound by every caller that formats a unit). Arguments plain as written are decided at the binding: a vector (`@Vector(n, T)` reads as an array of its lanes), an enum's or a union's tag named on its type (`Color.red`, `Shape.empty`), `{}`, an anonymous literal of plain values, an element of a typed array of tuples of plain fields, a `for` capture over plain inputs.
- A type built from its fields' types (`@Struct`, `@Union`, `@Tuple`) holds what they do, as a type and as a value of it, as a container and its instance are: its copies are decided by those types (strand's hundred-field and many-arm schemas, its 64-element tuple). The types given as a list resolve through `@as([N]type, ...)`, a `[N]type` variable's initializer and `@splat(T)`; a type function of no parameter is read for the type it makes. A tuple's element named by its number, also over an `inline for`'s capture of a literal, is that element; at an index known only as the program compiles, one of the literal's parts. A binding's choice of types whose pointers, and arrays of them, are aliases copies no owner (strand's checked-copy rejection fixtures).
- A003 reads a local owner's address given to a function of the program's own as its release where that function releases what the parameter points at on every path (`c.owned(true, &owner, fail)` of a function that defers `owner.deinit()`): its body is walked as the caller's is, with the parameter as the owner, a `comptime` `bool` the call passes as a literal settled, and the pointer itself an alias that storing, passing or returning does not move. A path that leaves it held, or anything the walk finds there, leaves the call undecided (aegis's mode-matrix bench).
- A005 follows a whole byte allocation's provenance: `a.dupe(u8, bytes)` and `a.print(format, args)` make one as `a.alloc(u8, n)` does; what a function of the same file returns on every path that gives a value is one where each return is (its allocator read through the call's arguments, `s.gpa` of the receiver `s`), also through an `if` capture and an `orelse` that does not complete; and an adoption of a private function's parameter is decided by every call's argument, the allocator the call passes beside it (relic's `adopted(gpa, bytes)` helper, given a printed header, an allocated one and a prompt's answer).
- An error value among a `switch`'s, an `if`'s, a labeled block's or a loop's branches (`break :deploy error.BareRepository`) makes the others an error union, as `null` makes them optional (relic's up-to-date check in `receive-pack`).
- A tuple written in place with no type of its own (`.{ sha2.Sha256, .sha256 }`) is a literal, as a struct literal is: destructured (`const Hash, const name = pair;`) or iterated by `inline for`, each element is what it holds. A literal holds what its fields or elements do, so a copy of one that holds an owner copies the owner (cloak's RSA-PSS test bound per hash).
- A003 decides what a generic acquires through its type parameter (`T.init(...)` of a `comptime T: type`) at each binding: a type with nothing to release owes nothing; an owner with a release is undecided at the binding, whose cleanup is not walked per binding.
- A003 reads a `MustUse`'s `deinit` after its `take` or `acknowledge` as the check that it was discharged, as aegis has it, no longer a use after release that leaves the site undecided.
- An `inline` prong's capture is each field's payload in turn (`inline else => |m| m.state`), an `else` prong's the fields no other prong names; a capture of differing payloads was undecided (cloak's machine and record protection).
- A `switch` prong on a comptime enum parameter settles it for what the prong reads, as `if` on a comptime `bool` does: a value an earlier `switch` on the same parameter chose is that prong's alone (strand's three readers in `keep_test.zig`); a function that switches on one branches per build for A003.
- A003 reads a `defer` or `errdefer` block that releases the owner once at its top level (`defer { guard.deinit(io); self.gpa.destroy(self); }`), the owner named before the release only through its members and not after it.

### Fixed

- A declaration in a branch's or a loop's block body (`if (c) { var held = g.acquire(); ... }`, the same in `for` and `while`) is the block's: the branch's or loop's scope, spanning the same tokens, took it, and A002, A003 and A005 read only a block's declarations, so an owner declared there was never checked. A guard left held in a loop body was no finding.
- A001-A003 refute an unresolved call on a receiver held at run time (`const owner: T = @ptrCast(raw); owner.read(io, oid)`) by the aegis functions it can call as a method only: a value calls no namespace function (relic's `Database.from` adapter).
- A `while` payload is in scope in the loop's continue expression (`while (at) |layer| : (at = layer.base)`), and in a block body's loop scope: a read of it there resolved to nothing (relic's graph layers).
- Two instantiations of one type function (`Line(Plain)`, `Line(Guarded)`) are two types: a choice of them kept only the first, so a member read through the choice missed the other's finding while the run counted as complete.
- A literal given by a labeled block's `break` takes the block's place: the label was looked for before the block's first token, which is the label itself, so no `break :blk .{ ... }` found its block, and a literal that may be a public source there was undecided (strand's reference backend).
- A made container's declaration that names a type another call makes (`const State = Inner(T); pub const Record = State.Record;`) is read with the bindings of the call that made the container. It was read with the union of every caller's, so `Outer(Plain).Record`'s fields took the types of every `Outer(...)` in the project: undecided sites (chronicle's `record.event`), and a false A001 finding where another caller bound a guard.
- A call given a type is refuted as an aegis operation that takes a value also where the type is made by a function that returns `type` (`access.read(core.Pairs([]const u8, Value))`) or by a builtin that makes types (`@TypeOf`, `@Vector`, `@FieldType`, `@Struct`, ...): `RuleContext.accepts` reads them as types (strand's JSON value reading its object's pairs).
- `@Pointer(size, attributes, child, sentinel)` is a pointer to `child`, and a generic call's reading keeps its bindings through a labeled block's breaks and the captures of its own `if`, `while`, `switch` and `for`: a type function's prong that builds its pointer type (aegis's `input.View`, the type `Untrusted.readForParse` gives) reads `T` as the call binds it (relic's credential answer read a line at a time).
- `@errorReturnTrace()` is `?*std.builtin.StackTrace` and `@src()` a `std.builtin.SourceLocation`, where the project maps std (shakedown's runner resetting the trace's index).
- A function type written in place (`*const fn (?*anyopaque, Io.Dir) void`, a vtable's field) is a type of its own (`Facts.Value.fn_type`), reflected as a declared function is: `@typeInfo(F).@"fn".param_types[i]` and `return_type` give its parameters' and result's types. A copy of a literal reads each part per build, as a choice of types is read A parameter position past a function's list drops that function from a choice of them, as Zig compiles the code only for the others; a switch prong's capture of `@typeInfo(T)` over a choice of types is that part of each (shakedown's simulated `Io` calls, a tuple of a vtable function's parameter, `@typeInfo(R)` of each call's result).
- A generic call's reading keeps its bindings through every expression it reads: an address, a dereference, a slice, `catch` and `orelse`, and every builtin (one reader, the bindings passed), so a result written over an `anytype` parameter (`IndexError!@TypeOf(&slice[0])` of aegis's `Index.get`) is the call's argument's. A made container's generic method whose result the container's bindings leave unknown inside is read with the call's own arguments (airlock's slot lookup, `if (index.get(all)) |s|`). A local's declared type that holds types gives way to its initializer in that reading too.
- `@FieldType(T, name)` of a container a type function made reads the field's type with the bindings of the call that made it, and inside a generic call's reading keeps that call's bindings (`fn state(owner: anytype) *Inner(@FieldType(@typeInfo(@TypeOf(owner)).pointer.child.Record, "event"))`). It read the template's field, and in a call's reading lost the binding of `owner`, so the field's type came from every caller of `Inner` again, this one among them: a cycle, undecided (chronicle's `record.event` copied in `copySince`).

## [0.4.3] - 2026-10-21

### Added

- A002 decides a generic's copies of a value its type parameter types (`var result = value;` of `value: T`) where the parameter is bound: at the definition the copy is the bindings' obligation; a call binding the parameter to a recognized owner is a finding there, naming the copy's line, also through generics that pass the parameter on (as is, or a part of its type information). A binding to a type that does not resolve is undecided; one a surrounding generic's own parameter gives is decided where that is bound. `Facts.parameterCopies`, and the `generic` reason a value is unknown: it depends on a parameter that calls outside the project's reading bind.
- `@FieldType(T, name)` resolves: the field's type, and for a computed name each field's type as a choice.

### Changed

- Z006 accepts a container's declaration whose name a generic reads on its type parameter (`P.identityElement` of a `comptime P: type`) when a type outside the selected sources declares it in public: the generic takes both, so the outside type (std's `Edwards25519`) fixes the spelling.
- Facts read a comptime `bool` parameter's value where the path settles it: inside `if (wrapped)`'s branches, after `if (wrapped) return ...;` (or any branch that never completes), with `!`, `and` and `or`. Zig analyses such a branch only in the instantiations that take it, so a type chosen by the condition (`if (wrapped) *aegis.T else *Direct`, `Owner(wrapped)`, a made container's field) is the one the path takes, and a value carries through type functions' bindings.
- The aegis pack reads a choice of types per build: an operation on it is the owner's in the builds that choose the owner, the other alternatives plain types. A001, A002, A004 and A005 so; A003 when the function does not branch on a comptime condition (its paths are then every build's). A private generic is checked once per binding.
- A type declared inside a published aegis type and not in the contract is plain data to the pack, as an unlisted type at a module's top is (a guarded owner's guard aside): the contract lists every type whose fields are private state, and what such a type holds for its owner is reached through the owner's backing field.
- A container a type function makes through another (`Owned(T, f)` returning `Owner(T, false, f)`) is read with the outer call's bindings; a call through the made type (`Held.initFrom(x)`) and a method's `Self` keep them. A field of a made container whose binding does not resolve takes the template's reading only where every instantiation agrees.

## [0.4.2] - 2026-10-20

### Added

- `RuleContext.accepts`: whether a function's parameters can take a call's arguments by what Zig allows (as many; no literal where a struct is taken; no type where a value of a struct, a pointer or a number is taken). P006 and the aegis pack share it.

### Changed

- The aegis pack decides more receivers. A made container's members are read with the bindings of the call that made it through every expression (`E!?Line(T)`, a type function called inside another, `if`/`switch` arms), one reading for type functions and generic calls; a type the made container declares (`Record`, `Replay`) and a container behind a pointer, optional, error union or array is made by the same call. A001 refutes an unresolved receiver by the other members the file reads of the same expression (`p.name` beside `p.value`). A001-A003 refute an unresolved call `x.name(...)` no library function can be by its arguments (`access.read([]const u8)`: every aegis `read` takes an `Io` or nothing). A002 reads an operator's result and an `if` with one plain branch as plain data (peer types), and an `inline for` over `.{ a, b }` takes each element in turn.
- glint's own lint selects A001-A003 (reported; its own sites are decided by this release, so they gate once the preflight that lints glint carries it).

## [0.4.1] - 2026-10-20

### Added

- E001, reported (a heuristic, designs/glint.md §6): a pointer into a function's own frame carried out of the call: a slice of a local array or a `var`'s address returned, in a returned struct literal, through a `const` alias, or stored through a parameter or into a container's variable. Zig refuses only `return &x` of these.
- `Config.Disallowed.owners`: the packages that own a disallowed declaration. A site in a file of one of them is not governed by the entry, so an owner carries no suppression for its designed use. `Project.Input.package` states a file's package (the name its nearest `build.zig.zon` gives; empty when unknown, which owns nothing); the CLI takes `--package NAME=DIR`, the innermost directory naming a file's package.

## [0.4.0] - 2026-10-18

### Breaking

- `Projection` is gone: nothing consumed it, and the ownership policies it was kept for are P006 over the model every rule reads (docs/design.md, "Ownership policy and adopters").
- `Config.Disallowed.source` is what `@import` takes: a module as programs import it (`std`), or a `.zig` input's name; null names an external symbol. A source without `.zig` that no file imports is nothing to check.
- P006 resolves only the sites that spell a governed name: an alias is found where it is made, not at each use.

### Added

- P006 governs a module's declarations through public namespaces and every alternative of a per-build choice (`c.F.FULLFSYNC`), external functions by their symbol (every `extern fn` of one, std's or the program's, is the function the linker binds; a governed `extern fn` governs its symbol), `@field` with a written name, and `Disallowed.scope = .production` to leave test code out. A governed name whose receiver does not resolve is undecided unless Zig refuses every candidate there: called, by its parameters (count, a literal where a struct is taken, as a method and as a namespace's function); not called, by a declaration the file uses as a receiver of members, which no function or number has. Other unresolved references are not P006's.
- A001 finds `err.PublicSource` built by a struct literal outside aegis, skipping `classify`'s reviewed reason, by the type the literal takes from its place: a declaration's written type, an assignment's target, a call's parameter (a made container's method read with its arguments), its function's result, a field's default, a typed literal's field (through optionals and error unions) or array's element, `@as`, through groupings, branches and labeled breaks. A literal naming exactly its fields whose place does not resolve is undecided.
- A001 reads a runtime machine's `state` (`state.Machine.Runtime`) as its backing field.
- `RuleContext.inTest`.

## [0.3.0] - 2026-10-18

### Breaking

- `RuleContext.usage` is gone with the project-wide reference relation it held: D001 no longer needs it.

### Added

- A006 in the aegis pack: recursion reachable from untrusted input (a parameter of aegis's `input.Untrusted`, or a parser given to its `parse`) without a depth bound, a compared depth the cycle moves (`p + 1` passed on, a field moved by `+=`), reported with the cycle's calls.
- Assertion metrics (`Config.metrics`, `--metrics`): per file and in total, functions, those that assert, and assertion calls by the declaration they resolve to (`std.debug.assert`, aegis's `assert` contracts), unresolved look-alikes apart; a `metrics:` line in text and a `metrics` object in JSON.

### Changed

- D001 decides each file by Zig's own rule that a private declaration is usable only in its file (another file's member access and `@field` are refused, `@hasDecl` and type information see no private declaration, so no std hook calls a private `format`): a private function or variable its file names nowhere, counting every spelling as a use and withholding the file only for a `@field` with a computed name on a receiver that could be a type and does not resolve. The relation it waited on was never complete on real code, so D001 reported nothing; on the family's mains it now finds 169 dead declarations, every one named nowhere else. D001 joins the family profile at report.

## [0.2.15] - 2026-10-17

### Added

- The aegis contract admits five private fields that waited (a staged payload's `payload`, a scope's `index`, a reference's `pointer`, a secondary map's `entries`, unparsed input's `value`) and covers `sync.Atomic` (`cell`; a copy is a second cell), the task contexts `Order(...).Context` and `InitContext` (a copy is a second context), `Order(...).Ordered` (`base`; its ordered acquisitions give guards released by `deinit`), and `id.Counter` as an issuer like `Domain` (a copy issues its ids twice). A runtime machine's `state` still waits (docs/design.md).
- Receivers glint left unknown: `@typeInfo` of a type that does not resolve is still type information, and a switch on it captures the part its prong names; the bytes of `@errorName`, `@tagName`, `@typeName`, `@embedFile` and the numbers of the counting and converting builtins; a slice of a string literal; `const a, const b = x` of a tuple or an array; a loop used as a value (its breaks and `else`); a choice of types per build leaves out `noreturn`, alternatives that lack the member read, and alternatives an unwrap (`.?`, `catch`) does not apply to; a guarded owner's guard recognized by its resolved type, as when passed to an `anytype` parameter.

### Changed

- aegis 0.1.14 (`scope.Ref`'s private `pointer`).

### Fixed

- A container written as a `switch` prong's or an `if` branch's value (`.windows => struct { ... }`) holds its own members: they were read as the branch's, so its fields did not resolve.

## [0.2.14] - 2026-10-17

### Added

- The aegis contract covers every published type past the guards: bounded storage (`Array`, `Ring`/`Queue`, `Buffer`, `RingBuffer`/`QueueBuffer`, `Limit`, `Budget` and its `Reservation`), `own.Owned`, `OwnedIo` and `MustUse`, `Shared`, generational storage (`Pool`, `SlotMap`, `DenseSlotMap`, `SecondaryMap`, `Domain`, `Index`), typestate (`Machine.At`, `Machine.Runtime`), scopes (`Table`, `Table.Scope`, `Ref`), `input.Untrusted` and `secret.Choice`. A001 keeps each one's private state behind its operations, A002 finds a copy of each that is an owner (a reservation released twice, a shared handle copied with `=`, a domain issuing its instances twice, a machine with two drivers), A003 checks that a local one is released by what releases it (`release`, `end`, `deinit`, a `MustUse` taken or acknowledged), or moved into storage the caller names (`moveInto`, `take`), and `Index` is a scalar for A004.
- A003 takes as an acquisition any call that gives an owner by value (`budget.reserve(n)`, `shared.retain()`, `table.open()`), reads an `errdefer` release as covering the error exits after it (a `try`, a `return error.X`), walks a `catch` or `orelse` handler as a branch, and reads an owner carried by value in what is returned (a field of a returned literal, an argument of the call that makes it) as the caller's.
- A002 reads a copy of a guard, a shared handle, a reservation or another owner that moves by assignment as a move when nothing reads the source again (`var guard = free;` out of an `if` capture); a secret's copy, which leaves its bytes unwiped, is still found.
- A005 decides an adoption of a whole byte allocation: a local made by `a.alloc(u8, n)` from the allocator the adoption is given, which nothing uses after the adoption or in a `defer` or `errdefer`.
- The aegis rules decide receivers through more of what programs write: `comptime x`; an untyped struct literal where nothing gives it a type (a block's value), as an anonymous struct; a member of a choice between types that only some alternatives declare, and a receiver that is a pointer to such a choice; arguments passed by `@call`. A generic parameter's callers are found past members of values that only fields can be (Zig has no bound methods): a use other than a call of a member of an address, a `var`, a typed parameter, a dereferenced `anytype` parameter or a field of one, and a member assigned to or used as a number. `++` of two slices is an array of their elements. reactor's backend sites, warp's deflate parser and xenoglyph's grapheme table are decided this way.
- `Project.Input.absent`: the module names the build binds for no module that compiles a file. A call that passes something from one is not compiled in this build and binds nothing: warp's CRC folding, whose x86 kernels are modules only an x86 build has, is decided on ARM.
- A003 follows an owner moved into a local aggregate (a field's value of the struct literal that declares it, the owner named nowhere after) as that local, discharged by giving it to the caller; reads `@field(owner, name)` as a member use; and counts a `return` of a value of an error set (a call that maps one) as an error exit an `errdefer` covers. A call that gives a type aegis declares and the contract does not list (a guard's `Handoff`) owes nothing. clearance's token, registration and fetch sites and reactor's futex park are decided this way.
- `Budget.Reservation.consume()` (aegis 0.1.13) discharges a reservation in A003.
- A library member's path can name a type a type function declares (`Budget.Reservation`), and a type function that returns another's call (`Owned` returning `Owner(...)`) makes that one's container.

### Changed

- aegis 0.1.13, from 0.1.6: glint's own typed ids are unchanged; its tests read the aegis that publishes `Handoff` and `Reservation.consume`.

### Fixed

- The result of a call declared `E!T`, `?T` or `*T`, where `T` is a container, is a value of `T` inside the wrapper, not the type `T`: a copy of a `Shared` handle `create` returned was not seen as an owner.
- A001 left `x.name()` undecided when `x` did not resolve and `name` was a backing field's; a call needs a function, which no backing field of that name holds.

## [0.2.13] - 2026-10-17

### Added

- A003 follows an owner through loops: a `while` or `for` loop's body must bring the owner back to its start (its end and each `continue`) in the state it entered in, and the loop goes on in the state its ways out agree on (each `break`, its condition failing, its `else`); a loop that never ends otherwise (`while (true)`) ends the path, as a release a body defers runs at the end of each pass. A guard released and acquired again around a wait, and one returned from inside a loop, are decided this way (reactor's lanes and spare threads); ways out in different states, and a jump to an outer loop of the walk, stay undecided.
- A003 reads an owner returned held (`return held`) as its caller's to release, and the caller's local as an acquisition: a call to a function of the program's own whose result is an owner (not a pointer to one) is checked as `acquire` and `init` are.
- The aegis rules decide receivers through std's lists and what is built like them: a type function whose checks return it called again (`Aligned(T, null)`) still makes the container it ends by returning, a constant it declares (a list's `Slice`) is read with the call's arguments, through an `if` or `switch` on them, and a parameter it passes on changed is left unbound. `null` and the booleans are values no aegis type is, a branch that is `null` makes an `if` or `switch` optional, and one that never completes (`return`, `break`, `continue`, `@panic`, `@trap`) is left out. A labeled block is what its `break`s give, and a call through a function pointer field is what the pointer's function type returns. parley's six undecided sites are decided this way, as are about a third of its unresolved candidates.
- A002 finds a copy of an owner that resolves to one by value wherever it comes from (a labeled block that breaks with one), not only one written as a constructor's or an acquisition's result.

### Fixed

- A003 read an acquisition into a released guard (`held = b.acquireUncancelable(io)`) as one only when the operation was named `acquire`; every guard acquisition counts now.
- A003 decides an `if` whatever the owner's state, its branches walked as the block's own: a second release in a branch after a deferred one is found, where it was left undecided.

## [0.2.12] - 2026-10-17

### Added

- A003 reads a guard's `handOff()` (aegis's `Guarded(T).Guard.handOff`, kept in a local or assigned) as a declared transfer: the release passes to the code the hand-off is given, so the acquiring function is decided without following it there, as a release through a callback's erased context stayed undecided (reactor's futex park). A cleanup after the hand-off, a hand-off after cleanup, and a hand-off discarded with `_ =` are found.
- aegis's `Once`, `Lazy` and `Confined` join the contract: their publication state, election lock, waiters and value, and a `Confined`'s value and checked owner, are A001's to keep behind their operations, and a copy of one its constructor made is A002's.

### Fixed

- A001 left a field access undecided whenever its receiver did not resolve and its name was a backing field's of some aegis type: 0.2.11's new names (`state`, `admitted`) left 25 of reactor's sites undecided (`o.state.storage` on a generic operation). A candidate is now decided not aegis's when, for every published type with a backing field of that name, the program reads a member of it the field's declared type lacks, or the receiver is a variable whose literal initializer names a field the type lacks.
- A001 likewise decides `x.name` is not a backing field whose declared type is a struct when the program uses it as a truth value (an `if` or `while` condition, `and`, `or`, `!`), compares it or does arithmetic with it: no struct takes those. `changed` joining the backing names (a `Once`'s condition) would otherwise have left parallax's `span.changed` reads undecided.

## [0.2.11] - 2026-10-17

### Added

- The aegis pack knows every guarded owner: `BlockingGuarded`, `RwGuarded` and `SpinRwGuarded`, their guards (`Guard`, `ReadGuard`, `WriteGuard`) and every way one is acquired, blocking or spinning, cancelable or not, tried, a reader's or a writer's. Their backing state (`data`, `lock`, `mutex`, `state`, `admitted`) and a guard's `owner` are A001's; a guard is A003's to release.
- aegis's `Condition` joins the contract: a guard whose address goes to its `wait` or `waitUncancelable`, which hold it again on every return, is lent, not handed off (A003).
- A003 follows a guard lent to a function of the program's own: when every path of the function hands it back held (each release followed by an acquisition into it, never released at a return, never released by a `defer`, lent on only to calls that do the same), the call is a loan, and the guard stays the caller's to release. An acquisition whose failure is caught (`x.acquire(io) catch return`) is checked as one by `try` is, and a guard read through its members in an `if`'s condition is decided as it is elsewhere. uplink's six undecided sites are decided this way.
- A001 reads an array literal with its element type named (`[_]T{ ... }`) as an array of `T`, so a `for` capture over one is decided.

## [0.2.10] - 2026-10-15

### Added

- The aegis rules decide receivers inside generics. An `anytype` or `type` parameter is the union of what the project's own calls pass, when every use of its function is a call and no consumer can call it by name (its container is not reached through public declarations from a module root). A generic call's result is read with its parameters bound to the call's arguments: a type function returning an expression, a result type written in terms of its parameters, a container it makes (whose fields, now as its methods, read the call's arguments). `@TypeOf` gives a value's type and `@typeInfo` a type's pointer, optional, array and error-union parts and a function's return and parameter types, so `Future(@typeInfo(@TypeOf(f)).@"fn".return_type.?)` and an operation type reflected from a sink's `complete` resolve. A member of a compile-time choice of types leaves out the choices without members (`void`): a build where the access does not compile. Five of reactor's eight undecided A001-A003 sites are decided this way (`Monitor.look`, readiness's `Poller`, `afd.setOption`, a test's `io.concurrent` future, Iocp's operation type with a typed local).

## [0.2.9] - 2026-10-15

### Changed

- Z026, an empty `catch` without a written reason, is a correctness rule (its group `correctness`, where it was `family_policy`): a discarded error is a result nobody read. It stays out of the generic default selection; preflight's default policy gates it. glint gates it in its own lint.

## [0.2.8] - 2026-10-14

### Changed

- A002 decides more copies of plain data: a `@Vector` of plain lanes, the payload `orelse` or `catch` gives of plain data, an `if` expression whose branches are plain, and a labeled block whose every `break` gives plain data. warp's three undecided sites are decided; a labeled block that gives an owner stays undecided, never plain.

## [0.2.7] - 2026-10-14

### Changed

- The aegis rules decide a receiver reached through an array: an element of an array, a pointer to one, a slice or a many-item pointer (`events[1].?.data`), a slice of an array (`segments[0..n].*` is an array of its elements), a `for` over an array value, and `[N]T` as a type. A generic function's result written around its `comptime T: type` parameter (`*T`, `?T`, `[]T`, `[N]T`, `E!*T`) is that result with the call's argument, and a method called on a value counts the value as its first parameter, so `gpa.create(T)` returns `*T`. Literals joined with `++` are plain data, for A002 and as a receiver. On uplink's sources the seven A001 and A002 sites 0.2.6 left undecided are decided.

## [0.2.6] - 2026-10-14

### Changed

- The aegis rules decide a receiver by the type it resolves to, where they left it undecided: the payloads `if`, `while`, `switch` prongs and `for` bind, locals initialised from fields and calls, `!T` results, `catch`, `orelse`, `.?` and grouped expressions, a `switch` or `if` choosing between types (a platform's choice of struct, a `@compileError` branch left out), a function returning its `comptime T: type` parameter, a method of a container a type function made (its parameters read as that call's arguments), a slice's `len` and `ptr`, C's integer types, and numbers from operators no aegis type takes. A resolved type that is not aegis is no candidate; a type nested in a published one, such as a guard, stays undecided. On reactor's sources the undecided sites fall from 81 to 8.
- A002 leaves out a copy of a pointer or an optional pointer, whatever it points at: an alias, which the rule already excluded by declared type.
- A003 follows a release through the branches of an `if` (a release before a `return`, a fallthrough that releases later), a `defer` of the release followed by any statements but another release or a transfer, and a loop's own `break` and `continue`, where it stopped at the first statement after the acquisition.

## [0.2.5] - 2026-10-13

### Changed

- Pins aegis 0.1.6.

## [0.2.4] - 2026-10-13

### Fixed

- A002 decides a copy of plain data instead of leaving it undecided: a copy declared with a primitive type (`usize`, `?bool`, `type`) or an array, slice, pointer, optional or error union of one, or whose source is declared so, is a literal, or is the result of a function declared to return one, copies no owner. Gated, such a copy made the run incomplete, so a package that copies plain data in code that also uses aegis could not gate A002.

## [0.2.3] - 2026-10-12

### Changed

- The tests take shakedown as bay gives it, with no `.aegis = .consumer` or `useAegis` binding: bay gives a graph one aegis, so shakedown's is this package's.

## [0.2.2] - 2026-10-12

### Changed

- Pins preflight 0.3.4 and shakedown 0.2.5.

## [0.2.1] - 2026-10-12

### Added

- `glint.version`: the version of glint, as its manifest names it.

### Fixed

- SARIF names the version of glint that wrote it, as its manifest gives it; it named 0.1.0 whatever the version.

## [0.2.0] - 2026-10-11

### Breaking

- glint is developed with [bay](https://github.com/pedronaugusto/bay): preflight and shakedown are dev dependencies, and the tests, checks and benchmarks are the development build's (`bay test`, `bay bench`). What a project that depends on glint builds is unchanged: the `glint` module, the `glint` program, `addLinter` and `addLint`.
- One module: the `glint_token` and `glint_cli` build modules are gone. The token facts are `glint.token` (was `glint.Token` and `@import("glint_token")`) and the CLI driver is `glint.cli` (was `@import("glint_cli")`); `addLinter` imports only `glint`. The executable is unchanged.
- Removed `AegisPack.pinned` and `RuleContext.sourceDigest`. The aegis pack recognizes aegis under the module name `aegis`; a caller that mapped aegis's files under other names maps the root as `aegis`.
- Removed 20 unsupported or overlapping policy IDs and `Config.compatibility()` / `--compatibility`. Select reviewed rules explicitly, or all of them with `Config.reviewed()` / `--reviewed`; numeric selections and suppressions reject a removed ID.
- Each rule belongs to one group, correctness, zig_style or family_policy, which its diagnostics name; file, node and token IDs are distinct aegis-backed types. JSON, SARIF and completion formats keep their versions.

### Added

- A project model on std's AST, AstGen and ZIR, with lexical scopes and references, and partial semantic coverage reported as such.
- 21 reviewed rules in three groups. The generic defaults are Z003 and Z013; Z012 and Z026 are family reports with site reasons, and P001–P006 report casts, disabled runtime safety, function length, `unreachable`, debug printing and disallowed calls, each with a written reason where the site needs one. D001 reports dead private declarations and withholds a project it cannot fully resolve.
- The `glint` program: text, JSON and SARIF output, one-site suppressions with a reason, and a versioned completion receipt tied to the invocation, its exit class and its exact output.
- The compiled-rule API with per-source levels and options, `addLinter` for a project's own linter, and `addLint` to run it in a build with its inputs declared.
- `glint.token`: standard-tokenizer facts, one token at a time, with optional policy observation in the same pass; semantic work is requested separately.
- The aegis pack: A001–A005 check operations on aegis types, report-only unless a caller adopts them as gates, with categorized, referenced reasons for site exceptions. `Library(Role)`, `RuleContext.role`, `RuleContext.inLibrary` and `RuleContext.drift` let a pack find a library through the module a program imports it by and the names it publishes, so the pack recognizes aegis at any revision that keeps its public names.
- A frozen Zig projection shared with architecture tools.

### Changed

- Z024 reports past 100 bytes as readability, not a line-length gate, and its split-assertion suggestions keep evaluation effects and stay advisory.
- Pins aegis 0.1.0.

### Fixed

- The aegis scalar gate decides a receiver whose type the program reaches through a module import or another file's alias (`lib.Length`, `cellmod.Index`), through a method of a type a type function returns (`link.index()` declared `?Index`), through the payload of `if (x) |name|` and `while (x) |name|`, and through `orelse`, `catch`, `.?` and `try`. They were undecided, which made a gating run incomplete.
- A published member that does not resolve in a module a file imports is reported as coverage, so a renamed or dropped aegis declaration makes a gate incomplete instead of quiet.
- A type function whose body is one `return` of its container after comptime checks resolves to that container, so `Secret(u32)` and `Bytes(usize)` are recognized through fields and parameters.
- A002 no longer asks about `undefined`, `true`, `false` and `null` initializers, which are values, not owners.
- Lowering of a cut UTF-8 character, of optionals, and of named-test, declaration-literal and reflection references; builtin test contexts are the real ones.
- A rejected AstGen lowering no longer decodes partially initialized ZIR declaration payloads; the analysis stays incomplete.

[Unreleased]: https://github.com/pedronaugusto/glint/commits/main
