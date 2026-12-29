import { Badge, Button, Group, Icon, Row, Segmented, Switch, useToast } from '@vision-pro/design';
import { useEffect, useState, type ReactNode } from 'react';
import { api, type AgentStatus, type AuditEntry, type RelayStatus, type Settings, type UsbLink, type UsbTablet } from './api.ts';

/** The pages behind Settings. */
export type PageProps = { status: AgentStatus; settings: Settings; save: (settings: Settings) => Promise<void> };

export function DisplayPage({ status, settings, save }: PageProps) { return <SettingsCard><Group title="Tablette"><Row icon="tablet" title="Sans vidéo (tablette graphique)" accessory={<Switch label="Sans vidéo" checked={!settings.display.sendVideo} onChange={(off) => void save({ ...settings, display: { ...settings.display, sendVideo: !off } })} />} /></Group><Group title="Default display">{status.caps.displays.map((display) => <Row key={display.id} icon="display" title={display.name} subtitle={`${display.width} × ${display.height} · ${display.refreshHz} Hz${display.primary ? ' · Principal' : ''}`} accessory={<input type="radio" name="display" aria-label={`Use ${display.name}`} checked={(settings.display.displayId ?? status.caps.activeDisplayId) === display.id} onChange={() => void save({ ...settings, display: { ...settings.display, displayId: display.id } })} />} />)}</Group><Group title="Power"><Row title="Prevent sleep while connected" accessory={<Switch label="Prevent sleep while connected" checked={settings.display.preventSleep} onChange={(preventSleep) => void save({ ...settings, display: { ...settings.display, preventSleep } })} />} /></Group></SettingsCard>; }

export function StreamingPage({ status, settings, save }: PageProps) { const s = settings.streaming; const patch = (value: Partial<Settings['streaming']>) => void save({ ...settings, streaming: { ...s, ...value } }); return <SettingsCard><div className="encoder-strip">{status.caps.encoders.map((encoder) => <Badge key={`${encoder.codec}-${encoder.name}`}>{encoder.name}</Badge>)}</div><Group title="Performance"><SettingSegment label="Resolution" value={s.video.resolution} options={[['720p','720p'],['1080p','1080p'],['1440p','2K'],['2160p','4K'],['4320p','8K'],['native','Native']]} onChange={(resolution) => patch({ video: { ...s.video, resolution } })} /><SettingSegment label="Encoder" value={s.encoder} options={[['auto','Auto'],['hardware-only','Hardware only'],['software','Software']]} onChange={(encoder) => patch({ encoder: encoder as Settings['streaming']['encoder'] })} /><SettingSegment label="Profile" value={s.video.profile} options={[['balanced','Balanced'],['low-latency','Low Latency'],['max-quality','Maximum Quality'],['battery-saver','Battery Saver']]} onChange={(profile) => patch({ video: { ...s.video, profile } })} /><SettingSegment label="Codec" value={s.video.codec} options={[['auto','Auto'],['h264','H.264'],['hevc','HEVC'],['av1','AV1']]} onChange={(codec) => patch({ video: { ...s.video, codec } })} /><Row title="Allow iPad quality changes" accessory={<Switch label="Allow iPad quality changes" checked={s.allowClientOverrides} onChange={(allowClientOverrides) => patch({ allowClientOverrides })} />} /></Group></SettingsCard>; }

export function InputPage({ settings, save }: Omit<PageProps, 'status'>) { const input = settings.input; const patch = (value: Partial<Settings['input']>) => void save({ ...settings, input: { ...input, ...value } }); return <SettingsCard><Group title="Allowed input"><Row icon="keyboard" title="Keyboard & shortcuts" accessory={<Switch label="Keyboard and shortcuts" checked={input.allowKeyboard} onChange={(allowKeyboard) => patch({ allowKeyboard })} />} /><Row icon="pointer" title="Mouse & trackpad" accessory={<Switch label="Mouse and trackpad" checked={input.allowMouse} onChange={(allowMouse) => patch({ allowMouse })} />} /><Row icon="pencil" title="Apple Pencil" accessory={<Switch label="Apple Pencil" checked={input.allowPen} onChange={(allowPen) => patch({ allowPen })} />} /><Row icon="touch" title="Direct touch" accessory={<Switch label="Direct touch" checked={input.allowTouch} onChange={(allowTouch) => patch({ allowTouch })} />} /></Group><Group title="Creative tools"><SettingSegment label="Pencil mode" value={input.penMode} options={[['windows-ink','Windows Ink'],['mouse','Mouse pointer']]} onChange={(penMode) => patch({ penMode: penMode as Settings['input']['penMode'] })} /><Row title="Detect active creative app" accessory={<Switch label="Detect active app" checked={input.detectActiveApp} onChange={(detectActiveApp) => patch({ detectActiveApp })} />} /></Group></SettingsCard>; }

export function SecurityPage({ status, settings, save, audit }: PageProps & { audit: AuditEntry[] }) { const security = settings.security; const patch = (value: Partial<Settings['security']>) => void save({ ...settings, security: { ...security, ...value } }); return <><SettingsCard><Group title="Authorization"><Row title="Confirm every connection" accessory={<Switch label="Confirm every connection" checked={security.confirmEveryConnection} onChange={(confirmEveryConnection) => patch({ confirmEveryConnection })} />} /><Row title="Notify when a device connects" accessory={<Switch label="Connection notifications" checked={security.notifyOnConnect} onChange={(notifyOnConnect) => patch({ notifyOnConnect })} />} /><NumberSetting label="Session lifetime" suffix="minutes" value={security.sessionMaxMinutes} min={5} max={10080} onChange={(sessionMaxMinutes) => patch({ sessionMaxMinutes })} /><NumberSetting label="Trust expires after" suffix="days" value={security.trustExpiryDays} min={1} max={3650} onChange={(trustExpiryDays) => patch({ trustExpiryDays })} /></Group><Group title="Brute-force protection"><NumberSetting label="Invalid attempts before lock" suffix="attempts" value={security.lockoutThreshold} min={3} max={20} onChange={(lockoutThreshold) => patch({ lockoutThreshold })} /><NumberSetting label="Lockout duration" suffix="minutes" value={security.lockoutMinutes} min={1} max={1440} onChange={(lockoutMinutes) => patch({ lockoutMinutes })} />{status.lockedSources > 0 && <Row icon="alert" title={`${status.lockedSources} blocked source${status.lockedSources === 1 ? '' : 's'}`} accessory={<Button size="sm" onClick={() => void api.unlock()}>Unlock all</Button>} />}</Group></SettingsCard><section className="card audit"><h2>Journal de sécurité</h2><div className="audit-table">{audit.length ? audit.map((entry, i) => <div className="audit-row" key={`${entry.ts}-${i}`}><Badge tone={entry.severity === 'critical' ? 'red' : entry.severity === 'warning' ? 'orange' : undefined}>{entry.severity}</Badge><span>{entry.message}</span><time>{new Date(entry.ts).toLocaleString()}</time></div>) : <div className="desktop-empty">No events recorded.</div>}</div></section></>; }

function relayBadge(mode: Settings['network']['mode'], configured: boolean, relay: RelayStatus) {
  if (mode !== 'remote-access') return <Badge>Off</Badge>;
  if (!configured) return <Badge tone="orange">Not configured</Badge>;
  if (relay.state === 'connected') return <Badge>Connected</Badge>;
  if (relay.state === 'error') return <Badge tone="red">Unreachable</Badge>;
  return <Badge tone="orange">Connecting</Badge>;
}

/** A session whose traffic goes through the direct cable tunnel, not through a network interface. */
export function cableSession(status: AgentStatus) {
  return status.sessions.find((s) => s.link === 'usb' && !status.usb.links.some((l) => l.localIp === s.localIp));
}

export function cableState(status: AgentStatus): { tone: 'green' | 'orange' | 'idle'; title: string; text: string; badge: string } {
  const { cable, usb } = status;
  const live = cableSession(status);
  if (!usb.enabled) return { tone: 'idle', title: 'Câble USB désactivé', text: '', badge: 'Désactivé' };
  if (live) return { tone: 'green', title: live.deviceName, text: '', badge: 'En direct' };
  if (!cable.service) return { tone: 'orange', title: 'Service USB d’Apple absent', text: 'Installez « Appareils Apple » depuis le Microsoft Store, puis rebranchez l’iPad. Le Wi-Fi local reste disponible.', badge: 'Action requise' };
  if (cable.ready > 0) return { tone: 'green', title: 'iPad prêt par câble', text: '', badge: 'Prêt' };
  if (cable.devices > 0) return { tone: 'orange', title: 'iPad branché', text: 'Ouvrez Vision-Pro sur l’iPad et touchez « Se fier » si iPadOS le demande.', badge: 'En attente' };
  return { tone: 'idle', title: 'Aucun iPad branché', text: '', badge: 'Wi-Fi' };
}

/** What the user must do on the tablet so that its cable carries the stream. */
export function usbHint(device: UsbTablet): string {
  if (device.kind === 'android') return 'Sur la tablette : Réglages → Connexions → Point d’accès mobile et modem → activez « Modem USB ».';
  return 'Ouvrez Vision-Pro sur l’appareil Apple : le câble suffit, sans partage de connexion.';
}

export function linkState(link: UsbLink): { tone: 'green' | 'orange'; text: string; action?: string } {
  if (link.firewall === 'blocked') return { tone: 'orange', text: `Windows bloque Vision-Pro sur ce réseau ${link.network === 'public' ? '« Public »' : ''}`.trim(), action: 'Autoriser' };
  if (link.internet) return { tone: 'orange', text: 'Internet du PC passe par les données mobiles de la tablette', action: 'Corriger' };
  return { tone: 'green', text: 'Liaison directe par câble' };
}

export function NetworkPage({ status, settings, save, onAllowUsb }: PageProps & { onAllowUsb: (link: UsbLink) => Promise<void> }) {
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
  return <SettingsCard>
    <div className="network-modes">
      <button type="button" aria-pressed={network.mode === 'local-only'} onClick={() => patch({ mode: 'local-only' })}><Icon name="wifi" /><b>Local Only</b><Badge>Recommended</Badge></button>
      <button type="button" aria-pressed={remote} onClick={() => patch({ mode: 'remote-access' })}><Icon name="globe" /><b>Remote Access</b>{relayBadge(network.mode, !!network.relayUrl, relay)}</button>
    </div>
    {remote && <Group title="Relay">
      <label className="text-setting"><span>Relay address</span><input className="vp-input" placeholder="relay.example.com" value={relayUrl} autoCapitalize="off" autoCorrect="off" spellCheck={false} onChange={(event) => setRelayUrl(event.currentTarget.value)} onKeyDown={(event) => { if (event.key === 'Enter' && dirty) saveRelay(); }} /></label>
      <label className="text-setting"><span>Access token</span><input className="vp-input" type="password" placeholder="Optional" value={relayToken} autoComplete="off" onChange={(event) => setRelayToken(event.currentTarget.value)} onKeyDown={(event) => { if (event.key === 'Enter' && dirty) saveRelay(); }} /></label>
      <Row icon="globe" title={relayTitle} subtitle={relayDetail} accessory={<Button size="sm" variant={dirty ? 'primary' : 'default'} disabled={!dirty} onClick={saveRelay}>Save</Button>} />
    </Group>}
    <Group title="Câble USB">
      <Row icon="cable" title="Diffusion par câble USB" accessory={<Switch label="Diffusion par câble USB" checked={network.usbDirect} onChange={(usbDirect) => patch({ usbDirect })} />} />
      {network.usbDirect && <Row icon="tablet" title={cableState(status).title} subtitle={cableState(status).text || undefined} accessory={<Badge tone={cableState(status).tone === 'orange' ? 'orange' : undefined}>{cableState(status).badge}</Badge>} />}
      {network.usbDirect && status.usb.links.map((link) => <Row key={link.id} icon="tablet" title={link.deviceName} subtitle={`${linkState(link).text} · ${link.localIp} · ${link.alias}`} accessory={linkState(link).action ? <Button size="sm" variant="primary" onClick={() => void onAllowUsb(link)}>{linkState(link).action}</Button> : <Badge>Actif</Badge>} />)}
      {network.usbDirect && status.usb.devices.filter((d) => d.kind === 'android' && !status.usb.links.some((l) => l.kind === d.kind)).map((device) => <Row key={device.id} icon="tablet" title={`${device.name} branché`} subtitle={usbHint(device)} accessory={<Badge tone="orange">En attente</Badge>} />)}
    </Group>
    <Group title="Discovery"><Row title="Advertise this PC nearby" accessory={<Switch label="Advertise this PC nearby" checked={network.advertiseMdns} onChange={(advertiseMdns) => patch({ advertiseMdns })} />} /><Row title="Allow nearby pairing requests" accessory={<Switch label="Allow nearby pairing" checked={network.allowNearbyPairing} onChange={(allowNearbyPairing) => patch({ allowNearbyPairing })} />} /><NumberSetting label="Secure local port" suffix="TCP" value={network.httpsPort} min={1024} max={65535} onChange={(httpsPort) => patch({ httpsPort })} /></Group></SettingsCard>;
}

export function AdvancedPage({ settings, save }: PageProps) { const advanced = settings.advanced; const patch = (value: Partial<Settings['advanced']>) => void save({ ...settings, advanced: { ...advanced, ...value } }); return <SettingsCard><Group title="Startup"><Row title="Start service with Vision-Pro" accessory={<Switch label="Start service on launch" checked={advanced.startServiceOnLaunch} onChange={(startServiceOnLaunch) => patch({ startServiceOnLaunch })} />} /><Row title="Launch at Windows sign-in" accessory={<Switch label="Launch at sign-in" checked={advanced.launchAtLogin} onChange={(launchAtLogin) => patch({ launchAtLogin })} />} /></Group><Group title="Diagnostics"><Row title="Verbose local logging" accessory={<Switch label="Verbose local logging" checked={advanced.verboseLogging} onChange={(verboseLogging) => patch({ verboseLogging })} />} /><Row title="Developer loopback endpoint" accessory={<Switch label="Developer loopback" checked={advanced.developerLoopback} onChange={(developerLoopback) => patch({ developerLoopback })} />} /></Group></SettingsCard>; }

export function About({ status }: { status: AgentStatus }) { return <SettingsCard><div className="about-mark"><h2>Vision-Pro</h2><p>Version {status.version}</p></div><Group title="This PC"><Row title="Agent ID" value={<span className="mono">{status.agentId}</span>} /><Row title="Identity fingerprint" value={<span className="mono">{status.fingerprint}</span>} /><Row title="Local hostname" value={status.hostname} /></Group></SettingsCard>; }

export function SettingsCard({ children }: { children: ReactNode }) { return <section className="settings-layout"><div className="settings-body">{children}</div></section>; }
function SettingSegment({ label, value, options, onChange }: { label: string; value: string; options: [string, string][]; onChange: (value: string) => void }) { return <div className="setting-segment"><span>{label}</span><Segmented value={value} options={options.map(([v, l]) => ({ value: v, label: l }))} onChange={onChange} ariaLabel={label} /></div>; }
function NumberSetting({ label, suffix, value, min, max, onChange }: { label: string; suffix: string; value: number; min: number; max: number; onChange: (value: number) => void }) { return <label className="number-setting"><span>{label}</span><span><input type="number" min={min} max={max} value={value} onChange={(event) => onChange(Number(event.currentTarget.value))} /><small>{suffix}</small></span></label>; }
