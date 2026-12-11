"use client";

import { FormEvent, useCallback, useEffect, useMemo, useState } from "react";
import { apiRequest, clearToken, currentUser, DashboardData, getToken, OmaUser, signIn, signOut } from "../lib/api";

const money = (value: number) => new Intl.NumberFormat("en-NG", {
  style: "currency", currency: "NGN", maximumFractionDigits: 0,
}).format(Number.isFinite(value) ? value : 0);

function Brand() {
  return <div className="brand"><div className="brand-mark"><span>O</span></div><span>oma<span style={{color:"var(--orange)"}}>sales</span></span></div>;
}

export default function Home() {
  const [user, setUser] = useState<OmaUser | null>(null);
  const [dashboard, setDashboard] = useState<DashboardData | null>(null);
  const [username, setUsername] = useState("");
  const [password, setPassword] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const [checking, setChecking] = useState(true);

  const loadWorkspace = useCallback(async (signedInUser: OmaUser) => {
    setUser(signedInUser);
    const data = await apiRequest<DashboardData>("/dashboard");
    setDashboard(data);
  }, []);

  useEffect(() => {
    let active = true;
    async function restore() {
      const token = getToken();
      if (!token) { if (active) setChecking(false); return; }
      try {
        const me = await currentUser();
        const data = await apiRequest<DashboardData>("/dashboard");
        if (active) { setUser(me); setDashboard(data); }
      } catch (e) {
        clearToken();
        if (active) setError(e instanceof Error ? e.message : "Your session has expired. Sign in again.");
      } finally { if (active) setChecking(false); }
    }
    void restore();
    return () => { active = false; };
  }, []);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError("");
    setBusy(true);
    try {
      const signedInUser = await signIn(username, password);
      await loadWorkspace(signedInUser);
    } catch (e) {
      clearToken();
      setUser(null);
      setDashboard(null);
      setError(e instanceof Error ? e.message : "Unable to sign in.");
    } finally { setBusy(false); }
  }

  async function logout() {
    setBusy(true);
    try { await signOut(); } catch { clearToken(); }
    setUser(null); setDashboard(null); setPassword(""); setError(""); setBusy(false);
  }

  const metrics = useMemo(() => dashboard ? [
    { label: "Sales today", value: money(dashboard.sales_today), note: "Recorded sales" },
    { label: "Profit today", value: money(dashboard.profit_today), note: "Server-calculated" },
    { label: "Pending shipments", value: String(dashboard.pending_shipments), note: "Awaiting fulfilment" },
    { label: "Shipping owed", value: money(dashboard.shipping_owed), note: "Outstanding freight" },
    { label: "Low stock", value: String(dashboard.low_stock_count), note: "Products to review" },
    { label: "Batches in transit", value: String(dashboard.batches_in_transit), note: "Active shipments" },
    { label: "Sync exceptions", value: String(dashboard.sync_exceptions), note: "Require attention" },
  ] : [], [dashboard]);

  if (checking) return <div className="loading">Preparing your OmaSales workspace…</div>;

  if (!user) return (
    <main className="login-wrap">
      <section className="login-art">
        <Brand />
        <div>
          <div className="eyebrow" style={{color:"#a7c7b6"}}>OMA GROUP · BUSINESS OPERATIONS</div>
          <h1>Every sale.<br/>Every detail.<br/><span style={{color:"#f7a17f"}}>In control.</span></h1>
          <p>A calmer, clearer workspace for the people moving Oma forward. Sign in with your staff account to continue.</p>
        </div>
        <div className="eyebrow" style={{color:"#8ca99a"}}>PRIVATE STAFF WORKSPACE</div>
      </section>
      <section className="login-form-wrap">
        <form className="login-form" onSubmit={submit}>
          <div className="eyebrow">WELCOME BACK</div>
          <h2>Sign in to OmaSales</h2>
          <p className="subtitle">Use your assigned staff username and password.</p>
          <div className="field"><label htmlFor="username">Username</label><input id="username" autoComplete="username" value={username} onChange={e=>setUsername(e.target.value)} required /></div>
          <div className="field"><label htmlFor="password">Password</label><input id="password" type="password" autoComplete="current-password" value={password} onChange={e=>setPassword(e.target.value)} required /></div>
          {error && <p className="error" role="alert">{error}</p>}
          <button className="button" type="submit" disabled={busy}>{busy ? "Signing in…" : "Continue to workspace"}</button>
          <p className="subtitle" style={{marginTop:18,fontSize:11}}>Your account permissions are verified by Oma's server.</p>
        </form>
      </section>
    </main>
  );

  return (
    <main className="shell">
      <aside className="sidebar">
        <Brand />
        <div>
          <div className="nav-label">Workspace</div>
          <nav className="nav-list" aria-label="Main navigation">
            <button className="nav-item active"><span className="nav-icon">◫</span>Overview</button>
            <button className="nav-item" disabled><span className="nav-icon">▦</span>Products</button>
            <button className="nav-item" disabled><span className="nav-icon">↗</span>Sales</button>
            <button className="nav-item" disabled><span className="nav-icon">◷</span>Payments</button>
            <button className="nav-item" disabled><span className="nav-icon">⌁</span>Shipping</button>
            <button className="nav-item" disabled><span className="nav-icon">▣</span>Deliveries</button>
            <button className="nav-item" disabled><span className="nav-icon">☷</span>Reports</button>
          </nav>
        </div>
        <div>
          <div className="nav-label">Team</div>
          <nav className="nav-list" aria-label="Team navigation">
            <button className="nav-item" disabled><span className="nav-icon">◎</span>Team chat</button>
            <button className="nav-item" disabled><span className="nav-icon">⚙</span>Settings</button>
          </nav>
        </div>
        <div className="sidebar-foot">Oma Group · Staff operations<br/>Connected to Oma's secure API</div>
      </aside>
      <section className="main">
        <header className="topbar">
          <div><div className="eyebrow">OMA GROUP / WORKSPACE</div><div className="top-title">Business overview</div></div>
          <div className="user-chip"><div className="avatar">{user.username.slice(0,1).toUpperCase()}</div><span>{user.username}</span><button className="button secondary" onClick={logout} disabled={busy}>Sign out</button></div>
        </header>
        <div className="content">
          <div className="welcome"><div><div className="eyebrow">YOUR BUSINESS AT A GLANCE</div><h1>Good to have you back, {user.username}.</h1><div className="subtitle">Live figures from Oma's business system.</div></div><span className="pill">Live workspace</span></div>
          {error && <p className="error" role="alert">{error}</p>}
          {dashboard ? <>
            <div className="kpi-grid">{metrics.map(item=><article className="kpi" key={item.label}><div className="kpi-label">{item.label}</div><div className="kpi-value">{item.value}</div><div className="kpi-note">{item.note}</div></article>)}</div>
            <section className="panel"><div className="panel-head"><div><div className="panel-title">Order journey</div><div className="subtitle">Current sales by fulfilment stage</div></div><span className="pill">Server data</span></div>
              <div style={{display:"flex",flexWrap:"wrap",gap:12}}>{Object.entries(dashboard.journey_counts || {}).map(([name,count])=><div key={name} style={{padding:"12px 16px",background:"var(--canvas)",borderRadius:12,minWidth:120}}><div className="muted" style={{fontSize:11,textTransform:"capitalize"}}>{name.replaceAll("_"," ")}</div><strong style={{fontSize:22}}>{count}</strong></div>)}</div>
            </section>
            <section className="panel"><div className="panel-head"><div><div className="panel-title">Sales activity</div><div className="subtitle">Daily totals over the last 30 days</div></div></div>
              <div style={{display:"flex",alignItems:"end",gap:5,height:120}}>{(dashboard.sales_last_30_days?.values || []).map((v,i)=>{const values=dashboard.sales_last_30_days.values;const max=Math.max(1,...values);return <div key={i} title={`${dashboard.sales_last_30_days.labels[i] || ""}: ${money(v)}`} style={{height:`${Math.max(3,(v/max)*100)}%`,flex:1,minWidth:2,borderRadius:"5px 5px 0 0",background:"linear-gradient(180deg,#16a879,#087b56)"}}/>})}</div>
            </section>
          </> : <p className="error">Dashboard data is not available. Refresh the page to retry.</p>}
        </div>
      </section>
    </main>
  );
}
