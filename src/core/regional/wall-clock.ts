/** The clock on the company's wall, as if it were UTC. The offset is looked up once for each hour. */
export function wallClock(timeZone: string): (d: Date) => number {
  const fmt = new Intl.DateTimeFormat("en-GB", {
    timeZone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    hourCycle: "h23",
  });
  const known = new Map<number, number>();
  return (d) => {
    // Time zones change on a quarter hour at the finest.
    const slot = Math.floor(d.getTime() / 900_000);
    let offset = known.get(slot);
    if (offset === undefined) {
      const at = slot * 900_000;
      const p = Object.fromEntries(fmt.formatToParts(at).map((x) => [x.type, Number(x.value)]));
      offset = Date.UTC(p.year!, p.month! - 1, p.day!, p.hour!, p.minute!) - at;
      known.set(slot, offset);
    }
    return d.getTime() + offset;
  };
}
