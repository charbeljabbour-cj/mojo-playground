"""POSIX locking and syncing through libc without private stdlib fields."""

from std.collections import Optional
from std.ffi import c_int, external_call, OwnedDLHandle
from std.memory import Pointer

comptime FilePointer = Pointer[NoneType, MutUntrackedOrigin]


struct LocalFile(Movable):
    var library: OwnedDLHandle
    var handle: Optional[FilePointer]

    def __init__(out self, var path: String, var mode: String) raises:
        self.library = OwnedDLHandle()
        self.handle = self.library.get_function[Optional[FilePointer]]("fopen")(
            path.as_c_string_span(), mode.as_c_string_span()
        )
        if not self.handle:
            raise Error("Cannot open local storage")

    def __deinit__(deinit self):
        if self.handle:
            try:
                _ = self.library.get_function[c_int]("fclose")(
                    self.handle.unsafe_value()
                )
            except:
                pass

    def __enter__(var self) -> Self:
        return self^

    def lock(self) raises:
        var fd = self.library.get_function[c_int]("fileno")(
            self.handle.unsafe_value()
        )
        if external_call["flock", c_int](fd, c_int(2)) != 0:
            raise Error("Cannot lock local storage")

    def sync(self) raises:
        var fd = self.library.get_function[c_int]("fileno")(
            self.handle.unsafe_value()
        )
        if external_call["fsync", c_int](fd) != 0:
            raise Error("Cannot sync local storage")
