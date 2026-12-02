//! Fila de jobs com paralelismo nos núcleos do aparelho.
//! Usada pelos estágios de build (lift/compile por unidade) e pelo cache incremental.
const std = @import("std");

pub fn JobQueue(comptime T: type) type {
    return struct {
        const Self = @This();
        alloc: std.mem.Allocator,
        mutex: std.Thread.Mutex = .{},
        cond: std.Thread.Condition = .{},
        items: std.ArrayListUnmanaged(T) = .{},
        closed: bool = false,

        pub fn init(alloc: std.mem.Allocator) Self {
            return .{ .alloc = alloc };
        }
        pub fn deinit(self: *Self) void {
            self.items.deinit(self.alloc);
        }
        pub fn push(self: *Self, item: T) !void {
            self.mutex.lock();
            defer self.mutex.unlock();
            try self.items.append(self.alloc, item);
            self.cond.signal();
        }
        pub fn pop(self: *Self) ?T {
            self.mutex.lock();
            defer self.mutex.unlock();
            while (self.items.items.len == 0 and !self.closed) self.cond.wait(&self.mutex);
            if (self.items.items.len == 0) return null;
            return self.items.orderedRemove(0);
        }
        pub fn close(self: *Self) void {
            self.mutex.lock();
            defer self.mutex.unlock();
            self.closed = true;
            self.cond.broadcast();
        }
    };
}
