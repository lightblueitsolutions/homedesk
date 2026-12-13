package com.lightblueit.homedesk.driver;

import android.Manifest;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.location.Location;
import android.net.ConnectivityManager;
import android.net.Network;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import androidx.annotation.NonNull;
import androidx.core.app.NotificationCompat;
import androidx.core.app.ServiceCompat;
import androidx.core.content.ContextCompat;
import com.google.android.gms.location.FusedLocationProviderClient;
import com.google.android.gms.location.LocationCallback;
import com.google.android.gms.location.LocationRequest;
import com.google.android.gms.location.LocationResult;
import com.google.android.gms.location.LocationServices;
import com.google.android.gms.location.Priority;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.List;
import java.util.Locale;
import java.util.TimeZone;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * The driver's location every 30 seconds while a job is in progress (Ibrahim's item 3), also with the
 * screen locked or the app closed: an Android foreground service with the "HomeDesk: tracking on"
 * notification the whole time. Points go to the phone's own store first and are sent from there,
 * so nothing is lost without signal (item 5). It stops when the job ends (the server says so), when
 * the driver signs out (the app says so, or the server refuses the pass), or when location is taken
 * away.
 */
public class TrackingService extends Service {

    static final String ACTION_START = "com.lightblueit.homedesk.driver.START";
    static final String ACTION_STOP = "com.lightblueit.homedesk.driver.STOP";
    static final String EXTRA_DISCARD = "discard";
    private static final String CHANNEL = "tracking";
    private static final int NOTIFICATION_ID = 4201;

    /** True while the service runs (read by the plugin's status call). */
    static volatile boolean running = false;

    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final Handler handler = new Handler(Looper.getMainLooper());
    private FusedLocationProviderClient fused;
    private TrackerState state;
    private PointStore store;
    private boolean receiving = false;
    private ConnectivityManager.NetworkCallback networkCallback;

    private final LocationCallback locationCallback = new LocationCallback() {
        @Override
        public void onLocationResult(@NonNull LocationResult result) {
            String job = state.activeJob();
            if (job == null) return;
            for (Location l : result.getLocations()) {
                Integer accuracy = l.hasAccuracy() ? Math.round(l.getAccuracy()) : null;
                store.add(job, l.getLatitude(), l.getLongitude(), accuracy, isoTime(l.getTime()));
            }
            flushSoon();
        }
    };

    private final Runnable retry = new Runnable() {
        @Override
        public void run() {
            flushSoon();
            handler.postDelayed(this, 60_000);
        }
    };

    static void start(Context context) {
        Intent i = new Intent(context, TrackingService.class).setAction(ACTION_START);
        ContextCompat.startForegroundService(context, i);
    }

    static void stop(Context context, boolean discard) {
        Intent i = new Intent(context, TrackingService.class).setAction(ACTION_STOP).putExtra(EXTRA_DISCARD, discard);
        context.startService(i);
    }

    @Override
    public void onCreate() {
        super.onCreate();
        state = new TrackerState(this);
        store = new PointStore(this);
        fused = LocationServices.getFusedLocationProviderClient(this);
        createChannel();
        watchNetwork();
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        String action = intent == null ? null : intent.getAction();
        if (ACTION_STOP.equals(action)) {
            if (intent.getBooleanExtra(EXTRA_DISCARD, false)) {
                // Sign-out: stop and forget the job, its pass and any unsent points.
                stopEverything(true);
                return START_NOT_STICKY;
            }
            // The job ended: no more points, but what is saved is still sent.
            state.stopTracking();
            stopLocation();
            if (store.count() == 0 || !goForeground()) {
                flushSoon();
                finishIfIdle();
                return START_NOT_STICKY;
            }
            running = true;
            flushSoon();
            return START_STICKY;
        }
        // A start from the app, or Android bringing the service back after it was stopped. Android
        // expects every start of a foreground service to show its notification at once.
        if (!goForeground()) {
            stopEverything(false);
            return START_NOT_STICKY;
        }
        running = true;
        if (state.activeJob() != null) startLocation();
        handler.removeCallbacks(retry);
        handler.postDelayed(retry, 60_000);
        flushSoon();
        return START_STICKY;
    }

    private boolean goForeground() {
        boolean tracking = state.activeJob() != null;
        Intent open = new Intent(this, MainActivity.class).setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP);
        PendingIntent tap = PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        Notification n = new NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_tracking)
            .setContentTitle(state.title())
            .setContentText(state.text())
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(tap)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .build();
        try {
            int type = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q ? ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION : 0;
            if (tracking && !hasLocation()) return false;
            ServiceCompat.startForeground(this, NOTIFICATION_ID, n, type);
            return true;
        } catch (RuntimeException e) {
            // Location was taken away, or Android refused a start from the background.
            return false;
        }
    }

    private boolean hasLocation() {
        return (
            ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        );
    }

    private void startLocation() {
        if (receiving || !hasLocation()) return;
        long every = state.intervalSeconds() * 1000L;
        LocationRequest request = new LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, every)
            .setMinUpdateIntervalMillis(every)
            .setMaxUpdateDelayMillis(every)
            .setWaitForAccurateLocation(false)
            .build();
        try {
            fused.requestLocationUpdates(request, locationCallback, Looper.getMainLooper());
            receiving = true;
        } catch (SecurityException e) {
            stopEverything(false);
        }
    }

    private void stopLocation() {
        if (!receiving) return;
        fused.removeLocationUpdates(locationCallback);
        receiving = false;
    }

    /** Sends what waits, job by job, on the worker thread. */
    private void flushSoon() {
        worker.execute(this::flush);
    }

    private void flush() {
        for (String job : store.jobsWaiting()) {
            String pass = state.pass(job);
            String url = state.uploadUrl(job);
            if (pass == null || url == null) {
                store.removeJob(job);
                continue;
            }
            while (true) {
                List<PointStore.Point> batch = store.oldest(job, Uploader.BATCH);
                if (batch.isEmpty()) break;
                Uploader.Outcome o = Uploader.send(url, pass, batch);
                if (o == Uploader.Outcome.RETRY) {
                    finishIfIdle();
                    return;
                }
                if (o == Uploader.Outcome.SIGNED_OUT) {
                    store.removeJob(job);
                    state.forgetJob(job);
                    if (state.activeJob() == null) handler.post(this::stopLocation);
                    break;
                }
                store.remove(batch);
                if (o == Uploader.Outcome.REFUSED) continue;
                if (o == Uploader.Outcome.SENT_JOB_CLOSED && job.equals(state.activeJob())) {
                    state.stopTracking();
                    handler.post(this::stopLocation);
                }
            }
            if (!job.equals(state.activeJob()) && store.oldest(job, 1).isEmpty()) state.forgetJob(job);
        }
        // A job still being tracked with nothing waiting: check it is still open now and then.
        String active = state.activeJob();
        if (active != null && store.count() == 0 && System.currentTimeMillis() - lastCheck > 120_000) {
            lastCheck = System.currentTimeMillis();
            Uploader.Outcome o = Uploader.send(state.uploadUrl(active), state.pass(active), java.util.Collections.emptyList());
            if (o == Uploader.Outcome.SENT_JOB_CLOSED || o == Uploader.Outcome.SIGNED_OUT) {
                state.forgetJob(active);
                handler.post(this::stopLocation);
            }
        }
        finishIfIdle();
    }

    private long lastCheck = 0;

    /** Nothing tracked and nothing waiting: the service and its notification go away. */
    private void finishIfIdle() {
        if (state.activeJob() == null && store.count() == 0) handler.post(() -> stopEverything(false));
    }

    private void stopEverything(boolean discard) {
        stopLocation();
        handler.removeCallbacks(retry);
        if (discard) {
            worker.execute(() -> {
                store.clear();
                state.clear();
            });
        } else {
            state.stopTracking();
        }
        running = false;
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE);
        stopSelf();
    }

    private void watchNetwork() {
        ConnectivityManager cm = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
        if (cm == null) return;
        networkCallback = new ConnectivityManager.NetworkCallback() {
            @Override
            public void onAvailable(@NonNull Network network) {
                // The signal is back: send what was saved.
                flushSoon();
            }
        };
        try {
            cm.registerDefaultNetworkCallback(networkCallback);
        } catch (RuntimeException e) {
            networkCallback = null;
        }
    }

    @Override
    public void onDestroy() {
        running = false;
        stopLocation();
        handler.removeCallbacks(retry);
        ConnectivityManager cm = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
        if (cm != null && networkCallback != null) {
            try {
                cm.unregisterNetworkCallback(networkCallback);
            } catch (RuntimeException e) {
                // Already gone.
            }
        }
        worker.shutdown();
        super.onDestroy();
    }

    @Override
    public void onTaskRemoved(Intent rootIntent) {
        // The driver swiped the app away: tracking goes on (the notification stays) until the job ends.
        super.onTaskRemoved(rootIntent);
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    private void createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return;
        NotificationChannel c = new NotificationChannel(CHANNEL, getString(R.string.tracking_channel), NotificationManager.IMPORTANCE_LOW);
        c.setDescription(getString(R.string.tracking_channel_description));
        c.setShowBadge(false);
        NotificationManager nm = getSystemService(NotificationManager.class);
        if (nm != null) nm.createNotificationChannel(c);
    }

    static String isoTime(long millis) {
        SimpleDateFormat f = new SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US);
        f.setTimeZone(TimeZone.getTimeZone("UTC"));
        return f.format(new Date(millis));
    }
}
