import { afterEach, describe, expect, it, vi } from "vitest";
import { createPublicKey, generateKeyPairSync, verify } from "node:crypto";

vi.mock("server-only", () => ({}));
const rpc = vi.fn();
vi.mock("@/core/auth/supabase", () => ({ serverKeyClient: () => ({ rpc }) }));

const b64url = (b: Buffer) =>
  b.toString("base64").replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

function keys() {
  const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
  const jwk = privateKey.export({ format: "jwk" }) as { d: string; x: string; y: string };
  const pub = Buffer.concat([
    Buffer.from([4]),
    Buffer.from(jwk.x, "base64url"),
    Buffer.from(jwk.y, "base64url"),
  ]);
  return { pub: b64url(pub), priv: jwk.d, publicKey };
}

afterEach(() => {
  vi.unstubAllEnvs();
  vi.unstubAllGlobals();
  rpc.mockReset();
  vi.resetModules();
});

describe("web push", () => {
  it("sends nothing and offers no key until the keys are set", async () => {
    vi.stubEnv("VAPID_PUBLIC_KEY", "");
    vi.stubEnv("VAPID_PRIVATE_KEY", "");
    vi.stubEnv("PUSH_PROVIDER", "");
    const { deliverDuePushes, pushPublicKey } = await import("./server/push");
    expect(pushPublicKey()).toBeNull();
    expect(await deliverDuePushes(null)).toBe(0);
    expect(rpc).not.toHaveBeenCalled();
  });

  it("PUSH_PROVIDER=none switches it off even with keys", async () => {
    const k = keys();
    vi.stubEnv("VAPID_PUBLIC_KEY", k.pub);
    vi.stubEnv("VAPID_PRIVATE_KEY", k.priv);
    vi.stubEnv("VAPID_SUBJECT", "mailto:ops@example.com");
    vi.stubEnv("PUSH_PROVIDER", "none");
    const { pushPublicKey } = await import("./server/push");
    expect(pushPublicKey()).toBeNull();
  });

  it("uses the site's own address when no contact address is set, and notices a missing key", async () => {
    const k = keys();
    vi.stubEnv("VAPID_PUBLIC_KEY", k.pub);
    vi.stubEnv("VAPID_PRIVATE_KEY", k.priv);
    vi.stubEnv("VAPID_SUBJECT", "");
    vi.stubEnv("PUSH_PROVIDER", "");
    vi.stubEnv("NEXT_PUBLIC_SITE_URL", "https://app.example.com");
    const { pushPublicKey, pushSetupProblem } = await import("./server/push");
    expect(pushPublicKey()).toBe(k.pub);
    expect(pushSetupProblem()).toBe(false);
    vi.stubEnv("NEXT_PUBLIC_SITE_URL", "");
    expect(pushSetupProblem()).toBe(true);
    vi.stubEnv("VAPID_PUBLIC_KEY", "");
    vi.stubEnv("VAPID_PRIVATE_KEY", "");
    expect(pushSetupProblem()).toBe(false);
  });

  it("signs a token the push service can check with the public key, for the endpoint's own site", async () => {
    const k = keys();
    vi.stubEnv("VAPID_PUBLIC_KEY", k.pub);
    vi.stubEnv("VAPID_PRIVATE_KEY", k.priv);
    vi.stubEnv("VAPID_SUBJECT", "mailto:ops@example.com");
    vi.stubEnv("PUSH_PROVIDER", "");
    const sent: { url: string; init: RequestInit }[] = [];
    vi.stubGlobal(
      "fetch",
      vi.fn(async (url: string, init: RequestInit) => {
        sent.push({ url, init });
        return new Response(null, { status: url.includes("gone") ? 410 : 201 });
      }),
    );
    rpc.mockImplementation(async (name: string) =>
      name === "push_take_due"
        ? {
            data: [
              {
                notification_id: "n1",
                subscription_id: "s1",
                endpoint: "https://push.example.com/abc",
              },
              {
                notification_id: "n2",
                subscription_id: "s1",
                endpoint: "https://push.example.com/abc",
              },
              {
                notification_id: "n3",
                subscription_id: "s2",
                endpoint: "https://push.example.com/gone",
              },
            ],
            error: null,
          }
        : { data: null, error: null },
    );
    const { deliverDuePushes, pushPublicKey } = await import("./server/push");
    expect(pushPublicKey()).toBe(k.pub);
    expect(await deliverDuePushes("t1")).toBe(1);
    expect(rpc).toHaveBeenCalledWith("push_take_due", { p_tenant_id: "t1", p_limit: 200 });
    // One wake-up per device, with no content.
    expect(sent).toHaveLength(2);
    const first = sent.find((s) => s.url.endsWith("/abc"))!;
    expect(first.init.body).toBeUndefined();
    const auth = (first.init.headers as Record<string, string>).Authorization!;
    const m = /^vapid t=([^,]+), k=(.+)$/.exec(auth)!;
    expect(m[2]).toBe(k.pub);
    const [h, p, s] = m[1]!.split(".");
    const payload = JSON.parse(Buffer.from(p!, "base64url").toString()) as {
      aud: string;
      sub: string;
      exp: number;
    };
    expect(payload.aud).toBe("https://push.example.com");
    expect(payload.sub).toBe("mailto:ops@example.com");
    expect(payload.exp).toBeGreaterThan(Date.now() / 1000);
    expect(
      verify(
        "sha256",
        Buffer.from(`${h}.${p}`),
        {
          key: createPublicKey(k.publicKey.export({ format: "pem", type: "spki" })),
          dsaEncoding: "ieee-p1363",
        },
        Buffer.from(s!, "base64url"),
      ),
    ).toBe(true);
    // A device the push service no longer knows is switched off.
    expect(rpc).toHaveBeenCalledWith("push_subscription_gone", { p_subscription_id: "s2" });
  });
});
