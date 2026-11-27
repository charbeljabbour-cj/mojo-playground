"""Linux nonblocking sockets for the custom Mojo HTTP event loop.

Only libc is used; no C source, framework, Python, private stdlib internals, or
unfinished Mojo async runtime APIs are required. Constants/layouts below are
Linux ABI values. This transport deliberately rejects other operating systems.
"""

from std.collections import Optional
from std.ffi import c_int, c_size_t, c_ssize_t, external_call, get_errno
from std.memory import Pointer
from std.sys import CompilationTarget

comptime READABLE: Int16 = 1
comptime WRITABLE: Int16 = 4
comptime FAILED: Int16 = 8 | 32
comptime HANGUP: Int16 = 16
comptime FLAGS: c_int = 2048 | 524288  # SOCK_NONBLOCK | SOCK_CLOEXEC


@fieldwise_init
struct PollSlot(Copyable, Movable):
    var fd: c_int
    var events: Int16
    var revents: Int16


def would_block() -> Bool:
    return Int(get_errno().value) == 11  # EAGAIN == EWOULDBLOCK on Linux.


struct Socket(Movable):
    var fd: c_int

    def __init__(out self, fd: c_int):
        self.fd = fd

    def __deinit__(deinit self):
        if self.fd >= 0:
            _ = external_call["close", c_int](self.fd)

    def close(mut self):
        if self.fd >= 0:
            _ = external_call["close", c_int](self.fd)
            self.fd = -1

    def receive(self, mut buffer: List[UInt8]) raises -> Int:
        var count = external_call["recv", c_ssize_t](
            self.fd, buffer.unsafe_ptr(), c_size_t(len(buffer)), c_int(0)
        )
        if count < 0:
            if would_block() or Int(get_errno().value) == 4:
                return -1
            raise Error("Socket read failed")
        return Int(count)

    def send(self, bytes: ImmSpan[UInt8, _]) raises -> Int:
        var count = external_call["send", c_ssize_t](
            self.fd, bytes.unsafe_ptr(), c_size_t(len(bytes)), c_int(16384)
        )  # MSG_NOSIGNAL
        if count < 0:
            if would_block() or Int(get_errno().value) == 4:
                return -1
            raise Error("Socket write failed")
        return Int(count)

    def accept(self) raises -> Optional[Socket]:
        var fd = external_call["accept4", c_int](
            self.fd,
            Optional[Pointer[NoneType, MutUntrackedOrigin]](),
            Optional[Pointer[UInt32, MutUntrackedOrigin]](),
            FLAGS,
        )
        if fd < 0:
            if would_block() or Int(get_errno().value) == 4:
                return None
            raise Error("Socket accept failed")
        return Socket(fd)


def listen(port: UInt16) raises -> Socket:
    comptime if not CompilationTarget.is_linux():
        raise Error("The custom nonblocking transport currently requires Linux")
    var fd = external_call["socket", c_int](
        c_int(2), c_int(1) | FLAGS, c_int(0)
    )
    if fd < 0:
        raise Error("Cannot open listening socket")
    var socket = Socket(fd)
    var enabled = c_int(1)
    if (
        external_call["setsockopt", c_int](
            fd, c_int(1), c_int(2), Pointer(to=enabled), UInt32(4)
        )
        != 0
    ):
        raise Error("Cannot configure listening socket")
    var address = Array[UInt8, 16](fill=0)
    address[0] = 2  # AF_INET (little-endian Linux hosts supported by Mojo).
    address[2] = UInt8(port >> 8)
    address[3] = UInt8(port & 255)
    address[4] = 127
    address[7] = 1
    if external_call["bind", c_int](fd, address.unsafe_ptr(), UInt32(16)) != 0:
        raise Error("Cannot bind helpdesk port")
    if external_call["listen", c_int](fd, c_int(128)) != 0:
        raise Error("Cannot listen on helpdesk port")
    return socket^


def wait(mut slots: List[PollSlot], timeout_ms: Int) raises:
    var count = external_call["poll", c_int](
        slots.unsafe_ptr(), c_size_t(len(slots)), c_int(timeout_ms)
    )
    if count < 0 and Int(get_errno().value) != 4:
        raise Error("Socket readiness poll failed")
