package com.anigamesready.wolrelay;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.Locale;
import java.util.Map;
import java.util.TreeMap;

import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.SSLSocketFactory;
import javax.net.ssl.SNIHostName;

/**
 * Direct pinned TCP + TLS + HTTP transport for the StarDesk Gateway.
 * Keeps hostname/SNI/certificate verification enabled. No DNS fallback or trust-all path.
 */
public final class GatewayTransport {
    public static final String HOST = "ani-games-db-android-stage-gateway.anigamesready.workers.dev";
    private static final int PORT = 443;
    private static final String[] PINS = {"104.18.13.15", "104.18.12.15"};
    private static final int CONNECT_TIMEOUT_MS = 10000;
    private static final int READ_TIMEOUT_MS = 15000;
    private static final int MAX_HEADERS_BYTES = 32768;
    private static final int MAX_BODY_BYTES = 1024 * 1024;

    private GatewayTransport() {}

    public static JSONObject post(String path, JSONObject body, String bearerToken) throws IOException {
        if (path == null || !path.matches("^/stardesk/[A-Za-z0-9_./-]{1,180}$")) {
            throw new IOException("GATEWAY_PATH_NOT_ALLOWED");
        }
        byte[] requestBody = (body == null ? new JSONObject() : body).toString()
                .getBytes(StandardCharsets.UTF_8);
        if (requestBody.length > 65536) throw new IOException("GATEWAY_REQUEST_TOO_LARGE");

        Socket raw = connectPinned();
        SSLSocket tls = null;
        try {
            tls = (SSLSocket) ((SSLSocketFactory) SSLSocketFactory.getDefault())
                    .createSocket(raw, HOST, PORT, true);
            SSLParameters parameters = tls.getSSLParameters();
            parameters.setServerNames(java.util.Collections.singletonList(new SNIHostName(HOST)));
            tls.setSSLParameters(parameters);
            tls.setSoTimeout(READ_TIMEOUT_MS);
            tls.startHandshake();

            if (!HttpsURLConnection.getDefaultHostnameVerifier().verify(HOST, tls.getSession())) {
                throw new IOException("GATEWAY_TLS_HOSTNAME_VERIFICATION_FAILED");
            }

            OutputStream output = tls.getOutputStream();
            StringBuilder headers = new StringBuilder();
            headers.append("POST ").append(path).append(" HTTP/1.1\r\n");
            headers.append("Host: ").append(HOST).append("\r\n");
            headers.append("User-Agent: Ani-WoL-Relay/1.0.0\r\n");
            headers.append("Accept: application/json\r\n");
            headers.append("Accept-Encoding: identity\r\n");
            headers.append("Content-Type: application/json; charset=utf-8\r\n");
            headers.append("Connection: close\r\n");
            if (bearerToken != null && !bearerToken.isEmpty()) {
                if (!bearerToken.matches("^[A-Fa-f0-9]{64,128}$")) throw new IOException("RELAY_TOKEN_INVALID");
                headers.append("Authorization: Bearer ").append(bearerToken).append("\r\n");
            }
            headers.append("Content-Length: ").append(requestBody.length).append("\r\n\r\n");
            output.write(headers.toString().getBytes(StandardCharsets.US_ASCII));
            output.write(requestBody);
            output.flush();

            InputStream input = tls.getInputStream();
            String statusLine = readLine(input, 8192);
            if (statusLine == null || !statusLine.matches("HTTP/1\\.[01] [0-9]{3}.*")) {
                throw new IOException("GATEWAY_HTTP_STATUS_INVALID");
            }
            int statusCode;
            try { statusCode = Integer.parseInt(statusLine.substring(9, 12)); }
            catch (Exception ex) { throw new IOException("GATEWAY_HTTP_STATUS_INVALID", ex); }

            Map<String,String> responseHeaders = readHeaders(input);
            byte[] responseBody = readBody(input, responseHeaders);
            String text = new String(responseBody, StandardCharsets.UTF_8);
            JSONObject json;
            try { json = new JSONObject(text.isEmpty() ? "{}" : text); }
            catch (Exception ex) { throw new IOException("GATEWAY_INVALID_JSON", ex); }

            if (statusCode < 200 || statusCode >= 300 || json.optBoolean("ok", true) == false) {
                String error = json.optString("error", json.optString("message", "HTTP_" + statusCode));
                throw new GatewayApiException(error, statusCode);
            }
            return json;
        } finally {
            if (tls != null) {
                try { tls.close(); } catch (Exception ignored) {}
            } else {
                try { raw.close(); } catch (Exception ignored) {}
            }
        }
    }

    private static Socket connectPinned() throws IOException {
        IOException last = null;
        for (String pin : PINS) {
            Socket socket = new Socket();
            try {
                socket.connect(new InetSocketAddress(ipv4(pin), PORT), CONNECT_TIMEOUT_MS);
                socket.setTcpNoDelay(true);
                if (socket.getInetAddress() == null || !socket.getInetAddress().getHostAddress().equals(pin)) {
                    throw new IOException("GATEWAY_PIN_VALIDATION_FAILED");
                }
                return socket;
            } catch (IOException ex) {
                last = ex;
                try { socket.close(); } catch (IOException ignored) {}
            }
        }
        throw new IOException("CLOUDFLARE_PINNED_GATEWAY_CONNECT_FAILED", last);
    }

    private static InetAddress ipv4(String value) throws IOException {
        String[] parts = value.split("\\.");
        if (parts.length != 4) throw new IOException("GATEWAY_PIN_INVALID");
        byte[] bytes = new byte[4];
        for (int i = 0; i < 4; i++) {
            int n;
            try { n = Integer.parseInt(parts[i]); }
            catch (NumberFormatException ex) { throw new IOException("GATEWAY_PIN_INVALID", ex); }
            if (n < 0 || n > 255) throw new IOException("GATEWAY_PIN_INVALID");
            bytes[i] = (byte) n;
        }
        return InetAddress.getByAddress(bytes);
    }

    private static Map<String,String> readHeaders(InputStream input) throws IOException {
        Map<String,String> headers = new TreeMap<>(String.CASE_INSENSITIVE_ORDER);
        int total = 0;
        while (true) {
            String line = readLine(input, 8192);
            if (line == null) throw new EOFException("GATEWAY_HEADERS_TRUNCATED");
            total += line.length() + 2;
            if (total > MAX_HEADERS_BYTES) throw new IOException("GATEWAY_HEADERS_TOO_LARGE");
            if (line.isEmpty()) return headers;
            int colon = line.indexOf(':');
            if (colon <= 0) throw new IOException("GATEWAY_HEADER_INVALID");
            String name = line.substring(0, colon).trim();
            String value = line.substring(colon + 1).trim();
            if (headers.containsKey(name)) headers.put(name, headers.get(name) + "," + value);
            else headers.put(name, value);
        }
    }

    private static byte[] readBody(InputStream input, Map<String,String> headers) throws IOException {
        String transfer = headers.get("Transfer-Encoding");
        if (transfer != null && transfer.toLowerCase(Locale.ROOT).contains("chunked")) {
            return readChunked(input);
        }
        String length = headers.get("Content-Length");
        if (length != null) {
            long n;
            try { n = Long.parseLong(length); }
            catch (NumberFormatException ex) { throw new IOException("GATEWAY_CONTENT_LENGTH_INVALID", ex); }
            if (n < 0 || n > MAX_BODY_BYTES) throw new IOException("GATEWAY_BODY_TOO_LARGE");
            byte[] body = new byte[(int)n];
            readFully(input, body, 0, body.length);
            return body;
        }
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buffer = new byte[4096];
        int count;
        while ((count = input.read(buffer)) != -1) {
            if (out.size() + count > MAX_BODY_BYTES) throw new IOException("GATEWAY_BODY_TOO_LARGE");
            out.write(buffer, 0, count);
        }
        return out.toByteArray();
    }

    private static byte[] readChunked(InputStream input) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        while (true) {
            String line = readLine(input, 1024);
            if (line == null) throw new EOFException("GATEWAY_CHUNK_HEADER_TRUNCATED");
            String sizePart = line.split(";", 2)[0].trim();
            long size;
            try { size = Long.parseLong(sizePart, 16); }
            catch (NumberFormatException ex) { throw new IOException("GATEWAY_CHUNK_SIZE_INVALID", ex); }
            if (size < 0 || out.size() + size > MAX_BODY_BYTES) throw new IOException("GATEWAY_BODY_TOO_LARGE");
            if (size == 0) {
                while (true) {
                    String trailer = readLine(input, 8192);
                    if (trailer == null || trailer.isEmpty()) break;
                }
                return out.toByteArray();
            }
            byte[] chunk = new byte[(int)size];
            readFully(input, chunk, 0, chunk.length);
            out.write(chunk);
            expectCrlf(input);
        }
    }

    private static void expectCrlf(InputStream input) throws IOException {
        int a = input.read(), b = input.read();
        if (a != '\r' || b != '\n') throw new IOException("GATEWAY_CHUNK_TERMINATOR_INVALID");
    }

    private static void readFully(InputStream input, byte[] target, int offset, int length) throws IOException {
        int read = 0;
        while (read < length) {
            int n = input.read(target, offset + read, length - read);
            if (n < 0) throw new EOFException("GATEWAY_BODY_TRUNCATED");
            read += n;
        }
    }

    private static String readLine(InputStream input, int maxBytes) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        int previous = -1;
        while (out.size() <= maxBytes) {
            int value = input.read();
            if (value < 0) return out.size() == 0 ? null : out.toString(StandardCharsets.US_ASCII.name());
            if (previous == '\r' && value == '\n') {
                byte[] line = out.toByteArray();
                return new String(line, 0, Math.max(0, line.length - 1), StandardCharsets.US_ASCII);
            }
            out.write(value);
            previous = value;
        }
        throw new IOException("GATEWAY_LINE_TOO_LONG");
    }

    public static final class GatewayApiException extends IOException {
        public final int statusCode;
        public GatewayApiException(String message, int status) {
            super(message);
            statusCode = status;
        }
    }
}
