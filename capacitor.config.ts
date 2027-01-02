import type { CapacitorConfig } from "@capacitor/cli";

// Android driver app (Ibrahim, 13 Dec 2026; DL-4201). One codebase: the app is a thin Android shell
// that opens the live HomeDesk web app (the same deployment, the same sign-in, the same database)
// and adds what a browser cannot do: location every 30 seconds with the screen locked or the app
// closed, a "tracking on" notification and a queue on the phone without signal.
//
// The address can be changed for a test build without editing code:
//   HOMEDESK_APP_URL=https://<preview>.vercel.app npx cap sync android
const appUrl = process.env.HOMEDESK_APP_URL ?? "https://homedesk-gray.vercel.app";

const config: CapacitorConfig = {
  appId: "com.lightblueit.homedesk.driver",
  appName: "HomeDesk Driver",
  // Only the "no connection" page ships inside the app; everything else comes from appUrl.
  webDir: "driver-app/www",
  server: {
    url: `${appUrl}/field`,
    cleartext: false,
    errorPath: "index.html",
    // Links to any other site (maps, WhatsApp, phone) open outside the app.
    allowNavigation: [],
  },
  android: {
    // The web app knows it runs inside the app from this word (src/modules/driver-app/model.ts).
    appendUserAgent: "HomeDeskDriverApp/1",
    allowMixedContent: false,
    webContentsDebuggingEnabled: false,
  },
};

export default config;
