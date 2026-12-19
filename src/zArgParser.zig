const std = @import("std");
const _List = std.ArrayList;
const _Eql = std.mem.eql;

pub const ArgParser = struct {
    allocator:          std.mem.Allocator,

    pub fn init(arena: *std.heap.ArenaAllocator) !*ArgParser {
        const a = try std.heap.page_allocator.create(ArgParser);

        a.* = ArgParser {
            .allocator = arena.allocator(),
        };

        return a;
    }

    pub const Result = struct {
        exe:                []const u8,
        
        // IM NOT A STRING! BAKA!
        shortOptions:       []const u8,
        
        longOptions:        []LongOption,
        argv:               []const []const u8,

        /// If all argvs, shortoptions, and longoptions are empty, returns true
        pub fn isEmpty(self: *const Result) bool {
            if (self.argv.len == 0 and
                self.shortOptions.len == 0 and
                self.longOptions.len == 0) {
                return true;
            } else {
                return false;
            }
        }

        pub fn doesShortOptionExists(self: *const Result, option: u8) bool {
            if (self.shortOptions.len == 0)
                return false;

            for (self.shortOptions) |s_option| {
                if (s_option == option)
                    return true;
            }

            return false;
        }

        pub fn getLongOption(self: *const Result, option: []const u8) ?LongOption {
            if (self.longOptions.len == 0)
                return null;

            for (self.longOptions) |l_option| {
                if (_Eql(u8, l_option.option, option))
                    return l_option;
            }

            return null;
        }

        pub fn doesArgvExists(self: *const Result, argv: []const u8) bool {
            if (self.argv.len == 0)
                return false;

            for (self.argv) |arg| {
                if (_Eql(u8, arg, argv))
                    return true;
            }

            return false;
        }
    };

    pub const LongOption = struct {
        option:             []const u8,
        value:              ?[]const u8,
    };

    pub fn parse(self: *ArgParser, raw: []const [:0]const u8) !Result {
        // just to get clean [][]const u8, could be remove tbh
        const _raw = try self.allocator.dupe([]const u8, raw);

        var _shortOptions = _List(u8).empty;
        var _longOptions = _List(LongOption).empty;
        var _argvs = _List([]const u8).empty;
        const exe = _raw[0];

        var i: usize = 1;
        var didHitEndOfOption = false;
        while(i < _raw.len) : (i += 1) {
            const arg = _raw[i];
            if (!didHitEndOfOption) {
                didHitEndOfOption = try self.parseArg(arg, &_shortOptions, &_longOptions, &_argvs);
            } else {
                try _argvs.append(self.allocator, arg);
            }
        }

        const shortOptions = try _shortOptions.toOwnedSlice(self.allocator);
        const longOptions = try _longOptions.toOwnedSlice(self.allocator);
        const argvs = try _argvs.toOwnedSlice(self.allocator);

        return .{
            .exe = exe,
            .shortOptions = shortOptions,
            .longOptions = longOptions,
            .argv = argvs
        };
    }

    test "parse(...) basic testing" {
        const t = std.testing;

        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();

        const parser = try ArgParser.init(&arena);

        // normal usage : positional args + a short flag
        {
            const raw = [_][:0]const u8{ "./gcc", "main.c", "-o", "HelloWorld" };
            const res = try parser.parse(&raw);

            try t.expectEqualStrings("./gcc", res.exe);
            try t.expectEqualStrings("o", res.shortOptions);
            try t.expectEqual(@as(usize, 2), res.argv.len);
            try t.expectEqualStrings("main.c", res.argv[0]);
            try t.expectEqualStrings("HelloWorld", res.argv[1]);
            try t.expectEqual(@as(usize, 0), res.longOptions.len);
        }

        // only flags : clusters concatenate into one blob
        {
            const raw = [_][:0]const u8{ "./exe", "-xvf", "-o", "-p", "-li" };
            const res = try parser.parse(&raw);

            try t.expectEqualStrings("xvfopli", res.shortOptions);
            try t.expectEqual(@as(usize, 0), res.argv.len);
            try t.expectEqual(@as(usize, 0), res.longOptions.len);
        }

        // only longs : bare key vs key=value vs quoted value
        {
            const raw = [_][:0]const u8{
                "./exe", "--Werror", "--Wpedantic",
                "--file-in=main.c", "--fileout=\"Greatest App Ever\"",
            };
            const res = try parser.parse(&raw);

            try t.expectEqual(@as(usize, 4), res.longOptions.len);
            try t.expectEqualStrings("Werror", res.longOptions[0].option);
            try t.expect(res.longOptions[0].value == null);
            try t.expectEqualStrings("file-in", res.longOptions[2].option);
            try t.expectEqualStrings("main.c", res.longOptions[2].value.?);
            try t.expectEqualStrings("fileout", res.longOptions[3].option);
            // quotes survive : the shell would have stripped them before argv
            try t.expectEqualStrings("\"Greatest App Ever\"", res.longOptions[3].value.?);
        }

        // only args : "--" forces everything after it into argv,
        // even things that look like flags
        {
            const raw = [_][:0]const u8{
                "./exe", "main.c", "\"out.exe\"", "--",
                "plsMakeGoodCode", "-whyAmIHere",
            };
            const res = try parser.parse(&raw);

            try t.expectEqual(@as(usize, 0), res.shortOptions.len);
            try t.expectEqual(@as(usize, 4), res.argv.len);
            try t.expectEqualStrings("main.c", res.argv[0]);
            try t.expectEqualStrings("\"out.exe\"", res.argv[1]);
            try t.expectEqualStrings("plsMakeGoodCode", res.argv[2]);
            try t.expectEqualStrings("-whyAmIHere", res.argv[3]); // NOT a flag
        }

        // "-x y" as ONE argv element (quoted in shell) : not a valid flag
        // blob, falls back to positional instead of being dropped
        {
            const raw = [_][:0]const u8{ "./x", "-x y", "realarg" };
            const res = try parser.parse(&raw);

            try t.expectEqual(@as(usize, 0), res.shortOptions.len);
            try t.expectEqual(@as(usize, 2), res.argv.len);
            try t.expectEqualStrings("-x y", res.argv[0]);
            try t.expectEqualStrings("realarg", res.argv[1]);
        }

        // the weird one : interleaved positional, dup keys differing by case,
        // quoted value with spaces, then "--" dumping the rest into argv
        {
            const raw = [_][:0]const u8{
                "./z", "-xfv", "EarlyArgForPsychoPaths",
                "--Hello", "--Hello=Die", "--hello=\"DIE With spaces\"",
                "--", "args", "nothing", "to", "see", "here", "oopsdoublespace",
            };
            const res = try parser.parse(&raw);

            try t.expectEqualStrings("xfv", res.shortOptions);
            try t.expectEqual(@as(usize, 3), res.longOptions.len);

            // first match wins : bare --Hello comes before --Hello=Die
            const hello = res.getLongOption("Hello").?;
            try t.expect(hello.value == null);
            const helloDie = res.getLongOption("hello").?;
            try t.expectEqualStrings("\"DIE With spaces\"", helloDie.value.?);

            try t.expectEqual(@as(usize, 7), res.argv.len);
            try t.expectEqualStrings("EarlyArgForPsychoPaths", res.argv[0]);
            try t.expectEqualStrings("oopsdoublespace", res.argv[6]);
        }
    }

    fn parseArg(
        self: *ArgParser,
        arg: []const u8,
        shortOptions: *_List(u8),
        longOptions: *_List(LongOption),
        argvs: *_List([]const u8)
    ) !bool {
        var i: usize = 0;
        while (i < arg.len) : (i += 1) {
            const ch = arg[i];
            switch (ch) {
                '-' => {
                    if (i + 1 == arg.len)
                        return false;
                    
                    // "--", return that we hit EoO
                    if (arg.len == 2 and arg[1] == '-')
                        return true;

                    // if "--x.."
                    if (arg[i + 1] == '-') {
                        try longOptions.append(self.allocator, try parseLongOption(arg));
                        return false;
                    }
                    
                    // if "-..."
                    if (parseShortOption(arg)) |short| {
                        try shortOptions.appendSlice(self.allocator, short);
                    } else {
                        // "-x y" style : not a valid flag blob, treat as arg
                        try argvs.append(self.allocator, arg);
                    }
                    return false;
                },
                else => {
                    try argvs.append(self.allocator, arg);
                    return false;
                }
            }
        }

        return false;
    }

    test "parseArg basic tests" {
        const t = std.testing;

        var _arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer _arena.deinit();
        // const _alloc = _arena.allocator();
        const _parser = try ArgParser.init(&_arena);

        var _args = std.ArrayList([]const u8).empty;
        var _shortOptions = _List(u8).empty;
        var _longOptions = _List(LongOption).empty;

        // tests basic arg parsing
        const p1 = try _parser.parseArg(
            "Arg",
            &_shortOptions,
            &_longOptions,
            &_args
        );
        try t.expect(p1 == false);
        try t.expect(_args.items.len == @as(usize, 1));
        try t.expect(_shortOptions.items.len == @as(usize, 0));
        try t.expect(_longOptions.items.len == @as(usize, 0));
        try t.expectEqualStrings("Arg", _args.items[0]);

        _args.clearRetainingCapacity();
        _longOptions.clearRetainingCapacity();
        _shortOptions.clearRetainingCapacity();

        // tests single flag shortOption parsing
        const p2 = try _parser.parseArg(
            "-f",
            &_shortOptions,
            &_longOptions,
            &_args
        );
        try t.expect(p2 == false);
        try t.expect(_args.items.len == @as(usize, 0));
        try t.expect(_shortOptions.items.len == @as(usize, 1));
        try t.expect(_longOptions.items.len == @as(usize, 0));
        try t.expect(_shortOptions.items[0] == 'f');

        _args.clearRetainingCapacity();
        _longOptions.clearRetainingCapacity();
        _shortOptions.clearRetainingCapacity();

        // tests globbed flags
        const p3 = try _parser.parseArg(
            "-xvf",
            &_shortOptions,
            &_longOptions,
            &_args
        );
        try t.expect(p3 == false);
        try t.expect(_args.items.len == @as(usize, 0));
        try t.expect(_shortOptions.items.len == @as(usize, 3));
        try t.expect(_longOptions.items.len == @as(usize, 0));
        try t.expect(_shortOptions.items[0] == 'x');
        try t.expect(_shortOptions.items[1] == 'v');
        try t.expect(_shortOptions.items[2] == 'f');
        
        _args.clearRetainingCapacity();
        _longOptions.clearRetainingCapacity();
        _shortOptions.clearRetainingCapacity();

        // tests basic LongOption
        const p4 = try _parser.parseArg(
            "--Werror",
            &_shortOptions,
            &_longOptions,
            &_args
        );
        try t.expect(p4 == false);
        try t.expect(_args.items.len == @as(usize, 0));
        try t.expect(_shortOptions.items.len == @as(usize, 0));
        try t.expect(_longOptions.items.len == @as(usize, 1));
        const _gotten = _longOptions.items[0];
        try t.expectEqualStrings("Werror", _gotten.option);
        try t.expect(_gotten.value == null);
        
        _args.clearRetainingCapacity();
        _longOptions.clearRetainingCapacity();
        _shortOptions.clearRetainingCapacity();

        // tests LongOption with value
        // + parsing with '-' in option
        const p5 = try _parser.parseArg(
            "--file-in=main.c",
            &_shortOptions,
            &_longOptions,
            &_args
        );
        try t.expect(p5 == false);
        try t.expect(_args.items.len == @as(usize, 0));
        try t.expect(_shortOptions.items.len == @as(usize, 0));
        try t.expect(_longOptions.items.len == @as(usize, 1));
        const _gotten2 = _longOptions.items[0];
        try t.expectEqualStrings("file-in", _gotten2.option);
        try t.expect(_gotten2.value != null);
        try t.expectEqualStrings("main.c", _gotten2.value.?);
        
        _args.clearRetainingCapacity();
        _longOptions.clearRetainingCapacity();
        _shortOptions.clearRetainingCapacity();

        // tests longOptions with qouted value input
        const p6 = try _parser.parseArg(
            "--fileout=\"Greatest Program\"",
            &_shortOptions,
            &_longOptions,
            &_args
        );
        try t.expect(p6 == false);
        try t.expect(_args.items.len == @as(usize, 0));
        try t.expect(_shortOptions.items.len == @as(usize, 0));
        try t.expect(_longOptions.items.len == @as(usize, 1));
        const _gotten3 = _longOptions.items[0];
        try t.expectEqualStrings("fileout", _gotten3.option);
        try t.expect(_gotten3.value != null);
        try t.expectEqualStrings("\"Greatest Program\"", _gotten3.value.?);
        
        _args.clearRetainingCapacity();
        _longOptions.clearRetainingCapacity();
        _shortOptions.clearRetainingCapacity();

        // tests recognizing End-of-option
        const p7 = try _parser.parseArg(
            "--",
            &_shortOptions,
            &_longOptions,
            &_args
        );
        try t.expect(p7 == true);
        try t.expect(_args.items.len == @as(usize, 0));
        try t.expect(_shortOptions.items.len == @as(usize, 0));
        try t.expect(_longOptions.items.len == @as(usize, 0));
        
        _args.clearRetainingCapacity();
        _longOptions.clearRetainingCapacity();
        _shortOptions.clearRetainingCapacity();
    }

    fn parseLongOption(arg: []const u8) !LongOption {
        if (arg.len < 3)
            return .{ .option = " ", .value = null };
        // Skip "--"
        const rest = arg[2..];

        const equalPos = std.mem.indexOfScalar(u8, rest, '=');
    
        if (equalPos == null) {
            return .{ .option = rest[0..], .value = null };
        } else {
            return .{ .option = rest[0..equalPos.?], .value = rest[equalPos.? + 1..] };
        }
    }

    test "parseLongOption basic tests" {
        const basic = try parseLongOption("--parseme");
        const empty = try parseLongOption("--");
        const withVal = try parseLongOption("--parse=me");
        const qouted = try parseLongOption("--parse=\"qouted\"");

        const t = std.testing;

        try t.expectEqualStrings("parseme", basic.option);
        try t.expect(basic.value == null);
        try t.expectEqualStrings(" ", empty.option);
        try t.expect(empty.value == null);
        try t.expectEqualStrings("parse", withVal.option);
        try t.expectEqualStrings("me", withVal.value.?);
        try t.expectEqualStrings("parse", qouted.option);
        try t.expectEqualStrings("\"qouted\"", qouted.value.?);
    }

    // most complex function of them all!
    // tbh just here so changes on shortOption parsing is pooled here
    fn parseShortOption(arg: []const u8) ?[]const u8 {
        // ignore just "-"
        if (arg.len < 2)
            return null;
        // Shouldnt happen since stuff is already space delimited.
        if (std.mem.indexOfScalar(u8, arg, ' ') != null)
            return null;

        // skip '-'
        return arg[1..];
    }

    test "parseShortOption basic tests" {
        const t = std.testing;

        const basicGlob = parseShortOption("-xvf");
        const withSpace = parseShortOption("-xvf xvce"); // should be impossible
        const basicSingle = parseShortOption("-f");
        
        try t.expect(basicGlob != null);
        try t.expect(withSpace == null);
        try t.expect(basicSingle != null);
        
        try t.expectEqualStrings("xvf", basicGlob.?);
        try t.expectEqualStrings("f", basicSingle.?);
    }
};
