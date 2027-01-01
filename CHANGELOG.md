# Changelog

All notable changes are documented here, following Keep a Changelog 1.1.0.

## [Unreleased]

## [0.17.0] - 2027-01-01

### Breaking

- glint is on ensign 0.7: a program that uses it beside glint moves to it. Migration: pin ensign 0.7.0 in its manifest.

### Added

- Five styles, off in every profile until a package names them. Z070: a file's imports in order, packages first, then files, each by the alphabet within lines that follow one another; the fix writes them so, where no comment stands straight above them. Z071: a container's fields and tags by the alphabet, where their order means nothing. Z072: code left in a comment. Z073: a `TODO`, `FIXME`, `XXX` or `HACK` that names no issue. Z074: a public function whose error set is inferred.

### Changed

- Pins ensign 0.7.0; developed on preflight 0.28.1.

### Fixed

- A build script past a file's budget (256 brackets deep, or 1,024 tokens in the statements open at once) has no exported module read from it, and the run names it as it names any file past the budget.

## [0.16.0] - 2026-12-30

### Breaking

- A ban a package declares on what it replaces (aegis's A007, A008, A009, A011, A013 and A015) is reported in the profiles `core` and `standard`, where it was at gate: a program that uses one type of a package is not held to the rest of it. `{"id": "aegis", "level": "gate"}` in `rules` puts them back at gate, and `strict` has them there. A lint that failed on such a site passes until one of the two is there, and so does a release: `Policy.fails` failed one on any shipped ban at whatever level, and no longer does on these where the profile leaves them reported. A001, on the internals of aegis's own types, stays at gate.
- Such a ban, only reported, is one line in the text report: its number of sites and `--only ID`, which shows each. `--format line`, JSON and SARIF give each site as before. A site of it that glint does not resolve is counted (`Report.unread`) and no run error.
- Z069 (below) is at gate in the profile `strict`: a lint that passed fails at each such place its compiled roots hold. The answer is to read it in a statement before, or to write the literal's type.

### Added

- The name of a package that declares bans is an `id` in `rules` and sets the level of those on by default; one off by default is switched on by its own entry alone. A rule's own entry goes over its package's, in any order.
- `Policy.summed`: the declared bans that only report under `core` or `standard`, for what shows findings to a person.
- Z067, off until a package asks for it: a private function written `!T` that returns no error in any build, called in its file and used in no other way. Its callers' `try` and `catch` handle nothing.
- Z068, a style off in every profile, for a package that wants every case named: an `else` in a `switch` over an enum the package declares, where a tag added later takes that prong and the compiler says nothing. The finding names the tags the `else` covers. Most `else` are meant, so it reports many that are right as they stand.
- Z069, reported in the profile `standard` and at gate in `strict`: an assignment whose untyped literal reads the place it is assigned to after changing it. Zig builds `.{ ... }` in place: an optional, an error union or a tagged union is marked before the first field is worked out, and each field is in place before the next, so `e.o = .{ .n = if (e.o) |p| p.n + 1 else 0 }` never takes the `else` and `p.* = .{ .x = p.y, .y = p.x }` leaves both the same. A read by a function the literal calls is found too.

### Changed

- Pins sweep 0.6.1.

## [0.15.0] - 2026-12-29

### Breaking

- P014, standard output or error written through a positional writer, is at gate in the profiles `standard` and `strict`, where it was off until a package named it. `File.writer` writes from byte 0, so with the output in a file (`>> file`, or one file for several programs) it writes over what is there. A lint that passed fails at each such place its compiled roots hold; the answer is `writerStreaming`.
- Six more rules are at gate in `standard` and `strict`, where they were off until a package named them: a function that recurses before anything can stop it (Z044), a comparison with NaN (Z049), a constant left `undefined` and then read (Z052), an `errdefer` in a function that cannot return an error (Z053), a file opened write-only and then read (Z058), and a directory opened without `.iterate` and then iterated (Z059). A lint that passed fails at each such place. Each is a mistake on every system it is reported for; a place meant so takes a suppression with its reason.

### Added

- `RuleContext.system`: the system whose types a rule reads now, null where the roots name none.
- `Policy.State` and `Policy.Setting` are public names, of the types of `Policy`'s private field.

### Changed

- Z026's message names the comment that answers a site, `// glint-ignore: Z026 -- reason`: a plain comment there does not.
- Z058 reports reads alone, which a handle without read access refuses on every system. `stat` through one is no longer a finding: Windows alone refuses it, and an `Io` of the program's own (a simulated disk) may answer it.
- Z058 and Z059 say nothing of a use the code expects to fail, as a test that the handle refuses it does: it, or a use of the reader or iterator it makes, in an argument of `std.testing.expectError` or in a statement that names the error (`error.AccessDenied`; for a directory `error.Unexpected` too), or `error.NotOpenForReading` named in the function that reads the file.
- Z059 reports a directory opened without `.iterate` and then iterated on the systems that refuse it: Linux and FreeBSD, and Windows for the four calls that read. Code compiled for macOS alone, which reads such a directory, has no finding, in a branch of a function the other systems share neither (`if (builtin.os.tag == .macos)`).
- Z056 says nothing of an `if` whose value is used (`return if (done) {} else error.Late`): `{}` is the value there, no body left empty.
- P013 does not count the parameters of an `extern` function, which its library sets.
- Development on preflight 0.27.1, whose lint reads types from the code of Windows and macOS too.
- Pins aegis 0.7.0, airlock 0.11.0, ensign 0.6.0 and sweep 0.6.0.

## [0.14.0] - 2026-12-27

### Breaking

- `--format text` shows under each finding its line of source, the place marked. What reads the report a line at a time asks for `--format line`, which is the form `text` had, byte for byte. In the library `Report.Format` has `line`: a `switch` that names every format names one more.
- Without `--config`, glint reads the `glint.json` and the `build.zig.zon` of the package the first path given is in, where it read the `build.zig.zon` of the directory it ran in and no `glint.json`. A run on files that passed may now fail: a rule the package holds at gate fails it, a `glint.json` or a manifest that cannot be read ends it, and what the package turns off is no longer reported. `--config FILE` still names another, `--reviewed` reads none, and `--only` takes the package's options and none of its levels. A `lint` step made with `addLint` and no `config` is such a run.
- `binding.Unknown` has `unseen`: a `switch` that names every one names one more.

### Added

- The text report is coloured on a terminal, unless `NO_COLOR` is set. A linter of your own asks for it with `cli.colours` and `cli.Options.colour`, and a program that writes a report itself with `Report.writeText`.
- `--explain ID` says what a rule claims, what it reads and what it leaves, with its level in the run and under each profile. The text is the rule's row of docs/design.md, not a second copy. `--rules` lists every rule with its level, its kind and one line. Both take the run's options, check nothing and exit 0; with files, they know the rules packages declare too.
- `glint .` checks a package: the files its lint checks, by its `glint.json` and `build.zig.zon`, with no other option. `glint src/net` checks those below a directory. What only the build could give, the modules it maps, the rules those declare and the types, is said on standard error after the report, and in JSON (`not_seen`) and SARIF (`notSeen`); a package that lost nothing by it has nothing said. The modules the package exports are read from its `build.zig` where that writes `b.addModule("x", .{ .root_source_file = b.path("src/x.zig") })`.
- Four rules, off until a package asks for them, whose every finding has its fix: `x catch |e| return e` for `try x` (Z062), `return try f()` for `return f()` (Z063), a bool compared with `true` or `false` (Z064), and `@as` of the type its place already has (Z065). Each reports only where the program is certainly the same after the fix.
- Known findings, for a package that takes glint up with findings in it: `"known": "glint-known.json"` in glint.json names a file of them, which `--write-known` makes once. What it holds fails nothing, at a release neither, and the report's last line counts it by rule (`known` in JSON and SARIF). The file only shrinks: a finding that is gone makes the run incomplete until it leaves the file, which `--fix` does, and a new one is added by hand alone. `Known`, `Policy.known`, `Runner.Options.known` and `Report.known` are the same for a gate.
- `PackageFiles`: the files of a package's lint, found on disk, for a gate that checks the same ones. `Project.Input.unseen` and `Report.not_seen`: a module a caller cannot map, and what a run was not given. `Policy.undeclared`: the rules a configuration names that nothing declares.
- std is found without `--zig-lib-path`: where `ZIG_LIB_DIR` says, or beside the `zig` on the path. `cli.Options.environ` gives a caller of `cli.execute` the same.
- `Policy.Profile.level`: where a profile holds a rule. `Policy.Options.packages_read`: `resolve` for a caller that read no package.

### Changed

- The naming rules (Z001, Z005, Z006, Z009, Z014, Z031, Z032) and Z024 each say what they find in `bug_class` (JSON) and `bugClass` (SARIF), where all eight said one line.

### Fixed

- A function's inferred error set that the compilation left as `anyerror`, before it had settled it, is no longer read as an `anyerror` the source wrote: the type reader gives it by its function's name (`error_set`), as which errors it holds is not known. No rule reported by it.
- On Windows a SARIF report's `uri` has `/` between a path's parts, where a file named with `\` had `%5C` there, and is a `file:` URI for a path from a drive. A package or a `--root` that is a drive's own directory holds the files below it.
- The 0.11.0 section says aegis declares the layouts of vocabulary version 3 in its `lint_rules`. It declares none.

## [0.13.0] - 2026-12-27

### Breaking

- `Compiled.Dwarf.Error` has `NotX86_64`, and so have `Compiled.Dwarf.parse`, `Compiled.Dwarf.rows` and `Compiled.Dwarf.readBytesForTests`: a `switch` over it that names every error names one more.

### Added

- `addCompiledRoots` compiles a root for x86_64 on any system, where it refused all but Linux: configure with `-Dtarget=x86_64-windows -Dofmt=elf`, and give `--compiled` each system's roots in one run. A root in another object format fails the step, which says so.
- `--compiled SYSTEM=BINARY` (`windows=zig-out/...`), and `Compiled.system` for a program that runs glint itself, name the system a root was compiled for. Each system is then judged with its own roots alone, and a finding that does not hold on every one says where it does: `(on windows)` in text, `systems` in JSON and SARIF, `Report.Diagnostic.systems` in the library. Its fix stays only where every other system leaves the site out of its roots or gives it the same fix. A site is not reached where no system's roots hold it. Every root names its system or none does. The command line holds one system's roots in memory at a time, and the order they are given in changes nothing.
- `Runner`: a run in three parts (`begin`, `judge` for each system of `inOrder`, `finish`), for a program that runs glint itself and would hold one system's roots in memory at a time. `run` holds all it is given.

### Fixed

- A struct, union or enum written as a branch of a choice (`const Saved = if (windows) struct { ... } else struct { ... };`, or a `switch`'s prongs) has its compiled type: the branch is the one its fields, the primitives they are written with, its declarations and their lines leave. Such a site was left undecided. Where two branches may be it, or a builtin makes one, it still is.
- A container a field or a result writes in place in such a branch, or in a type function's container, has its compiled type too.
- A member read that the holder's compiled type lacks (`saved.mode` under `if (is_windows)`, where Linux's `Saved` has no `mode`) is not reached: the roots compiled, so the code is in a branch they leave out. It was a site glint could not read, and the run was incomplete.
- `addCompiledRoots` compiles a module's Zig alone: what it links (C, assembly, resources, static, shared and system libraries, frameworks) and its include paths stay out of the root. They hold no Zig type, and what Zig makes of C for Windows or macOS, or of a library for Windows, is of that system's own object format, which failed the root as `not an ELF file`.
- Whether a compiled root holds a site is found by a search of its file's declarations, not a walk over them all: a run whose types reach a large file of std's (`std.c`, with Windows's or macOS's roots) spent over a second there.
- `--compiled` refuses an ELF built for another machine than x86_64 (`NotX86_64`), and says how to build one it reads. An arm64 object was read with the offsets between its sections left at zero, so its types were wrong without a word.

## [0.12.0] - 2026-12-26

### Breaking

- `RuleContext.comptimeValue`, which a project's own rule calls, answers a `RuleContext.ComptimeValue`, where it answered an optional value: `value` holds the value, `open` is a site the source fixes no value at, and `not_reached` is code no compiled root holds, with what the source writes there. Null meant either of the last two, so a rule passed unreached code without counting it: `switch` on the answer, and give a `not_reached` site the rule looks for to `undecidedAt` or `unknownAt`.

### Fixed

- Wrong reports, each gone:
  - Z011 no longer takes a comment that begins with "deprecated" and describes something else (`/// Deprecated names a file still spells.`) for a deprecation: a word follows that says why, since when or what instead.
  - Z035 no longer calls `x = parent[x]; parent[x] = x;` or `node = node.next; node.next = node;` a swap without a temporary: the first store moves the place the second writes.
  - Z036 leaves two bodies that read where they are written (`@src()`, `@returnAddress()`) alone.
  - Z037 leaves a product by a `u0`, a `u1` or a constant 0 or 1, which cannot overflow.
  - Z037, Z038 and Z051 report nothing in a function the program calls only as it compiles (`const table = build();`), as P009 already did not: its frame is in no stack, and Zig refuses its overflow.
  - Z046 leaves a camelCase field whose type is a function behind a constant's name (`onEvent: Callback`), and calls one whose type it does not know undecided.
  - Z052 leaves a constant of a type that holds no byte (`const context: Context = undefined;` of a struct with no fields), and calls one of a type parameter's undecided.
  - Z053 no longer takes the `errdefer` of a test for one of the function around it.
  - Z057 leaves a call whose function takes the place by a pointer to a constant, which writes nothing there.
- A rule a package declares for a replaced type (aegis's A008) no longer counts an operand of a comparison of types it cannot read (`K.SecretKey != T` of a type parameter `K`): Zig compares a type only with a type, so no value is held there.
- A run over a large package with nothing compiled ends: what else a declaration is called is read once a run, not again at each call that does not resolve. relic's 582 files take 2 minutes, where the run had not ended after 25.
- A site in code no compiled root holds is counted not reached where its rule reads a constant first, as the README says of every rule: Z039's comparison with `0`, and Z060's descriptor whose number another file names, were passed without a word. Without compiled roots, Z039 counts a value whose type is written by another name (`x: Word`) too.

## [0.11.1] - 2026-12-26

### Added

- `glint --man` writes the manual page, and `glint --completions SHELL` the completion script for bash, zsh, fish or PowerShell, each from the command line's own declaration. Neither checks a file; `cli.Arguments` has both as `man` and `completions`.

### Fixed

- glint builds for 32-bit x86 (`x86-linux-musl`), the module and the command line, and its test suite runs there: a project's snapshot number was counted in 64 bits at once, which that processor's baseline cannot do. A process there makes at most 4,294,967,295 projects, and the next is `SnapshotLimit`.
- A `build.zig.zon` whose name holds an invalid escape (`.name = "\ld"`), which Zig refuses, or that gives its name or its fingerprint twice, ends the run and says where. The command line and `Policy.read` read its paths alone and passed it, where `Package.read` refused it.

## [0.11.0] - 2026-12-25

### Breaking

- A seam's `file` and a test input's `path` are sweep's patterns, in git's syntax, matched against the whole path from the configuration's directory. `[` opens a class and `\` escapes, each a character as any other before; a `**` that is no part of its own (`src/a**`) stays within one part, where it was any run of characters. A pattern sweep refuses (`src/[ab`) ends the run, which names it and the byte; `run` returns `InvalidPattern` or `PatternTooLong`, and a `switch` that names every error of `packageRules` or `packageClash` names the two as well.
- `Config.seamOf` and `Config.testInput` are gone: a run compiles the patterns once and matches each file by them.
- `glint.token` is gone. What a file imports is `Project.importsOf`; imports read from the tokens alone, before a project is made, are gantry's.
- P015 and P016 (`Rule.P015`, `Rule.P016`) are gone, and with them the last package glint knew by name. A package that has an answer to those layouts declares them in its `lint_rules` (`.reads = .layouts`), as aegis does; a `glint.json` that names either is refused until the line is dropped or names the package's rule.
- glint requires Zig 0.17.1, as sweep does.
- `glint.cli.configure`, `cli.Configuration`, `cli.Configured` and `cli.ConfigureError` are gone: read a `glint.json` with `Policy.read`.
- A configuration with no `profile`, and a run with none, starts from `standard`, which sets `strict_suppressions` and `metrics` too; write `"profile": "core"` for the old start.
- Exit status 1 means a finding at `gate`. A finding only reported exits 0, and the text report ends its line with `(report)`. `--only` selects at gate, `--reviewed` at report; write `--only ID --report ID` for a rule that runs alone and fails nothing. A run's record says `clean` where nothing is at gate, whatever its `findings` count, and `glint.addLint` passes on exit 0 alone.
- The command line holds each file to what its path says: P007, P008, P009 and the rules packages declare to what the `build.zig.zon` beside the configuration (or in the working directory) ships, P003 to `sources`. With no manifest every file is held to them, and the run says so; a manifest Zig would refuse ends it. A rule `--only`, `--report` or `--gate` names holds in every file given.
- A `function_exceptions` entry needs `path`, the file its function is in.
- A configuration glint refuses is `error.InvalidConfiguration` from `cli.execute` and `cli.executeArgs`, with each reason written, where it was `UnknownProfile`, `UnknownRule` or the JSON parser's error. `cli.ExecuteError` no longer names `UnknownProfile` or the errors only that parser had, and names `InvalidPattern`, `PatternTooLong` and what `Fix.write` fails with.
- The command line refuses a `function_exceptions` entry whose `path` is no file: a path mistyped, or left behind by a rename, held nothing and nobody was told. `Policy.exceptions` gives the entries (`Policy.Exception`) to any other caller.
- `--reviewed` beside `--config` is refused, where it did nothing: the configuration says its own profile.
- `cli.ExecuteError` has no `InvalidLiteral`: an `@import` whose string does not decode is its file's own error, in the report with its place, where it ended the run and named no file.
- `Rule.group` and `Rule.purpose` answer null for an id that is no rule of glint's own, where they answered the Zig style's: a package's or a project's rule has both in its `Definition`.

### Added

- `Policy`: a package's lint read from its `glint.json` and its `build.zig.zon`, for the command line, a gate and an editor alike: what is linted (`selects`, `roots`), what a file is (`kind`, `ships`), what each is held to (`config`, `forFile`), whether a finding fails (`fails`), and what the policy holds below a profile (`below`). `Policy.Diagnostics` says what is wrong and where; `error.InvalidConfiguration` always comes with a refusal in it.
- The profiles `standard` and `strict`. `standard` gates Z003, Z011, Z013, Z026, Z034, P005 and P006 and each ban a package declares, and reports the style, dead code, P003, P007, P008 and P009; `strict` gates those last three too.
- `glint.json`'s keys `sources`, `paths`, `test_support` and `vendored`. A vendored file that is its upstream's copy fails nothing, and `--fix` leaves it.
- `addCompiledRoots` in glint's build.zig: declares the step `compiled-roots`, which compiles a package's test and program roots as the objects `--compiled` reads types from. `Compiled.step_name` and `Compiled.directory` name the step and where its files are.
- `lint_rules` vocabulary version 3: `.layouts`, a layout of data a package has an answer for, under a hygiene rule it declares with `.reads = .layouts`. The layouts are `.freed_each` (a teardown that frees each element, or each key, on its own), `.keyed_by` (a std hash map keyed by one of `.keys`) and `.issued_keys` (one keyed by ids its owner issues), each site reported in the entry's `.why`. Version 2 is read as before.
- `Package.read`: the name, the fingerprint and the paths a `build.zig.zon` gives. It is read as Zig reads one: a field glint has no use for is parsed and held to nothing more, whatever number it holds.
- `Project.Input.path`: where an input is, with no link or `..` on the way, which seams and test inputs are matched against (`Project.Input.place`). The command line gives it; a host whose names are plain paths need not.
- `Fix.write`: puts a fixed file in place of the one the run read, whole, or leaves it where it changed since: what `--fix` does, for a host that makes the fixes itself.

### Changed

- Pins aegis 0.6.0, ensign 0.5.0, sweep 0.5.0 and airlock 0.9.0.
- `--fix` syncs the file it writes and its directory before it counts the fix, by airlock, a new dependency: a machine that stops during a fix leaves the file as it was or as fixed.

### Fixed

- A file whose statements nest with no bracket left open is refused before std's parser runs out of stack on it: the budget (1,024 tokens) started again at every bracket, so operators before each of 128 parentheses, a long `[][]T`, `a()()()` or chain of `else if` passed it, and any closing bracket closed any open one. It counts the tokens of all statements open at once, a closed bracket as one, and what stood within the old budget and does not nest so is read as before.
- A slice's `len` and `ptr`, and an array's `len`, are the language's, whatever the element declares: `items.len` of a `[]S` whose `S` has a deprecated `len` was Z011's, and the same of a banned member was the ban's. `Typed.containersOf` answers no container for a slice, a many-item pointer or an array, and `Typed.definition` answers `.none` for such a member.
- A ban on a governed type's fields (`.reads = .governed`, aegis's A001) reads every function of std's that takes a format: a governed value given to `std.mem.print`, `Allocator.print`, `ArrayList.print`, `std.debug.panic`, `std.process.fatal`, `Progress.Node.startFmt`, a build script's `b.fmt` or their like was passed without a word, and `--fix` of Z011 turned a reported `std.fmt.allocPrint` into one of them. zon's `Serializer` is read whole, and a print through a private function's `comptime` format is read by its callers' formats where an allocator or a buffer comes before it.
- Z011's fix of a call to a forward keeps what the call computed: an argument goes where its parameter's type is taken, or is converted to it (`old(@truncate(v))` of an `old(n: u8)` that calls `fresh(n: u32)` becomes `fresh(@as(u8, @truncate(v)))`, where it lost the cut to a byte), and a call whose replacement returns another type is left as written. So is one whose body evaluates an argument with effects on some of its ways only (`fresh(x orelse y)`), and `old(x) orelse y` keeps its `orelse` where the replacement's payload is optional itself.
- A ban counts a call on a receiver whose type is not known where the call gives the banned method a value of a primitive type (`db.file().setSync(true)`, a `u32` parameter): the value was read as the type itself, which that parameter does not take, and the site vanished from the report. `RuleContext.accepts` answers so for a project's rule too.
- P007 reports arithmetic on, an index into and a slice of the `ptr` of a pointer to an array (`(&buffer).ptr + i`, `buffer[0..8].ptr[i]`): it is a many-item pointer, as a slice's is, and was counted outside.
- A slice with a sentinel (`[:0]const u8`) has its type: a local, a parameter, a field or a result of one had none, so P007 reported no `z.ptr[i]` and no hygiene rule read it.
- Z043 reads a `break` out of a loop's own labeled body (`for (s) |b| blk: { if (b == 0) break :blk; return b; }`) as the start of its next pass, which it is.
- A suppression that names two rules and meets a second site of each on its line hides neither rule's first: the second rule's was left out of the report and counted as suppressed.
- `Report` holds its own copy of a seam's place, reason and rule names and of a test input's pattern: a library caller that freed its `Policy` before it wrote the report read freed memory.
- A library run that takes its packages' default rules (`Config.package_defaults`) reports a seam of such a rule stale where it held no site: it read the caller's configuration, which names no such rule, and never did.
- An `@import` no mapping names is nothing wherever it is written under an `if`, a `switch` or an `orelse`: bound to a name in the branch (`if (windows) { const w = @import("w"); ... }`) it ended the run.
- Z011's fix of a deprecated alias names no declaration private to another file (it takes the public one the doc comment names, where that is the same function or container), and leaves an alias that writes a type of its own (`pub const max: u8 = limit;`), whose target has another.
- `glint.addLint`'s gate shows what a linter that crashed or left no record wrote to standard error, and names its own failure: the build step failed with status 2 and no word. It exits 2, never a finding's 1, also where it has no standard error to say so on.
- `--fix` writes an import two findings need once, also where another package's falls between them, and removes an import with its doc comment, which was left to document the next declaration or to break the file.
- Z057 is silent on `s.len += f(s)` of a slice held by name: the call has a copy of the slice and cannot write the name's `len`.
- P008 leaves the fields of a union: one of them is active, and none is stored beside another.
- A call through an unwrapped optional (`next.?()`) and assembly run code, as any call does: Z035, Z036 and Z044 reported two such calls as one value, or the call as nothing before a function's own.
- P007 leaves a conversion in a `comptime var`'s value, which runs only as the program compiles, as it leaves one in a `comptime` block.
- Z052 leaves the address of a field named `len`, as of any other field: it reads no byte of the constant.
- A file, a module's root, a directory or a configuration the command line names and glint cannot open is named with the reason, where the run ended with `FileNotFound` alone.
- `glint.follow` that runs out of memory leaves the root to be followed again and freed once: a copy it had freed stayed in the root.
- Z051 compares what the counter and the bound can hold, not their widths: a `u31` counter to an `i32` bound cannot overflow and was reported, an `i32` counter to a `u32` bound can and was not.
- Z055 reads the files on the public surface, as Z045 does: a `pub fn` of a file no public declaration leads to was reported.
- `.freed_each` reads the iterator a loop names by its declaration: another function's `it` from a `keyIterator` made this one's entries or values read as keys.
- A drop-in fix adds its import below the file's `//!` comment also where a license line or a blank one stands above it: it was written at the file's first byte, and the file no longer parsed.
- A seam and a test input hold a file given by an absolute path that goes through a link (`/tmp/pkg/src/uring.zig` on macOS) or holds `..`: it was matched as typed against the configuration's canonical directory, and never met it.
- A seam's and a test input's directory or pattern written `./dir` names what `dir` does, and a directory `.` the whole package, as every other path of a `glint.json`: it was taken and held nothing.
- A name reached through a pointer to its namespace (`const debug = &std.debug;`, then `debug.*.print` or `debug.print`) is the declaration it names: P005 said nothing of such a call, and a ban gave it no finding.
- P009 leaves the address of a part a local reaches through a pointer or a slice it holds (`&cursor.node.v`, `&gop.value_ptr.list`, `&table.items[0]`): it is no memory of the frame's, and only the local itself was asked whether it is a pointer.

## [0.10.1] - 2026-12-23

### Added

- `Project.Options.refused`: where `Project.init` writes which input's bytes the limits refuse (`SourceTooLarge`, `SourceTooComplex`), so a caller can name the file.
- `packageClash`: the rule id two of a project's packages declare and the files that declare it, where `packageRules` or a run refuses the project (`InvalidSelection`).

### Fixed

- A file with a multiline string of over 1,024 lines is read: the budget on an expression's length counts the string once, not its lines. A file that is over a budget (16 MiB, brackets 256 deep, 1,024 tokens in one expression) still stops the run, which now names it and says to split it.
- `--fix` (`Fix.apply`) makes each finding's fix whole or not at all: of two fixes that overlap (Z034's parentheses inside the comparison Z040 rewrites) the first in the file is made, and the other by the next run. `Changed.sites` counts the fixes made.
- `--fix` ends the line of a multiline string before what it writes after it: Z011's move of a call's arguments, Z034's closing parenthesis, Z040's two arguments, a `.drop_in` answer's message and Z003's `@splat` wrote it on the string's own line, where it became part of the string and the file no longer parsed.
- Z003 takes a pointer to a pointer written after a type's bracket or a prototype's parenthesis (`[]**T`, `fn f() **T`) for what it is in a file with any other parse error, not for array repetition; `Dropped.repair` no longer lists it in `left`.
- Array repetition inside a repeated element (`[_][2]u8{[_]u8{0} ** 2} ** 3`) is rewritten whole, in one pass: `Dropped.repair` stopped on it.
- Z040's fix writes over the parentheses around the comparison: `expect((a == 2))` becomes `expectEqual(2, a)`.
- Z040 reports a comparison with `null` only where the other side is an optional whose payload `expectEqual` compares: beside a payload that holds a union with no tag, `expectEqual(null, x)` does not compile. The type is the compilation's, or a written `?T` of a primitive or a pointer; without either the site is counted not reached.
- Z026 reads an error handler that holds an `errdefer` (`catch { errdefer {} }`): it stopped the run.
- P009 is silent on a frame address stored and put back by a later statement every way out reaches (`current = &ctx; work(); current = previous;`), on an `@atomicStore` a `defer` or a later one undoes, on a store in the program's `main`, and in a function the program calls only at compile time (`const final = t; return &final;`, called by `pub const squares = table(16);`).
- Z039 is silent in generic code on a value whose type the caller chooses (`fn negative(comptime T: type, x: T) bool { return x < 0; }`), whatever instances a run compiled: a signed one needs the comparison.
- Z011 reads no deprecation in a doc comment's wrapped prose (`accepting the current and the` / `deprecated spelling of each flag`): the word opens the comment, a paragraph, or a sentence written with its capital.
- Z011's fix of a call to a forward moves no read across an argument with effects that may change it: `d.old(n, bump(&n))`, whose forward gives its arguments the other way round, is reported and left as written, as is a variable given to a forward whose body makes a call of its own.
- P012 reads a `const` that holds a member of a value (`const list = self.list; put(list, x);`) as no message, as it reads a parameter, and asks what a call is before it counts a message it cannot read: an ordinary call of two arguments was a run error.
- An enum literal is no reference to a declaration its scope spells alike (`const id = handle.raw(); if (kind == .id) return;`): A004 reported the literal as a use of the bare value, and Z052 as a read of the constant. `Model.Reference.declaration` is null for one, its `unknown` `literal_context`.
- `--format sarif` says what left a run incomplete: `properties` holds the malformed suppressions and `lint_rules` parts, the seams, `testInputs`, `outside`, `notReached` and the metrics asked for, as JSON does, and a run error or a stale suppression gives its file by name (`source`), where it gave an index nothing in the log explained (`file`).
- Z051 reads a counter of any width against a constant bound: one of 128 bits or more (`var i: u128`, `n: u256`), or of none (`i0`), stopped the run.
- Z037 and Z051 leave what the compiler computes, where it refuses the overflow itself: a product of `comptime` parameters, `comptime` variables or a container's constants (`pub const cells: u64 = rows * cols;` in a type function), and a counter in an `inline while`, under `comptime` or in a type function.
- `--fix` of an alias a `.drop_in` answers (`const assert = std.debug.assert;`) writes the calls made through the container that declares it too (`check.assert(ok)`, `Self.assert(ok)`), each with its message; where a member or a `@field` that may be the alias is no call it can write, it leaves the alias.
- A ban on a type held by value (`.held = .field`) counts a field whose type is another in each build, where a part's members do not read and no other part holds the type: it passed the field without a word.
- A program that holds two revisions of one package (its own aegis, and the one a dependency pins) is linted, not refused as `InvalidSelection`: an id both declare is one rule, with the name, kind, purpose and default of the revision nearest the linted files, counted in modules imported by name. A file is held to what the revisions it reaches declare, a site both name is one finding, and either's answer answers it. `RuleDefinition.Declared.also` lists the other revisions.
- A rule id two packages of the program declare is refused with the id and both files named: the command line said only `InvalidSelection`.
- A `**/` in a seam's or a test input's glob stands for whole parts of the path, none among them, so what follows it is matched from the start of a part: `src/**/c.zig` names `src/c.zig` and `src/net/c.zig`, never `src/sync.zig`. A `**` that is not a part of its own (`src/a**`) is any run of characters.
- `--fix` keeps every suppression of a file the rules did not read (one Zig's parser or lowering rejects, or whose lowering ran out of budget): only a rule that ran shows that a suppression of it suppresses nothing. A seam over such a file is not reported stale either.
- P007 reports a `@ptrCast` written around another pointer cast (`@ptrCast(@constCast(p))`, `@ptrCast(@alignCast(@volatileCast(p)))`) by its syntax, in a plain run as in a compiled one: the owner recovery it does not read is a cast of the `*anyopaque` itself, with at most an `@alignCast` between.
- P007 reads the owner recovery whose result is optional (`fn of(c: *Connection) ?*Process { ... return @ptrCast(@alignCast(c.context)); }`): `?*T` is a pointer to one item, as `*T` is. An optional slice or many-item pointer stays a finding.
- P007 reads the owner recovery in a type function's method in every instance the compilation makes of it: `const self: *Self = @ptrCast(@alignCast(ctx));` compiled for two types, or held by two compiled roots, is the recovery, and no finding.
- Typing a chain of method calls (`query.from(a).where(b).limit(c)`) reads each receiver once, so its cost grows with the chain's length.
- Z044 says nothing of a call of itself whose arguments may leave, branch or run code first (`return walk((node orelse return).next);`, `try drain(try r.advance());`): they are evaluated before the call is made.
- Z052 no longer reports a constant read only as the length of an array it holds (`const probe: sockaddr.un = undefined; ... probe.path.len`) or named only for its address (`p == &tombstone`, `none[0..]`): no byte of it is read. A `.len` is a read where its holder is a slice, or a struct with a field of that name.
- A call whose receiver does not resolve is weighed as Zig allows it: an enum literal naming a declaration of the struct a parameter takes (`x.configure(.default)`) is a value of it, so the site of a ban or of a `replaces` entry is counted, or a run error, as any other the run cannot read.
- A fix that spells a declaration through an import (Z011's, a `.drop_in` answer's) quotes each name that is no bare identifier: `@"my-lib".old` becomes `@"my-lib".sub.current`.
- Z035 and Z036 say nothing of an operand or a condition read through a pointer to volatile memory: `regs.status = regs.status` acknowledges a register's flags, and a register read twice may give two values. One read through a pointer whose type is not known (a field's, in a run without compiled roots) is counted not reached. A member of a type or of `@import("builtin")` is no memory, and is read as before.
- Reading what a type function returns costs what its source is long: each function, constant and holder a question reaches is read once, however many branches lead there. A function that calls itself in a branch (`.optional => |o| Node(o.child)`), or through another, gives each container once, and a member of its result is found where one container is all it gives.
- With compiled roots, `anyopaque`, `void` and `noreturn` are read, and what points to or holds one is typed: P007 knows the owner recovery from a `*anyopaque`, and reports a cast of one to a slice or a many-item pointer, where it counted each outside its language.
- With compiled roots, a type function's instance made with an error union (`Cell(anyerror!u32)`, `Queue(*const fn () anyerror!void)`) is typed as the instance it is, its members and methods with it: an error union is one by its own name, never by an argument's.
- `--fix` replaces a file whole or not at all: a write that fails (a full disk) leaves it as it was, its permissions kept. A file that changed since the run read it is left as it is, named, and the run ends as an input failure (exit 2).
- A compiled root whose DWARF states a line past every one an integer holds is read as any other: the entry that states it has no line, and a line program that reaches one gives no positions.
- The token reading counts an import whose name is used in a length or a bound before its sentinel (`[16 + extra:0]u8`), or as a literal right after a condition (`if (c) .small else .{}`), as used, never as dead.
- A primitive's name written bare (`void`, `u8`, `type`) is the language's, and quoted (`@"void"`) a declaration's: a declaration named `@"void"` counted as used by every `void` in its file, so D001 and Z013 passed an unused one, and a type written `void` was read as that declaration. `@"true"`, `@"null"` and `@"undefined"` are names as any other, and a quoted name nothing declares is `unresolved` in `Project.references`, no `primitive`.
- P008 takes a private container named by a quoted identifier (`const @"a-link" = struct { ... };`) for private: it reported its fields as if code outside the file reached them.
- `c_uchar` is no type of Zig's: a declaration of that name was read as an unsigned integer by the rules that read a written type (Z037, Z039, Z051 among them).

## [0.10.0] - 2026-12-21

### Breaking

- `Project.Source` holds the imports its file makes and those that reach it (`imports`, `importers`), and `Context` whether the configuration's `test_inputs` name its file (`test_input`): a caller that writes either by literal fills them; `Project.init` and the runner do.

### Added

- A compiled root may be a build Zig's incremental linker wrote (`-fincremental`, its new linker), so a host that holds one open lints from it without a build of its own: names and addresses by index, the space kept between units, line programs that name functions in place of files, and instances by what they specialize are read. That linker writes a declaration's line when it compiles it and not when only its line moves, so `glint.follow(&root, &project)` gives each line the project's sources have now, by name, before `glint.run`; `--compiled` does it itself. A root that does not follow the project it is asked of answers nothing, a declaration with two entries (one an update took out) is unknown, and a place the binary leaves open between two functions is given no line. A function nothing calls any more keeps what it was last compiled from, which the binary does not say. Zig's old linker (`-fno-new-linker`) writes malformed debug info for such a build: use the new one.
- **New rule:** Z060, hygiene: a descriptor duplicated onto a number the source fixes (std's `c.dup2`, `c.dup3`, their Linux and `Io.Threaded` forms, or the program's own `extern` of one), tests among what it reads. `dup2` closes what the process holds there: relic's `dup2(socket, 200)` closed a directory a kept test fixture held, and three other tests failed as "not a git repository". Silent on the standard streams, 0 to 2, and where the same function forks or execs.
- **New rule:** Z059, hygiene: a directory opened without `.iterate = true` (std's `Io.Dir.openDir`, `openDirAbsolute`, or `createDirPathOpen`'s `open_options`), then iterated, walked, or given new permissions or an owner, in the function that opened it or by the one function it hands it to. Linux and FreeBSD refuse it (an `O_PATH` handle), macOS does not, so a test there passes: preflight's api-docs walked one, and its release run failed. Migration: add `.iterate = true` to the open.
- Z011 rewrites a read of std's deprecated `std.debug.runtime_safety` to the module's own, `@import("builtin").optimize.runtimeSafety()`, by the file's name for `builtin` where it has one, and under `comptime` in a function's body, where the call would be a run-time one. std's is the root module's mode, so the two answer differently in a build of mixed modes: the fix is given only in a test, which runs in the root module, and where every other read of the file gates the module's own checks (an `if` that leaves nothing behind where it is off, with an assertion among what the reads gate). Any other read may ask what std does (whether `Allocator.free` fills what it frees): it is reported with what to write for a check of the module's own, and no fix.

### Changed

- A project's lint takes less time: a file's imports and importers (`Project.importsOf`, `Project.importersOf`, both new), a function's `return`s, the container on a compiled type's line and a local's place in its file are read by an index, where each was a search of the whole project or file at every question.
- P015 names aegis's `handle.SlotPool` alone as the one pool that holds the elements: the `RunPool` in aegis 0.5.0 can stop on a run's free.
- Development on preflight 0.23.1, the workflow generated for it; `site` in ci/preflight.json says what the package is in a release's `site.json`. The consumer check no longer lists its packages by hand (`.packages`, gone in preflight 0.21): its build reads what a fetch of the package brings from its manifest.
- Development on shakedown 0.8.0, a release, where it pinned shakedown at f0a774c: preflight 0.23.1's
  release run refuses a pin that is not a tag.
- Pins aegis 0.5.1 and ensign 0.4.2.

### Fixed

- Z012 does not report a type written in a test block: a case table's `struct` in a test (`for ([_]struct { acts: []const Gap.Act }{ ... })`) is no public signature, though its file is one the exported roots reach (shakedown 5987f8b's `Clock.zig`). Nothing a test block declares is on the surface (`Typed.onSurface`).
- A hygiene rule that needs a type says so where no compiled root gives it: the site is counted in the report's `not reached` line, as a ban's is, where the rule was silent and a run without roots read as clean (`list.getLastOrNull()`, Z011). It is counted only where the source spells a name the rule looks for. Z039, Z040, Z041, Z042, Z049, Z054, Z058, Z059, Z060, Z016, P005, P008, P014, P016, A004 and the hygiene rules a package declares count theirs too, and a call's arguments are read as written whether or not its callee resolves. `Report.not_reached` holds them.
- `--fix` rewrites two deprecated forms Z011 reported and left: an alias whose value is an enum literal, named by a literal or a member read (`.ReleaseSafe` -> `.safe`, `OptimizeMode.Debug` -> `OptimizeMode.debug`), and a literal of std's `Build.LazyPath.cwd_relative` in a function that takes a `*std.Build` (`.{ .cwd_relative = path }` -> `b.graph.cwdRelativePath(path)`). The second has no fix where an address is taken around the literal, as a constant's lives for the program and a call's result for its statement.
- `--fix` (`Fix.apply`) removes a private file-level import whose last use the run's fixes rewrote, whichever rules' they are and however many hold its uses; only a drop-in replacement's fix did, so Z011's left `const std = @import("std");` unused, which preflight's structure check refuses. The removal is no longer part of each finding's own `fix`: one applied alone does not take an import another site still reads.
- Z058 reads a handle held in a `var` nothing assigns again or takes the address of, as it reads a `const`: Zig accepts `var file = ...` where a method is called through it.
- Z001 reported a type function (`fn Inputs(comptime Context: type) type`) that no compiled root holds as a callable to be named in camelCase, and Z005 missed one named so: what a declaration writes as its result type is read from the source in reached and unreached code alike. A result type that does not resolve (`@TypeOf(items).Item`) may be `type`, so Z001, Z005 and Z006 say nothing of it. Soundness cases Z001/compile_time/glintc-unreached_type_function, Z001/compile_time/glintc-unresolved_result and Z005/compile_time/glintc-unreached_type_function.

## [0.9.2] - 2026-12-20

### Fixed

- P009 missed a literal of run-time values a `switch` prong or a labeled block gives to the return, and missed every site in test code: cloak's `records` (`return switch (size) { ..., else => &.{size} }`, a helper of `src/tls/offload/freebsd_test.zig`) returned its frame, which its FreeBSD nightly read once the stack moved (run 50560350712), glint silent. The statement now carries what any choice gives, as `syntax.valuesOf` reads it: an `if`'s or a `switch`'s results, the `break`s out of a labeled block or loop, both sides of `orelse` and `catch`; a part under `comptime` is a constant. Test code is read as any other: a test's helper reads the next call's frame as production code does, and both sites found so far (cloak's, probe's `anyText`) were in test files.
- P009 reports the address of a literal of run-time values carried out of the call, and a `const` of the body whose value is known only at run time: `return .{ .@"or" = &.{ term(body, bytes), term(title, bytes) } }` returned a slice of two terms the frame holds, which Zig accepts. probe's parse tests passed in Debug and read garbage in ReleaseFast and on other hosts, glint silent (packages-4). A run-time value names a parameter not `comptime`, a `var` or such a `const`, or calls a function of the file that is not `inline`, since a call outside `comptime` runs at run time whatever its arguments. The statement carries each part of its value an aggregate literal holds or an `if` chooses. A literal of compile-time values, one under `comptime` and one in an `inline fn` stay silent. Soundness: P009's aggregate and branch rows gain a hole and a twin.

## [0.9.1] - 2026-12-19

### Fixed

- A run that reaches aegis no longer crashes reading its exits (A004) over a file whose local takes a field by a computed name (`const v = @field(f, name);` in an `inline for`): the exits' names grew in the rule's memory, and an alias's in the run's, so the next name was appended through an arena that had made nothing (a null-unwrap panic in Debug, exit 139 in ReleaseFast: almanac's `Span.zig`, gantry, trials). `Governed.aliasNames` grows its caller's list in the caller's memory.

## [0.9.0] - 2026-12-18

### Breaking

- A rule reaches the run's facts only through its context: `RuleContext.facts` is gone, and a `RuleContext` is built with `held` (`RuleContext.hold(&facts)`) where it took `facts`. Every query a rule asks is a `RuleContext` method (`c.resolveIn`, `c.definition`, `c.castType`, `c.comptimeValue`, `c.valuesOf`, ...); with compiled roots, those that answer a site's resolved declaration answer `.not_reached` where no root reaches it, and a syntactic finding stands in every file.
- `glint.binding.Unknown` has a new tag, `Unknown.not_reached`: code no compiled root holds (`--compiled`), counted as outside like `Unknown.external`. An exhaustive switch over it names it.
- Types are the compiler's alone: glint's source-side type reader is gone, and every type a rule reads comes from the compiled roots' DWARF (`--compiled`) at what the source binds by its spelling. Without compiled roots no type is the compiler's: a ban's site that needs one is counted not reached, hygiene says nothing, and a syntactic finding stands. `glint.Value` holds what the compilation gives: `Value.unknown`, `Value.primitive`, `Value.container`, `Value.instance`, `Value.function`, `Value.pointer`, `Value.array`, `Value.optional`, `Value.error_union` (each by its element or payload, as before; an error union's error set is not read), `Value.error_set` and `Value.alternatives`. `Value.error_set` holds the error set's name as the compilation gives it (`anyerror`, or `error{A,B}` with Zig's own order), one name whatever declaration names it, where it held nothing. `Value.scalar`, `Value.literal`, `Value.reified`, `Value.reflected` and `Value.fn_type` are removed, and `Value.pointer`'s size is always given.
- `glint.binding.Unknown` has a new tag, `Unknown.untyped`: a type the compiler fixes where its compilation gives none for the site (an expression's own type, a value fixed at compile time, a result location's), counted as outside. An exhaustive switch over it names it.
- `fact_budget` is gone: `glint.Config.fact_budget`, `glint.cli.Arguments.fact_budget` (`--fact-budget`) and `glint.cli.Configuration.fact_budget` (glint.json's `fact_budget`). Types are read whole from the compilation, with no budget, and a file's analysis no longer runs out of one. A glint.json that sets it is refused as an unknown field, and the flag as an unknown option: remove them (preflight 0.20.0 passes none).
- A package's declared rule names its declaring root: `glint.RuleDefinition.Declared` requires `root`, the position of the module root that declares the rule among the project's files, where a rule definition built by hand gave `package`, `kind`, `reads` and `default`. A declared rule binds the files whose module graph reaches that root.

- `glint.Symbol` and `glint.Unknown` are `glint.binding.Decl` and `glint.binding.Unknown`, each one name: `glint.binding` is the binder's query surface (what the source binds by its spelling alone, with no types, no compile and no rule run): `definition`, the declaration an identifier or a member access names; `origin`, the one an alias leads to; `member` and `rootOf`, a namespace's members; with `Bound`, `Named`, `Namespace` and `Error`. A language server's definition and references read it (comlink). Their fields and tags are unchanged, under the new names: `Symbol.file` and `Symbol.index` are `binding.Decl`'s; `Unknown.absent`, `Unknown.budget`, `Unknown.comptime_dependent`, `Unknown.computed_import`, `Unknown.cycle`, `Unknown.erased_callee`, `Unknown.generic`, `Unknown.invalid_front_end`, `Unknown.missing_mapping`, `Unknown.unresolved`, `Unknown.unsupported`, `Unknown.zig_own` and `Unknown.meaning` are `binding.Unknown`'s; `Is.unknown`, `RuleContext.accepts`, `RuleContext.atDefinition`, `RuleContext.atDefinitionFixed` and `RuleContext.unknownAt` hold or take them as `binding.Unknown` and `binding.Decl`.

### Added

- **New rule:** P016, family policy, off by default: a std hash map whose keys are handles. Keyed by another container's keys (its key type resolves to the `Key` of aegis's `handle.SlotPool` or `handle.DenseSlotMap`), the answer is `handle.SecondaryMap`, which holds each value at its key's slot; keyed by ids its owner issues (an insert into a field or variable of the map's type whose key is a counter the same function steps), the answer is `handle.DenseSlotMap`, which issues the key itself. Measured under churn by aegis's bench/replaces.zig, a std map keyed so takes hundreds of times as long. A layout decision, so it is for a policy to turn on at `report`, not `gate`, and it binds in a file that imports aegis.
- `glint.Typed`, made with `.types = .compiled_or_written`, reads a member of a value (`self.update`, `self.inner.size`) by the container type its source writes for a parameter, a field or a variable where the compilation gives none (code no compiled root holds yet), for a language server; `definitionSourced` says when a written type gave the answer. The compilation's type comes first, and a generic or `anytype` parameter, which writes none, stays unknown. Every rule's run is `.compiled`: `RuleContext.hold` refuses any other, so no finding rests on a type the compiler did not establish.
- Z011 reports a literal that sets a deprecated field, by the type it is written as or its place gives it: `.{ .cwd_relative = path }` for a `std.Build.LazyPath`, `T{ .old = x }`, and an enum literal naming a deprecated field (`.retired`). A literal no type reaches is silent, and a field read by name was reported already.
- Z011 fixes a member read of a deprecated alias: it reads the current declaration the alias stands for, followed through every deprecated alias on the way (`std.DynamicBitSetUnmanaged` -> `bit_set.Dynamic`), or, where the alias's value is no declaration (`pub const path = @import("fs/path.zig");`), the one its doc comment names in backticks, where that is current and the same value (`std.fs.path` -> `std.Io.Dir.path`). It is written by its name where it is the alias's container's (`l.getLastOrNull()` -> `l.last()`), else spelled through the import the file makes of its package (`std.fs.max_path_bytes` -> `std.Io.Dir.max_path_bytes`). `glint --fix` applies it.
- Z011 fixes a call of a deprecated function that only forwards to the declaration its doc comment names: the call becomes the function's one statement with the call's arguments in place of its parameters, as Go's `//go:fix inline` does (`std.fmt.allocPrint(a, f, x)` -> `a.print(f, x)`, `std.fmt.bufPrint(b, f, x)` -> `std.mem.print(b, f, x)`, `run.addPrefixedArtifactArg(p, c)` -> `run.addArtifactArg2(c, .{ .prefix = p })`, `b.dupe(s)` -> `b.graph.dupeString(s)`). The body is what the call does, so no table says so: the fix is made where the rewrite keeps the call's meaning (no capture, jump or builtin that reads where it is written in the body, an argument with effects evaluated once and in its order).
- Z011 fixes a forward that catches every error its replacement returns as null: `b.lazyDependency(n, .{}) orelse x` becomes `b.dependencyLazy(n, .{}) catch x`, any other read `... catch null`.
- Z011 carries what Zig 0.17 deprecates that no source says how to follow (src/Migrations.zig): `std.mem.copyForwards(T, dest, source)` and `copyBackwards` become `@memmove(dest[0..source.len], source)`, and the compiler's `builtin.os`, `cpu`, `abi`, `object_format` and `mode` become `builtin.target.os`, `target.cpu`, `target.abi`, `target.ofmt` and `optimize`, each reported with its fix. preflight's `deprecations` step did this; glint's Z011 is where it lives now.
- `@setRuntimeSafety` and the other readers of a build-mode condition read `builtin.optimize` as they read `builtin.mode`.
- `glint.Fix.edit`: a file's bytes after a set of `Report.Edit`s, the one way glint edits a file, which `Fix.apply` makes each file's fixes with, for a host that edits a file through glint without a finding (preflight's coverage instrumentation). Insertions at one offset are made in the order given.
- `glint.cli.Options.fixed` (`glint.cli.Fixed`): where `--fix` puts the files it fixes, in place of writing them, for a caller that shows fixes.
- A soundness case may hold `fixed.zig`, the file `--fix` must make of its hole, judged with the case's compiled facts.
- glint's own code follows Zig 0.17's deprecations, written by its Z011 fixes.
- Z003 fixes a form Zig 0.17 dropped from the language, which leaves the file unparsed: a one-element array literal repeated (`[_]T{e} ** n`) becomes `@as([n]T, @splat(e))`; any other `a ** n` is reported with what to write by hand. `glint.Dropped.repair` makes the same rewrite for a caller that compiles a file before glint reads it.
- A015 reads a field's type through the compilation where the source does not type it whole: a container no selected file declares (std's, another package's) holds a governed handle where its compiled by-value members do, through optionals, arrays and error unions, never into the entry's answers (`own.OwnedIo`, `own.Unowned`). Such a container holds the handle as an owner only where its holder is the owner: a built type, a type function's instance (the caller chose its members' types), or a container one of whose functions closes it. `?std.Io.File`, `std.EnumArray(E, std.Io.File)` and `std.testing.TmpDir` (its `cleanup` closes its directories), once counted or passed, are sites; `std.process.Child.Cwd`, `Io.File.Reader`, `Io.File.Writer` and `net.Stream`'s reader and writer never close what they name, a borrow, and are not.
- A caller holds a file in a `Project.Store` it shares across projects: `Project.Store.hold` reads its bytes into an allocator the caller gives (a language server's generation of a file, in that generation's region) and returns its `File`; every project made with the store reads those bytes as that entry until `Project.Store.remove`, given that file, takes it out and frees it into its allocator. Each hold is an entry of its own, so removing one takes nothing another hold or a project's read made.
- **New rule:** P015, family policy, off by default: a container whose teardown frees each element on its own, a `for` whose capture its body destroys or frees (an array of owned pointers or slices) or a `while` over a map's iterator freeing each entry's `key_ptr.*` or a `keyIterator`'s `key.*` (a map owning a copy of every key). A layout question aegis has answers for (handle.SlotPool, handle.RunPool, handle.DenseSlotMap), so it is for a policy to turn on at `report`, not `gate`.
- **New rule:** Z058, hygiene on by default: a file opened write-only, then `stat` or a read through the same handle in the same function. A read fails on every system, and Windows refuses the stat too, as the handle lacks read-attributes access. Write-only is std's `createFile`/`createFileAbsolute` given literal options with no `.read = true`, or `openFile`/`openFileAbsolute` a literal `.mode = .write_only`. The fix: `.read = true` (`.mode = .read_write`), or `length()` for the size.
- `glint.Compiled`, what a compiled root established, and `Compiled.load(gpa, io, path, root)`, which reads one from its binary (Zig's self-hosted x86_64 build, `-fno-llvm -fno-lld`): read whole within `Compiled.limit`, its DWARF parsed as untrusted input, its files named under the package's directory. glint's `--compiled` loads through it, and a host that runs glint as a library passes what it loads as `RunOptions.compiled`: preflight's lint ran with no compiled root, the type `RunOptions.compiled` names being glint's alone, so every site a ban decides by a type was not reached under it.
- `glint.samePath`: whether two paths are one with `/` or a Windows `\` between their parts, on every host alike, as glint compares a file's name against what names it. A caller matching an input's name (a project rule's allowance by file) compares as glint does.
- `cli.configure` reads a configuration document (`--config`, a repository's glint.json) as glint does: `cli.Configured` holds its profile's rules, code options and rule settings by name, and `cli.ConfigureError` says why a document is refused. A caller reads glint.json through it rather than parsing `cli.Configuration` itself.

### Changed

- Z011 does not report what a Zig release deprecates ahead of a replacement that does its job, each named with why in `src/Migrations.zig` (`Migrations.unready`): Zig 0.17's `std.Build.Step.Run.StdIo.zig_test`, whose `.protocol` passes the test runner no argv and cannot fuzz. A test fails when glint's std no longer declares an entry, so it goes with the Zig that replaces it.
- Z011 reports every reference to a deprecated declaration, not only a call: a name that resolves to one through the file's aliases and the holder's type (`list.getLastOrNull()`, `std.fs.path.join`, `std.builtin.OptimizeMode`), and the function a value holds where its name is written (`&old`, `const f = old;`), as Go's SA1019 and rustc's `deprecated` lint do. A call whose callee resolves where no name shows it still counts by its callee. Only a name some declaration of the run deprecates is resolved.
- Pins ensign 0.4.1 (as 0.8.1 did).
- Development on preflight 0a1f5b9 (0.20.2), and the workflow generated for its ci, release and nightly tiers: the release tier checks each target by Zig's analysis, and the fuzz tests call `shakedown.check` in the body of the test that runs it.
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

- A001 reads a print whose format is a `comptime` parameter of a private function by each of its calls: where every call, in the function's file and the function's only references, passes a string literal, each call's format is read with the value it passes for the printed parameter, so `counted("{f}", governed)` and `counted("{d}", raw)` are no finding, and a call passing `{any}` for a governed value is one. A format no literal reaches is a finding as before. Soundness cases A001/call/pk-format_by_caller.
- A cast's place, where it is an argument of a method a call binds to an instance the compilation made, is that instance's parameter, never every instance's: `detected.store(@fromBackingInt(x), .monotonic)` on an `Atomic(Detection)` makes a `Detection` while another `Atomic` holds a governed id. And A001 reads an operand written as an integer-making builtin (`@intCast`, `@truncate`, `@intFromFloat`, `@intFromBool`) as a number, not as a site its place leaves untyped. Soundness cases A001/conversion/pk-atomic_store_result.
- A compiled root's type questions no longer grow with the project: each project file's compiled file, and back, is resolved once per project into a table the root keeps (`Compiled.bound`), not by every file's path on every question; and a container's line is read from its file's index of line starts, not counted from the file's first byte. A test holds the count of path resolutions to one per source however many questions and files.
- A015 reports a handle closed through a member of a container that holds it as a borrow (`w.file.close(io)`, `w` an `Io.File.Writer`, which never closes its file: `Answers.closesHeld`): the holder was the only owner, which nothing checks. Soundness cases A015/call/pk-closed_through_view, and A015/field/pk-std_views, where std's four readers and writers over a handle pass as borrows and a raw `Io.File` field beside one is still a finding.
- A type function's instance the compilation names with no line, whose function is declared in another instance's container (`Order.Order(&.{ ... }).Ordered(T,1)`: `Ordered` declared in the container `Order` returns), is the container its own function returns, where it was the first function's: a method of the inner container (`acquireOrderedUncancelable`) was unresolved and the run incomplete. The name is split at its dots outside any arguments. Soundness case A001/field/pk-ordered_field.
- P012 missed `@panic(message)` where `message` is a `const` written as an unfinished message (`const message = "TODO: decode"`), or a `const` aliasing one: it reads the const's literal, or literals joined by `++`, through the consts that alias it. A call, a `comptime` block, a parameter or a `var` is no such message; a name that does not resolve is counted.
- A `.replaces` ban (A007, A008, A009, A011, A012, A013, A015, A021) passed a field builtin with a computed name (`@field(std.Io, name)` in an `inline for` over `std.meta.declarations(std.Io)`): over a holder that declares a governed target, or an alias of one, that is no field, it is counted (`comptime_dependent`). A holder that declares none stays clean.
- A015 passed a handle held by value in a type `@Struct`, `@Union` or `@Tuple` builds (`const Log = @Struct(.auto, null, &.{"file"}, &.{std.Io.File}, &@splat(.{}))`), which writes no field: the built type's compiled members are read, the site at the field type written in place (`&.{ ... }`, `&[_]type{ ... }`, `&@splat(T)`), else at the builtin; a built type the compilation emits none for is counted. The DWARF reader follows an imported declaration to what it names (a tuple a declaration's value is).
- A001 passed a governed value printed by std's log (`std.log.info("{any}", .{secret})`, and `warn`, `err`, `debug` and each scope's), by `Io.Writer.printValue`, or written by `json.fmt`: each reads the value field by field, and each is now among std's readers of a value.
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
