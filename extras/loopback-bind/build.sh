#!/usr/bin/env bash
# Rebuilds loopback-bind.jar from the WebSocketServer class inside a CrisSigner/IREPSSigner jar
# (Java-WebSocket, MIT licence; both signers ship the same build) + src/. Needs a JDK 11-17.
# usage: build.sh /path/to/crissigner_app.jar
set -euo pipefail
cd "$(dirname "$0")"
JDK=${JDK:-/usr/lib/jvm/java-17-openjdk-amd64}
WSS_SHA=abb4c598e6b6a63ff8db1e31f0fa7ee56a15e48b08ad2188d172eb551c9ee27a
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir -p "$t/c/org/java_websocket/server"
unzip -p "$1" org/java_websocket/server/WebSocketServer.class > "$t/orig.class"
got=$(sha256sum "$t/orig.class" | cut -d' ' -f1)
[ "$got" = "$WSS_SHA" ] || { echo "unexpected WebSocketServer.class ($got)"; exit 1; }
python3 -I patch_class.py "$t/orig.class" "$t/c/org/java_websocket/server/WebSocketServer.class"
"$JDK/bin/javac" --release 8 -d "$t/c" src/railwaydsc/LoopbackBind.java
find "$t/c" -exec touch -d 2026-12-05T00:00:00Z {} +
"$JDK/bin/jar" --create --file loopback-bind.jar --date=2026-12-05T00:00:00Z -C "$t/c" .
sha256sum loopback-bind.jar
