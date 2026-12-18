const std                   = @import("std");
const _Init                 = std.process.Init;
const _Allocator_Error      = std.mem.Allocator.Error;
const _List                 = std.ArrayList;
const _print                = std.debug.print;

const zArgParser = @import("zArgParser.zig").ArgParser;

// NOTE: if you use this you will be force to abide by the spec :
// - you can no longer do "-x [arg]" as parsing looses positions.
// - you are now to only use --Name=Value or --Name="Value"
//   which in my opinion is better than a -flag which doesnt at all convey what you are setting
//   although this causes your usage to be more verbose.
//   Or you can just fork this and implement it urself lol
// - "-x" are more or less bit flags
// - args are more or less extra fields, you CAN still do "-x [arg]" but youd need it to match
//   shortFlag index and args index. you do you, i dont care
//   (see Partner.parseIter for a live demo of that index matching)
// - do note, if you made flags take values on args, youd need to keep a separate mental model
//   for matching first flag with args with first arg, and so on. as -xvf -a arg :
//   even tho -a asked for the arg, itd be at shortOptions[3] while the arg for it is at arg[0]
// - just like any other arg proccessing, anything past "--" is considered arg
// - longOption keys are case-sensitive so --Name != --name
// - "--Key" and "--Key=" have null or "" .val respectively
// - duplicates : currently it stupidly appends so --Key=val and --Key=ballz is TWO entries
//   and getLongOption(...) returns the first, same idea for args and shortOptions
// - empty flags : "-" are dropped.

/// The "consumer" side of the demo.
/// Two ways to read the same Result : helpers, or raw iteration.
const Partner = struct {
    name:    []const u8,
    age:     u32,
    gender:  Gender,
    traits:  []const []const u8,

    pub const Gender = enum { male, female };

    pub const Error = error{
        MissingName,
        MissingAge,
        InvalidAge,
        OutOfMemory,
    };

    /// PATTERN 1 : ask the Result's helper methods; they do the walking.
    /// Supports --Name= / --Age= longs and the -f/-m/-h flag blob.
    /// "-x value" index matching is NOT possible here : helpers hide the indices.
    pub fn parse(args: zArgParser.Result) Error!Partner {
        const nameOpt = args.getLongOption("Name");
        const name = if (nameOpt) |o| o.value else null;
        if (name == null) return error.MissingName;

        const ageOpt = args.getLongOption("Age");
        const ageStr = if (ageOpt) |o| o.value else null;
        if (ageStr == null) return error.MissingAge;
        const age = std.fmt.parseInt(u32, ageStr.?, 10) catch return error.InvalidAge;

        return .{
            .name = name.?,
            .age = age,
            // -m is accepted but redundant : male is the default anyway.
            // if both -f and -m show up, female wins.
            .gender = if (args.doesShortOptionExists('f')) .female else .male,
            .traits = args.argv orelse &.{},
        };
    }

    /// PATTERN 2 : walk the buckets yourself with for loops.
    /// BONUS : "-x value" index matching — the flag char's position in the
    /// shortOptions blob pairs with the same index in argv.
    ///   ./z -n "Kim" -a 30   -> shorts "na", 'n' is index 0 -> argv[0], 'a' index 1 -> argv[1]
    /// CAUTION : EVERY short char takes a slot, booleans included. "-fna" puts
    /// 'n' at index 1, so it pairs with argv[1] not argv[0]. This is the tax
    /// for not declaring which shorts take values.
    pub fn parseIter(args: zArgParser.Result, allocator: std.mem.Allocator) Error!Partner {
        var name:   ?[]const u8 = null;
        var ageStr: ?[]const u8 = null;
        var gender  = Gender.male;

        const longs = args.longOptions orelse &.{};
        for (longs) |opt| {
            if (std.mem.eql(u8, opt.option, "Name")) {
                name = opt.value;
            } else if (std.mem.eql(u8, opt.option, "Age")) {
                ageStr = opt.value;
            }
        }

        const shorts = args.shortOptions orelse "";
        const pos    = args.argv orelse &.{};

        var consumed = try allocator.alloc(bool, pos.len);
        defer allocator.free(consumed);
        @memset(consumed, false);

        // "-n Name" : flag index in shorts == arg index in pos
        if (std.mem.indexOfScalar(u8, shorts, 'n')) |ni| {
            if (ni < pos.len) {
                name = name orelse pos[ni];
                consumed[ni] = true;
            }
        }
        if (std.mem.indexOfScalar(u8, shorts, 'a')) |ai| {
            if (ai < pos.len) {
                ageStr = ageStr orelse pos[ai];
                consumed[ai] = true;
            }
        }
        if (std.mem.indexOfScalar(u8, shorts, 'f') != null) gender = .female;

        if (name == null)   return error.MissingName;
        if (ageStr == null) return error.MissingAge;
        const age = std.fmt.parseInt(u32, ageStr.?, 10) catch return error.InvalidAge;

        var traits = std.ArrayList([]const u8).empty;
        for (pos, 0..) |p, pi| {
            if (!consumed[pi]) try traits.append(allocator, p);
        }

        return .{
            .name = name.?,
            .age = age,
            .gender = gender,
            .traits = try traits.toOwnedSlice(allocator),
        };
    }
};

/// DEMO
/// --iter selects the manual-iteration pattern; default is the helper pattern.
pub fn main(init: _Init) !void {
    const allocator = init.arena.allocator();
    const rawArgs = try init.minimal.args.toSlice(allocator);

    const parser = try zArgParser.init(init.arena);
    const args = try parser.parse(rawArgs);

    if (args.isEmpty() or
        args.doesShortOptionExists('h') or
        args.getLongOption("help") != null)
    {
        printHelp();
        return;
    }

    const useIter = args.getLongOption("iter") != null;

    const partner = if (useIter)
        Partner.parseIter(args, allocator) catch |err| {
            printPartnerError(err);
            return;
        }
    else
        Partner.parse(args) catch |err| {
            printPartnerError(err);
            return;
        };

    _print("\n < Partner Created >\n", .{});
    _print("   Pattern : {s}\n", .{if (useIter) "iteration" else "helpers"});
    _print("   Name    : {s}\n", .{partner.name});
    _print("   Age     : {d}\n", .{partner.age});
    _print("   Gender  : {s}\n", .{@tagName(partner.gender)});
    if (partner.traits.len > 0) {
        _print("   Traits  :", .{});
        for (partner.traits) |trait| _print(" {s}", .{trait});
        _print("\n", .{});
    }
    _print(" < --- >\n", .{});
}

fn printPartnerError(err: Partner.Error) void {
    _print(" < Partner Error > : {s}\n", .{@errorName(err)});
}

fn printHelp() void {
    _print(
        \\ < Partner Creator > : ./exe <flags> -- <args>
        \\      flags :
        \\          -h | --help     : show this help message
        \\          --iter          : use the manual-iteration pattern (demo)
        \\          --Name="string"  : sets the partners's name
        \\          -f | -m         : sets the gender to female or male respectively (default male)
        \\          --Age="number"  : sets the partner's age
        \\          -n "s" -a "n"   : iteration mode only : "-x value" index-matched args
        \\
        \\          args : are treated as partner's traits
        \\ < --- >
        , .{}
    );
}

test {
    _ = zArgParser;
}
