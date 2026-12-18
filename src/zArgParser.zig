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
        shortOptions:       ?[]const u8,
        
        longOptions:        ?[]LongOption,
        argv:               ?[]const []const u8,

        /// If all argvs, shortoptions, and longoptions are null or empty, returns true
        pub fn isEmpty(self: *const Result) bool {
            if (self.argv == null or self.argv.?.len == 0 and
                self.shortOptions == null or self.shortOptions.?.len == 0 and
                self.longOptions == null or self.longOptions.?.len == 0) {
                return true;
            } else {
                return false;
            }
        }

        pub fn doesShortOptionExists(self: *const Result, option: u8) bool {
            if (self.shortOptions == null or self.shortOptions.?.len == 0)
                return false;

            for (self.shortOptions.?) |s_option| {
                if (s_option == option)
                    return true;
            }

            return false;
        }

        pub fn getLongOption(self: *const Result, option: []const u8) ?LongOption {
            if (self.longOptions == null or self.longOptions.?.len == 0)
                return null;

            for (self.longOptions.?) |l_option| {
                if (_Eql(u8, l_option.option, option))
                    return l_option;
            }

            return null;
        }

        pub fn doesArgvExists(self: *const Result, argv: []const u8) bool {
            if (self.argv == null or self.argv.?.len == 0)
                return false;

            for (self.argv.?) |arg| {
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
                    
                    // if "-xvf", append "xvf"
                    try shortOptions.appendSlice(self.allocator, arg[1..]);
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

    test "parseLongOption testing" {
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
};
