const std = @import("std");
const Io = std.Io;
const builtin = @import("builtin");

const buf_size = 32 * 1024;

const WinSocket = if (builtin.os.tag == .windows) struct {
    const ws2_32 = struct {
        const SOCKET = usize;
        const INVALID_SOCKET = ~@as(usize, 0);
        const AF_INET = 2;
        const SOCK_STREAM = 1;
        const IPPROTO_TCP = 6;
        extern "ws2_32" fn WSAStartup(wVersionRequested: u16, lpWSAData: *anyopaque) callconv(.winapi) c_int;
        extern "ws2_32" fn WSACleanup() callconv(.winapi) c_int;
        extern "ws2_32" fn socket(af: c_int, sock_type: c_int, protocol: c_int) callconv(.winapi) SOCKET;
        extern "ws2_32" fn connect(s: SOCKET, name: *const sockaddr_in, namelen: c_int) callconv(.winapi) c_int;
        extern "ws2_32" fn send(s: SOCKET, buf: [*]const u8, len: c_int, flags: c_int) callconv(.winapi) c_int;
        extern "ws2_32" fn recv(s: SOCKET, buf: [*]u8, len: c_int, flags: c_int) callconv(.winapi) c_int;
        extern "ws2_32" fn closesocket(s: SOCKET) callconv(.winapi) c_int;
    };

    const sockaddr_in = extern struct {
        family: u16,
        port: u16,
        addr: [4]u8,
        zero: [8]u8,
    };

    handle: ws2_32.SOCKET,
    reader: Io.Reader,
    writer: Io.Writer,
    read_buf: []u8,
    write_buf: []u8,

    fn open(read_buf: []u8, write_buf: []u8, host: []const u8, port: u16) !WinSocket {
        var wsa_data: [512]u8 align(8) = @splat(0);
        if (ws2_32.WSAStartup(0x0202, &wsa_data) != 0) return error.Unexpected;
        errdefer _ = ws2_32.WSACleanup();

        const ip = try Io.net.IpAddress.parse(host, port);
        const ip4 = switch (ip) {
            .ip4 => |v| v,
            .ip6 => return error.AddressFamilyUnsupported,
        };

        const handle = ws2_32.socket(ws2_32.AF_INET, ws2_32.SOCK_STREAM, ws2_32.IPPROTO_TCP);
        if (handle == ws2_32.INVALID_SOCKET) return error.Unexpected;
        errdefer _ = ws2_32.closesocket(handle);

        const sa: sockaddr_in = .{
            .family = ws2_32.AF_INET,
            .port = std.mem.nativeToBig(u16, ip4.port),
            .addr = ip4.bytes,
            .zero = @splat(0),
        };
        if (ws2_32.connect(handle, &sa, @sizeOf(sockaddr_in)) != 0) return error.ConnectionRefused;

        return .{
            .handle = handle,
            .reader = .{
                .vtable = &.{ .stream = readStream },
                .buffer = read_buf,
                .seek = 0,
                .end = 0,
            },
            .writer = .{
                .vtable = &.{ .drain = writeDrain },
                .buffer = write_buf,
                .end = 0,
            },
            .read_buf = read_buf,
            .write_buf = write_buf,
        };
    }

    fn close(self: *WinSocket) void {
        _ = ws2_32.closesocket(self.handle);
        _ = ws2_32.WSACleanup();
    }

    fn readStream(io_r: *Io.Reader, out: *Io.Writer, limit: Io.Limit) Io.Reader.StreamError!usize {
        const self: *WinSocket = @alignCast(@fieldParentPtr("reader", io_r));
        const dest = limit.slice(out.writableSliceGreedy(1) catch return error.WriteFailed);
        if (dest.len == 0) return 0;
        const want: c_int = @intCast(@min(dest.len, @as(usize, std.math.maxInt(c_int))));
        const n = ws2_32.recv(self.handle, dest.ptr, want, 0);
        if (n < 0) return error.ReadFailed;
        if (n == 0) return error.EndOfStream;
        const un: usize = @intCast(n);
        out.advance(un);
        return un;
    }

    fn sendAll(handle: ws2_32.SOCKET, data: []const u8) !void {
        var off: usize = 0;
        while (off < data.len) {
            const want: c_int = @intCast(@min(data.len - off, @as(usize, std.math.maxInt(c_int))));
            const n = ws2_32.send(handle, data[off..].ptr, want, 0);
            if (n <= 0) return error.WriteFailed;
            off += @intCast(n);
        }
    }

    fn writeDrain(io_w: *Io.Writer, data: []const []const u8, splat: usize) Io.Writer.Error!usize {
        const self: *WinSocket = @alignCast(@fieldParentPtr("writer", io_w));
        if (io_w.end > 0) {
            sendAll(self.handle, io_w.buffer[0..io_w.end]) catch return error.WriteFailed;
            io_w.end = 0;
        }
        var consumed: usize = 0;
        for (data, 0..) |slice, i| {
            const repeat = if (i == data.len - 1) splat else 1;
            var r: usize = 0;
            while (r < repeat) : (r += 1) {
                sendAll(self.handle, slice) catch return error.WriteFailed;
                consumed += slice.len;
            }
        }
        return consumed;
    }
} else struct {};

pub const Response = struct {
    status: u16,
    body: []u8,

    pub fn deinit(self: *Response, allocator: std.mem.Allocator) void {
        allocator.free(self.body);
        self.* = undefined;
    }
};

const Conn = struct {
    allocator: std.mem.Allocator,
    io: Io,
    stream: ?Io.net.Stream = null,
    stream_reader: Io.net.Stream.Reader = undefined,
    stream_writer: Io.net.Stream.Writer = undefined,
    win: WinSocket = undefined,
    tls: std.crypto.tls.Client,
    socket_read_buf: []u8,
    socket_write_buf: []u8,
    tls_read_buf: []u8,
    tls_write_buf: []u8,

    fn create(allocator: std.mem.Allocator, io: Io, host: []const u8, port: u16) !*Conn {
        const self = try allocator.create(Conn);
        errdefer allocator.destroy(self);

        const socket_read_buf = try allocator.alloc(u8, buf_size);
        errdefer allocator.free(socket_read_buf);
        const socket_write_buf = try allocator.alloc(u8, buf_size);
        errdefer allocator.free(socket_write_buf);
        const tls_read_buf = try allocator.alloc(u8, buf_size);
        errdefer allocator.free(tls_read_buf);
        const tls_write_buf = try allocator.alloc(u8, buf_size);
        errdefer allocator.free(tls_write_buf);

        self.* = .{
            .allocator = allocator,
            .io = io,
            .tls = undefined,
            .socket_read_buf = socket_read_buf,
            .socket_write_buf = socket_write_buf,
            .tls_read_buf = tls_read_buf,
            .tls_write_buf = tls_write_buf,
        };

        if (comptime builtin.os.tag == .windows) {
            self.win = try WinSocket.open(socket_read_buf, socket_write_buf, host, port);
        } else {
            const addr = try Io.net.IpAddress.parse(host, port);
            const stream = try addr.connect(io, .{ .mode = .stream });
            self.stream = stream;
            self.stream_reader = stream.reader(io, socket_read_buf);
            self.stream_writer = stream.writer(io, socket_write_buf);
        }
        errdefer {
            if (comptime builtin.os.tag == .windows) {
                self.win.close();
            } else if (self.stream) |s| {
                s.close(io);
            }
        }

        var entropy: [std.crypto.tls.Client.Options.entropy_len]u8 = undefined;
        io.random(&entropy);
        const now = Io.Clock.real.now(io);
        const reader_iface = if (comptime builtin.os.tag == .windows) &self.win.reader else &self.stream_reader.interface;
        const writer_iface = if (comptime builtin.os.tag == .windows) &self.win.writer else &self.stream_writer.interface;
        self.tls = try std.crypto.tls.Client.init(reader_iface, writer_iface, .{
            // The League client uses a self-signed certificate on localhost.
            .host = .no_verification,
            .ca = .no_verification,
            .read_buffer = self.tls_read_buf,
            .write_buffer = self.tls_write_buf,
            .entropy = &entropy,
            .realtime_now = now,
            .allow_truncation_attacks = true,
        });
        return self;
    }

    fn destroy(self: *Conn) void {
        const allocator = self.allocator;
        if (comptime builtin.os.tag == .windows) {
            self.win.close();
        } else if (self.stream) |s| {
            s.close(self.io);
        }
        allocator.free(self.socket_read_buf);
        allocator.free(self.socket_write_buf);
        allocator.free(self.tls_read_buf);
        allocator.free(self.tls_write_buf);
        allocator.destroy(self);
    }

    fn flush(self: *Conn) !void {
        try self.tls.writer.flush();
        if (comptime builtin.os.tag == .windows) {
            try self.win.writer.flush();
        } else {
            try self.stream_writer.interface.flush();
        }
    }

    fn writeAll(self: *Conn, data: []const u8) !void {
        try self.tls.writer.writeAll(data);
    }

    fn request(self: *Conn, method: []const u8, path: []const u8, body: ?[]const u8) !Response {
        const allocator = self.allocator;
        var head_buf: [2048]u8 = undefined;
        const head = if (body) |b|
            try std.fmt.bufPrint(&head_buf, "{s} {s} HTTP/1.1\r\nHost: 127.0.0.1:2999\r\nAccept: application/json\r\nContent-Type: application/json\r\nContent-Length: {d}\r\nConnection: keep-alive\r\n\r\n", .{ method, path, b.len })
        else
            try std.fmt.bufPrint(&head_buf, "{s} {s} HTTP/1.1\r\nHost: 127.0.0.1:2999\r\nAccept: application/json\r\nConnection: keep-alive\r\n\r\n", .{ method, path });

        try self.writeAll(head);
        if (body) |b| try self.writeAll(b);
        try self.flush();

        const reader = &self.tls.reader;
        var status: u16 = 0;
        {
            const line_raw = reader.takeDelimiterInclusive('\n') catch return error.BadResponse;
            const line = std.mem.trimEnd(u8, line_raw, "\r\n");
            var it = std.mem.splitScalar(u8, line, ' ');
            _ = it.next() orelse return error.BadResponse;
            const code = it.next() orelse return error.BadResponse;
            status = std.fmt.parseInt(u16, code, 10) catch return error.BadResponse;
        }

        var content_length: ?usize = null;
        var chunked = false;
        while (true) {
            const line_raw = reader.takeDelimiterInclusive('\n') catch return error.BadResponse;
            const line = std.mem.trimEnd(u8, line_raw, "\r\n");
            if (line.len == 0) break;
            const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
            const name = std.mem.trim(u8, line[0..colon], " \t");
            const value = std.mem.trim(u8, line[colon + 1 ..], " \t");
            if (std.ascii.eqlIgnoreCase(name, "content-length")) {
                content_length = std.fmt.parseInt(usize, value, 10) catch null;
            } else if (std.ascii.eqlIgnoreCase(name, "transfer-encoding")) {
                if (std.ascii.findIgnoreCase(value, "chunked") != null) chunked = true;
            }
        }

        if (status == 204 or status == 304) {
            return .{ .status = status, .body = try allocator.alloc(u8, 0) };
        }

        if (chunked) {
            var list: std.ArrayList(u8) = .empty;
            errdefer list.deinit(allocator);
            var tmp: [8192]u8 = undefined;
            while (true) {
                const size_raw = reader.takeDelimiterInclusive('\n') catch return error.BadResponse;
                const size_line = std.mem.trim(u8, size_raw, " \r");
                const semi = std.mem.indexOfScalar(u8, size_line, ';') orelse size_line.len;
                const size = std.fmt.parseInt(usize, size_line[0..semi], 16) catch return error.BadResponse;
                if (size == 0) {
                    // consume trailers
                    while (true) {
                        const trailer_raw = reader.takeDelimiterInclusive('\n') catch break;
                        if (std.mem.trim(u8, trailer_raw, "\r").len == 0) break;
                    }
                    break;
                }
                var remaining = size;
                while (remaining > 0) {
                    const n = @min(remaining, tmp.len);
                    try reader.readSliceAll(tmp[0..n]);
                    try list.appendSlice(allocator, tmp[0..n]);
                    remaining -= n;
                }
                var crlf: [2]u8 = undefined;
                try reader.readSliceAll(&crlf);
            }
            return .{ .status = status, .body = try list.toOwnedSlice(allocator) };
        }

        if (content_length) |len| {
            const body_out = try allocator.alloc(u8, len);
            errdefer allocator.free(body_out);
            if (len > 0) try reader.readSliceAll(body_out);
            return .{ .status = status, .body = body_out };
        }

        // No length: read until the server closes the connection.
        var list: std.ArrayList(u8) = .empty;
        errdefer list.deinit(allocator);
        var tmp: [4096]u8 = undefined;
        while (true) {
            const n = try reader.readSliceShort(&tmp);
            if (n == 0) break;
            try list.appendSlice(allocator, tmp[0..n]);
        }
        return .{ .status = status, .body = try list.toOwnedSlice(allocator) };
    }
};

pub const HttpClient = struct {
    allocator: std.mem.Allocator,
    io: Io,
    host: []const u8,
    port: u16,
    conn: ?*Conn = null,

    pub fn init(allocator: std.mem.Allocator, io: Io) HttpClient {
        return .{ .allocator = allocator, .io = io, .host = "127.0.0.1", .port = 2999 };
    }

    pub fn deinit(self: *HttpClient) void {
        self.disconnect();
    }

    pub fn disconnect(self: *HttpClient) void {
        if (self.conn) |c| {
            c.destroy();
            self.conn = null;
        }
    }

    fn ensureConnected(self: *HttpClient) !*Conn {
        if (self.conn) |c| return c;
        const c = try Conn.create(self.allocator, self.io, self.host, self.port);
        self.conn = c;
        return c;
    }

    fn requestOnce(self: *HttpClient, method: []const u8, path: []const u8, body: ?[]const u8) !Response {
        const c = try self.ensureConnected();
        return c.request(method, path, body);
    }

    pub fn request(self: *HttpClient, method: []const u8, path: []const u8, body: ?[]const u8) !Response {
        const had_conn = self.conn != null;
        return self.requestOnce(method, path, body) catch |err| {
            self.disconnect();
            if (!had_conn) return err;
            // Retry once with a fresh connection in case the pooled one was closed.
            return self.requestOnce(method, path, body) catch |err2| {
                self.disconnect();
                return err2;
            };
        };
    }

    pub fn get(self: *HttpClient, path: []const u8) !Response {
        return self.request("GET", path, null);
    }

    pub fn post(self: *HttpClient, path: []const u8, body: []const u8) !Response {
        return self.request("POST", path, body);
    }
};
