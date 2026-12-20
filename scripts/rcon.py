#!/usr/bin/env python3
"""Minimal Minecraft RCON client. Usage: rcon.py <port> <password> <command...>
Reads commands from argv; prints the server's response. Exits nonzero if the
server is unreachable, so callers can branch on server-up vs server-down."""
import socket
import struct
import sys


def send(sock, req_id, ptype, payload):
    body = struct.pack("<ii", req_id, ptype) + payload.encode("utf-8") + b"\x00\x00"
    sock.sendall(struct.pack("<i", len(body)) + body)


def recv(sock):
    (length,) = struct.unpack("<i", sock.recv(4, socket.MSG_WAITALL))
    body = b""
    while len(body) < length:
        chunk = sock.recv(length - len(body))
        if not chunk:
            raise ConnectionError("connection closed")
        body += chunk
    req_id, ptype = struct.unpack("<ii", body[:8])
    return req_id, ptype, body[8:-2].decode("utf-8", "replace")


def main():
    port, password, command = int(sys.argv[1]), sys.argv[2], " ".join(sys.argv[3:])
    with socket.create_connection(("127.0.0.1", port), timeout=10) as sock:
        send(sock, 1, 3, password)
        req_id, _, _ = recv(sock)
        if req_id == -1:
            sys.exit("rcon: authentication failed")
        send(sock, 2, 2, command)
        _, _, response = recv(sock)
        print(response)


if __name__ == "__main__":
    try:
        main()
    except (ConnectionError, OSError) as e:
        sys.exit(f"rcon: {e}")
