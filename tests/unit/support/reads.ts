// A stand-in for the signed-in person's database client: it answers what a test lays out and
// keeps what was asked, so a test can say which question was put and with which limits.

type Answer = { data: unknown; error: { code?: string; hint?: string } | null };

export const refused: Answer = { data: null, error: { code: "42501" } };
export const found = (data: unknown): Answer => ({ data, error: null });

export function fakeDb(answers: Record<string, Answer | ((args: unknown) => Answer)> = {}) {
  const asked: Array<[what: string, ...rest: unknown[]]> = [];
  const answer = (name: string, args?: unknown) => {
    const a = answers[name] ?? found(null);
    return typeof a === "function" ? a(args) : a;
  };
  const table = (name: string) => {
    const steps: unknown[] = [];
    asked.push([name, steps]);
    const chain: Record<string, unknown> = {
      then: (resolve: (a: Answer) => unknown, reject: (e: unknown) => unknown) =>
        Promise.resolve(answer(name)).then(resolve, reject),
    };
    for (const step of ["select", "eq", "gt", "in", "order", "range", "maybeSingle"])
      chain[step] = (...args: unknown[]) => {
        steps.push(args.length ? [step, ...args] : [step]);
        return chain;
      };
    return chain;
  };
  return {
    asked,
    db: {
      from: table,
      rpc: async (name: string, args?: unknown) => {
        asked.push(args === undefined ? [name] : [name, args]);
        return answer(name, args);
      },
    } as never,
  };
}
