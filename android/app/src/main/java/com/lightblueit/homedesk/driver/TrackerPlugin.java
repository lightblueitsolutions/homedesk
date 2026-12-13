package com.lightblueit.homedesk.driver;

import android.Manifest;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;
import androidx.core.app.ActivityCompat;
import androidx.core.content.ContextCompat;
import com.getcapacitor.JSObject;
import com.getcapacitor.PermissionState;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;
import com.getcapacitor.annotation.Permission;
import com.getcapacitor.annotation.PermissionCallback;

/**
 * The bridge between the driver screens (src/modules/driver-app/native.ts) and the tracker service.
 * The screens can ask for permissions, start tracking a job with the upload pass the server gave,
 * stop it, and read its state. They cannot read the saved points.
 */
@CapacitorPlugin(
    name = "HomeDeskTracker",
    permissions = {
        @Permission(alias = "location", strings = { Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION }),
        @Permission(alias = "background", strings = { "android.permission.ACCESS_BACKGROUND_LOCATION" }),
        @Permission(alias = "notifications", strings = { "android.permission.POST_NOTIFICATIONS" })
    }
)
public class TrackerPlugin extends Plugin {

    private TrackerState state() {
        return new TrackerState(getContext());
    }

    private boolean granted(String permission) {
        return ContextCompat.checkSelfPermission(getContext(), permission) == PackageManager.PERMISSION_GRANTED;
    }

    /** always / while_using / denied / unknown, and the notification state. */
    private JSObject permissionAnswer() {
        String location;
        boolean foreground = granted(Manifest.permission.ACCESS_FINE_LOCATION) || granted(Manifest.permission.ACCESS_COARSE_LOCATION);
        if (foreground) {
            boolean always = Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || granted("android.permission.ACCESS_BACKGROUND_LOCATION");
            location = always ? "always" : "while_using";
        } else if (
            state().askedLocation() &&
            getActivity() != null &&
            !ActivityCompat.shouldShowRequestPermissionRationale(getActivity(), Manifest.permission.ACCESS_FINE_LOCATION)
        ) {
            // Asked before and Android will not ask again: only the app settings can change it.
            location = "denied";
        } else {
            location = "unknown";
        }
        String notifications;
        if (Build.VERSION.SDK_INT < 33 || granted("android.permission.POST_NOTIFICATIONS")) {
            notifications = "granted";
        } else {
            notifications = getPermissionState("notifications") == PermissionState.DENIED ? "denied" : "prompt";
        }
        JSObject o = new JSObject();
        o.put("location", location);
        o.put("notifications", notifications);
        return o;
    }

    @PluginMethod
    public void permission(PluginCall call) {
        call.resolve(permissionAnswer());
    }

    @PluginMethod
    public void requestLocation(PluginCall call) {
        state().setAskedLocation();
        if (granted(Manifest.permission.ACCESS_FINE_LOCATION)) {
            call.resolve(permissionAnswer());
            return;
        }
        requestPermissionForAlias("location", call, "permissionAnswered");
    }

    /**
     * "Allow all the time". Android 10 asks in a dialog; Android 11 and later open the app's location
     * setting, where the driver picks it. Asked only after location while using the app was given.
     */
    @PluginMethod
    public void requestBackground(PluginCall call) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || granted("android.permission.ACCESS_BACKGROUND_LOCATION")) {
            call.resolve(permissionAnswer());
            return;
        }
        if (!granted(Manifest.permission.ACCESS_FINE_LOCATION) && !granted(Manifest.permission.ACCESS_COARSE_LOCATION)) {
            call.resolve(permissionAnswer());
            return;
        }
        if (getPermissionState("background") == PermissionState.DENIED) {
            openAppSettings();
            call.resolve(permissionAnswer());
            return;
        }
        requestPermissionForAlias("background", call, "permissionAnswered");
    }

    @PluginMethod
    public void requestNotifications(PluginCall call) {
        if (Build.VERSION.SDK_INT < 33 || granted("android.permission.POST_NOTIFICATIONS")) {
            call.resolve(permissionAnswer());
            return;
        }
        if (getPermissionState("notifications") == PermissionState.DENIED) {
            openAppSettings();
            call.resolve(permissionAnswer());
            return;
        }
        requestPermissionForAlias("notifications", call, "permissionAnswered");
    }

    @PermissionCallback
    private void permissionAnswered(PluginCall call) {
        call.resolve(permissionAnswer());
    }

    @PluginMethod
    public void openSettings(PluginCall call) {
        openAppSettings();
        call.resolve();
    }

    private void openAppSettings() {
        Intent i = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", getContext().getPackageName(), null));
        i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        getContext().startActivity(i);
    }

    @PluginMethod
    public void start(PluginCall call) {
        String pass = call.getString("pass");
        String jobId = call.getString("jobId");
        String uploadUrl = call.getString("uploadUrl");
        Integer interval = call.getInt("intervalSeconds", 30);
        if (pass == null || jobId == null || uploadUrl == null || !uploadUrl.startsWith("https://")) {
            call.reject("Missing pass, job or upload address.");
            return;
        }
        // The pass only ever goes back to the HomeDesk site this app loads (review N5).
        String appUrl = getBridge().getConfig().getServerUrl();
        String appHost = appUrl == null ? null : Uri.parse(appUrl).getHost();
        if (appHost == null || !appHost.equalsIgnoreCase(Uri.parse(uploadUrl).getHost())) {
            call.reject("Upload address is not the HomeDesk site.");
            return;
        }
        if (!granted(Manifest.permission.ACCESS_FINE_LOCATION) && !granted(Manifest.permission.ACCESS_COARSE_LOCATION)) {
            call.reject("Location is not allowed.", "permission");
            return;
        }
        state()
            .start(
                pass,
                jobId,
                uploadUrl,
                interval == null ? 30 : interval,
                call.getString("notificationTitle", "HomeDesk: tracking on"),
                call.getString("notificationText", "Sharing your location until the job ends.")
            );
        TrackingService.start(getContext());
        call.resolve(statusAnswer(true));
    }

    @PluginMethod
    public void stop(PluginCall call) {
        boolean discard = Boolean.TRUE.equals(call.getBoolean("discardQueue", false));
        if (discard) {
            // Sign-out: forget at once, even if the service is not running.
            new PointStore(getContext()).clear();
            state().clear();
        }
        TrackingService.stop(getContext(), discard);
        call.resolve(statusAnswer(false));
    }

    @PluginMethod
    public void status(PluginCall call) {
        call.resolve(statusAnswer(TrackingService.running));
    }

    private JSObject statusAnswer(boolean running) {
        String job = state().activeJob();
        JSObject o = new JSObject();
        o.put("running", running && job != null);
        o.put("jobId", job);
        o.put("queued", new PointStore(getContext()).count());
        return o;
    }
}
