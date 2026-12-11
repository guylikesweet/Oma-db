export type OmaUser = {
  id: number;
  username: string;
  role: string;
  is_admin?: boolean;
  is_primary_admin?: boolean;
};

export type DashboardData = {
  sales_today: number;
  profit_today: number;
  pending_shipments: number;
  shipping_owed: number;
  low_stock_count: number;
  batches_in_transit: number;
  sync_exceptions: number;
  journey_counts: Record<string, number>;
  sales_last_30_days: { labels: string[]; values: number[] };
};

export class NetworkError extends Error {}\n\nexport class ApiError extends Error {\n  constructor(public readonly status: number, message: string) { super(message); this.name = "ApiError"; }\n}\n\nconst API_BASE = (process.env.NEXT_PUBLIC_OMA_API_BASE_URL || "/api").replace(/\/$/, "");
const TOKEN_KEY = "oma_web_session_token";

export function getToken(): string | null {
  if (typeof window === "undefined") return null;
  return window.sessionStorage.getItem(TOKEN_KEY);
}

export function saveToken(token: string): void {
  window.sessionStorage.setItem(TOKEN_KEY, token);
}

export function clearToken(): void {
  window.sessionStorage.removeItem(TOKEN_KEY);
}

export async function apiRequest<T>(path: string, init: RequestInit = {}): Promise<T> {
  const headers = new Headers(init.headers);
  headers.set("Accept", "application/json");
  if (init.body && !headers.has("Content-Type")) headers.set("Content-Type", "application/json");
  const token = getToken();
  if (token) headers.set("Authorization", `Bearer ${token}`);

  let response: Response;
  try {
    response = await fetch(`${API_BASE}/v1${path.startsWith("/") ? path : `/${path}`}`, {
      ...init,
      headers,
      cache: "no-store",
    });
  } catch {
    throw new NetworkError("Unable to reach OmaSales. Check your connection and try again.");
  }

  const raw = await response.text();
  let payload: unknown = null;
  if (raw) {
    try { payload = JSON.parse(raw); } catch { payload = raw; }
  }
  if (!response.ok) {
    const detail = typeof payload === "object" && payload !== null
      ? ("error" in payload ? String((payload as { error: unknown }).error)
        : "message" in payload ? String((payload as { message: unknown }).message) : "")
      : String(payload || "");
    if (response.status === 401) { clearToken(); if (typeof window !== "undefined") window.dispatchEvent(new Event("oma:session-expired")); }
    throw new ApiError(response.status, detail || `OmaSales request failed (${response.status}).`);
  }
  return payload as T;
}

export async function signIn(username: string, password: string): Promise<OmaUser> {
  const result = await apiRequest<{ token: string; user: OmaUser }>("/auth/login", {
    method: "POST",
    body: JSON.stringify({ username: username.trim(), password }),
  });
  if (!result.token || !result.user) throw new Error("The server returned an incomplete sign-in response.");
  saveToken(result.token);
  return result.user;
}

export async function currentUser(): Promise<OmaUser> {
  return apiRequest<OmaUser>("/auth/me");
}

export async function signOut(): Promise<void> {
  try { await apiRequest<unknown>("/auth/logout", { method: "POST" }); }
  finally { clearToken(); }
}

export async function apiBlob(path: string): Promise<Blob> {
  const headers = new Headers({ Accept: "application/octet-stream" });
  const token = getToken();
  if (token) headers.set("Authorization", `Bearer ${token}`);
  const response = await fetch(`${API_BASE}/v1${path.startsWith("/") ? path : `/${path}`}`, {
    headers,
    cache: "no-store",
  });
  if (!response.ok) {
    if (response.status === 401) { clearToken(); if (typeof window !== "undefined") window.dispatchEvent(new Event("oma:session-expired")); }
    throw new Error(`OmaSales image request failed (${response.status}).`);
  }
  return response.blob();
}
