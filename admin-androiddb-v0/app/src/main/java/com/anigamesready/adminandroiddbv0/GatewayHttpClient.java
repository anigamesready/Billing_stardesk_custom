package com.anigamesready.adminandroiddbv0;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.URI;
import java.net.URISyntaxException;
import java.text.ParseException;
import java.text.SimpleDateFormat;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.Date;
import java.util.TimeZone;

import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLPeerUnverifiedException;
import javax.net.ssl.SSLSocket;

/**
 * DNS-independent HTTPS transport for the one fixed Ani Games Cloudflare Gateway.
 * Opens the pinned TCP socket first, performs TLS with the Gateway hostname/SNI,
 * verifies the certificate hostname, then sends a bounded HTTP/1.1 request.
 */
public final class GatewayHttpClient {
    private static final int HTTPS_PORT = 443;
    private static final int MAX_HEADER_BYTES = 32768;
    private static final int MAX_LINE_BYTES = 8192;

    private GatewayHttpClient() {}

    public static final class Response {
        public final int status;
        public final String body;
        private final Map<String, String> headers;

        private Response(int status, String body, Map<String, String> headers) {
            this.status = status;
            this.body = body;
            this.headers = headers;
        }

        public String header(String name) {
            return name == null ? null : headers.get(name.toLowerCase(Locale.ROOT));
        }

        public int retryAfterSeconds() {
            String value = header("retry-after");
            if (value == null || value.trim().isEmpty()) return 0;
            try {
                long seconds = Long.parseLong(value.trim());
                return seconds > 0 ? (int) Math.min(900, seconds) : 0;
            } catch (NumberFormatException ignored) {
                SimpleDateFormat format = new SimpleDateFormat(
                        "EEE, dd MMM yyyy HH:mm:ss zzz", Locale.US);
                format.setTimeZone(TimeZone.getTimeZone("GMT"));
                format.setLenient(false);
                try {
                    Date date = format.parse(value.trim());
                    if (date == null) return 0;
                    long remaining = date.getTime() - System.currentTimeMillis();
                    if (remaining <= 0) return 0;
                    return (int) Math.max(1, Math.min(900, (remaining + 999) / 1000));
                } catch (ParseException ignoredDate) {
                    return 0;
                }
            }
        }
    }

    public static Response execute(String rawUrl, String method, byte[] body,
                                   Map<String, String> requestHeaders,
                                   int readTimeoutMs, int maxResponseBytes) throws IOException {
        if (rawUrl == null || method == null || readTimeoutMs < 1000
                || maxResponseBytes < 1 || maxResponseBytes > 4 * 1024 * 1024) {
            throw new IOException("GATEWAY_REQUEST_ARGUMENT_INVALID");
        }

        final URI uri;
        try { uri = new URI(rawUrl); }
        catch (URISyntaxException ex) { throw new IOException("GATEWAY_URL_INVALID", ex); }

        if (!"https".equalsIgnoreCase(uri.getScheme())
                || !GatewayPinnedSocketFactory.isGatewayHost(uri.getHost())
                || (uri.getPort() != -1 && uri.getPort() != HTTPS_PORT)
                || uri.getRawUserInfo() != null || uri.getRawFragment() != null) {
            throw new IOException("GATEWAY_URL_NOT_ALLOWED");
        }

        String verb = method.toUpperCase(Locale.ROOT);
        if (!"GET".equals(verb) && !"POST".equals(verb)) {
            throw new IOException("GATEWAY_METHOD_NOT_ALLOWED");
        }
        byte[] payload = body == null ? new byte[0] : body;
        if (payload.length > 128 * 1024 || ("GET".equals(verb) && payload.length != 0)) {
            throw new IOException("GATEWAY_REQUEST_BODY_INVALID");
        }

        String target = uri.getRawPath();
        if (target == null || target.isEmpty()) target = "/";
        if (uri.getRawQuery() != null) target += "?" + uri.getRawQuery();
        if (!target.startsWith("/") || target.startsWith("//")
                || target.indexOf('\r') >= 0 || target.indexOf('\n') >= 0) {
            throw new IOException("GATEWAY_REQUEST_TARGET_INVALID");
        }

        SSLSocket socket = null;
        try {
            // This overload is intentionally called directly. It connects to an IP
            // literal via InetAddress.getByAddress and never resolves the Gateway DNS.
            socket = (SSLSocket) new GatewayPinnedSocketFactory().createSocket(
                    GatewayPinnedSocketFactory.GATEWAY_HOST, HTTPS_PORT);
            socket.setSoTimeout(readTimeoutMs);
            socket.startHandshake();

            if (!HttpsURLConnection.getDefaultHostnameVerifier().verify(
                    GatewayPinnedSocketFactory.GATEWAY_HOST, socket.getSession())) {
                throw new SSLPeerUnverifiedException("GATEWAY_CERT_HOSTNAME_MISMATCH");
            }

            OutputStream output = socket.getOutputStream();
            StringBuilder request = new StringBuilder(512);
            request.append(verb).append(' ').append(target).append(" HTTP/1.1\r\n");
            request.append("Host: ").append(GatewayPinnedSocketFactory.GATEWAY_HOST).append("\r\n");
            request.append("Connection: close\r\n");
            request.append("Accept: application/json\r\n");
            request.append("Accept-Encoding: identity\r\n");
            request.append("User-Agent: AniGamesReady-Android/1\r\n");

            if (requestHeaders != null) {
                for (Map.Entry<String, String> entry : requestHeaders.entrySet()) {
                    String name = entry.getKey();
                    String value = entry.getValue();
                    if (name == null || value == null || !name.matches("[A-Za-z0-9-]{1,64}")
                            || value.length() > 4096 || value.indexOf('\r') >= 0
                            || value.indexOf('\n') >= 0) {
                        throw new IOException("GATEWAY_REQUEST_HEADER_INVALID");
                    }
                    String lower = name.toLowerCase(Locale.ROOT);
                    if (!"authorization".equals(lower) && !"content-type".equals(lower)
                            && !"accept".equals(lower) && !"x-client-info".equals(lower)) {
                        throw new IOException("GATEWAY_REQUEST_HEADER_NOT_ALLOWED");
                    }
                    request.append(name).append(": ").append(value).append("\r\n");
                }
            }
            if ("POST".equals(verb)) {
                boolean hasContentType = false;
                if (requestHeaders != null) {
                    for (String key : requestHeaders.keySet()) {
                        if ("content-type".equalsIgnoreCase(key)) { hasContentType = true; break; }
                    }
                }
                if (!hasContentType) request.append("Content-Type: application/json; charset=utf-8\r\n");
                request.append("Content-Length: ").append(payload.length).append("\r\n");
            }
            request.append("\r\n");
            output.write(request.toString().getBytes(StandardCharsets.US_ASCII));
            if (payload.length > 0) output.write(payload);
            output.flush();

            InputStream input = socket.getInputStream();
            ParsedResponse parsed = readResponse(input, maxResponseBytes);
            return new Response(parsed.status,
                    new String(parsed.body, StandardCharsets.UTF_8), parsed.headers);
        } catch (SSLPeerUnverifiedException ex) {
            throw ex;
        } catch (IOException ex) {
            throw ex;
        } catch (Exception ex) {
            throw new IOException("GATEWAY_TRANSPORT_FAILED", ex);
        } finally {
            if (socket != null) {
                try { socket.close(); } catch (IOException ignored) {}
            }
        }
    }

    private static final class ParsedResponse {
        int status;
        byte[] body;
        Map<String, String> headers;
    }

    private static ParsedResponse readResponse(InputStream input, int maxBodyBytes) throws IOException {
        int status = -1;
        Map<String, String> headers = null;

        // Handle a bounded number of informational responses (except protocol switch).
        for (int attempt = 0; attempt < 3; attempt++) {
            String statusLine = readLine(input, MAX_LINE_BYTES);
            String[] fields = statusLine.split(" ", 3);
            if (fields.length < 2 || !fields[0].matches("HTTP/1\\.[01]")) {
                throw new IOException("GATEWAY_HTTP_STATUS_INVALID");
            }
            try { status = Integer.parseInt(fields[1]); }
            catch (NumberFormatException ex) { throw new IOException("GATEWAY_HTTP_STATUS_INVALID", ex); }
            if (status < 100 || status > 599) throw new IOException("GATEWAY_HTTP_STATUS_INVALID");

            headers = new LinkedHashMap<>();
            int total = statusLine.length();
            while (true) {
                String line = readLine(input, MAX_LINE_BYTES);
                total += line.length() + 2;
                if (total > MAX_HEADER_BYTES) throw new IOException("GATEWAY_RESPONSE_HEADERS_TOO_LARGE");
                if (line.isEmpty()) break;
                int colon = line.indexOf(':');
                if (colon <= 0) throw new IOException("GATEWAY_RESPONSE_HEADER_INVALID");
                String name = line.substring(0, colon).trim().toLowerCase(Locale.ROOT);
                String value = line.substring(colon + 1).trim();
                if (!name.matches("[a-z0-9-]{1,64}") || value.length() > 8192) {
                    throw new IOException("GATEWAY_RESPONSE_HEADER_INVALID");
                }
                String previous = headers.get(name);
                headers.put(name, previous == null ? value : previous + ", " + value);
            }
            if (status < 100 || status >= 200 || status == 101) break;
        }

        byte[] body;
        String transferEncoding = headers.getOrDefault("transfer-encoding", "");
        String contentLengthValue = headers.get("content-length");
        if (status == 204 || status == 304 || (status >= 100 && status < 200)) {
            body = new byte[0];
        } else if (transferEncoding.toLowerCase(Locale.ROOT).contains("chunked")) {
            body = readChunked(input, maxBodyBytes);
        } else if (contentLengthValue != null) {
            long length;
            try { length = Long.parseLong(contentLengthValue.trim()); }
            catch (NumberFormatException ex) { throw new IOException("GATEWAY_CONTENT_LENGTH_INVALID", ex); }
            if (length < 0 || length > maxBodyBytes) throw new IOException("GATEWAY_RESPONSE_TOO_LARGE");
            body = readExact(input, (int) length);
        } else {
            body = readToEnd(input, maxBodyBytes);
        }

        ParsedResponse parsed = new ParsedResponse();
        parsed.status = status;
        parsed.headers = headers;
        parsed.body = body;
        return parsed;
    }

    private static byte[] readChunked(InputStream input, int maxBytes) throws IOException {
        ByteArrayOutputStream output = new ByteArrayOutputStream();
        while (true) {
            String sizeLine = readLine(input, MAX_LINE_BYTES);
            int extension = sizeLine.indexOf(';');
            String sizeText = (extension >= 0 ? sizeLine.substring(0, extension) : sizeLine).trim();
            long size;
            try { size = Long.parseLong(sizeText, 16); }
            catch (NumberFormatException ex) { throw new IOException("GATEWAY_CHUNK_SIZE_INVALID", ex); }
            if (size < 0 || size > maxBytes - output.size()) {
                throw new IOException("GATEWAY_RESPONSE_TOO_LARGE");
            }
            if (size == 0) {
                int trailerBytes = 0;
                while (true) {
                    String trailer = readLine(input, MAX_LINE_BYTES);
                    trailerBytes += trailer.length() + 2;
                    if (trailerBytes > MAX_HEADER_BYTES) throw new IOException("GATEWAY_TRAILERS_TOO_LARGE");
                    if (trailer.isEmpty()) break;
                    if (trailer.indexOf(':') <= 0) throw new IOException("GATEWAY_RESPONSE_TRAILER_INVALID");
                }
                break;
            }
            output.write(readExact(input, (int) size));
            int cr = input.read();
            int lf = input.read();
            if (cr != '\r' || lf != '\n') throw new IOException("GATEWAY_CHUNK_TERMINATOR_INVALID");
        }
        return output.toByteArray();
    }

    private static byte[] readExact(InputStream input, int length) throws IOException {
        byte[] result = new byte[length];
        int offset = 0;
        while (offset < length) {
            int count = input.read(result, offset, length - offset);
            if (count < 0) throw new IOException("GATEWAY_RESPONSE_TRUNCATED");
            offset += count;
        }
        return result;
    }

    private static byte[] readToEnd(InputStream input, int maxBytes) throws IOException {
        ByteArrayOutputStream output = new ByteArrayOutputStream();
        byte[] buffer = new byte[8192];
        int count;
        while ((count = input.read(buffer)) != -1) {
            if (count > maxBytes - output.size()) throw new IOException("GATEWAY_RESPONSE_TOO_LARGE");
            output.write(buffer, 0, count);
        }
        return output.toByteArray();
    }

    private static String readLine(InputStream input, int maxBytes) throws IOException {
        ByteArrayOutputStream output = new ByteArrayOutputStream();
        boolean carriageReturn = false;
        while (true) {
            int value = input.read();
            if (value < 0) throw new IOException("GATEWAY_RESPONSE_UNEXPECTED_EOF");
            if (carriageReturn) {
                if (value != '\n') throw new IOException("GATEWAY_RESPONSE_LINE_ENDING_INVALID");
                return output.toString(StandardCharsets.US_ASCII.name());
            }
            if (value == '\r') {
                carriageReturn = true;
            } else {
                if (output.size() >= maxBytes) throw new IOException("GATEWAY_RESPONSE_LINE_TOO_LARGE");
                output.write(value);
            }
        }
    }
}
