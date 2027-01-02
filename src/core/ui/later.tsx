"use client";

import {
  createElement,
  Suspense,
  use,
  useEffect,
  useLayoutEffect,
  useState,
  type ComponentType,
} from "react";
import { t } from "@/core/i18n";
import { Dialog } from "./index";
import { SkeletonText } from "./skeleton";
import { laterCode } from "./later-code";

type Load<P> = () => Promise<ComponentType<P>>;

/**
 * A window that opens on a press: its code comes a moment after the page (DL-6240). Show it only
 * while it is open. Pressed before its code is there, an empty window opens at once and fills by
 * itself; without a connection it says so, and the next press tries again.
 */
export function laterWindow<P extends { onClose: () => void }>(load: Load<P>): ComponentType<P> {
  const code = laterCode(load, true);
  return function LaterWindow(props: P) {
    const [Window, setWindow] = useState(code.now);
    const [failed, setFailed] = useState(false);
    useEffect(() => {
      let on = true;
      code.get().then(
        (part) => on && setWindow(() => part),
        () => on && setFailed(true),
      );
      return () => {
        on = false;
      };
    }, []);
    if (Window) return <Window {...props} />;
    return (
      <Dialog open title={t("core.feel.loading")} onClose={props.onClose}>
        {failed ? <p role="alert">{t("core.feel.notArrived")}</p> : <SkeletonText lines={3} />}
      </Dialog>
    );
  };
}

/** How long grey lines may stand before the page says why. */
const SAY_SO_MS = 10_000;

/** Stands where a part will be that the server did not draw: one a choice or a click on a link brings. */
function Waiting() {
  const [isLong, setLong] = useState(false);
  useEffect(() => {
    const timer = setTimeout(() => setLong(true), SAY_SO_MS);
    return () => clearTimeout(timer);
  }, []);
  return isLong ? <p role="alert">{t("core.feel.notArrived")}</p> : <SkeletonText lines={2} />;
}

/** Tells that the part beside it stands, before the next press or replayed key is handled. */
function There({ onThere }: { onThere: () => void }) {
  useLayoutEffect(onThere, [onThere]);
  return null;
}

/**
 * A part of the page that not every company or person sees, or that sits below the first screen
 * (DL-6240). The server draws it with the page, so it is seen at once; its code comes after the
 * page's own, and only when it is on the page. What is typed or pressed before that is kept
 * (early-input.ts). Its stylesheet belongs in the page's own file, or it would come late too.
 *
 * With `isAhead` the code comes by itself a moment after the page: for a part that a choice brings
 * up, such as the reason of a form's switch, so that it is there when the choice is made.
 */
export function laterPart<P extends object>(load: Load<P>, isAhead = false): ComponentType<P> {
  const code = laterCode(load, isAhead);
  // No other hook may stand in here: React loses count of them when it goes on after the wait.
  function Part({ props, onThere }: { props: P; onThere: () => void }) {
    const now = code.now() ?? use(code.wait());
    return (
      <>
        {createElement(now, props)}
        <There onThere={onThere} />
      </>
    );
  }
  return function LaterPart(props: P) {
    const [isThere, setThere] = useState(() => code.now() !== null);
    const [onThere] = useState(() => () => setThere(true));
    const part = (
      <Suspense fallback={<Waiting />}>
        <Part props={props} onThere={onThere} />
      </Suspense>
    );
    // While the code is on its way the same element stands. With a new one React would throw away what
    // the server drew, and with it what the person typed there, each time the page around it changes.
    const [first] = useState(part);
    return isThere ? part : first;
  };
}
