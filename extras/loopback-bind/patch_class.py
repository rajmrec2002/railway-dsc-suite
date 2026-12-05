#!/usr/bin/env python3
"""Redirects the single ServerSocket.bind call in Java-WebSocket's WebSocketServer.run() to
railwaydsc.LoopbackBind.bind. Appends 6 constant-pool entries and rewrites one 3-byte
instruction (invokevirtual -> invokestatic, same length and stack effect), so no code offset,
branch or stack map changes.  usage: patch_class.py IN.class OUT.class"""
import struct, sys

SIZES = {3: 4, 4: 4, 5: 8, 6: 8, 7: 2, 8: 2, 9: 4, 10: 4, 11: 4, 12: 4, 15: 3, 16: 2, 17: 4, 18: 4, 19: 2, 20: 2}


def patch(data):
    assert data[:4] == b"\xca\xfe\xba\xbe", "not a class file"
    count = struct.unpack(">H", data[8:10])[0]
    pos, i, pool = 10, 1, {}
    while i < count:
        tag = data[pos]
        if tag == 1:
            n = struct.unpack(">H", data[pos + 1:pos + 3])[0]
            pool[i] = (1, data[pos + 3:pos + 3 + n].decode("utf-8", "replace"))
            pos += 3 + n
        else:
            pool[i] = (tag, data[pos + 1:pos + 1 + SIZES[tag]])
            pos += 1 + SIZES[tag]
        i += 2 if tag in (5, 6) else 1
    end = pos

    def utf(idx):
        return pool[idx][1]

    def ref(idx):                      # Methodref -> (class, name, descriptor)
        c, nt = struct.unpack(">HH", pool[idx][1])
        n, d = struct.unpack(">HH", pool[nt][1])
        return utf(struct.unpack(">H", pool[c][1])[0]), utf(n), utf(d)

    targets = [k for k, v in pool.items() if v[0] == 10 and ref(k) ==
               ("java/net/ServerSocket", "bind", "(Ljava/net/SocketAddress;)V")]
    assert len(targets) == 1, f"expected one ServerSocket.bind(SocketAddress) ref, found {len(targets)}"
    old = bytes([0xB6]) + struct.pack(">H", targets[0])
    body = data[end:]
    assert body.count(old) == 1, f"expected one invokevirtual of it, found {body.count(old)}"

    def u(s):
        b = s.encode()
        return b"\x01" + struct.pack(">H", len(b)) + b
    k = count                          # first new index
    new = (u("railwaydsc/LoopbackBind") + b"\x07" + struct.pack(">H", k) +
           u("bind") + u("(Ljava/net/ServerSocket;Ljava/net/SocketAddress;)V") +
           b"\x0c" + struct.pack(">HH", k + 2, k + 3) + b"\x0a" + struct.pack(">HH", k + 1, k + 4))
    body = body.replace(old, bytes([0xB8]) + struct.pack(">H", k + 5))
    return data[:8] + struct.pack(">H", count + 6) + data[10:end] + new + body


if __name__ == "__main__":
    src, dst = sys.argv[1:3]
    out = patch(open(src, "rb").read())
    open(dst, "wb").write(out)
