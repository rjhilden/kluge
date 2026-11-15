const std = @import("std");

pub const ast = @import("ast.zig");
pub const Lexer = @import("Lexer.zig");
pub const Parser = @import("Parser.zig");

pub fn deriveFormat(T: type) fn (*const T, *std.Io.Writer) std.Io.Writer.Error!void {
    if (@typeInfo(T) != .@"struct" and @typeInfo(T) != .@"union") {
        @compileError(std.fmt.comptimePrint("unsupported type {any} passed to `deriveFormat`", .{T}));
    }

    return struct {
        fn cleanTypeName(Ty: type) [:0]const u8 {
            const name = @typeName(Ty);
            const start = (std.mem.findLast(u8, name, ".") orelse return name) + 1;
            return name[start..];
        }

        fn BaseType(Ty: type) type {
            return switch (@typeInfo(Ty)) {
                .pointer => |p| if (p.size == .one) p.child else Ty,
                .optional => |o| o.child,
                else => Ty,
            };
        }

        fn formatValue(Ty: type, value: anytype, writer: *std.Io.Writer) !void {
            switch (@typeInfo(Ty)) {
                .optional => |o| if (value) |payload| {
                    try formatValue(o.child, payload, writer);
                } else {
                    try writer.writeAll("null");
                },
                .pointer => |p| switch (p.size) {
                    .one => try formatValue(p.child, value.*, writer),
                    .slice => try formatSlice(Ty, value, writer),
                    else => try writer.print("{any}", .{value}),
                },
                .@"struct", .@"union", .@"enum" => if (@hasDecl(Ty, "format")) {
                    try writer.print("{f}", .{value});
                } else {
                    try writer.print("{any}", .{value});
                },
                else => try writer.print("{any}", .{value}),
            }
        }

        fn formatSlice(Ty: type, value: anytype, writer: *std.Io.Writer) !void {
            const Child = @typeInfo(Ty).pointer.child;

            switch (Child) {
                u8 => try writer.print("{s}", .{value}),
                else => {
                    try writer.writeByte('[');
                    for (value, 0..) |element, i| {
                        if (i > 0) try writer.writeAll(", ");
                        try formatValue(Child, element, writer);
                    }
                    try writer.writeByte(']');
                },
            }
        }

        fn formatStructFields(Ty: type, value: anytype, writer: *std.Io.Writer) !void {
            if (@hasDecl(Ty, "format")) {
                try writer.print("{f}", .{value});
            } else {
                const ti = @typeInfo(Ty).@"struct";

                inline for (ti.field_names, ti.field_types, 0..) |field_name, FieldType, i| {
                    if (i > 0) try writer.writeAll(", ");

                    try writer.print("({s}: ", .{field_name});
                    try formatValue(FieldType, @field(value, field_name), writer);
                    try writer.writeByte(')');
                }
            }
        }

        fn formatPayload(Ty: type, value: anytype, writer: *std.Io.Writer) !void {
            switch (@typeInfo(Ty)) {
                .@"struct" => try formatStructFields(Ty, value, writer),
                .@"union" => |ti| {
                    switch (value) {
                        inline else => |payload, tag| {
                            const PayloadType = ti.field_types[@backingInt(tag)];
                            try formatPayload(PayloadType, payload, writer);
                        },
                    }
                },
                .pointer => |p| switch (p.size) {
                    .one => try formatPayload(p.child, value.*, writer),
                    .slice => try formatSlice(Ty, value, writer),
                    else => try formatValue(Ty, value, writer),
                },
                .optional => |o| if (value) |payload| {
                    try formatPayload(o.child, payload, writer);
                } else {
                    try writer.writeAll("null");
                },
                else => try formatValue(Ty, value, writer),
            }
        }

        pub fn format(self: *const T, writer: *std.Io.Writer) std.Io.Writer.Error!void {
            switch (@typeInfo(T)) {
                .@"struct" => {
                    try writer.print("({s} ", .{cleanTypeName(T)});
                    try formatStructFields(T, self.*, writer);
                    try writer.writeByte(')');
                },
                .@"union" => |ti| switch (self.*) {
                    inline else => |val, tag| {
                        try writer.print("({s} {s} ", .{ cleanTypeName(T), @tagName(tag) });
                        try formatPayload(ti.field_types[@backingInt(tag)], val, writer);
                        try writer.writeByte(')');
                    },
                },
                else => unreachable,
            }
        }
    }.format;
}
