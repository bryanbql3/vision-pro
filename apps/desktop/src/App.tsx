import { Badge, Button, Group, Icon, IconButton, Row, Segmented, Switch, formatBitrate, formatDuration, formatMs, formatRelative, useToast, type IconName } from '@vision-pro/design';
import { useCallback, useEffect, useMemo, useState } from 'react';
import type { RelayStatus, UsbLink, UsbStatus, UsbTablet } from './api.ts';
import { api, type AgentStatus, type AuditEntry, type ConnectInfo, type Device, type Settings } from './api.ts';
import { useDesktopLanguage } from './i18n.ts';

type Page = 'home' | 'devices' | 'display' | 'streaming' | 'input' | 'security' | 'network' | 'advanced' | 'about';
const nav: { id: Page; label: string; icon: IconName }[] = [
  { id: 'home', label: 'Overview', icon: 'home' }, { id: 'devices', label: 'Devices', icon: 'devices' }, { id: 'display', label: 'Display', icon: 'display' },
  { id: 'streaming', label: 'Streaming', icon: 'gauge' }, { id: 'input', label: 'Input', icon: 'pointer' }, { id: 'security', label: 'Security', icon: 'shield' },
  { id: 'network', label: 'Network', icon: 'network' }, { id: 'advanced', label: 'Advanced', icon: 'sliders' }, { id: 'about', label: 'About', icon: 'info' },
];

export function App() {
  useDesktopLanguage();
  const [page, setPage] = useState<Page>('home');
  const [status, setStatus] = useState<AgentStatus | null>(null);
  const [settings, setSettings] = useState<Settings | null>(null);
  const [devices, setDevices] = useState<Device[]>([]);
  const [audit, setAudit] = useState<AuditEntry[]>([]);
  const [connect, setConnect] = useState<ConnectInfo | null>(null);
  const [busy, setBusy] = useState(false);
  const toast = useToast();

  const refresh = useCallback(async () => {
    const [nextStatus, nextSettings, nextDevices, nextAudit] = await Promise.all([api.status(), api.settings(), api.devices(), api.audit(100)]);
    setStatus(nextStatus); setSettings(nextSettings); setDevices(nextDevices); setAudit(nextAudit);
  }, []);

  useEffect(() => {
    void refresh();
    const timer = window.setInterval(() => void refresh(), 1500);
    let unsubscribe: () => void = () => {};
    void api.onEvent(() => void refresh()).then((fn) => { unsubscribe = fn; });
    return () => { clearInterval(timer); unsubscribe(); };
  }, [refresh]);

  const save = async (next: Settings) => {
    setSettings(next);
    try { await api.saveSettings(next); toast('Settings saved.', { icon: 'check', tone: 'green' }); await refresh(); }
    catch (error) { toast(String(error), { icon: 'alert', tone: 'red' }); }
  };

  const service = async () => {
    if (!status) return;
    setBusy(true);
    try { await api.service(!status.running); await refresh(); }
    catch (error) { toast(String(error), { icon: 'alert', tone: 'red' }); }
    finally { setBusy(false); }
  };

  const openConnect = async () => {
    setBusy(true);
    try { setConnect(await api.openConnect(false)); }
    catch (error) { toast(String(error), { icon: 'alert', tone: 'red' }); }
    finally { setBusy(false); }
  };

  const allowUsb = async (link: UsbLink) => {
    try { await api.allowUsbLink(link.id); toast('Liaison USB configurée.', { icon: 'check', tone: 'green' }); await refresh(); }
    catch (error) { toast(String(error), { icon: 'alert', tone: 'red' }); }
  };

  if (!status || !settings) return <div className="desktop-loading"><span className="vp-spinner" /><span>Starting Vision-Pro…</span></div>;

  return (
    <div className="desktop-shell">
      <aside className="sidebar">
        <div className="desktop-wordmark">Vision-Pro</div>
        <nav aria-label="Main navigation">{nav.map((item) => <button key={item.id} type="button" className="nav-item" aria-current={page === item.id ? 'page' : undefined} onClick={() => setPage(item.id)}><Icon name={item.icon} size={19} /><span>{item.label}</span>{item.id === 'devices' && devices.length > 0 && <span className="nav-count">{devices.length}</span>}</button>)}</nav>
        <div className="sidebar-status"><span className="vp-dot" data-tone={status.running ? 'green' : 'red'} /><div><b>{status.running ? 'Ready' : 'Stopped'}</b><small>{status.networkMode === 'local-only' ? 'Local network only' : status.relay.state === 'connected' ? 'Remote access' : 'Relay unreachable'}</small>{(status.usb.links.length > 0 || status.cable.ready > 0) && <small className="sidebar-usb"><Icon name="cable" size={12} /> {status.cable.ready > 0 ? 'iPad prêt par câble' : 'Câble USB actif'}</small>}</div></div>
      </aside>

      <main className="desktop-main">
        <header className="desktop-header"><div><p className="eyebrow">{status.computerName}</p><h1>{nav.find((item) => item.id === page)?.label}</h1></div><div className="header-actions"><Button onClick={() => void service()} loading={busy}>{status.running ? 'Stop service' : 'Start service'}</Button><Button variant="primary" icon="plus" onClick={() => void openConnect()} disabled={!status.running} loading={busy}>Connect Device</Button></div></header>
        {status.error && <div className="desktop-alert" data-tone="red"><Icon name="alert" /><span>{status.error}</span></div>}
        {status.storeIntegrityWarning && <div className="desktop-alert" data-tone="orange"><Icon name="shield" /><span>The device store failed its integrity check. Every device now requires confirmation.</span></div>}
        {status.pendingPairing && <PairingBanner request={status.pendingPairing} onRespond={async (approve) => { await api.respondPairing(status.pendingPairing!.id, approve); await refresh(); }} />}

        <div className="desktop-content">
          {page === 'home' && <Overview status={status} devices={devices} audit={audit} onConnect={openConnect} onAllowUsb={allowUsb} onEmergency={async () => { const count = await api.emergency(); toast(`${count} connexion${count === 1 ? '' : 's'} arrêtée${count === 1 ? '' : 's'}.`, { icon: 'power', tone: 'orange' }); await refresh(); }} />}
          {page === 'devices' && <Devices devices={devices} act={async (id, action, value) => { await api.deviceAction(id, action, value); await refresh(); }} />}
          {page === 'display' && <DisplayPage status={status} settings={settings} save={save} />}
          {page === 'streaming' && <StreamingPage status={status} settings={settings} save={save} />}
          {page === 'input' && <InputPage settings={settings} save={save} />}
          {page === 'security' && <SecurityPage status={status} settings={settings} save={save} audit={audit} />}
          {page === 'network' && <NetworkPage status={status} settings={settings} save={save} onAllowUsb={allowUsb} />}
          {page === 'advanced' && <AdvancedPage status={status} settings={settings} save={save} />}
          {page === 'about' && <About status={status} />}
        </div>
      </main>
      {connect && <ConnectDialog info={connect} status={status} onRespond={async (approve) => { await api.respondPairing(status.pendingPairing!.id, approve); await refresh(); }} onRefresh={async () => setConnect(await api.openConnect(true))} onClose={() => { setConnect(null); void api.closeConnect(); }} />}
    </div>
  );
}

function Overview({ status, devices, audit, onConnect, onEmergency, onAllowUsb }: { status: AgentStatus; devices: Device[]; audit: AuditEntry[]; onConnect: () => void; onEmergency: () => void; onAllowUsb: (link: UsbLink) => Promise<void> }) {
  const session = status.sessions[0];
  return <>
    <section className="status-hero" data-connected={session ? 'true' : undefined}><div className="status-orb"><span className="vp-dot" data-tone={status.running ? 'green' : 'red'} /></div><div className="status-copy"><p className="eyebrow">Status</p><h2>{session ? 'Connected' : status.running ? 'Ready' : 'Service stopped'}</h2><p>{session ? `${session.deviceName} is ${session.permission === 'control' ? 'controlling' : 'viewing'} this PC.` : status.running ? 'Vision-Pro is waiting securely on your private network.' : 'Start the service to make this PC available.'}</p></div>{session ? <Button variant="danger" icon="power" onClick={onEmergency}>Disconnect</Button> : <Button variant="primary" icon="plus" onClick={onConnect} disabled={!status.running}>Connect Device</Button>}</section>
    <div className="summary-grid"><Summary icon={session?.link === 'usb' ? 'cable' : 'tablet'} label="Connected device" value={session?.deviceName ?? 'None'} detail={session ? session.ip === '127.0.0.1' && session.link === 'usb' ? 'Câble USB direct' : `${session.ip}${session.link === 'usb' ? ' · câble USB' : session.viaRelay ? ' · via relay' : ''}` : `${devices.filter((d) => d.status === 'trusted').length} trusted`} /><Summary icon="display" label="Display" value={session?.video ? `${session.video.width} × ${session.video.height}` : status.caps.displays[0]?.name ?? 'Unavailable'} detail={session?.video ? `${session.video.fps} FPS` : `${status.caps.displays[0]?.refreshHz ?? 0} Hz`} /><Summary icon="gauge" label="Latency" value={session?.rttMs != null ? formatMs(session.rttMs) : '—'} detail={session?.stats ? `${session.stats.sentFps.toFixed(0)} FPS sent` : 'No active stream'} /><Summary icon="shield" label="Security" value="Protected" detail={status.networkMode === 'local-only' ? 'Local Only' : 'Remote Access'} /></div>
    {status.usb.enabled && <CableCard status={status} />}
    {status.usb.enabled && showsNetworkUsb(status.usb) && <UsbCard usb={status.usb} sessions={status.sessions} onAllow={onAllowUsb} />}
    {session && <section className="desktop-card"><CardTitle title="Live streaming" subtitle={session.activeApp ?? 'Windows desktop'} action={<Badge tone="green" dot>{session.link === 'usb' ? 'Câble USB' : 'Connected'}</Badge>} /><div className="live-metrics"><Metric value={session.video?.codec.toUpperCase() ?? '—'} label="Codec" /><Metric value={session.video?.hardware ? 'Hardware' : 'Software'} label="Encoder" /><Metric value={formatBitrate(session.stats?.sentKbps)} label="Bitrate" /><Metric value={formatMs(session.stats?.inputProcessMs)} label="Input processing" /></div></section>}
    <section className="desktop-card"><CardTitle title="Recent security activity" subtitle="Security-relevant events from this PC" />{audit.length ? <div className="activity-list">{audit.slice(0, 5).map((entry, i) => <div key={`${entry.ts}-${i}`} className="activity"><span className="vp-dot" data-tone={entry.severity === 'critical' ? 'red' : entry.severity === 'warning' ? 'orange' : 'green'} /><div><b>{entry.message}</b><small>{formatRelative(entry.ts)}</small></div></div>)}</div> : <div className="desktop-empty">No security events yet.</div>}</section>
  </>;
}

function Devices({ devices, act }: { devices: Device[]; act: (id: string, action: string, value?: string) => Promise<void> }) {
  const [pending, setPending] = useState<string | null>(null);
  if (!devices.length) return <Empty icon="devices" title="No paired devices" text="Choose Connect Device to pair an iPad. Discovery never grants access automatically." />;
  const statusText = { trusted: 'De confiance', untrusted: 'À confirmer', revoked: 'Révoqué' } as const;
  return <div className="device-grid">{devices.map((device) => <article key={device.id} className="device-card"><div className="device-top"><span className="device-icon"><Icon name="tablet" /></span><div><h3>{device.name}</h3><p>{device.kind} · {device.lastSeenAt ? `Last connected ${formatRelative(device.lastSeenAt)}` : 'Never connected'}</p></div><Badge tone={device.online ? 'green' : device.status === 'untrusted' ? 'orange' : undefined} dot>{device.online ? 'Online' : statusText[device.status]}</Badge></div><dl className="device-details"><dt>Permission</dt><dd>{device.permission === 'control' ? 'View & Control' : 'View Only'}</dd><dt>Last address</dt><dd>{device.lastIp ?? '—'}</dd><dt>Key</dt><dd className="mono">{device.fingerprintDisplay || 'Unavailable'}</dd></dl><div className="device-actions">{device.status === 'untrusted' && <Button size="sm" onClick={() => void act(device.id, 'trust')}>Trust Device</Button>}<Button size="sm" onClick={() => { const name = prompt('Device name', device.name); if (name) void act(device.id, 'rename', name); }}>Rename</Button>{device.online && <Button size="sm" onClick={() => void act(device.id, 'disconnect')}>Disconnect</Button>}<Button size="sm" variant="danger" onClick={() => pending === device.id ? void act(device.id, 'revoke').then(() => setPending(null)) : setPending(device.id)}>{pending === device.id ? 'Confirm device removal' : 'Remove device'}</Button></div></article>)}</div>;
}

function DisplayPage({ status, settings, save }: PageProps) { return <SettingsCard title="Display" subtitle="Choose what Vision-Pro streams by default."><Group title="Default display">{status.caps.displays.map((display) => <Row key={display.id} icon="display" title={display.name} subtitle={`${display.width} × ${display.height} · ${display.refreshHz} Hz${display.primary ? ' · Primary' : ''}`} accessory={<input type="radio" name="display" aria-label={`Use ${display.name}`} checked={(settings.display.displayId ?? status.caps.activeDisplayId) === display.id} onChange={() => void save({ ...settings, display: { ...settings.display, displayId: display.id } })} />} />)}</Group><Group title="Power"><Row title="Prevent sleep while connected" subtitle="Keeps the PC available during an active session" accessory={<Switch label="Prevent sleep while connected" checked={settings.display.preventSleep} onChange={(preventSleep) => void save({ ...settings, display: { ...settings.display, preventSleep } })} />} /></Group></SettingsCard>; }

function StreamingPage({ status, settings, save }: PageProps) { const s = settings.streaming; const patch = (value: Partial<Settings['streaming']>) => void save({ ...settings, streaming: { ...s, ...value } }); return <SettingsCard title="Streaming" subtitle="4K is the default. Vision-Pro uses a direct local WebRTC path and applies the best format actually supported by the GPU and iPad."><div className="encoder-strip">{status.caps.encoders.map((encoder) => <Badge key={`${encoder.codec}-${encoder.name}`} tone={encoder.hardware ? 'green' : undefined} dot>{encoder.name}</Badge>)}</div><Group title="Performance"><SettingSegment label="Resolution" value={s.video.resolution} options={[['720p','720p'],['1080p','1080p'],['1440p','2K'],['2160p','4K'],['4320p','8K'],['native','Native']]} onChange={(resolution) => patch({ video: { ...s.video, resolution } })} /><SettingSegment label="Encoder" value={s.encoder} options={[['auto','Auto'],['hardware-only','Hardware only'],['software','Software']]} onChange={(encoder) => patch({ encoder: encoder as Settings['streaming']['encoder'] })} /><SettingSegment label="Profile" value={s.video.profile} options={[['balanced','Balanced'],['low-latency','Low Latency'],['max-quality','Maximum Quality'],['battery-saver','Battery Saver']]} onChange={(profile) => patch({ video: { ...s.video, profile } })} /><SettingSegment label="Codec" value={s.video.codec} options={[['auto','Auto'],['h264','H.264'],['hevc','HEVC'],['av1','AV1']]} onChange={(codec) => patch({ video: { ...s.video, codec } })} /><Row title="Allow iPad quality changes" accessory={<Switch label="Allow iPad quality changes" checked={s.allowClientOverrides} onChange={(allowClientOverrides) => patch({ allowClientOverrides })} />} /></Group></SettingsCard>; }

function InputPage({ settings, save }: Omit<PageProps, 'status'>) { const input = settings.input; const patch = (value: Partial<Settings['input']>) => void save({ ...settings, input: { ...input, ...value } }); return <SettingsCard title="Input" subtitle="Every command is validated against a fixed allowlist before Windows receives it."><Group title="Allowed input"><Row icon="keyboard" title="Keyboard & shortcuts" accessory={<Switch label="Keyboard and shortcuts" checked={input.allowKeyboard} onChange={(allowKeyboard) => patch({ allowKeyboard })} />} /><Row icon="pointer" title="Mouse & trackpad" accessory={<Switch label="Mouse and trackpad" checked={input.allowMouse} onChange={(allowMouse) => patch({ allowMouse })} />} /><Row icon="pencil" title="Apple Pencil" accessory={<Switch label="Apple Pencil" checked={input.allowPen} onChange={(allowPen) => patch({ allowPen })} />} /><Row icon="touch" title="Direct touch" accessory={<Switch label="Direct touch" checked={input.allowTouch} onChange={(allowTouch) => patch({ allowTouch })} />} /></Group><Group title="Creative tools"><SettingSegment label="Pencil mode" value={input.penMode} options={[['windows-ink','Windows Ink'],['mouse','Mouse pointer']]} onChange={(penMode) => patch({ penMode: penMode as Settings['input']['penMode'] })} /><Row title="Detect active creative app" subtitle="Selects Blender, Maya or Photoshop controls automatically" accessory={<Switch label="Detect active app" checked={input.detectActiveApp} onChange={(detectActiveApp) => patch({ detectActiveApp })} />} /></Group></SettingsCard>; }

function SecurityPage({ status, settings, save, audit }: PageProps & { audit: AuditEntry[] }) { const security = settings.security; const patch = (value: Partial<Settings['security']>) => void save({ ...settings, security: { ...security, ...value } }); return <><SettingsCard title="Security" subtitle="Zero Trust defaults protect every new device and every incoming command."><Group title="Authorization"><Row title="Confirm every connection" subtitle="Trusted devices still require approval" accessory={<Switch label="Confirm every connection" checked={security.confirmEveryConnection} onChange={(confirmEveryConnection) => patch({ confirmEveryConnection })} />} /><Row title="Notifications" subtitle="Notify when a device connects" accessory={<Switch label="Connection notifications" checked={security.notifyOnConnect} onChange={(notifyOnConnect) => patch({ notifyOnConnect })} />} /><NumberSetting label="Session lifetime" suffix="minutes" value={security.sessionMaxMinutes} min={5} max={10080} onChange={(sessionMaxMinutes) => patch({ sessionMaxMinutes })} /><NumberSetting label="Trust expires after" suffix="days" value={security.trustExpiryDays} min={1} max={3650} onChange={(trustExpiryDays) => patch({ trustExpiryDays })} /></Group><Group title="Brute-force protection"><NumberSetting label="Invalid attempts before lock" suffix="attempts" value={security.lockoutThreshold} min={3} max={20} onChange={(lockoutThreshold) => patch({ lockoutThreshold })} /><NumberSetting label="Lockout duration" suffix="minutes" value={security.lockoutMinutes} min={1} max={1440} onChange={(lockoutMinutes) => patch({ lockoutMinutes })} />{status.lockedSources > 0 && <Row icon="alert" title={`${status.lockedSources} blocked source${status.lockedSources === 1 ? '' : 's'}`} accessory={<Button size="sm" onClick={() => void api.unlock()}>Unlock all</Button>} />}</Group></SettingsCard><section className="desktop-card"><CardTitle title="Security log" subtitle="Append-only local history" /><div className="audit-table">{audit.length ? audit.map((entry, i) => <div className="audit-row" key={`${entry.ts}-${i}`}><Badge tone={entry.severity === 'critical' ? 'red' : entry.severity === 'warning' ? 'orange' : undefined}>{entry.severity}</Badge><span>{entry.message}</span><time>{new Date(entry.ts).toLocaleString()}</time></div>) : <div className="desktop-empty">No events recorded.</div>}</div></section></>; }

function relayBadge(mode: Settings['network']['mode'], configured: boolean, relay: RelayStatus) {
  if (mode !== 'remote-access') return <Badge>Off</Badge>;
  if (!configured) return <Badge tone="orange">Not configured</Badge>;
  if (relay.state === 'connected') return <Badge tone="green" dot>Connected</Badge>;
  if (relay.state === 'error') return <Badge tone="red" dot>Unreachable</Badge>;
  return <Badge tone="orange" dot>Connecting</Badge>;
}

/** A session whose traffic goes through the direct cable tunnel, not through a network interface. */
function cableSession(status: AgentStatus) {
  return status.sessions.find((s) => s.link === 'usb' && !status.usb.links.some((l) => l.localIp === s.localIp));
}

function cableState(status: AgentStatus): { tone: 'green' | 'orange' | 'idle'; title: string; text: string; badge: string } {
  const { cable, usb } = status;
  const live = cableSession(status);
  if (!usb.enabled) return { tone: 'idle', title: 'Câble USB désactivé', text: 'Activez la diffusion par câble dans Réseau.', badge: 'Désactivé' };
  if (live) return { tone: 'green', title: `${live.deviceName} diffuse par le câble`, text: 'Image, stylet, tactile et clavier passent directement par le câble, sans Wi-Fi.', badge: 'En direct' };
  if (!cable.service) return { tone: 'orange', title: 'Service USB d’Apple absent', text: 'Installez « Appareils Apple » depuis le Microsoft Store, puis rebranchez l’iPad. Le Wi-Fi local reste disponible.', badge: 'Action requise' };
  if (cable.ready > 0) return { tone: 'green', title: 'iPad prêt par câble', text: 'Vision-Pro sur l’iPad voit ce PC : touchez « Se connecter » sur l’iPad.', badge: 'Prêt' };
  if (cable.devices > 0) return { tone: 'orange', title: 'iPad branché', text: 'Ouvrez Vision-Pro sur l’iPad et touchez « Se fier » si iPadOS le demande.', badge: 'En attente' };
  return { tone: 'idle', title: 'Aucun iPad branché', text: 'Branchez l’iPad avec un câble USB de données. Sans câble, la connexion passe par le Wi-Fi local.', badge: 'Wi-Fi' };
}

function CableCard({ status }: { status: AgentStatus }) {
  const state = cableState(status);
  return <section className="usb-card" data-tone={state.tone}>
    <div className="usb-glyph"><Icon name="cable" size={26} /></div>
    <div className="usb-copy"><p className="eyebrow">Câble USB</p><h2>{state.title}</h2><p>{state.text}</p></div>
    <Badge tone={state.tone === 'idle' ? undefined : state.tone} dot>{state.badge}</Badge>
  </section>;
}

/** The older network-over-cable path: Android tethering, or an iPad that already shares its connection. */
function showsNetworkUsb(usb: UsbStatus) {
  return usb.links.length > 0 || usb.devices.some((d) => d.kind === 'android');
}

/** What the user must do on the tablet so that its cable carries the stream. */
function usbHint(device: UsbTablet): string {
  if (device.kind === 'android') return 'Sur la tablette : Réglages → Connexions → Point d’accès mobile et modem → activez « Modem USB ».';
  return 'Ouvrez Vision-Pro sur l’appareil Apple : le câble suffit, sans partage de connexion.';
}

function linkState(link: UsbLink): { tone: 'green' | 'orange'; text: string; action?: string } {
  if (link.firewall === 'blocked') return { tone: 'orange', text: `Windows bloque Vision-Pro sur ce réseau ${link.network === 'public' ? '« Public »' : ''}`.trim(), action: 'Autoriser' };
  if (link.internet) return { tone: 'orange', text: 'Internet du PC passe par les données mobiles de la tablette', action: 'Corriger' };
  return { tone: 'green', text: 'Liaison directe par câble' };
}

function UsbCard({ usb, sessions, onAllow }: { usb: UsbStatus; sessions: AgentStatus['sessions']; onAllow: (link: UsbLink) => Promise<void> }) {
  const [busy, setBusy] = useState(false);
  const link = usb.links[0];
  if (link) {
    const state = linkState(link);
    const onCable = sessions.find((s) => s.link === 'usb' && s.localIp === link.localIp);
    const blocked = link.firewall === 'blocked';
    const detail = blocked
      ? 'Le pare-feu Windows empêche la tablette de joindre ce PC par le câble. Autorisez la liaison une fois : elle devient un réseau privé réservé à Vision-Pro.'
      : link.internet
        ? 'Windows envoie l’Internet de ce PC par la tablette, au risque de consommer ses données mobiles. Corrigez une fois : Internet reste sur votre Wi-Fi, le flux reste sur le câble.'
        : onCable ? 'Image, curseur et commandes passent directement par le câble, sans Wi-Fi.' : 'Dès que la tablette se connecte, tout le flux passe par le câble. Une session Wi-Fi en cours bascule automatiquement.';
    return <section className="usb-card" data-tone={state.tone}>
      <div className="usb-glyph"><Icon name="cable" size={26} /></div>
      <div className="usb-copy">
        <p className="eyebrow">Câble USB</p>
        <h2>{onCable ? `${onCable.deviceName} diffuse par le câble` : `${link.deviceName} relié par câble`}</h2>
        <p>{detail}</p>
        <small className="mono">{link.localIp} · {link.alias}{link.simulated ? ' · simulation' : ''}</small>
      </div>
      {state.action ? <Button variant="primary" icon="shield" loading={busy} onClick={() => { setBusy(true); void onAllow(link).finally(() => setBusy(false)); }}>{state.action}</Button> : <Badge tone="green" dot>{onCable ? 'En direct' : 'Prêt'}</Badge>}
    </section>;
  }
  const device = usb.devices[0]!;
  return <section className="usb-card" data-tone="orange">
    <div className="usb-glyph"><Icon name="cable" size={26} /></div>
    <div className="usb-copy">
      <p className="eyebrow">Câble USB</p>
      <h2>{device.name} branché</h2>
      <p>{usbHint(device)}</p>
    </div>
    <Badge tone="orange" dot>Action requise</Badge>
  </section>;
}

function NetworkPage({ status, settings, save, onAllowUsb }: PageProps & { onAllowUsb: (link: UsbLink) => Promise<void> }) {
  const network = settings.network;
  const toast = useToast();
  const [relayUrl, setRelayUrl] = useState(network.relayUrl ?? '');
  const [relayToken, setRelayToken] = useState(network.relayToken ?? '');
  useEffect(() => { setRelayUrl(network.relayUrl ?? ''); setRelayToken(network.relayToken ?? ''); }, [network.relayUrl, network.relayToken]);
  const patch = (value: Partial<Settings['network']>) => void save({ ...settings, network: { ...network, ...value } });
  const relay = status.relay;
  const remote = network.mode === 'remote-access';
  const dirty = relayUrl.trim() !== (network.relayUrl ?? '') || relayToken.trim() !== (network.relayToken ?? '');
  const saveRelay = () => {
    const url = relayUrl.trim();
    const token = relayToken.trim();
    if (url && !/^((wss|https):\/\/)?[a-z0-9.-]+(:\d{1,5})?\/?$/i.test(url) && !/^(ws|http):\/\/(127\.0\.0\.1|localhost)(:\d{1,5})?\/?$/i.test(url)) {
      toast('Enter the relay address, for example relay.example.com.', { icon: 'alert', tone: 'red' });
      return;
    }
    if (token && token.length < 16) {
      toast('The access token must contain at least 16 characters.', { icon: 'alert', tone: 'red' });
      return;
    }
    patch({ relayUrl: url || null, relayToken: token || null });
  };
  const relayTitle = relay.state === 'connected' ? 'Reachable from the Internet' : relay.state === 'error' ? 'Relay unreachable' : relay.state === 'connecting' ? 'Connecting to the relay…' : 'Relay inactive';
  const relayDetail = relay.state === 'connected' ? (relay.udp ? 'Encrypted media over UDP' : 'Encrypted media over TCP (UDP blocked)') : relay.error ?? (network.relayUrl ? 'Save to connect' : 'Enter your relay address');
  return <SettingsCard title="Network" subtitle="Local Only never exposes the PC to the Internet. Remote Access goes through your own relay, with end-to-end encryption.">
    <div className="network-modes">
      <button type="button" aria-pressed={network.mode === 'local-only'} onClick={() => patch({ mode: 'local-only' })}><Icon name="wifi" /><b>Local Only</b><span>Direct iPad ↔ PC connection on your private network.</span><Badge tone="green">Recommended</Badge></button>
      <button type="button" aria-pressed={remote} onClick={() => patch({ mode: 'remote-access' })}><Icon name="globe" /><b>Remote Access</b><span>Reach this PC from any network through a Vision-Pro relay. The relay never sees your screen or keystrokes.</span>{relayBadge(network.mode, !!network.relayUrl, relay)}</button>
    </div>
    {remote && <Group title="Relay">
      <label className="text-setting"><span>Relay address</span><input className="vp-input" placeholder="relay.example.com" value={relayUrl} autoCapitalize="off" autoCorrect="off" spellCheck={false} onChange={(event) => setRelayUrl(event.currentTarget.value)} onKeyDown={(event) => { if (event.key === 'Enter' && dirty) saveRelay(); }} /></label>
      <label className="text-setting"><span>Access token</span><input className="vp-input" type="password" placeholder="Optional" value={relayToken} autoComplete="off" onChange={(event) => setRelayToken(event.currentTarget.value)} onKeyDown={(event) => { if (event.key === 'Enter' && dirty) saveRelay(); }} /></label>
      <Row icon="globe" title={relayTitle} subtitle={relayDetail} accessory={<Button size="sm" variant={dirty ? 'primary' : 'default'} disabled={!dirty} onClick={saveRelay}>Save</Button>} />
    </Group>}
    {remote && <p className="about-note">Pair each iPad once on the local network. It then connects from anywhere: the PC key is pinned, pairing codes are always required through the relay, and video stays DTLS-SRTP encrypted.</p>}
    <Group title="Câble USB">
      <Row icon="cable" title="Diffusion par câble USB" subtitle="Connexion directe par le câble, prioritaire sur le Wi-Fi" accessory={<Switch label="Diffusion par câble USB" checked={network.usbDirect} onChange={(usbDirect) => patch({ usbDirect })} />} />
      {network.usbDirect && <Row icon="tablet" title={cableState(status).title} subtitle={cableState(status).text} accessory={<Badge tone={cableState(status).tone === 'idle' ? undefined : cableState(status).tone as 'green' | 'orange'} dot>{cableState(status).badge}</Badge>} />}
      {network.usbDirect && status.usb.links.map((link) => <Row key={link.id} icon="tablet" title={link.deviceName} subtitle={`${linkState(link).text} · ${link.localIp} · ${link.alias}`} accessory={linkState(link).action ? <Button size="sm" variant="primary" onClick={() => void onAllowUsb(link)}>{linkState(link).action}</Button> : <Badge tone="green" dot>Actif</Badge>} />)}
      {network.usbDirect && status.usb.devices.filter((d) => d.kind === 'android' && !status.usb.links.some((l) => l.kind === d.kind)).map((device) => <Row key={device.id} icon="tablet" title={`${device.name} branché`} subtitle={usbHint(device)} accessory={<Badge tone="orange" dot>En attente</Badge>} />)}
    </Group>
    {network.usbDirect && <p className="about-note">iPad : le câble transporte directement la connexion chiffrée, l’image et les commandes, sans box, Wi-Fi ni partage de connexion. Si le câble est débranché, l’application repasse par le Wi-Fi local. Android : activez le modem USB.</p>}
    <Group title="Discovery"><Row title="Advertise this PC nearby" accessory={<Switch label="Advertise this PC nearby" checked={network.advertiseMdns} onChange={(advertiseMdns) => patch({ advertiseMdns })} />} /><Row title="Allow nearby pairing requests" subtitle="Windows approval is always required" accessory={<Switch label="Allow nearby pairing" checked={network.allowNearbyPairing} onChange={(allowNearbyPairing) => patch({ allowNearbyPairing })} />} /><NumberSetting label="Secure local port" suffix="TCP" value={network.httpsPort} min={1024} max={65535} onChange={(httpsPort) => patch({ httpsPort })} /></Group></SettingsCard>;
}

function AdvancedPage({ settings, save }: PageProps) { const advanced = settings.advanced; const patch = (value: Partial<Settings['advanced']>) => void save({ ...settings, advanced: { ...advanced, ...value } }); return <SettingsCard title="Advanced" subtitle="These controls can affect availability and troubleshooting. Secure defaults are recommended."><Group title="Startup"><Row title="Start service with Vision-Pro" accessory={<Switch label="Start service on launch" checked={advanced.startServiceOnLaunch} onChange={(startServiceOnLaunch) => patch({ startServiceOnLaunch })} />} /><Row title="Launch at Windows sign-in" accessory={<Switch label="Launch at sign-in" checked={advanced.launchAtLogin} onChange={(launchAtLogin) => patch({ launchAtLogin })} />} /></Group><Group title="Diagnostics"><Row title="Verbose local logging" accessory={<Switch label="Verbose local logging" checked={advanced.verboseLogging} onChange={(verboseLogging) => patch({ verboseLogging })} />} /><Row title="Developer loopback endpoint" subtitle="127.0.0.1 only; disabled in normal use" accessory={<Switch label="Developer loopback" checked={advanced.developerLoopback} onChange={(developerLoopback) => patch({ developerLoopback })} />} /></Group></SettingsCard>; }

function About({ status }: { status: AgentStatus }) { return <SettingsCard title="Vision-Pro" subtitle="Your computer. Everywhere."><div className="about-mark"><Icon name="devices" size={44} /><h2>Vision-Pro</h2><p>Development code name · Version {status.version}</p></div><Group title="This PC"><Row title="Agent ID" value={<span className="mono">{status.agentId}</span>} /><Row title="Identity fingerprint" value={<span className="mono">{status.fingerprint}</span>} /><Row title="Local hostname" value={status.hostname} /></Group><p className="about-note">Vision-Pro uses a direct encrypted WebRTC path on the local network. Video does not transit through a cloud service in Local Only mode.</p></SettingsCard>; }

type PageProps = { status: AgentStatus; settings: Settings; save: (settings: Settings) => Promise<void> };
function SettingsCard({ title, subtitle, children }: { title: string; subtitle: string; children: React.ReactNode }) { return <section className="settings-layout"><div className="settings-intro"><h2>{title}</h2><p>{subtitle}</p></div><div className="settings-body">{children}</div></section>; }
function SettingSegment({ label, value, options, onChange }: { label: string; value: string; options: [string, string][]; onChange: (value: string) => void }) { return <div className="setting-segment"><span>{label}</span><Segmented value={value} options={options.map(([v, l]) => ({ value: v, label: l }))} onChange={onChange} ariaLabel={label} /></div>; }
function NumberSetting({ label, suffix, value, min, max, onChange }: { label: string; suffix: string; value: number; min: number; max: number; onChange: (value: number) => void }) { return <label className="number-setting"><span>{label}</span><span><input type="number" min={min} max={max} value={value} onChange={(event) => onChange(Number(event.currentTarget.value))} /><small>{suffix}</small></span></label>; }
function Summary({ icon, label, value, detail }: { icon: IconName; label: string; value: string; detail: string }) { return <article className="summary-card"><Icon name={icon} /><span>{label}</span><b>{value}</b><small>{detail}</small></article>; }
function Metric({ value, label }: { value: string; label: string }) { return <div className="live-metric"><b>{value}</b><span>{label}</span></div>; }
function CardTitle({ title, subtitle, action }: { title: string; subtitle: string; action?: React.ReactNode }) { return <header className="card-title"><div><h2>{title}</h2><p>{subtitle}</p></div>{action}</header>; }
function Empty({ icon, title, text }: { icon: IconName; title: string; text: string }) { return <div className="desktop-empty large"><Icon name={icon} size={38} /><h2>{title}</h2><p>{text}</p></div>; }

function PairingBanner({ request, onRespond }: { request: AgentStatus['pendingPairing'] & {}; onRespond: (approve: boolean) => Promise<void> }) { return <div className="pairing-banner"><div className="pairing-device"><span><Icon name="tablet" /></span><div><p>Connection request</p><h2>{request.deviceName}</h2><small>{request.deviceKind} · {request.ip === '127.0.0.1' ? 'câble USB' : request.ip} · {request.method}</small></div></div><div className="pairing-code"><small>VERIFY CODE</small><b>{request.sas}</b></div><div className="pairing-actions"><Button variant="danger" onClick={() => void onRespond(false)}>Decline</Button><Button variant="primary" onClick={() => void onRespond(true)}>Allow</Button></div></div>; }

function ConnectDialog({ info, status, onRespond, onRefresh, onClose }: { info: ConnectInfo; status: AgentStatus; onRespond: (approve: boolean) => Promise<void>; onRefresh: () => Promise<void>; onClose: () => void }) {
  const cable = cableState(status);
  const src = `data:image/svg+xml,${encodeURIComponent(info.setupQrSvg ?? info.qrSvg)}`;
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => { const timer = window.setInterval(() => setNow(Date.now()), 1000); return () => window.clearInterval(timer); }, []);
  const remaining = info.expiresAt - now;
  return <div className="dialog-scrim"><section className="connect-dialog" role="dialog" aria-modal="true" aria-labelledby="connect-title"><div className="connect-head"><div><p className="eyebrow">Secure pairing</p><h2 id="connect-title">Connect your iPad</h2></div><IconButton icon="close" label="Close" onClick={onClose} /></div>{status.pendingPairing && <PairingBanner request={status.pendingPairing} onRespond={onRespond} />}<div className="connect-cable" data-tone={cable.tone}><Icon name="cable" /><div><b>{cable.title}</b><span>{cable.text}</span></div></div><div className="connect-grid"><div className="qr-wrap"><img src={src} alt="Vision-Pro secure pairing QR code" /></div><div className="connect-copy"><ol><li>Ouvrez Vision-Pro sur l’iPad, câble branché ou sur le même Wi-Fi.</li><li>Dans « Jumelage », touchez ce PC puis saisissez le code ci-dessous.</li><li>Vérifiez que le nombre affiché est le même, puis autorisez ici.</li></ol><p className="expires">Sans l’application (Safari sur l’iPad) : scannez le QR.</p><div className="pair-code"><span>PAIRING CODE</span><b>{info.code}</b></div><p className="expires">{remaining > 0 ? `Expire dans ${formatDuration(remaining)}` : 'Code expiré — générez-en un nouveau'}</p><Button icon="refresh" onClick={() => void onRefresh()}>New code</Button></div></div><div className="trust-note"><Icon name="shield" /><span><b>Discovery is not authorization.</b> Ce PC n’accorde aucun contrôle tant que vous ne l’avez pas autorisé.</span></div></section></div>;
}
