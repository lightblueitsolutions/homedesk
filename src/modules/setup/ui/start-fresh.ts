/**
 * Opens the home page as a new page. The frame around every screen still holds "set-up not finished"
 * (SetupGate), and a move inside the app would keep it and send the person back to the steps.
 */
// A whole new page is the point here.
// eslint-disable-next-line @next/next/no-location-assign-relative-destination
export const startFresh = () => window.location.assign("/");
