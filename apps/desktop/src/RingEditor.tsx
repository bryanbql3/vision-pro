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
  if (!ring) return null;

  const save = (items: Ring['items']) => { setRing({ ...ring, items }); void api.setRing(items).then(setRing); };
  const change = (id: string, value: Ring['items'][string] | null) => {
    const items = { ...ring.items };
    if (value) items[id] = value; else delete items[id];
    save(items);
  };
  const record = (event: KeyboardEvent, id: string, label: string) => {
    if (recording !== id) return;
    event.preventDefault();
    event.stopPropagation();
    // A modifier alone is not a shortcut yet.
    if ([16, 17, 18, 91].includes(event.keyCode)) return;
    const keys = [event.ctrlKey && 17, event.shiftKey && 16, event.altKey && 18, event.keyCode].filter((key): key is number => Boolean(key));
    setRecording(null);
    change(id, { label, keys });
  };

  return <div className="ring-editor">
    <div className="ring-apps" role="tablist">{APPS.map(([id, name]) => <button key={id} role="tab" aria-selected={app === id} className={`ring-app ${id}`} onClick={() => { setApp(id); setRecording(null); }}>{name}</button>)}</div>
    {catalog[app].map((page) => <div className="ring-page" key={page.id}>
      <h4>{page.title}</h4>
      {page.seats.map((seat, index) => {
        if ('section' in seat) return null;
        const id = `${page.id}.${index}`;
        const own = ring.items[id];
        const keys = own?.keys ?? ('keys' in seat ? seat.keys : undefined);
        const label = own?.label ?? seat.label;
        return <div className="ring-seat" key={id}>
          <input aria-label={`Nom de ${seat.label}`} maxLength={24} defaultValue={label} key={label}
            onBlur={(event) => { const next = event.target.value.trim(); if (next && next !== label && keys) change(id, { label: next, keys }); else event.target.value = label; }}
            disabled={!keys} />
          <button className="ring-keys" aria-label={`Raccourci de ${label}`} onClick={() => setRecording(id)} onBlur={() => setRecording(null)} onKeyDown={(event) => record(event, id, label)}>
            {recording === id ? 'Appuyez…' : shortcutName(keys)}
          </button>
          <button className="ring-reset" aria-label={`Rétablir ${seat.label}`} disabled={!own} onClick={() => change(id, null)}>↺</button>
        </div>;
      })}
    </div>)}
  </div>;
}
