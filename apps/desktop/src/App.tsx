import { Badge, Button, Icon, Switch, formatDuration, formatMs, useToast, type IconName } from '@vision-pro/design';
import { useCallback, useEffect, useRef, useState, type ReactNode } from 'react';
import { api, type AgentStatus, type AuditEntry, type ConnectInfo, type Device, type PairingRequest, type Settings } from './api.ts';
import { useDesktopLanguage } from './i18n.ts';
import { About, AdvancedPage, DisplayPage, InputPage, NetworkPage, SecurityPage, StreamingPage, cableState, linkState } from './pages.tsx';
import { RingEditor } from './RingEditor.tsx';
import { Sky } from './Sky.tsx';

/** The same three tabs as the iPad app. */
type Tab = 'home' | 'pair' | 'settings';
const TABS: { id: Tab; label: string; icon: IconName }[] = [
  { id: 'home', label: 'Accueil', icon: 'computer' }, { id: 'pair', label: 'Jumelage', icon: 'plus' }, { id: 'settings', label: 'Réglages', icon: 'sliders' },
];

type Route = 'network' | 'ring' | 'input' | 'display' | 'streaming' | 'security' | 'advanced' | 'about' | 'latency' | `device:${string}`;
const SETTINGS: { id: Route; label: string; icon: IconName }[][] = [
  [{ id: 'network', label: 'Connexion', icon: 'cable' }, { id: 'ring', label: 'Roue des outils', icon: 'sparkle' }, { id: 'input', label: 'Apple Pencil et commandes', icon: 'pencil' }],
  [{ id: 'display', label: 'Écran', icon: 'display' }, { id: 'streaming', label: 'Qualité', icon: 'gauge' }, { id: 'latency', label: 'Latence', icon: 'stats' }],
  [{ id: 'security', label: 'Sécurité', icon: 'shield' }, { id: 'advanced', label: 'Démarrage', icon: 'power' }, { id: 'about', label: 'À propos', icon: 'info' }],
];
const title = (route: Route) => SETTINGS.flat().find((item) => item.id === route)?.label ?? '';

export function App() {
  useDesktopLanguage();
  const [tab, setTab] = useState<Tab>('home');
  const [route, setRoute] = useState<Route | null>(null);
  const [status, setStatus] = useState<AgentStatus | null>(null);
  const [settings, setSettings] = useState<Settings | null>(null);
  const [devices, setDevices] = useState<Device[]>([]);
  const [audit, setAudit] = useState<AuditEntry[]>([]);
  const [samples, setSamples] = useState<number[]>([]);
  const session = useRef<string | undefined>(undefined);
  const toast = useToast();

  const refresh = useCallback(async () => {
    const [nextStatus, nextSettings, nextDevices, nextAudit] = await Promise.all([api.status(), api.settings(), api.devices(), api.audit(100)]);
    setStatus(nextStatus); setSettings(nextSettings); setDevices(nextDevices); setAudit(nextAudit);
  }, []);

  useEffect(() => {
    const read = async () => {
      await refresh();
      const live = (await api.status()).sessions[0];
      const fresh = live?.id !== session.current;
      session.current = live?.id;
      setSamples((all) => live?.rttMs == null ? (fresh ? [] : all) : [...(fresh ? [] : all), live.rttMs].slice(-60));
    };
    void read();
    const timer = window.setInterval(() => void read(), 1500);
    let unsubscribe: () => void = () => {};
    void api.onEvent(() => void refresh()).then((fn) => { unsubscribe = fn; });
    return () => { clearInterval(timer); unsubscribe(); };
  }, [refresh]);

  const attempt = async (work: () => Promise<unknown>) => {
    try { await work(); await refresh(); }
    catch (error) { toast(String(error), { icon: 'alert', tone: 'red' }); }
  };
  const save = async (next: Settings) => { setSettings(next); await attempt(() => api.saveSettings(next)); };

  if (!status || !settings) return <div className="desktop-loading"><span className="vp-spinner" /></div>;

  const page = { status, settings, save };
  const device = route?.startsWith('device:') ? devices.find((d) => d.id === route.slice(7)) : undefined;
  const respond = (request: PairingRequest, approve: boolean) => attempt(async () => {
    await api.respondPairing(request.id, approve);
    if (approve) { setTab('home'); setRoute(null); }
  });

  return (
    <div className="shell">
      <main key={route ?? tab} className="page">
        {route ? <>
          <header className="page-head">
            <button type="button" className="back" aria-label="Retour" onClick={() => setRoute(null)}><Chevron left /></button>
            <h1>{device?.name ?? title(route)}</h1>
          </header>
          {route === 'network' && <NetworkPage {...page} onAllowUsb={(link) => attempt(() => api.allowUsbLink(link.id))} />}
          {route === 'ring' && <section className="card flush"><RingEditor /></section>}
          {route === 'input' && <InputPage settings={settings} save={save} />}
          {route === 'display' && <DisplayPage {...page} />}
          {route === 'streaming' && <StreamingPage {...page} />}
          {route === 'latency' && <Latency status={status} samples={samples} />}
          {route === 'security' && <SecurityPage {...page} audit={audit} />}
          {route === 'advanced' && <AdvancedPage {...page} />}
          {route === 'about' && <About status={status} />}
          {device && <DevicePage device={device} act={(action, value) => attempt(() => api.deviceAction(device.id, action, value))} onGone={() => setRoute(null)} />}
        </> : <>
          {tab === 'home' && <>
            <Sky paused={status.sessions.length > 0} />
            <div className="hero"><h1>Vision Pro</h1></div>
            {status.error && <Notice text={status.error} />}
            {status.storeIntegrityWarning && <Notice text="Le registre des appareils est endommagé : chaque connexion doit être autorisée." />}
            <Connection status={status} devices={devices} attempt={attempt} pair={() => setTab('pair')} />
            {devices.length > 0 && <>
              <h2>Mes appareils</h2>
              <div className="stack">{devices.map((d) => <Tile key={d.id} icon="tablet" title={d.name} onClick={() => setRoute(`device:${d.id}`)}
                detail={d.online ? 'Connecté' : d.status === 'trusted' ? 'Jumelé' : d.status === 'revoked' ? 'Révoqué' : 'À confirmer'} on={d.online} />)}</div>
            </>}
            <h2>Outils</h2>
            <div className="grid">
              <Tile icon="sparkle" title="Roue des outils" onClick={() => setRoute('ring')} />
              <Tile icon="stats" title="Latence" onClick={() => setRoute('latency')} />
            </div>
          </>}
          {tab === 'pair' && <Pairing status={status} start={() => attempt(() => api.service(true))} />}
          {tab === 'settings' && <>
            <header className="page-head"><h1>Réglages</h1></header>
            {SETTINGS.map((group) => <section className="card flush" key={group[0]!.id}>{group.map((item) => (
              <button type="button" className="line" key={item.id} onClick={() => setRoute(item.id)}>
                <span className="glyph small"><Icon name={item.icon} size={19} /></span><span className="name">{item.label}</span><Chevron />
              </button>
            ))}</section>)}
          </>}
        </>}
      </main>
      {status.pendingPairing && <Approval request={status.pendingPairing} respond={respond} />}
      <nav className="tabs" aria-label="Navigation">{TABS.map((item) => (
        <button key={item.id} type="button" aria-current={tab === item.id ? 'page' : undefined} onClick={() => { setTab(item.id); setRoute(null); }}>
          <Icon name={item.icon} size={21} /><span>{item.label}</span>
        </button>
      ))}</nav>
    </div>
  );
}

function Chevron({ left }: { left?: boolean }) {
  return <svg className="chevron" viewBox="0 0 24 24" aria-hidden="true"><path d={left ? 'm15 18-6-6 6-6' : 'm9 18 6-6-6-6'} /></svg>;
}

function Tile({ icon, title: name, detail, on, onClick }: { icon: IconName; title: string; detail?: string; on?: boolean; onClick: () => void }) {
  return <button type="button" className="card tile" onClick={onClick}>
    <span className="glyph"><Icon name={icon} size={22} /></span>
    <span className="name"><b>{name}</b>{detail && <small data-on={on || undefined}>{detail}</small>}</span>
    <Chevron />
  </button>;
}

function Notice({ text, children }: { text: string; children?: ReactNode }) {
  return <section className="card notice" role="alert"><Icon name="alert" size={22} /><span className="name">{text}</span>{children}</section>;
}

/** One card: what the cable or the session is doing, and the single action that goes with it. */
function Connection({ status, devices, attempt, pair }: { status: AgentStatus; devices: Device[]; attempt: (work: () => Promise<unknown>) => Promise<void>; pair: () => void }) {
  const session = status.sessions[0];
  const cable = cableState(status);
  const link = status.usb.links.find((l) => linkState(l).action);
  const paired = devices.some((d) => d.status === 'trusted');
  const wifi = session && session.link !== 'usb';
  let name: string | undefined, state: string, action: ReactNode = null;
  if (session) {
    name = session.deviceName;
    state = 'Connecté';
    action = <Button variant="primary" onClick={() => void attempt(api.emergency)}>Déconnecter</Button>;
  } else if (!status.running) {
    state = 'Arrêté';
    action = <Button variant="primary" onClick={() => void attempt(() => api.service(true))}>Démarrer</Button>;
  } else {
    state = !status.usb.enabled ? 'Désactivé' : status.cable.ready > 0 ? 'Prêt' : status.cable.devices > 0 ? 'Ouvrez Vision-Pro sur l’iPad' : status.cable.service ? 'Aucun iPad branché' : 'Service USB d’Apple absent';
    if (!paired) action = <Button variant="primary" onClick={pair}>Jumeler</Button>;
  }
  return <>
    <section className="card connection" aria-live="polite">
      <span className="glyph"><Icon name={wifi ? 'wifi' : 'cable'} size={24} /></span>
      <span className="name"><b>{wifi ? (session.viaRelay ? 'Relais' : 'Wi-Fi') : 'Câble USB'}</b>
        <small>{name && <>{name} · </>}<span data-on={session ? true : undefined}>{state}</span></small></span>
      {session && <span className="figure"><b>{formatMs(session.rttMs)}</b>{session.stats && <small>{session.stats.sentFps.toFixed(0)} img/s</small>}</span>}
      {action}
    </section>
    {!session && status.running && !status.cable.service && status.usb.enabled && <Notice text={cable.text} />}
    {link && <Notice text={linkState(link).text}><Button onClick={() => void attempt(() => api.allowUsbLink(link.id))}>{linkState(link).action}</Button></Notice>}
  </>;
}

function Approval({ request, respond }: { request: PairingRequest; respond: (request: PairingRequest, approve: boolean) => Promise<void> }) {
  const [busy, setBusy] = useState(false);
  const answer = (approve: boolean) => { setBusy(true); void respond(request, approve).finally(() => setBusy(false)); };
  return <div className="dialog-scrim"><section className="approval" role="alertdialog" aria-modal="true" aria-labelledby="approval-title">
    <span className="glyph"><Icon name="tablet" size={26} /></span>
    <h2 id="approval-title">{request.deviceName}</h2>
    <p>Même nombre sur l’iPad ?</p>
    <b className="sas">{request.sas}</b>
    <div className="answers"><Button disabled={busy} onClick={() => answer(false)}>Refuser</Button><Button variant="primary" disabled={busy} onClick={() => answer(true)}>Autoriser</Button></div>
  </section></div>;
}

function Pairing({ status, start }: { status: AgentStatus; start: () => Promise<void> }) {
  const [info, setInfo] = useState<ConnectInfo | null>(null);
  const [error, setError] = useState('');
  const [now, setNow] = useState(() => Date.now());
  const open = useCallback(async (renew: boolean) => {
    try { setInfo(await api.openConnect(renew)); setError(''); } catch (reason) { setError(String(reason)); }
  }, []);
  useEffect(() => {
    if (!status.running) return;
    void open(false);
    const timer = window.setInterval(() => setNow(Date.now()), 1000);
    return () => { clearInterval(timer); void api.closeConnect(); };
  }, [status.running, open]);
  const remaining = info ? info.expiresAt - now : 0;
  // Never leave an expired code on screen.
  useEffect(() => { if (info && remaining <= 0 && !status.pendingPairing) void open(true); }, [info, remaining <= 0, status.pendingPairing, open]);

  return <>
    <header className="page-head"><h1>Jumelage</h1></header>
    {error && <Notice text={error} />}
    {!status.running ? <Notice text="Vision-Pro est arrêté."><Button variant="primary" onClick={() => void start()}>Démarrer</Button></Notice>
      : info && <section className="card pairing">
        <img src={`data:image/svg+xml,${encodeURIComponent(info.setupQrSvg ?? info.qrSvg)}`} alt="QR code de jumelage" />
        <div>
          <small>Code à saisir sur l’iPad</small>
          <b className="code">{info.code}</b>
          <small className="expires">{formatDuration(remaining)}</small>
          <Button onClick={() => void open(true)}>Nouveau code</Button>
        </div>
      </section>}
  </>;
}

function DevicePage({ device, act, onGone }: { device: Device; act: (action: string, value?: string) => Promise<void>; onGone: () => void }) {
  const [name, setName] = useState(device.name);
  const [sure, setSure] = useState(false);
  const rename = () => { const next = name.trim(); if (next && next !== device.name) void act('rename', next); else setName(device.name); };
  return <>
    <section className="card flush">
      <label className="line"><span className="name">Nom</span><input className="field" value={name} maxLength={48} onChange={(event) => setName(event.currentTarget.value)} onBlur={rename} onKeyDown={(event) => { if (event.key === 'Enter') event.currentTarget.blur(); }} /></label>
      <div className="line"><span className="name">Contrôler le PC</span><Switch label="Contrôler le PC" checked={device.permission === 'control'} onChange={(control) => void act(control ? 'control' : 'view')} /></div>
      <div className="line"><span className="name">État</span><span className="value" data-on={device.online || undefined}>{device.online ? 'Connecté' : device.status === 'trusted' ? 'Jumelé' : device.status === 'revoked' ? 'Révoqué' : 'À confirmer'}</span></div>
      <div className="line"><span className="name">Dernière connexion</span><span className="value">{device.lastSeenAt ? new Date(device.lastSeenAt).toLocaleString('fr-FR', { dateStyle: 'medium', timeStyle: 'short' }) : '—'}</span></div>
      <div className="line"><span className="name">Dernière adresse</span><span className="value">{device.lastIp === '127.0.0.1' ? 'Câble USB' : device.lastIp ?? '—'}</span></div>
      <div className="line"><span className="name">Clé</span><span className="value mono">{device.fingerprintDisplay || '—'}</span></div>
    </section>
    <div className="answers">
      {device.status === 'untrusted' && <Button variant="primary" onClick={() => void act('trust')}>Faire confiance</Button>}
      {device.online && <Button onClick={() => void act('disconnect')}>Déconnecter</Button>}
      <Button variant="danger" onBlur={() => setSure(false)} onClick={() => { if (sure) void act('revoke').then(onGone); else setSure(true); }}>{sure ? 'Confirmer la suppression' : 'Supprimer'}</Button>
    </div>
  </>;
}

function Latency({ status, samples }: { status: AgentStatus; samples: number[] }) {
  const session = status.sessions[0];
  const sorted = [...samples].sort((a, b) => a - b);
  const at = (fraction: number) => sorted.length ? formatMs(sorted[Math.max(0, Math.ceil(sorted.length * fraction) - 1)]) : '—';
  const top = Math.max(20, ...samples);
  const stats: [string, string][] = [
    ['Actuel', formatMs(session?.rttMs)], ['Médiane', at(0.5)], ['95ᵉ percentile', at(0.95)], ['Encodage', formatMs(session?.stats?.encodeMs)],
  ];
  return <>
    <div className="stats">{stats.map(([label, value]) => <section className="card" key={label}><small>{label}</small><b>{value}</b></section>)}</div>
    <section className="card">
      <div className="live"><b>{session ? (session.link === 'usb' ? 'Câble USB' : session.viaRelay ? 'Relais' : 'Wi-Fi') : 'Hors connexion'}</b>
        {session?.video && <Badge>{`${session.video.width} × ${session.video.height} · ${session.video.fps} img/s · ${session.video.encoder || session.video.codec.toUpperCase()}`}</Badge>}</div>
      <div className="plot" aria-hidden="true">{Array.from({ length: 60 }, (_, i) => samples[samples.length - 60 + i]).map((value, i) => <i key={i} style={{ height: value == null ? 2 : `${Math.max(3, (value / top) * 100)}%` }} />)}</div>
    </section>
  </>;
}
