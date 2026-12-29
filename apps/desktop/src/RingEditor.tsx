import { useEffect, useState, type KeyboardEvent } from 'react';
import { api, type Ring } from './api';
import catalog from './ring-catalog.json';

type App = keyof typeof catalog;
const APPS: [App, string][] = [['blender', 'Blender'], ['houdini', 'Houdini'], ['maya', 'Maya'], ['zbrush', 'ZBrush'], ['photoshop', 'Photoshop']];
const NAMES: Record<number, string> = { 8: 'Retour', 9: 'Tab', 13: 'Entrée', 16: 'Shift', 17: 'Ctrl', 18: 'Alt', 27: 'Échap', 32: 'Espace', 33: 'Page ↑', 34: 'Page ↓', 35: 'Fin', 36: 'Début', 37: '←', 38: '↑', 39: '→', 40: '↓', 46: 'Suppr', 110: 'Num .', 188: ',', 190: '.' };
const keyName = (code: number) => NAMES[code] ?? (code >= 112 && code <= 123 ? `F${code - 111}` : code >= 96 && code <= 105 ? `Num ${code - 96}` : String.fromCharCode(code));
const shortcutName = (keys?: number[]) => keys?.map(keyName).join(' + ') ?? 'Auto';

export function RingEditor() {
  const [ring, setRing] = useState<Ring | null>(null);
  const [app, setApp] = useState<App>('blender');
  const [recording, setRecording] = useState<string | null>(null);
  // The iPad may have edited the ring: read it again when the window comes back.
  useEffect(() => {
    const load = () => void api.ring().then(setRing);
    load();
    window.addEventListener('focus', load);
    return () => window.removeEventListener('focus', load);
  }, []);
  const [snapshot, setSnapshot] = useState<Awaited<ReturnType<typeof api.shortcuts>>>(null);
  const [feedback, setFeedback] = useState('');
  useEffect(() => {
    let current = true;
    setSnapshot(null);
    setFeedback('');
    const read = async () => {
      const data = await api.shortcuts(app).catch(() => null);
      if (current) setSnapshot(data && typeof data.version === 'string' && data.bindings ? data : null);
    };
    void read();
    const timer = window.setInterval(read, 5000);
    return () => { current = false; clearInterval(timer); };
  }, [app]);
  if (!ring) return null;
  const previous = localStorage.getItem('approved-version-' + app);
  const changes = catalog[app].flatMap(page => page.seats.flatMap((seat, index) => {
    const id = page.id + '.' + index;
    const keys = snapshot?.bindings[id];
    if (!Array.isArray(keys) || !keys.length || keys.length > 4 || !keys.every(Number.isInteger)) return [];
    const key = keys[keys.length - 1]!;
    if (key < 65 || key > 90 || !keys.slice(0, -1).every(k => [17, 16, 18].includes(k))) return [];
    if (!('keys' in seat)) return [];
    const own = ring.items[id];
    if (own?.use) return [];
    const before = own?.keys ?? seat.keys;
    if (String(keys) === String(before)) return [];
    return [{ id, page: page.title, before, keys, label: own?.label ?? seat.label }];
  }));

  const save = async (items: Ring['items']) => {
    try {
      const current = await api.ring();
      if (current.updated !== ring.updated) {
        setRing(current);
        setFeedback('La roue a changé. Vérifiez la nouvelle configuration avant de valider.');
        return;
      }
      setRing(await api.setRing(items));
      setFeedback('Roue enregistrée');
    } catch {
      setFeedback('Enregistrement impossible. Vérifiez le raccourci.');
    }
  };
  const changeShortcut = (id: string, value: Ring['items'][string] | null) => {
    const items = { ...ring.items };
    if (value) items[id] = {label: value.label, keys: value.keys}; else delete items[id];
    void save(items);
  };
  const record = (event: KeyboardEvent, id: string, label: string) => {
    if (recording !== id) return;
    event.preventDefault();
    event.stopPropagation();
    // A modifier alone is not a shortcut yet.
    if ([16, 17, 18, 91].includes(event.keyCode)) return;
    const keys = [event.ctrlKey && 17, event.shiftKey && 16, event.altKey && 18, event.keyCode].filter((key): key is number => Boolean(key));
    setRecording(null);
    const page = catalog[app].find(p => id.startsWith(p.id + '.'));
    const duplicate = page?.seats.find((seat, index) => {
      const other = page.id + '.' + index;
      const codes = ring.items[other]?.keys ?? ('keys' in seat ? seat.keys : []);
      return id !== other && String(codes) === String(keys);
    });
    if (duplicate || ['18,9', '18,115', '17,27', '17,16,27'].includes(String(keys))) {
      setFeedback(duplicate ? 'Déjà attribué à ' + duplicate.label : 'Raccourci système Windows');
      return;
    }
    changeShortcut(id, { label, keys });
  };

  return <div className="ring-editor">
    <div className="ring-apps" role="tablist">{APPS.map(([id, name]) => <button key={id} role="tab" aria-selected={app === id} className={`ring-app ${id}`} onClick={() => { setApp(id); setRecording(null); }}>{name}</button>)}</div>
    {app === 'houdini' && !snapshot && <button className="ring-keys" onClick={() => void api.enableHoudini()
      .then(() => setFeedback('Connecteur activé. Redémarrez Houdini 22.'))
      .catch(error => setFeedback(String(error)))}>Installer le connecteur Houdini 22</button>}
    {feedback && <p role="status">{feedback}</p>}
    {snapshot && <div className="ring-page">
      <h4>{previous && previous !== snapshot.version ? previous + ' → ' : ''}{snapshot.version} · Transformations détectées</h4>
      {changes.map(change => <div className="ring-seat" key={change.id}>
        <span>{change.page} · {change.label}</span>
        <button className="ring-keys" onClick={() => changeShortcut(change.id, change)}>
          {shortcutName(change.before)} → {shortcutName(change.keys)} · Appliquer
        </button>
      </div>)}
      {!changes.length && <span>Aucune modification proposée</span>}
      {previous !== snapshot.version && <button className="ring-keys" onClick={() => {
        localStorage.setItem('approved-version-' + app, snapshot.version);
        setFeedback('Version mémorisée');
      }}>Mémoriser cette version</button>}
    </div>}
    {catalog[app].map((page) => <div className="ring-page" key={page.id}>
      <h4>{page.title}</h4>
      {page.seats.map((seat, index) => {
        const id = `${page.id}.${index}`;
        const own = ring.items[id];
        // A seat the iPad replaced by another tool or sub-menu can only be restored here.
        if (own?.use) return <div className="ring-seat" key={id}>
          <input aria-label={`Nom de ${seat.label}`} value={own.label} disabled />
          <button className="ring-keys" disabled>{seat.label} remplacé sur l’iPad</button>
          <button className="ring-reset" aria-label={`Rétablir ${seat.label}`} onClick={() => changeShortcut(id, null)}>↺</button>
        </div>;
        if ('section' in seat && !own) return null;
        const keys = own?.keys ?? ('keys' in seat ? seat.keys : undefined);
        const label = own?.label ?? seat.label;
        return <div className="ring-seat" key={id}>
          <input aria-label={`Nom de ${seat.label}`} maxLength={24} defaultValue={label} key={label}
            onBlur={(event) => { const next = event.target.value.trim(); if (next && next !== label && keys) changeShortcut(id, { label: next, keys }); else event.target.value = label; }}
            disabled={!keys} />
          <button className="ring-keys" aria-label={`Raccourci de ${label}`} onClick={() => setRecording(id)} onBlur={() => setRecording(null)} onKeyDown={(event) => record(event, id, label)}>
            {recording === id ? 'Appuyez…' : shortcutName(keys)}
          </button>
          <button className="ring-reset" aria-label={`Rétablir ${seat.label}`} disabled={!own} onClick={() => changeShortcut(id, null)}>↺</button>
        </div>;
      })}
    </div>)}
  </div>;
}
