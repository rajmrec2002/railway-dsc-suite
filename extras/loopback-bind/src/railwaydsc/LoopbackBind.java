package railwaydsc;

import java.io.IOException;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.SocketAddress;

/**
 * CrisSigner and IREPSSigner open their WebSocket port on every network interface, so anyone on
 * the LAN could reach the signer and make it ask the user for the token PIN. Their pages only
 * ever connect to wss://127.0.0.1, so the patched org.java_websocket.server.WebSocketServer calls
 * this instead of ServerSocket.bind and the port is opened on 127.0.0.1 only.
 */
public final class LoopbackBind {
    private LoopbackBind() {}

    public static void bind(ServerSocket socket, SocketAddress address) throws IOException {
        if (address instanceof InetSocketAddress) {
            InetSocketAddress a = (InetSocketAddress) address;
            if (a.getAddress() != null && a.getAddress().isAnyLocalAddress()) {
                address = new InetSocketAddress(InetAddress.getByAddress(new byte[] {127, 0, 0, 1}), a.getPort());
            }
        }
        socket.bind(address);
    }
}
