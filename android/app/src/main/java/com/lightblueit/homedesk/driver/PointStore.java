package com.lightblueit.homedesk.driver;

import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.database.sqlite.SQLiteOpenHelper;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;

/**
 * Points waiting to be sent, in the app's private database (Ibrahim's item 5: no signal, keep them on
 * the phone). Each point has its own id, so a point sent twice is saved once on the server.
 */
final class PointStore extends SQLiteOpenHelper {

    static final class Point {
        final String id;
        final double latitude;
        final double longitude;
        final Integer accuracy;
        final String recordedAt;

        Point(String id, double latitude, double longitude, Integer accuracy, String recordedAt) {
            this.id = id;
            this.latitude = latitude;
            this.longitude = longitude;
            this.accuracy = accuracy;
            this.recordedAt = recordedAt;
        }
    }

    /** Most points kept on the phone (about 3 days of one job's points every 30 seconds). */
    private static final int MAX_KEPT = 10000;

    PointStore(Context context) {
        super(context.getApplicationContext(), "homedesk_points.db", null, 1);
    }

    @Override
    public void onCreate(SQLiteDatabase db) {
        db.execSQL(
            "create table points (id text primary key, job_id text not null, latitude real not null, " +
            "longitude real not null, accuracy integer, recorded_at text not null, seq integer not null)"
        );
        db.execSQL("create index points_seq on points (seq)");
    }

    @Override
    public void onUpgrade(SQLiteDatabase db, int oldVersion, int newVersion) {
        // Version 1 only.
    }

    synchronized void add(String jobId, double latitude, double longitude, Integer accuracy, String recordedAt) {
        SQLiteDatabase db = getWritableDatabase();
        ContentValues v = new ContentValues();
        v.put("id", UUID.randomUUID().toString());
        v.put("job_id", jobId);
        v.put("latitude", latitude);
        v.put("longitude", longitude);
        if (accuracy != null) v.put("accuracy", accuracy);
        v.put("recorded_at", recordedAt);
        v.put("seq", System.currentTimeMillis());
        db.insert("points", null, v);
        // Never grow without limit: the oldest go first.
        db.execSQL(
            "delete from points where id in (select id from points order by seq desc limit -1 offset " + MAX_KEPT + ")"
        );
    }

    /** The jobs that have points waiting, oldest first. */
    synchronized List<String> jobsWaiting() {
        List<String> out = new ArrayList<>();
        try (Cursor c = getReadableDatabase().rawQuery("select job_id from points group by job_id order by min(seq)", null)) {
            while (c.moveToNext()) out.add(c.getString(0));
        }
        return out;
    }

    synchronized List<Point> oldest(String jobId, int limit) {
        List<Point> out = new ArrayList<>();
        try (
            Cursor c = getReadableDatabase()
                .rawQuery(
                    "select id, latitude, longitude, accuracy, recorded_at from points where job_id = ? order by seq limit ?",
                    new String[] { jobId, String.valueOf(limit) }
                )
        ) {
            while (c.moveToNext()) {
                out.add(
                    new Point(c.getString(0), c.getDouble(1), c.getDouble(2), c.isNull(3) ? null : c.getInt(3), c.getString(4))
                );
            }
        }
        return out;
    }

    synchronized void remove(List<Point> sent) {
        SQLiteDatabase db = getWritableDatabase();
        db.beginTransaction();
        try {
            for (Point p : sent) db.delete("points", "id = ?", new String[] { p.id });
            db.setTransactionSuccessful();
        } finally {
            db.endTransaction();
        }
    }

    synchronized int count() {
        try (Cursor c = getReadableDatabase().rawQuery("select count(*) from points", null)) {
            return c.moveToFirst() ? c.getInt(0) : 0;
        }
    }

    synchronized void removeJob(String jobId) {
        getWritableDatabase().delete("points", "job_id = ?", new String[] { jobId });
    }

    synchronized void clear() {
        getWritableDatabase().delete("points", null, null);
    }
}
