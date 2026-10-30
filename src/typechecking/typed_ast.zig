pub const ResolvedType = union(enum) {};

pub const TypedStmt = union(enum) {};

pub const TypedExpr = struct {
    typ: ResolvedType,
    val: union(enum) {},
};
