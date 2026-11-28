// Reads the same endpoints as Command Code's own `/usage` command
// (command-code 1.93): whoami → credits + subscription → usage summary.
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import {
  toneFromUsedPct,
  unavailable,
  usedPctOf,
  windowFromUsedPct,
  type UsageAccount,
  type UsageReport,
  type UsageScope,
} from "@getpaseo/plugin/server/usage";

const run = promisify(execFile);
const API = "https://api.commandcode.ai";

// Nix replaces this with the absolute rbw path (home/ai/paseo.nix).
const RBW_PATH = "@rbw@";
const rbw = RBW_PATH.startsWith("@") ? "rbw" : RBW_PATH;

// Monthly credits (USD) and display names per plan, from the CLI's plan table.
const plans: Record<string, { name: string; monthly: number }> = {
  "individual-go": { name: "Go", monthly: 10 },
  "individual-go-v1": { name: "Go", monthly: 10 },
  "individual-goat": { name: "GOAT", monthly: 70 },
  "individual-pro": { name: "Pro", monthly: 30 },
  "individual-pro-v1": { name: "Pro", monthly: 80 },
  "individual-provider": { name: "Provider", monthly: 15 },
  "individual-max": { name: "Max", monthly: 150 },
  "individual-ultra": { name: "Ultra", monthly: 300 },
  "teams-pro": { name: "Teams Pro", monthly: 40 },
};
// Longest prefix first, so "individual-pro-v1-..." does not match "individual-pro".
const planPrefixes = Object.keys(plans).sort((a, b) => b.length - a.length);

// The source takes no input; Paseo only needs something with parseAsync.
export const inputSchema = {
  parseAsync: async (_value: unknown) => ({}),
};

interface WindowLimit {
  used?: number;
  cap?: number;
  exceeded?: boolean | null;
  resetAt?: number;
}
interface Credits {
  credits?: { monthlyCredits?: number; purchasedCredits?: number; freeCredits?: number };
  windowLimits?: { limited?: boolean; fiveHour?: WindowLimit; weekly?: WindowLimit } | null;
}
interface Subscription {
  data?: {
    status?: string;
    planId?: string;
    currentPeriodStart?: string;
    currentPeriodEnd?: string;
    cancelAt?: string | null;
    cancelAtPeriodEnd?: boolean;
  } | null;
}
interface Summary {
  totalCost?: number;
}
interface Whoami {
  org?: { id?: string } | null;
}

export async function discover(scope: UsageScope): Promise<UsageAccount[]> {
  if (scope.kind !== "global") return [];
  return [{ key: "default", input: {} }];
}

export async function fetchUsage(): Promise<UsageReport> {
  const key = await apiKey();
  const get = async <T>(path: string, params: Record<string, string | null | undefined> = {}) => {
    const query = new URLSearchParams();
    for (const [name, value] of Object.entries(params)) if (value) query.set(name, value);
    const qs = query.toString();
    const response = await fetch(`${API}${path}${qs ? `?${qs}` : ""}`, {
      headers: { Authorization: `Bearer ${key}`, Accept: "application/json" },
      redirect: "error",
      signal: AbortSignal.timeout(8_000),
    });
    if (response.status === 401 || response.status === 403) throw new Rejected(response.status);
    if (!response.ok) throw new Error(`Command Code ${path} returned ${response.status}`);
    return (await response.json()) as T;
  };

  try {
    const whoami = await get<Whoami>("/alpha/whoami", { limits: "1" });
    const orgId = whoami.org?.id ?? null;
    const [credits, subscription] = await Promise.all([
      get<Credits>("/alpha/billing/credits", { orgId }),
      get<Subscription>("/alpha/billing/subscriptions", { orgId }),
    ]);
    const sub = subscription.data ?? null;
    const summary = await get<Summary>("/alpha/usage/summary", {
      orgId,
      since: sub?.currentPeriodStart,
    });
    return report(credits, sub, summary);
  } catch (error) {
    if (error instanceof Rejected) return unavailable({ kind: "rejected", status: error.status });
    throw error;
  }
}

class Rejected extends Error {
  readonly status: number;
  constructor(status: number) {
    super(`Command Code rejected the API key (HTTP ${status})`);
    this.status = status;
  }
}

async function apiKey(): Promise<string> {
  const fromEnv = process.env.COMMAND_CODE_API_KEY?.trim();
  if (fromEnv) return fromEnv;
  // Never trigger a pinentry prompt from the daemon: only read an unlocked vault.
  try {
    await run(rbw, ["unlocked"], { timeout: 5_000 });
  } catch {
    throw new Error("Bitwarden is locked. Run `rbw unlock` to load the Command Code key.");
  }
  const { stdout } = await run(rbw, ["get", "--field", "COMMAND_CODE_API_KEY", "API-Keys"], {
    timeout: 10_000,
  });
  const key = stdout.trim();
  if (!key) throw new Error("COMMAND_CODE_API_KEY is empty in the Bitwarden item API-Keys");
  return key;
}

function plan(planId: string | undefined) {
  if (!planId) return null;
  const normalized = planId.toLowerCase().replace(/_/g, "-");
  const prefix = planPrefixes.find((p) => normalized.startsWith(p));
  return prefix ? plans[prefix] : null;
}

const usd = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" });

function limitWindow(
  id: string,
  label: string,
  shortLabel: string,
  durationSeconds: number,
  limit: WindowLimit | undefined,
) {
  if (!limit || typeof limit.cap !== "number" || limit.cap <= 0) return [];
  const usedPct = limit.exceeded ? 100 : usedPctOf(limit.used ?? 0, limit.cap);
  return [
    windowFromUsedPct({
      id,
      label,
      shortLabel,
      utilizationPct: usedPct,
      // resetAt is 0 until the window has started.
      resetsAt: limit.resetAt ? new Date(limit.resetAt).toISOString() : null,
      durationSeconds,
      summary: true,
      tone: toneFromUsedPct(usedPct),
    }),
  ];
}

function report(credits: Credits, sub: Subscription["data"], summary: Summary): UsageReport {
  const active = sub?.status === "active";
  const info = active ? plan(sub?.planId) : null;
  const monthly = Math.max(0, credits.credits?.monthlyCredits ?? 0);
  const purchased = Math.max(0, credits.credits?.purchasedCredits ?? 0);
  const free = Math.max(0, credits.credits?.freeCredits ?? 0);
  const remaining = monthly + purchased + free;
  const spent = Math.max(0, summary.totalCost ?? 0);
  // Same pool the CLI's /usage bar uses.
  const pool = info ? Math.max(info.monthly, monthly) + purchased + free : spent + remaining;
  const creditsPct = usedPctOf(pool - remaining, pool);

  const limits = credits.windowLimits?.limited ? credits.windowLimits : null;
  const windows = [
    ...limitWindow("five_hour", "5-hour", "5h", 18_000, limits?.fiveHour),
    ...limitWindow("weekly", "Weekly", "wk", 604_800, limits?.weekly),
    windowFromUsedPct({
      id: "monthly",
      label: "Monthly credits",
      shortLabel: "mo",
      utilizationPct: creditsPct,
      resetsAt: sub?.currentPeriodEnd ?? null,
      tone: toneFromUsedPct(creditsPct),
    }),
  ];

  const details = [{ id: "spent", label: "Spent this period", value: usd.format(spent) }];
  const endsAt = sub?.cancelAt ?? (sub?.cancelAtPeriodEnd ? sub.currentPeriodEnd : null);
  if (endsAt) {
    details.push({ id: "ends", label: "Plan ends", value: new Date(endsAt).toDateString() });
  } else if (sub?.currentPeriodEnd) {
    details.push({ id: "renews", label: "Renews", value: new Date(sub.currentPeriodEnd).toDateString() });
  }

  return {
    status: "available",
    ...(info ? { planLabel: info.name } : sub?.status ? { planLabel: sub.status } : {}),
    windows,
    balances: [
      {
        id: "credits",
        label: "Credits left",
        remaining,
        limit: pool,
        unit: "usd",
        tone: toneFromUsedPct(creditsPct),
      },
    ],
    details,
  };
}
