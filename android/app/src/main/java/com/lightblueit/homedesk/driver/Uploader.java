package com.lightblueit.homedesk.driver;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONObject;

/** Sends saved points to HomeDesk (POST /api/driver-app/points with the upload pass). */
final class Uploader {

    enum Outcome {
        /** Sent; the job is still open. */
        SENT,
        /** Sent; the job ended (or this phone is no longer its tracked person): stop tracking. */
        SENT_JOB_CLOSED,
        /** Signed out, or the pass is no longer valid: stop and forget the points. */
        SIGNED_OUT,
        /** The server will never take this batch (malformed or too large): drop it and go on. */
        REFUSED,
        /** No connection or a server problem: keep the points and try again later. */
        RETRY
    }

    static final int BATCH = 100;

    static Outcome send(String uploadUrl, String pass, List<PointStore.Point> points) {
        HttpURLConnection conn = null;
        try {
            JSONArray list = new JSONArray();
            for (PointStore.Point p : points) {
                JSONObject o = new JSONObject();
                o.put("id", p.id);
                o.put("latitude", p.latitude);
                o.put("longitude", p.longitude);
                if (p.accuracy != null) o.put("accuracy_m", p.accuracy.intValue());
                o.put("recorded_at", p.recordedAt);
                list.put(o);
            }
            byte[] body = new JSONObject().put("points", list).toString().getBytes(StandardCharsets.UTF_8);

            URL url = new URL(uploadUrl);
            if (!"https".equals(url.getProtocol())) return Outcome.SIGNED_OUT;
            conn = (HttpURLConnection) url.openConnection();
            conn.setRequestMethod("POST");
            conn.setConnectTimeout(15000);
            conn.setReadTimeout(20000);
            conn.setDoOutput(true);
            conn.setRequestProperty("Content-Type", "application/json");
            conn.setRequestProperty("Authorization", "Bearer " + pass);
            conn.setFixedLengthStreamingMode(body.length);
            try (OutputStream out = conn.getOutputStream()) {
                out.write(body);
            }
            int status = conn.getResponseCode();
            if (status == 401) return Outcome.SIGNED_OUT;
            // A batch the server refuses as it stands would block every later point if retried.
            if (status == 400 || status == 413) return Outcome.REFUSED;
            if (status != 200) return Outcome.RETRY;
            JSONObject answer = new JSONObject(read(conn.getInputStream()));
            return answer.optBoolean("jobOpen", false) ? Outcome.SENT : Outcome.SENT_JOB_CLOSED;
        } catch (Exception e) {
            return Outcome.RETRY;
        } finally {
            if (conn != null) conn.disconnect();
        }
    }

    private static String read(InputStream in) throws java.io.IOException {
        ByteArrayOutputStream buf = new ByteArrayOutputStream();
        byte[] chunk = new byte[4096];
        int n;
        while ((n = in.read(chunk)) > 0 && buf.size() < 65536) buf.write(chunk, 0, n);
        in.close();
        return buf.toString("UTF-8");
    }
}
