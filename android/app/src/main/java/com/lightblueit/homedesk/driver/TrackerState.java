package com.lightblueit.homedesk.driver;

import android.content.Context;
import android.content.SharedPreferences;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * What the tracker needs to keep working after the app is closed: the job being tracked, the upload
 * pass of each job that still has points to send, the upload address and the notification text.
 * Kept in the app's private storage (no other app can read it; excluded from backups). A job's pass
 * is forgotten once the job is no longer tracked and its points are sent.
 */
final class TrackerState {

    private static final String FILE = "homedesk_tracker";
    private final SharedPreferences prefs;

    TrackerState(Context context) {
        prefs = context.getApplicationContext().getSharedPreferences(FILE, Context.MODE_PRIVATE);
    }

    synchronized void start(String pass, String jobId, String uploadUrl, int intervalSeconds, String title, String text) {
        JSONObject passes = passes();
        try {
            passes.put(jobId, new JSONObject().put("pass", pass).put("url", uploadUrl));
        } catch (JSONException e) {
            // Plain strings never fail here.
        }
        prefs
            .edit()
            .putString("passes", passes.toString())
            .putString("job_id", jobId)
            .putInt("interval", intervalSeconds)
            .putString("title", title)
            .putString("text", text)
            .apply();
    }

    /** No job is tracked any more. Passes stay only for jobs whose points still wait. */
    synchronized void stopTracking() {
        prefs.edit().remove("job_id").apply();
    }

    synchronized void forgetJob(String jobId) {
        JSONObject passes = passes();
        passes.remove(jobId);
        SharedPreferences.Editor e = prefs.edit().putString("passes", passes.toString());
        if (jobId.equals(prefs.getString("job_id", null))) e.remove("job_id");
        e.apply();
    }

    /** Sign-out: forget everything. */
    synchronized void clear() {
        boolean asked = askedLocation();
        prefs.edit().clear().putBoolean("asked_location", asked).apply();
    }

    synchronized String activeJob() {
        return prefs.getString("job_id", null);
    }

    synchronized String pass(String jobId) {
        JSONObject o = passes().optJSONObject(jobId);
        return o == null ? null : o.optString("pass", null);
    }

    synchronized String uploadUrl(String jobId) {
        JSONObject o = passes().optJSONObject(jobId);
        return o == null ? null : o.optString("url", null);
    }

    int intervalSeconds() {
        return Math.max(10, prefs.getInt("interval", 30));
    }

    String title() {
        return prefs.getString("title", "HomeDesk: tracking on");
    }

    String text() {
        return prefs.getString("text", "Sharing your location until the job ends.");
    }

    boolean askedLocation() {
        return prefs.getBoolean("asked_location", false);
    }

    void setAskedLocation() {
        prefs.edit().putBoolean("asked_location", true).apply();
    }

    private JSONObject passes() {
        try {
            return new JSONObject(prefs.getString("passes", "{}"));
        } catch (JSONException e) {
            return new JSONObject();
        }
    }
}
