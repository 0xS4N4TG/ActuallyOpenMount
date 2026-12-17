"use client";

import { useEffect, useRef, useState } from "react";

// A word that slides up out of view while the next one slides up in, like a
// slot reel. The box animates its width to the current word, so the rest of
// the line follows smoothly. With `hold`, narrow screens keep the widest
// word's width instead, so a centered line never re-wraps mid-cycle.
//
// Accessibility: screen readers get one stable name (`label`) and never hear
// the swap. With reduced motion there is no movement and `still` is shown.
const SLIDE_MS = 720;

export function CycleWord({
  words,
  label,
  still,
  interval = 2200,
  hold = false,
}: {
  words: string[];
  label: string;
  still: string;
  interval?: number;
  hold?: boolean;
}) {
  const n = words.length;
  const box = useRef<HTMLSpanElement>(null);
  const track = useRef<HTMLSpanElement>(null);
  const [i, setI] = useState(0);
  const [snap, setSnap] = useState(false);
  const [widths, setWidths] = useState<number[] | null>(null);

  // Measure each word once, in em, so the widths stay right at any font size.
  useEffect(() => {
    const measure = () => {
      const t = track.current;
      if (!t) return;
      const fs = parseFloat(getComputedStyle(t).fontSize) || 16;
      const ws = [...t.querySelectorAll<HTMLElement>(".cw-t")].slice(0, n).map((e) => e.getBoundingClientRect().width / fs + 0.01);
      if (ws.length === n && ws.every((w) => w > 0)) setWidths(ws);
    };
    measure();
    document.fonts?.ready.then(measure);
  }, [n]);

  // Advance while on screen and the tab is visible.
  useEffect(() => {
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    const el = box.current;
    if (!el) return;
    let seen = false;
    let id: ReturnType<typeof setInterval> | null = null;
    const sync = () => {
      const run = seen && !document.hidden;
      if (run && id === null) id = setInterval(() => setI((x) => (x >= n ? 1 : x + 1)), interval);
      else if (!run && id !== null) {
        clearInterval(id);
        id = null;
      }
    };
    const io = new IntersectionObserver((es) => {
      seen = es.some((e) => e.isIntersecting);
      sync();
    });
    io.observe(el);
    document.addEventListener("visibilitychange", sync);
    return () => {
      io.disconnect();
      document.removeEventListener("visibilitychange", sync);
      if (id !== null) clearInterval(id);
    };
  }, [n, interval]);

  // After sliding onto the repeated first word, jump back to the real one.
  useEffect(() => {
    if (i !== n) return;
    let r1 = 0;
    let r2 = 0;
    const t = setTimeout(() => {
      setSnap(true);
      setI(0);
      r1 = requestAnimationFrame(() => {
        r2 = requestAnimationFrame(() => setSnap(false));
      });
    }, SLIDE_MS + 40);
    return () => {
      clearTimeout(t);
      cancelAnimationFrame(r1);
      cancelAnimationFrame(r2);
    };
  }, [i, n]);

  const reel = [...words, words[0]];
  const style = widths
    ? ({ "--cw-w": widths[i % n] + "em", "--cw-max": Math.max(...widths) + "em" } as React.CSSProperties)
    : undefined;

  return (
    <>
      <span className="vh cw-label">{label}</span>
      <span className="cw-still">{still}</span>
      <span className={hold ? "cw hold" : "cw"} ref={box} style={style} aria-hidden="true">
        <span className="cw-size">{words[0]}</span>
        <span
          className="cw-track"
          ref={track}
          style={{
            transform: `translateY(${((-i / reel.length) * 100).toFixed(4)}%)`,
            transition: snap ? "none" : undefined,
          }}
        >
          {reel.map((w, k) => (
            <span className="cw-w" key={k}>
              <span className="cw-t">{w}</span>
            </span>
          ))}
        </span>
      </span>
    </>
  );
}
