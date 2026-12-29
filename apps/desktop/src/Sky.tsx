import { useEffect, useRef } from 'react';

const GLYPHS = [...' =+xX0S8#@'];
const SHADES = [115, 158, 204, 245];
const CELL = { w: 11, h: 18 };

const smooth = (from: number, to: number, value: number) => {
  const t = Math.min(1, Math.max(0, (value - from) / (to - from)));
  return t * t * (3 - 2 * t);
};
const hash = (x: number, y: number) => {
  const value = Math.sin(x * 127.1 + y * 311.7) * 43758.5453;
  return value - Math.floor(value);
};

/** The horizon of characters of the iPad home screen. It moves for as long as the window is visible;
 *  `calm` redraws it less often, to leave the graphics card to a running session. */
export function Sky({ calm }: { calm: boolean }) {
  const ref = useRef<HTMLCanvasElement>(null);
  useEffect(() => {
    const canvas = ref.current;
    const context = canvas?.getContext('2d');
    if (!canvas || !context) return;
    const ratio = Math.min(window.devicePixelRatio || 1, 2);
    // Every glyph in every shade, drawn once.
    const atlas = document.createElement('canvas');
    atlas.width = GLYPHS.length * CELL.w * ratio;
    atlas.height = SHADES.length * CELL.h * ratio;
    const ink = atlas.getContext('2d')!;
    ink.scale(ratio, ratio);
    ink.font = '300 15px ui-monospace, "Cascadia Mono", Consolas, monospace';
    ink.textAlign = 'center';
    ink.textBaseline = 'middle';
    SHADES.forEach((shade, row) => {
      ink.fillStyle = `rgb(${shade},${shade},${shade})`;
      GLYPHS.forEach((glyph, column) => ink.fillText(glyph, (column + 0.5) * CELL.w, (row + 0.5) * CELL.h));
    });

    const draw = (time: number) => {
      const width = canvas.clientWidth, height = canvas.clientHeight;
      if (!width || !height) return;
      if (canvas.width !== Math.round(width * ratio) || canvas.height !== Math.round(height * ratio)) {
        canvas.width = Math.round(width * ratio);
        canvas.height = Math.round(height * ratio);
      }
      context.setTransform(ratio, 0, 0, ratio, 0, 0);
      context.clearRect(0, 0, width, height);
      const aspect = width / height, span = 0.5 * Math.max(aspect, 1);
      const sunX = 0.08 * Math.sin(time * 0.31) * span;
      for (let row = 0; row * CELL.h < height; row++) for (let column = 0; column * CELL.w < width; column++) {
        const seed = hash(column, row);
        if (seed >= 0.86) continue;
        const u = ((column + 0.5) * CELL.w) / width, v = 1 - ((row + 0.5) * CELL.h) / height;
        const wave = 0.025 * Math.sin(u * 11 + time * 0.3) * Math.cos(v * 9 - time * 0.24);
        const px = (u - 0.5) * aspect + wave, py = v - 0.5 + wave, across = px / span;
        const edge = py - (-0.17 - 0.2 * across * across + 0.02 * Math.sin(time * 0.6));
        const rim = 0.38 * smooth(-0.135, 0.42, edge);
        const sky = 0.55 + 0.45 * smooth(0.2, 0.95, Math.hypot((px - sunX) / (0.95 * span), (py - 0.58) / 0.75));
        const light = rim + (sky - rim) * smooth(0.18, 0.62, edge);
        const alpha = smooth(0, 0.38, light), luma = alpha * (0.3 + 0.7 * light);
        if (luma <= 0.06) continue;
        const flicker = (hash(column + Math.floor(time * 9 + seed * 9), row) - 0.5) * 0.08;
        const level = Math.min(1, Math.max(0, luma ** 0.9 + flicker));
        context.globalAlpha = Math.min(1, alpha * (0.35 + 0.5 * seed));
        context.drawImage(atlas, Math.round(level * (GLYPHS.length - 1)) * CELL.w * ratio, Math.min(3, Math.floor(level * 4)) * CELL.h * ratio,
          CELL.w * ratio, CELL.h * ratio, column * CELL.w, row * CELL.h, CELL.w, CELL.h);
      }
    };

    const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
    const clock = () => (performance.now() / 1000) % 3600;
    draw(clock());
    const observer = new ResizeObserver(() => draw(clock()));
    observer.observe(canvas);
    const timer = still ? 0 : window.setInterval(() => { if (!document.hidden) draw(clock()); }, calm ? 80 : 50);
    return () => { observer.disconnect(); clearInterval(timer); };
  }, [calm]);
  return <canvas ref={ref} className="sky" aria-hidden="true" />;
}
